"""Inspect the built free suite packages without accessing a controller."""

from pathlib import Path
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
import zipfile

from media_apps import load as load_media_apps
from media_apps import outputs as media_app_outputs
from media_apps import stale_icons as stale_media_app_icons
from package_identities import load as load_identities

ROOT = Path(__file__).resolve().parents[1]
PACKAGE_NOTICES = {
    "www/NOTICE.txt": ROOT / "NOTICE",
    "www/License-xml2lua.txt": ROOT / "vendor/xml/LICENSE",
}
# Every package's file, model, proxies and kind, from the Lua modules the
# drivers use. Fan variants are BP's per-speed Fan files: each is the suite Fan
# under its original name so installed devices update in place. Companions
# are HA Media Apps and the Media Apps a Media Player's Device Setup adds.
IDENTITIES = load_identities()
PACKAGE_MODELS = {file: row["model"] for file, row in IDENTITIES.items()}
ENDPOINT_MODELS = {
    file: row["model"]
    for file, row in IDENTITIES.items()
    if row["kind"] in ("endpoint", "variant")
}
FAN_VARIANTS = tuple(
    file for file, row in IDENTITIES.items() if row["kind"] == "variant"
)
COMPANION_MODELS = {
    file: row["model"] for file, row in IDENTITIES.items() if row["kind"] == "companion"
}
# Packages that carry their own Composer icons; without them Composer shows its
# default driver icon.
COMPOSER_ICON_PACKAGES = (
    "HA.Coordinator.c4z",
    "Control4.HA.Switch.c4z",
    "HA.Garage.Door.c4z",
)
# A certificate or key: a PEM header followed by its base64 body.
PEM_BLOCK = re.compile(rb"-----BEGIN [A-Z ]+-----\s*[A-Za-z0-9+/=]{40}")
FORBIDDEN_MODULES = (
    "lib.drivercentral",
    "cloud-client-byte",
    "lib.diagnostics",
    "lib.expressions",
    "lib.expression-sandbox",
    "auth_code_grant",
    'package.preload["crypto"]',
    'package.preload["protobuf"]',
    'package.preload["noiseprotocol"]',
)


def boot_shim(xml):
    """Seed the same defaults and capabilities as the template package check."""
    data = ET.tostring(xml, encoding="unicode", short_empty_elements=False)
    return f"""
package.loaded.JSON = dofile("vendor/JSON.lua")
require("ha_shim")
local fixtures = require("c4_fixtures")
local xml = {json.dumps(data, ensure_ascii=False)}
fixtures.answerConfig(xml)
fixtures.seedProperties(xml)
package.loaded.JSON = nil
"""


def boot_companion(lua, xml):
    """A Media App or HA Media Apps starts with no control traffic."""
    setup = (
        boot_shim(xml) + "local sent = {}\n"
        "function C4:SendToDevice(_, command) sent[#sent + 1] = command end\n"
        "function C4:SendToProxy(_, command) sent[#sent + 1] = command end\n"
        "assert(loadfile(arg[1]))()\n"
        "if OnDriverInit then OnDriverInit() end\n"
        "OnDriverLateInit()\n"
        "assert(#sent == 0, table.concat(sent, ', '))\n"
    )
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "driver.lua"
        path.write_text(lua)
        runner = Path(directory) / "boot.lua"
        runner.write_text(setup)
        env = os.environ.copy()
        env["LUA_PATH"] = str(ROOT / "test/?.lua") + ";;"
        subprocess.run(
            ["luajit", str(runner), str(path)],
            cwd=ROOT,
            env=env,
            check=True,
            capture_output=True,
            text=True,
        )


