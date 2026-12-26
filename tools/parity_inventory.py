"""Generate the predecessor parity inventory.

Every connection, event, Programming command, condition, property and action a
predecessor package declares is listed with its suite equivalent, the reason it
is not carried, or an open gap. Predecessors are the legacy HA packages and the
BP driver XML; the suite is this build's packages. An item the suite declares
under the same kind and name matches by itself: a connection needs the same ID
and every class the predecessor gives it, and a list property every choice any
predecessor package offers, unless the suite fills its list at runtime. One
suite package must offer the whole item: the suite's packages are not merged.
Every other item is resolved in the parity map, family by family or, for the
settings every legacy driver shares, once under "common". A map key may use * to
cover numbered items.

Usage: parity_inventory.py MAP LEGACY_DIR BP_DIR SUITE_DIR OUT [--family NAME]

With --family it also prints that family's open gaps and exits 1 when there are
any, so a family is not qualified while one is open.
"""

from datetime import date
from fnmatch import fnmatchcase
from pathlib import Path
from typing import NamedTuple
import json
import re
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


class Item(NamedTuple):
    """One declared item. values: a connection's classes or a LIST property's
    choices; dynamic: a DYNAMIC_LIST property, whose choices come at runtime."""

    label: str
    values: frozenset = frozenset()
    dynamic: bool = False


def driver_xml(path):
    if path.suffix == ".c4z":
        with zipfile.ZipFile(path) as package:
            return package.read("driver.xml")
    return path.read_bytes()


def text(node, path):
    return (node.findtext(path) or "").strip()


def declared(xml):
    """Each item a driver.xml declares: {"kind:name": Item}."""
    root = ET.fromstring(xml)
    items = {}

    def add(kind, key, label=None, values=frozenset(), dynamic=False):
        if key:
            items[f"{kind}:{key}"] = Item(label or key, values, dynamic)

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
            kind = text(prop, "type")
            choices = frozenset(text(choice, ".") for choice in prop.iter("item"))
            add(
                "property",
                text(prop, "name"),
                values=choices if kind == "LIST" else frozenset(),
                dynamic=kind == "DYNAMIC_LIST",
            )
        for action in config.findall("actions/action"):
            add("action", text(action, "name"))
    return items


def package_items(directory, files):
    """Each named package's items, in order: [{"kind:name": Item}]."""
    packages = []
    for name in files:
        path = Path(directory) / name
        if not path.exists():
            # Zipping moves the drivers the Coordinator carries here.
            path = Path(directory).parent / "carried" / name
        if not path.exists():
            raise SystemExit(f"Missing package {path}")
        packages.append(declared(driver_xml(path)))
    return packages


def collect(directory, files):
    """The union of the named predecessor packages' items, and how many declare
    each. An item several packages declare carries every class or choice they
    list, since an installation may use any of them."""
    items, count = {}, {}
    for package in package_items(directory, files):
        for key, value in package.items():
            if key in items:
                first = items[key]
                value = first._replace(
                    values=first.values | value.values,
                    dynamic=first.dynamic or value.dynamic,
                )
            items[key] = value
            count[key] = count.get(key, 0) + 1
    return items, count


def collect_suite(directory, files):
    """Each item the suite packages declare, with every package's own copy:
    {"kind:name": [Item]}. They are kept apart so that a predecessor item
    matches only a package that offers all of it."""
    items = {}
    for package in package_items(directory, files):
        for key, value in package.items():
            items.setdefault(key, []).append(value)
    return items


def lacking(item, other):
    """The predecessor item's classes or choices that the suite item lacks."""
    return frozenset() if other.dynamic else item.values - other.values


def counterpart(key, item, suite):
    """The suite item under the same kind and name, or for a connection the same
    ID: one lacking none of the item's classes or choices if any does, since
    several suite packages can declare it."""
    if not key.startswith("connection:"):
        candidates = suite.get(key, [])
    else:
        ident = key.split(":", 1)[1].split(" ")[0]
        candidates = [
            suite_item
            for other, copies in suite.items()
            if other.startswith("connection:")
            and other.split(":", 1)[1].split(" ")[0] == ident
            for suite_item in copies
        ]
    return next(
        (other for other in candidates if not lacking(item, other)),
        candidates[0] if candidates else None,
    )


def match(key, item, suite):
    """The suite item declaring the same item, lacking none of its classes or
    choices."""
    found = counterpart(key, item, suite)
    return found if found and not lacking(item, found) else None


