-- A legacy sensor is assessed for migration to the suite Generic Sensor.
local T = require("testlib")
local assessment = require("ha.migration-assessment")
local legacyProfile = require("ha.legacy-driver-profile")
local identity = require("ha.legacy-identity")

local file = identity.file("sensor")
local devices = {
  [70] = { roomId = 5, roomName = "Coffee", deviceName = "Head temperature", driverFileName = file, proxies = {} },
}
local metadata = { manufacturer = "Home Assistant", model = "Home Assistant Sensor", version = "20261008" }
local properties = {
  ["Device Address Selection"] = "Automatic",
  ["Entity ID Selected"] = "sensor.head_temp",
  ["Entity ID"] = "",
}
local bindings = { [5] = { bindingclasses = { { class = "HOMEASSISTANT_DEVICES" } }, provider = false } }

function C4:GetDevices(filter)
  local found = {}
  for id, row in pairs(devices) do
    if filter.DeviceIds == tostring(id) or filter.C4iNames and filter.C4iNames:find(row.driverFileName, 1, true) then
      found[id] = row
    end
  end
  return found
end

function C4:GetDeviceData(id, field)
  return id == 70 and metadata[field] or nil
end

function GetDeviceBindings(id)
  return id == 70 and bindings or {}
end

function GetDeviceProperties(id)
  return id == 70 and properties or nil
end

T.section("A legacy sensor without a proxy is assessed for staged replacement")
local sensor = assessment.assess(70, { skipPrograms = true })
T.truthy("its gateway link is its only declared connection", sensor and sensor.interfaces)
T.eq("it keeps its family, saved target and room", { sensor.family, sensor.entity, sensor.room_id }, {
  "sensor",
  "sensor.head_temp",
  5,
})
T.eq("its unavailable event maps to the suite event", legacyProfile.forSource(sensor).events[1], 1002)
T.eq("it carries no settings", { sensor.settings, sensor.settingsMapped }, { nil, true })

T.section("Only sensor entities are carried over")
properties["Entity ID Selected"] = "light.head"
T.eq(
  "a saved target outside the sensor domain is not carried",
  assessment.assess(70, { skipPrograms = true }).entity,
  nil
)
properties["Entity ID Selected"] = "sensor.head_temp"

T.finish()