def boot(lua, xml, version, *, exercise_controls=True, legacy_proxy=None):
    config = {child.tag: child.text or "" for child in xml if not list(child)}
    config["config"] = ET.tostring(xml.find("config"), encoding="unicode")

    def table(values):
        return (
            "{"
            + ",".join(
                f"[{json.dumps(k)}]={json.dumps(v, ensure_ascii=False)}"
                for k, v in values.items()
            )
            + "}"
        )

    setup = f"""
{boot_shim(xml)}
local legacyProxy = {json.dumps(legacy_proxy) if legacy_proxy else "nil"}
if legacyProxy then
  C4.GetCapabilityById = nil
  function C4:GetCapability(name) return ShimCapabilities()[name] end
end
local config = {table(config)}
function C4:GetDriverConfigInfo(key) return config[key] end
function C4:GetVersionInfo() return {{version={json.dumps(version)}}} end
function C4:UpdateProperty(key, value) Properties[key] = value end
if arg[2] == 'connection' then
  dofile('test/packaged_initial_connection.lua')(arg[1], config.model, arg[3])
  return
end
if arg[2] then
  dofile('test/packaged_light_properties.lua')(arg[1], arg[2], arg[3])
  return
end
local forbidden = {{}}
local pageProperties
function C4:SendDataToUI(command, params)
  if command == 'PROPERTIES' then pageProperties = JSON:decode(params.json).properties end
end
function C4:SendToDevice() table.insert(forbidden, 'outgoing device command') end
function C4:SendToProxy(binding, command, params, kind)
  local offlineLight = config.model == 'HA Light' and tonumber(binding) == 5001
    and command == 'ONLINE_CHANGED' and kind == 'NOTIFY' and (params.STATE == false or params.STATE == '0')
  local offlineSwitch = config.model == 'Control4.HA.Switch' and tonumber(binding) == 5001
    and command == 'ICON_CHANGED' and params.icon == 'unavailable'
  local newEndpoint = {json.dumps(config["model"] in ENDPOINT_MODELS.values())}
  local offlineMedia = config.model == 'HA Media Player' and tonumber(binding) == 5001
    and kind == 'COMMAND' and (command == 'UPDATE_MEDIA_INFO' or command == 'SEND_EVENT')
  if (not newEndpoint or kind ~= 'NOTIFY') and not offlineLight and not offlineSwitch and not offlineMedia then
    table.insert(forbidden, tostring(command))
  end
end
assert(loadfile(arg[1]))()
OnDriverInit()
OnDriverLateInit()
if legacyProxy then
  assert(require(legacyProxy).made[1].profile, 'Could not load packaged proxy capabilities')
end
local status = Properties['Driver Status'] or ''
if {json.dumps(version)} == '3.2.4' then
  assert(status:find('requires at least C4 OS 3.3.0', 1, true), status)
else
  if config.model == 'HA Coordinator' then
    assert(status == 'Enter the Home Assistant hostname or IP address in HA Host.', status)
  else
    assert(status:find('Not configured', 1, true), status)
    UIRequest('_GET_PROPERTIES', {{}})
    local found = false
    for _, property in ipairs(pageProperties or {{}}) do
      if property.name == 'Manual entity ID' and property.readonly == false then found = true end
    end
    assert(found, 'Device Setup did not return its writable manual device field')
    if config.model == 'HA Thermostat' then
      local calls = 0
      function KeepOnlyInThisRoom() calls = calls + 1 end
      ExecuteCommand('Show_Only_in_This_Room', {{}})
      assert(calls == 1, 'Thermostat room action did not reach the template')
    end
    if {json.dumps(exercise_controls)} then
      dofile('test/packaged_picker.lua')(({{ ['HA Light'] = 'light', ['Control4.HA.Relay'] = 'relay' }})[config.model] or 'switch')
    end
  end
end
if OnDriverDestroyed then OnDriverDestroyed() end
assert(#forbidden == 0, table.concat(forbidden, ', '))
"""
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "driver.lua"
        path.write_text(lua)
        runner = Path(directory) / "boot.lua"
        runner.write_text(setup)
        env = os.environ.copy()
        env["LUA_PATH"] = str(ROOT / "test/?.lua") + ";;"
        subprocess.run(
            ["luajit", str(runner), str(path)],
            cwd=ROOT,
            env=env,
            check=True,
            capture_output=True,
            text=True,
        )
        if (
            exercise_controls
            and config["model"] != "HA Coordinator"
            and version == "3.3.0"
        ):
            for scenario in (
                "unique",
                "missing",
                "incompatible",
                "ambiguous",
                "existing",
            ):
                subprocess.run(
                    ["luajit", str(runner), str(path), "connection", scenario],
                    cwd=ROOT,
                    env=env,
                    check=True,
                )
        if exercise_controls and config["model"] == "HA Light" and version == "3.3.0":
            store = Path(directory) / "director-persist.txt"
            for phase in ("edit", "reload"):
                subprocess.run(
                    ["luajit", str(runner), str(path), phase, str(store)],
                    cwd=ROOT,
                    env=env,
                    check=True,
                )


