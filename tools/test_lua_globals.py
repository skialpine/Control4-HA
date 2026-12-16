#!/usr/bin/env python3
"""Every global a src/ha module reads is a known one.

A misspelled name, or a local left behind when code moves between
functions, reads as nil at runtime instead of failing to load. This lists
the globals each module reads from its LuaJIT bytecode and fails on any
name outside the Lua runtime, DriverWorks and the template libraries.
"""

from pathlib import Path
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[1]
KNOWN = set(
    # Lua runtime
    "assert bit debug error getmetatable ipairs math next os pairs pcall print require select"
    " setmetatable string table tonumber tostring type unpack xpcall"
    # DriverWorks
    " C4 C4SystemEvents Properties Variables"
    # Template handler tables and helpers (vendor/drivers-common-public, src/lib)
    " EC GCPL OBC OCS OPC OSE OWVC RFN RFP TC UIR"
    " AddVariable Bind c2f CancelTimer CheckMinimumVersion CopyTable delay f2c FileRead"
    " FileWrite GetAgentId GetDeviceBindings GetDeviceProperties GetDriverVersion GetTableSize"
    " InstallDrivers IsList ONE_HOUR ParseDeviceIdPropertyList ParseXml PersistData"
    " RefreshNavs RegisterVariableListener reject RenameDevice resolve"
    " Select SendSecretToDevice SendSecretToProxy SendToDevice SendToProxy SendUIRequest"
    " SensorValueParams SetPropertyVisible SetTimer ShowOnlyInRoom TableDeepCopy TableMerge"
    " TemperatureScaleLetter ToCelsius tofinite tointeger UnlockC4ZRoot"
    " UnregisterVariableListener UpdateProperty XMLTag"
    # The template updater's names, and the repository the Coordinator's entry file sets
    " DRIVER_GITHUB_REPO IsEmpty ONE_MINUTE toboolean UpdateDrivers".split()
)


@unittest.skipUnless(shutil.which("luajit"), "luajit is not installed")
class LuaGlobalsTest(unittest.TestCase):
    def test_modules_read_only_known_globals(self):
        # tools/globals.lua reads each file's bytecode as LuaJIT compiles it.
        modules = sorted(str(path) for path in (ROOT / "src/ha").glob("*.lua"))
        rows = subprocess.run(
            ["luajit", str(ROOT / "tools/globals.lua"), *modules],
            capture_output=True,
            text=True,
            check=True,
        ).stdout.splitlines()
        unknown = {}
        for row in rows:
            file, op, name = row.split("\t", 2)
            self.assertNotEqual(op, "ERROR", f"{file} does not compile: {name}")
            if op == "GGET" and name not in KNOWN:
                unknown.setdefault(Path(file).name, []).append(name)
        self.assertGreater(
            len(rows), len(modules), "tools/globals.lua listed no globals"
        )
        self.assertEqual(
            unknown, {}, "Unknown globals read; misspelled or a moved local?"
        )


if __name__ == "__main__":
    unittest.main()
