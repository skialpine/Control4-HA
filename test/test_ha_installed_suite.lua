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
    variants[#variants + 1] = { package.label, package.file }
  end
end
T.eq("the roster starts with the Coordinator", installed.packages[1], installed.coordinator)
T.eq("each Fan variant names its speed count and its own package", variants[3], {
  "Fans (3-speed)",
  "HA.Fan.3-speed.c4z",
})
T.eq("the on/off and 2-speed packages come first", { variants[1][2], variants[2][2] }, {
  "HA.Fan.1-speed.c4z",
  "HA.Fan.2-speed.c4z",
})

T.section("A new fan takes the package declaring Home Assistant's speed count")
local families = require("ha.endpoint-families")
local fan = families.fan
local function fileFor(attributes)
  return families.packageFile(fan, families.fanSpeeds(attributes))
end
T.eq("speeds come from the percentage step", {
  fileFor({ supported_features = 1, percentage_step = 100 / 3 }),
  fileFor({ supported_features = 49, percentage_step = 25 }),
  fileFor({ supported_features = 49, percentage_step = 100 / 9 }),
}, { "HA.Fan.3-speed.c4z", "HA.Fan.4-speed.c4z", "HA.Fan.9-speed.c4z" })
T.eq("a fan without speed control takes the on/off package", fileFor({ supported_features = 48 }), "HA.Fan.1-speed.c4z")
T.eq("six speeds, a fine scale or a count without a package take the default", {
  fileFor({ supported_features = 49, percentage_step = 100 / 6 }),
  fileFor({ supported_features = 49, percentage_step = 1 }),
  fileFor({ supported_features = 49, percentage_step = 100 / 7 }),
  fileFor({}),
}, { "HA.Fan.c4z", "HA.Fan.c4z", "HA.Fan.c4z", "HA.Fan.c4z" })
T.eq(
  "a family without variants keeps its one file",
  families.packageFile(families.blinds, families.fanSpeeds({ supported_features = 48 })),
  families.blinds.file
)
local legacyProfile = require("ha.legacy-driver-profile")
local identity = require("ha.legacy-identity")
for speeds = 2, 6 do
  local profile = legacyProfile.forSource({
    origin = require("ha.migration-states").origin.legacy,
    file = identity.file(("fan_%d_speed"):format(speeds)),
  })
  T.eq(
    ("a legacy %d-speed fan migrates to its own package"):format(speeds),
    families.packageFile(fan, profile and profile.speeds),
    speeds == 6 and "HA.Fan.c4z" or ("HA.Fan.%d-speed.c4z"):format(speeds)
  )
end

T.finish()
