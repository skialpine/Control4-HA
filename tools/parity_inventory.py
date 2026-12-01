"""Generate the predecessor parity inventory.

Every connection, event, Programming command, condition, property and action a
predecessor package declares is listed with its suite equivalent, the reason it
is not carried, or an open gap. Predecessors are the legacy HA packages and the
BP driver XML; the suite is this build's packages. An item the suite declares
under the same kind and name matches by itself (a connection: the same ID and a
shared class). Every other item is resolved in the parity map, family by family
or, for the settings every legacy driver shares, once under "common". A map
key may use * to cover numbered items.

Usage: parity_inventory.py MAP LEGACY_DIR BP_DIR SUITE_DIR OUT [--family NAME]

With --family it also prints that family's open gaps and exits 1 when there are
any, so a family is not qualified while one is open.
"""

from fnmatch import fnmatchcase
from pathlib import Path
import json
import sys
import xml.etree.ElementTree as ET
import zipfile

KINDS = ("package", "connection", "event", "command", "condition", "property", "action")
STATUS = {
    "same": "Same",
    "equivalent": "Equivalent",
    "not carried": "Not carried",
    "open": "Open gap",
}


def driver_xml(path):
    if path.suffix == ".c4z":
        with zipfile.ZipFile(path) as package:
            return package.read("driver.xml")
    return path.read_bytes()


def text(node, path):
    return (node.findtext(path) or "").strip()


def declared(xml):
    """Each item a driver.xml declares: {"kind:name": (label, classes)}."""
    root = ET.fromstring(xml)
    items = {}

    def add(kind, key, label=None, classes=frozenset()):
        if key:
            items[f"{kind}:{key}"] = (label or key, classes)

    for connection in root.iter("connection"):
        ident, name = text(connection, "id"), text(connection, "connectionname")
        classes = frozenset(text(c, "classname") for c in connection.iter("class")) - {
            ""
        }
        listed = f" ({', '.join(sorted(classes))})" if classes else ""
        add(
            "connection",
            f"{ident} {','.join(sorted(classes))}".strip(),
            f"{ident} {name}{listed}".strip(),
            classes,
        )
    for event in root.iter("event"):
        add("event", text(event, "name"))
    for conditional in root.iter("conditional"):
        add("condition", text(conditional, "name"))
    config = root.find("config")
    if config is not None:
        for command in config.findall("commands/command"):
            add("command", text(command, "name"))
        for prop in config.iter("property"):
            add("property", text(prop, "name"))
        for action in config.findall("actions/action"):
            add("action", text(action, "name"))
    return items


def collect(directory, files):
    """The union of the named packages' items, and how many declare each."""
    items, count = {}, {}
    for name in files:
        path = Path(directory) / name
        if not path.exists():
            raise SystemExit(f"Missing package {path}")
        for key, value in declared(driver_xml(path)).items():
            items.setdefault(key, value)
            count[key] = count.get(key, 0) + 1
    return items, count


def match(key, item, suite):
    """The suite key declaring the same item: a connection with the same ID and
    a shared class, anything else under the same kind and name."""
    if not key.startswith("connection:"):
        return key if key in suite else None
    ident = key.split(":", 1)[1].split(" ")[0]
    for other, (_, classes) in suite.items():
        if (
            other.startswith("connection:")
            and other.split(":", 1)[1].split(" ")[0] == ident
        ):
            if not item[1] or not classes or item[1] & classes:
                return other
    return None


def resolve(key, item, suite, equivalent):
    """(status, suite text) for one predecessor item."""
    if equivalent is None:
        found = match(key, item, suite)
        return ("same", suite[found][0]) if found else ("open", "")
    if isinstance(equivalent, dict):
        if "not carried" in equivalent:
            return "not carried", equivalent["not carried"]
        return "open", equivalent.get("open", "")
    named = equivalent.split(":", 1)
    if named[0] in KINDS and len(named) == 2:
        if equivalent not in suite:
            raise SystemExit(
                f"Parity map names {equivalent} for {key}; the suite does not declare it"
            )
        return "equivalent", suite[equivalent][0]
    return "equivalent", equivalent


def lookup(equivalents, key):
    """The map's entry for key: its own, else the first pattern (with *) it matches."""
    if key in equivalents:
        return equivalents[key]
    for pattern, value in equivalents.items():
        if "*" in pattern and fnmatchcase(key, pattern):
            return value
    return None


