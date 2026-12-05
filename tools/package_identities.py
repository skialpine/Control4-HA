"""The suite's package identities, read from the Lua modules the drivers use.

Each built package's file, model, proxies and kind come from ha.identities,
ha.endpoint-families and ha.media-app-packages, so the Python package checks
and release manifest cannot drift from the Coordinator's updater and Quick
Setup.
"""

import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]

# kind: "suite" (Coordinator, Light, Switch), "endpoint", "variant" (a Fan
# speed-count package) or "companion" (HA Media Apps and the Custom App).
LUA = r"""
local ids = require("ha.identities")
local families = require("ha.endpoint-families")
local apps = require("ha.media-app-packages")
local codec = require("ha.codec")
local rows = {}
local function add(file, model, proxies, kind)
  assert(not rows[file], "two packages share the file " .. tostring(file))
  rows[file] = { model = model, proxies = proxies or {}, kind = kind }
end
add(ids.packages.coordinator.file, ids.packages.coordinator.model, nil, "suite")
add(ids.packages.light.file, ids.packages.light.model, { ["5001"] = ids.packages.light.proxy }, "suite")
add(ids.packages.switch.file, ids.packages.switch.model, { ["5001"] = ids.packages.switch.proxy }, "suite")
for _, family in ipairs(families.order) do
  local package = families[family]
  for index, file in ipairs(families.files(family)) do
    add(file, package.model, package.proxies, index == 1 and "endpoint" or "variant")
  end
end
for _, package in ipairs(apps.packages) do
  add(package.file, package.model, package.proxies, "companion")
end
io.write("@@IDENTITIES@@", codec.encode(rows))
"""


def load(lua=LUA):
    """Return {file: {"model", "proxies", "kind"}} for every suite package."""
    path = f"{ROOT}/src/?.lua;{ROOT}/vendor/?.lua;{ROOT}/test/?.lua;;"
    result = subprocess.run(
        ["luajit", "-e", "require('c4_shim')", "-e", lua],
        cwd=ROOT,
        env={**os.environ, "LUA_PATH": path},
        capture_output=True,
        text=True,
    )
    if result.returncode != 0 or "@@IDENTITIES@@" not in result.stdout:
        raise SystemExit(
            f"Reading the package identities from Lua failed:\n{result.stderr.strip()}"
        )
    rows = json.loads(result.stdout.split("@@IDENTITIES@@", 1)[1])
    for row in rows.values():
        # An empty Lua table encodes as an array.
        if row["proxies"] == []:
            row["proxies"] = {}
    return rows