def accepted_on(value):
    """The date the maintainer accepted leaving an item out, or None when the
    value is not a real calendar date on or before today."""
    try:
        if not isinstance(value, str) or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", value):
            return None
        accepted = date.fromisoformat(value)
    except ValueError:
        return None
    return accepted if accepted <= date.today() else None


def resolve(key, item, suite, equivalent):
    """(status, suite text) for one predecessor item."""
    if equivalent is None:
        found = counterpart(key, item, suite)
        if found is None:
            return "open", ""
        lacks = lacking(item, found)
        if lacks:
            return "open", f"{found.label} lacks {', '.join(sorted(lacks))}"
        return "same", found.label
    if isinstance(equivalent, dict):
        if "not carried" in equivalent:
            # Leaving out a predecessor feature needs the maintainer's recorded
            # acceptance (AGENTS.md); until then it is an open gap.
            if not accepted_on(equivalent.get("accepted")):
                return (
                    "open",
                    f"Not carried until accepted: {equivalent['not carried']}",
                )
            return "not carried", equivalent["not carried"]
        if "accepted" in equivalent:
            raise SystemExit(
                f"Parity map accepts {key}, which it does not mark not carried"
            )
        return "open", equivalent.get("open", "")
    prefix, named, _ = equivalent.partition(":")
    if named and prefix in KINDS:
        if equivalent not in suite:
            raise SystemExit(
                f"Parity map names {equivalent} for {key}; the suite does not declare it"
            )
        return "equivalent", suite[equivalent][0].label
    # A misspelt kind reads like one ("evnt:Name"); a URL or a note does not.
    if re.match(r"[a-z]+:(?!//|\s)", equivalent):
        raise SystemExit(
            f"Parity map names {equivalent} for {key}; {prefix} is not one of {', '.join(KINDS)}"
        )
    return "equivalent", equivalent


def lookup(equivalents, key):
    """The map's entry for key: its own, else the first pattern (with *) it matches."""
    if key in equivalents:
        return equivalents[key]
    for pattern, value in equivalents.items():
        if "*" in pattern and fnmatchcase(key, pattern):
            return value
    return None


def unused(equivalents, keys):
    """The map keys no declared item matches."""
    return sorted(k for k in equivalents if not any(fnmatchcase(d, k) for d in keys))


def family_rows(family, common, legacy_dir, bp_dir, suite_dir):
    """The family's inventory rows, and the predecessor keys it looked up in the
    common section."""
    legacy, legacy_count = collect(legacy_dir, family.get("legacy", []))
    bp, bp_count = collect(bp_dir, family.get("bp", []))
    suite = collect_suite(suite_dir, family["suite"])
    if family.get("packages"):
        for name in family["legacy"]:
            legacy[f"package:{name}"] = Item(name)
    own = family.get("equivalents", {})
    stale = unused(own, set(legacy) | set(bp))
    if stale:
        raise SystemExit(
            f"Parity map for {family['name']} names undeclared items: {stale}"
        )
    packages = len(family.get("legacy", [])) + len(family.get("bp", []))
    rows, consulted = [], set()
    for key in sorted(
        set(legacy) | set(bp), key=lambda k: (KINDS.index(k.split(":")[0]), k.lower())
    ):
        item = legacy.get(key) or bp[key]
        if key in legacy and key in bp:
            item = item._replace(values=item.values | bp[key].values)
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
            consulted.add(key)
            equivalent = lookup(common, key)
        status, suite_text = resolve(key, item, suite, equivalent)
        rows.append(
            {
                "key": key,
                "kind": key.split(":")[0],
                "item": item.label,
                "from": origin,
                "status": status,
                "suite": suite_text,
            }
        )
    return rows, consulted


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
        "connection: the same ID and every class; a list property: every choice).",
        "**Equivalent**: what replaces it. **Not carried**: why the suite leaves it out.",
        "**Open gap**: still to do. Programming variables and events that a driver",
        "creates at runtime are not in package XML; each family's tests cover them.",
        "Regenerate with `make parity-inventory` before qualifying a family.",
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
    rows, consulted = {}, set()
    for family in families:
        rows[family["name"]], looked_up = family_rows(
            family, common, legacy_dir, bp_dir, suite_dir
        )
        consulted |= looked_up
    # An entry only for items each family resolves on its own is never used.
    stale = unused(common, consulted)
    if stale:
        raise SystemExit(
            f"Parity map's common section names items no family looks up there: {stale}"
        )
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