def family_rows(family, common, legacy_dir, bp_dir, suite_dir):
    legacy, legacy_count = collect(legacy_dir, family.get("legacy", []))
    bp, bp_count = collect(bp_dir, family.get("bp", []))
    suite, _ = collect(suite_dir, family["suite"])
    if family.get("packages"):
        for name in family["legacy"]:
            legacy[f"package:{name}"] = (name, frozenset())
    own = family.get("equivalents", {})
    declared_keys = set(legacy) | set(bp)
    unused = {key for key in own if not any(fnmatchcase(k, key) for k in declared_keys)}
    if unused:
        raise SystemExit(
            f"Parity map for {family['name']} names undeclared items: {sorted(unused)}"
        )
    packages = len(family.get("legacy", [])) + len(family.get("bp", []))
    rows = []
    for key in sorted(
        set(legacy) | set(bp), key=lambda k: (KINDS.index(k.split(":")[0]), k.lower())
    ):
        item = legacy.get(key) or bp[key]
        origin = (
            "Both"
            if key in legacy and key in bp
            else ("Legacy" if key in legacy else "BP")
        )
        declaring = legacy_count.get(key, 0) + bp_count.get(key, 0)
        if 1 < declaring < packages and packages > 2:
            origin += f" ({declaring} of {packages})"
        equivalent = lookup(own, key)
        if equivalent is None and not match(key, item, suite):
            equivalent = lookup(common, key)
        status, suite_text = resolve(key, item, suite, equivalent)
        rows.append(
            {
                "kind": key.split(":")[0],
                "item": item[0],
                "from": origin,
                "status": status,
                "suite": suite_text,
            }
        )
    return rows


def anchor(name):
    return name.lower().replace(" ", "-")


def cell(value):
    return str(value).replace("|", "\\|").replace("\n", " ")


def render(families, rows):
    out = [
        "# Predecessor parity inventory",
        "",
        "<!-- Generated by tools/parity_inventory.py from documentation/parity/parity-map.json. Do not edit. -->",
        "",
        "Every connection, event, Programming command, condition, property and action",
        "that the legacy HA packages (20261008 release) and the BP drivers declare, with",
        "its suite equivalent. **Same**: the suite declares it under the same name (a",
        "connection: the same ID and a shared class). **Equivalent**: what replaces it.",
        "**Not carried**: why the suite leaves it out. **Open gap**: still to do.",
        "Programming variables and events that a driver creates at runtime are not in",
        "package XML; each family's tests cover them. Regenerate with",
        "`make parity-inventory` before qualifying a family.",
        "",
        "| Family | Items | Same | Equivalent | Not carried | Open gap |",
        "| --- | --- | --- | --- | --- | --- |",
    ]
    for family in families:
        name = family["name"]
        counts = [sum(1 for r in rows[name] if r["status"] == s) for s in STATUS]
        out.append(
            f"| [{name}](#{anchor(name)}) | {len(rows[name])} | "
            + " | ".join(map(str, counts))
            + " |"
        )
    for family in families:
        out += ["", f"## {family['name']}", ""]
        out += [
            "| Kind | Predecessor item | From | Status | Suite |",
            "| --- | --- | --- | --- | --- |",
        ]
        for r in rows[family["name"]]:
            out.append(
                f"| {r['kind']} | {cell(r['item'])} | {r['from']} | {STATUS[r['status']]} | {cell(r['suite'])} |"
            )
    return "\n".join(out) + "\n"


def main(argv):
    family_filter = None
    if "--family" in argv:
        at = argv.index("--family")
        family_filter = argv[at + 1]
        argv = argv[:at] + argv[at + 2 :]
    map_path, legacy_dir, bp_dir, suite_dir, out_path = argv
    parity = json.loads(Path(map_path).read_text())
    families, common = parity["families"], parity.get("common", {})
    rows = {
        f["name"]: family_rows(f, common, legacy_dir, bp_dir, suite_dir)
        for f in families
    }
    Path(out_path).write_text(render(families, rows))
    if family_filter is None:
        return 0
    if family_filter not in rows:
        raise SystemExit(f"No family {family_filter}")
    gaps = [r for r in rows[family_filter] if r["status"] == "open"]
    for r in gaps:
        print(f"{r['kind']}: {r['item']}" + (f" ({r['suite']})" if r["suite"] else ""))
    return 1 if gaps else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
