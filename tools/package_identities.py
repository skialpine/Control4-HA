"""The suite's package identities, read from the Lua modules the drivers use.

Each built package's file, model, proxies and kind come from the roster in
ha.installed-suite, so the Python package checks and release manifest cannot
drift from the Coordinator's updater and Quick Setup.
"""

import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]

# kind: "suite" (Coordinator, Light, Switch, Relay), "endpoint", "variant" (a Fan
# speed-count package) or "companion" (HA Media Apps).
LUA = r"""
local suite = require("ha.installed-suite")
local codec = require("ha.codec")
local rows = {}
local function add(file, model, proxies, kind, speeds)
  assert(not rows[file], "two packages share the file " .. tostring(file))
  rows[file] = { model = model, proxies = proxies or {}, kind = kind, speeds = speeds }
end
for _, package in ipairs(suite.packages) do
  add(package.file, package.model, package.proxies, package.kind, package.speeds)
end
io.write("@@IDENTITIES@@", codec.encode(rows))
"""


def load(lua=LUA):
    """Return {file: {"model", "proxies", "kind", "speeds"?}} for every suite package."""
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
