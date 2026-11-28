local T = require("testlib")
local ids = require("ha.identities")
local installed = require("ha.installed-suite")

local REVISION = 2026010101
local rows = {}
local function install(file, model, device)
  rows[file] = rows[file] or {}
  rows[file][device] = { model = model }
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
      return ({ model = row.model, version = tostring(REVISION), manufacturer = "SkiAlpine Labs" })[key]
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

T.finish()