def check_generated():
    """The Media App catalog and tiles match resources/media-apps.

    They are generated; a hand edit or a stale generation would ship a catalog
    that disagrees with its source.
    """
    apps = load_media_apps()
    stale = [
        str(path.relative_to(ROOT))
        for path, text in media_app_outputs(apps).items()
        if not path.exists() or path.read_text() != text
    ] + stale_media_app_icons(apps)
    if stale:
        raise ValueError(
            f"Run tools/media_apps.py --icons; out of date: {', '.join(stale)}"
        )


def check(directory=ROOT / "dist/oss/c4z"):
    expected = set(PACKAGE_MODELS)
    # Zipping moves the drivers the Coordinator carries out of the release folder.
    files = {
        p.name: p
        for folder in (directory.parent / "carried", directory)
        for p in folder.glob("*.c4z")
    }
    actual = set(files)
    if expected != actual:
        raise ValueError(
            f"Built packages differ from the suite inventory. "
            f"Missing: {sorted(expected - actual) or 'none'}. Unexpected: {sorted(actual - expected) or 'none'}."
        )
    with zipfile.ZipFile(files["HA.Coordinator.c4z"]) as package:
        suite_version = ET.fromstring(package.read("driver.xml")).findtext("version")
    for name in sorted(expected):
        with zipfile.ZipFile(files[name]) as package:
            names = package.namelist()
            carried = {
                member
                for member in names
                if member.startswith("c4z/") and not member.endswith("/")
            }
            if name in FAN_SPEEDS:
                check_fan_speeds(name, package)
            if name in FAN_VARIANTS:
                check_fan_variant(name, package, files["HA.Fan.c4z"])
            if name == "HA.Coordinator.c4z":
                standalone = expected - {name}
                if carried != {f"c4z/{child}" for child in standalone} or any(
                    package.read(f"c4z/{child}") != files[child].read_bytes()
                    for child in standalone
                ):
                    raise ValueError(
                        f"{name}: bundled drivers must match the standalone packages"
                    )
            elif carried:
                raise ValueError(f"{name}: only the Coordinator carries drivers")
            if any(
                n.startswith(("lab/", "test/", "vendor/", ".env", ".git"))
                for n in names
            ):
                raise ValueError(f"{name}: non-runtime files bundled")
            xml = ET.fromstring(package.read("driver.xml"))
            # Director expects each section once; a second copy can hide the first.
            sections = [node.tag for node in xml]
            if len(sections) != len(set(sections)):
                raise ValueError(f"{name}: a driver.xml section is declared twice")
            if xml.findtext("model") != PACKAGE_MODELS[name]:
                raise ValueError(f"{name}: package/model identity mismatch")
            if xml.findtext("version") != suite_version:
                raise ValueError(f"{name}: version differs from the Coordinator's")
            update_controls = {
                "Automatic Updates",
                "Update Channel",
                "Update_Drivers",
            }
            declared = {
                item.findtext("name")
                for item in xml.findall("config/properties/property")
            } | {
                item.findtext("command")
                for item in xml.findall("config/actions/action")
            }
            expected_updates = (
                update_controls if name == "HA.Coordinator.c4z" else set()
            )
            if update_controls & declared != expected_updates:
                raise ValueError(
                    f"{name}: driver update controls belong only to the Coordinator"
                )
            if (
                len(xml.findall("capabilities")) > 1
                or name not in ENDPOINT_MODELS
                and xml.find("capabilities") is None
            ):
                raise ValueError(f"{name}: expected exactly one capabilities section")
            tabs = xml.findall("config/tabs/tab")
            title = "Quick Setup" if name == "HA.Coordinator.c4z" else "Device Setup"
            if name not in COMPANION_MODELS and not any(
                tab.get("name") == title and tab.get("file") == "html/index.html"
                for tab in tabs
            ):
                raise ValueError(f"{name}: expected a {title} tab for html/index.html")
            if name in COMPOSER_ICON_PACKAGES:
                for tag, size in (("small", 16), ("large", 32)):
                    icon = xml.find(tag)
                    if icon is None or icon.get("image_source") != "c4z":
                        raise ValueError(
                            f"{name}: missing {tag} Composer icon declaration"
                        )
                    data = package.read(f"www/{icon.text}")
                    dimensions = size.to_bytes(2, "little") * 2
                    if (
                        data[:6] not in (b"GIF87a", b"GIF89a")
                        or data[6:10] != dimensions
                    ):
                        raise ValueError(
                            f"{name}: wrong format or size for {tag} Composer icon"
                        )
            if name == "HA.Garage.Door.c4z":
                outputs = {
                    node.findtext("id"): node.findtext("classes/class/classname")
                    for node in xml.findall("connections/connection")
                    if (node.findtext("consumer") or "").lower() == "false"
                }
                # The BP Garage Door's relay, contacts and keypad links, the
                # legacy Blind's Step-by-Step link, and the Open, Close and
                # Stop relays a relay garage door controller connects to.
                expected_outputs = {
                    "1": "RELAY",
                    "2": "CONTACT_SENSOR",
                    "3": "CONTACT_SENSOR",
                    "5": "RELAY",
                    "6": "RELAY",
                    "7": "RELAY",
                    "200": "BUTTON_LINK",
                    "201": "BUTTON_LINK",
                    "202": "BUTTON_LINK",
                    "203": "BUTTON_LINK",
                }
                if any(
                    outputs.get(binding) != cls
                    for binding, cls in expected_outputs.items()
                ):
                    raise ValueError(
                        f"{name}: expected the door relay and limit outputs"
                    )
                if {
                    binding for binding, cls in outputs.items() if cls == "BUTTON_LINK"
                } != {"200", "201", "202", "203"}:
                    raise ValueError(
                        f"{name}: expected only the Close, Open, Toggle and Step-by-Step keypad links"
                    )
            # Media App outputs and the switcher's inputs are the proxy's, which
            # is what Add Apps connects and the drivers read back.
            if any(
                node.findtext("classes/class/classname") == "RF_MINI_APP"
                and node.get("proxybindingid") != "5001"
                for node in xml.findall("connections/connection")
            ):
                raise ValueError(f"{name}: an App connection must be on the proxy")
            if name == "HA.Blinds.c4z":
                outputs = {
                    node.findtext("id"): node.findtext("classes/class/classname")
                    for node in xml.findall("connections/connection")
                    if (node.findtext("consumer") or "").lower() == "false"
                }
                if any(
                    outputs.get(binding) != cls
                    for binding, cls in {
                        "2": "CONTACT_SENSOR",
                        "3": "CONTACT_SENSOR",
                        "4": "RELAY",
                    }.items()
                ):
                    raise ValueError(
                        f"{name}: expected the relay and limit outputs for relay-controller drivers"
                    )
                if not any(
                    node.findtext("id") == "1004"
                    for node in xml.findall("events/event")
                ):
                    raise ValueError(f"{name}: expected the unavailable event")
            if name == "HA.Light.c4z":
                native = xml.find("capabilities")
                for key, expected_value in {
                    "hide_proxy_properties": "false",
                    "dimmer": "true",
                    "has_leds": "true",
                    "supports_default_on": "true",
                    "brightness_on_mode_preset": "true",
                    "brightness_on_mode_previous": "true",
                    "click_rates": "true",
                    "hold_rates": "true",
                }.items():
                    if (native.findtext(key) or "").lower() != expected_value:
                        raise ValueError(
                            f"{name}: native light editor requires {key}={expected_value}"
                        )
            if name == "Control4.HA.Switch.c4z":
                power_names = {"Turn On", "Turn Off", "Toggle", "TurnOn", "TurnOff"}
                power_commands = [
                    (command.findtext("name"), command.findtext("description"))
                    for command in xml.findall("config/commands/command")
                    if command.findtext("name") in power_names
                ]
                if sorted(power_commands) != sorted(
                    [
                        ("Turn On", "Turn NAME On"),
                        ("Turn Off", "Turn NAME Off"),
                        ("Toggle", "Toggle NAME"),
                    ]
                ):
                    raise ValueError(
                        f"{name}: Composer power actions must show their target device"
                    )
            for tab in tabs:
                if "www/" + tab.get("file", "") not in names:
                    raise ValueError(f"{name}: missing packaged setup page")
            # A driver that is its own device, with no separate proxy, must say so,
            # or Director adds it as a plain protocol device with no proxy.
            if xml.findtext("proxy") == "other" and xml.findtext("combo") != "true":
                raise ValueError(
                    f"{name}: a driver with no separate proxy must be a combo driver"
                )
            if name == "HA.Coordinator.c4z":
                if xml.findtext("combo") != "true":
                    raise ValueError(
                        "Proxy-free Coordinator must be selectable in Composer"
                    )
                token = xml.find("config/properties/property[name='HA Token']")
                if token is None or token.findtext("password") != "true":
                    raise ValueError("Coordinator access token must be protected")
            lua = package.read("driver.lua").decode()
            for module in FORBIDDEN_MODULES:
                if module in lua:
                    raise ValueError(f"{name}: unexpected module {module}")
            # Trust material belongs to an installation, never to a released package.
            if any(
                member.lower().endswith((".pem", ".crt", ".key", ".p12"))
                for member in names
            ):
                raise ValueError(
                    f"{name}: released package contains certificate or key material"
                )
            if any(
                PEM_BLOCK.search(package.read(member))
                for member in names
                if not member.endswith((".png", ".gif", ".jpg"))
            ):
                raise ValueError(f"{name}: released package contains PEM material")
            if "Control4-HA-Base" in lua or "Control4-HA-Base" in str(names):
                raise ValueError(f"{name}: legacy Base dependency")
            for member, source in PACKAGE_NOTICES.items():
                if member not in names or package.read(member) != source.read_bytes():
                    raise ValueError(f"{name}: missing or changed notice {member}")
            if name in COMPANION_MODELS:
                boot_companion(lua, xml)
                continue
            for version in ("3.2.4", "3.3.0"):
                boot(lua, xml, version, exercise_controls=name not in ENDPOINT_MODELS)
            if name in (
                "HA.Light.c4z",
                "HA.Thermostat.c4z",
                "Control4.HA.Humidifier.c4z",
            ):
                legacy_proxy = (
                    "lib.light" if name == "HA.Light.c4z" else "lib.thermostat"
                )
                boot(
                    lua,
                    xml,
                    "3.3.0",
                    exercise_controls=False,
                    legacy_proxy=legacy_proxy,
                )
    print(
        f"{len(expected)} free suite packages inspected: no Base or commercial runtime dependency."
    )
    print(
        "Built-package startup: rejects OS 3.2.4; accepts baseline OS 3.3.0 without control traffic."
    )
    print(
        "Built Light preserves native presets, click and hold rates, and linked keypad colors across reload."
    )


