-- A legacy sensor is assessed for migration to the suite Generic Sensor.
local T = require("testlib")
local fixtures = require("ha_fixtures")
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
local bindings = { [5] = { "HOMEASSISTANT_DEVICES", false } }
fixtures.project({ [70] = { row = devices[70], metadata = metadata, properties = properties, bindings = bindings } })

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

T.section("The outputs the sensor adds once it knows its type are its own")
bindings[600] = { "HUMIDITY_VALUE", true }
T.truthy("a humidity output keeps its connections verified", assessment.assess(70, { skipPrograms = true }).interfaces)
bindings[500] = { "TEMPERATURE_VALUE", true }
T.truthy("so do both outputs together", assessment.assess(70, { skipPrograms = true }).interfaces)
T.eq(
  "each moves to the suite sensor's output of the same type",
  { assessment.destination(500, sensor).new, assessment.destination(600, sensor).new },
  { 500, 600 }
)
bindings[600] = { "TEMPERATURE_VALUE", true }
T.falsy("an output of another type is not", assessment.assess(70, { skipPrograms = true }).interfaces)
bindings[500], bindings[600] = nil, nil

T.section("Only sensor entities are carried over")
properties["Entity ID Selected"] = "light.head"
T.eq(
  "a saved target outside the sensor domain is not carried",
  assessment.assess(70, { skipPrograms = true }).entity,
  nil
)
properties["Entity ID Selected"] = "sensor.head_temp"

T.finish()
