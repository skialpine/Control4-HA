#!/usr/bin/env python3
"""The package identities the build checks match the ones the drivers use.

The Python package checks and release manifest list each package's file,
model and proxies; the Coordinator's updater and Quick Setup read the same
facts from Lua. This compares the two so neither can drift alone.
"""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(Path(__file__).parent))
from check_packages import PACKAGE_MODELS  # noqa: E402
from release_manifest import PROXIES  # noqa: E402

LUA = r"""
local ids = require("ha.identities")
local families = require("ha.endpoint-families")
local apps = require("ha.media-app-packages")
local rows = {}
local function add(file, model, proxies)
  local list = {}
  for binding, proxy in pairs(proxies or {}) do
    list[#list + 1] = '"' .. binding .. '":"' .. proxy .. '"'
  end
  table.sort(list)
  rows[#rows + 1] = '"' .. file .. '":{"model":"' .. model .. '","proxies":{' .. table.concat(list, ",") .. '}}'
end
add(ids.packages.coordinator.file, ids.packages.coordinator.model)
add(ids.packages.light.file, ids.packages.light.model, { ["5001"] = "light_v2" })
add(ids.packages.switch.file, ids.packages.switch.model, { ["5001"] = "uibutton" })
for _, family in ipairs(families.order) do
  local package = families[family]
  for _, file in ipairs(families.files(family)) do
    add(file, package.model, package.proxies)
  end
end
for _, package in ipairs(apps.packages) do
  add(package.file, package.model, package.proxies)
end
print("{" .. table.concat(rows, ",") .. "}")
"""


@unittest.skipUnless(shutil.which("luajit"), "luajit is not installed")
class PackageIdentityTest(unittest.TestCase):
    def test_python_and_lua_list_the_same_packages(self):
        path = f"{ROOT}/src/?.lua;{ROOT}/vendor/?.lua;{ROOT}/test/?.lua;;"
        output = subprocess.run(
            ["luajit", "-e", "require('c4_shim')", "-e", LUA],
            cwd=ROOT,
            env={**os.environ, "LUA_PATH": path},
            capture_output=True,
            text=True,
            check=True,
        ).stdout
        lua = json.loads(output.strip().splitlines()[-1])
        self.assertEqual(set(lua), set(PACKAGE_MODELS))
        for file, row in lua.items():
            self.assertEqual(row["model"], PACKAGE_MODELS[file], file)
            self.assertEqual(row["proxies"], PROXIES[file], file)


if __name__ == "__main__":
    unittest.main()
