local T = require("testlib")
local ids = require("ha.identities")
local installed = require("ha.installed-suite")

local REVISION = 2026010101
local rows = {}
local function install(file, model, device, original)
  rows[file] = rows[file] or {}
  rows[file][device] = { model = model, original = original }
end
function C4:GetDevicesByC4iName(file)
  local found = {}
  for device in pairs(rows[file] or {}) do
    found[device] = "Fixture"
  end
  return found
end
function C4:GetDeviceData(device, key)
  for _, devices in pairs(rows) do
    local row = devices[device]
    if row then
      local version, manufacturer = REVISION, "SkiAlpine Labs"
      if row.original then
        version, manufacturer = row.original, "BP"
      end
      return ({ model = row.model, version = tostring(version), manufacturer = manufacturer })[key]
    end
  end
end

install(ids.packages.coordinator.file, ids.packages.coordinator.model, 10)
install("HA.Blinds.c4z", "HA Blinds", 20)
install("HA.Fan.4-speed.c4z", "HA Fan", 30)
install(ids.packages.switch.file, ids.packages.switch.model, 40)

T.section("A migration's release check finds the replacement in its own family's packages")
T.eq("a Blinds replacement", installed.upgradeRevision(10, 20, "blinds"), REVISION)
T.eq("a Fan replacement from a variant package", installed.upgradeRevision(10, 30, "fan"), REVISION)
T.eq("a Switch replacement", installed.upgradeRevision(10, 40, "switch"), REVISION)
T.eq("a replacement in another family's package is not found", installed.upgradeRevision(10, 20, "fan"), nil)
T.eq("without a replacement only the Coordinator is checked", installed.upgradeRevision(10), REVISION)

T.section("A BP original under a suite file name is counted, so an update brings it up in place")
local climate = require("ha.endpoint-families").climate
install(climate.file, climate.model, 50, 108)
local counted = {}
for _, row in ipairs(installed.read() or {}) do
  counted[row.package.file] = row.instances
end
T.eq("the original is counted at its own version", counted[climate.file], { [50] = 108 })
T.eq("a migration waits until the update has brought it up", installed.upgradeRevision(10, 20, "blinds"), nil)
rows[climate.file] = nil

T.section("One roster names each package the way installers see it")
local _, summary = installed.read()
T.contains(
  "the installed status names the Coordinator by its driver name",
  summary,
  "Home Assistant Connection 2026010101"
)
local files, variants = {}, {}
for _, package in ipairs(installed.packages) do
  T.eq("each package is listed once: " .. package.file, files[package.file], nil)
  files[package.file] = true
  if package.kind == "variant" then
    variants[#variants + 1] = { package.label, package.source }
  end
end
T.eq("the roster starts with the Coordinator", installed.packages[1], installed.coordinator)
T.eq("each Fan variant names its speed count and the package it installs from", variants[1], {
  "Fans (3-speed)",
  "HA.Fan.c4z",
})

T.finish()