FAN_SPEEDS = {
    f"{row['PACKAGE']}.c4z": row
    for row in json.loads((ROOT / "drivers/fan/variants.json").read_text())["variants"]
}


def check_fan_speeds(name, package):
    """A Fan package declares the speeds variants.json gives it, the count Quick Setup picks it by."""
    row = FAN_SPEEDS[name]
    if str(IDENTITIES[name].get("speeds")) != row["SPEEDS"]:
        raise ValueError(
            f"{name}: ha.endpoint-families gives {IDENTITIES[name].get('speeds')} speeds, "
            f"variants.json {row['SPEEDS']}"
        )
    xml = ET.fromstring(package.read("driver.xml"))
    declared = (
        xml.findtext("name"),
        xml.findtext(".//discrete_levels"),
        xml.findtext(".//speed_names"),
    )
    wanted = (f"HA Fan ({row['SPEEDS']} Speed)", row["SPEEDS"], row["SPEED_NAMES"])
    if declared != wanted:
        raise ValueError(f"{name}: driver.xml declares {declared}, not {wanted}")


def check_fan_variant(name, package, fan):
    """A variant is the suite Fan apart from driver.xml, which check_fan_speeds checks."""
    with zipfile.ZipFile(fan) as base:
        members = sorted(set(package.namelist()) | set(base.namelist()))
        for member in members:
            if member != "driver.xml" and (
                member not in package.namelist()
                or member not in base.namelist()
                or package.read(member) != base.read(member)
            ):
                raise ValueError(f"{name}: {member} must match HA.Fan.c4z")


def retire_interim_outputs(directory, archive):
    """Remove stale build outputs before packaging the current sources."""
    # Variants come from the Fan's variants.json; drop old copies before packaging.
    for name in FAN_VARIANTS:
        (directory / name).unlink(missing_ok=True)
    for family in (
        "Coordinator",
        "Light",
        "Thermostat",
        "Fan",
        "Blinds",
        "Lock",
        "AlarmPanel",
        "MediaPlayer",
    ):
        old = directory / f"Control4.HA.{family}.c4z"
        if old.is_file():
            bucket = archive / hashlib.sha256(old.read_bytes()).hexdigest()
            bucket.mkdir(parents=True, exist_ok=True)
            old.replace(bucket / old.name)


if __name__ == "__main__":
    if sys.argv[1:] == ["--retire-interim"]:
        retire_interim_outputs(ROOT / "dist/oss/c4z", ROOT / ".cache/interim-packages")
    elif len(sys.argv) == 1:
        try:
            check_generated()
            check()
        except subprocess.CalledProcessError as error:
            detail = error.stderr or error.stdout or str(error)
            raise SystemExit(detail.rstrip()) from None
    else:
        raise SystemExit("Usage: check_packages.py [--retire-interim]")
