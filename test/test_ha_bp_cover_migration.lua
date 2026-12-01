-- Original BP covers update in place, so neither is offered for migration.
local T = require("testlib")
local fixtures = require("ha_fixtures")
local assessment = require("ha.migration-assessment")

local devices = {
  [83] = {
    roomId = 7,
    roomName = "Patio",
    deviceName = "Patio shade driver",
    driverFileName = "HA.Blinds.c4z",
    proxies = { [84] = { driverFileName = "blind.c4i", deviceName = "Patio shade" } },
  },
  [85] = {
    roomId = 8,
    roomName = "Garage",
    deviceName = "Garage door",
    driverFileName = "HA.Garage.Door.c4z",
    proxies = {},
  },
}
local metadata = {
  [83] = { manufacturer = "BP", model = "HA Blinds", version = "102" },
  [85] = { manufacturer = "BP", model = "HA Garage Door", version = "101" },
}
local properties = {
  [83] = { ["Entity ID"] = "cover.patio" },
  [85] = { ["Entity ID"] = "cover.garage_door" },
}
local bindings = {
  [83] = {
    [999] = { "HA_DEVICE", false },
    [5001] = { "BLIND", true },
    [200] = { "BUTTON_LINK", true },
    [201] = { "BUTTON_LINK", true },
    [202] = { "BUTTON_LINK", true },
  },
  [85] = {
    [999] = { "HA_DEVICE", false },
    [1] = { "RELAY", true },
    [2] = { "CONTACT_SENSOR", true },
    [3] = { "CONTACT_SENSOR", true },
    [200] = { "BUTTON_LINK", true },
    [201] = { "BUTTON_LINK", true },
    [202] = { "BUTTON_LINK", true },
  },
}
local drivers = {}
for id in pairs(devices) do
  drivers[id] = { row = devices[id], metadata = metadata[id], properties = properties[id], bindings = bindings[id] }
end
fixtures.project(drivers)

T.section("Original BP covers update in place, so migration offers neither")
local found = {}
for _, source in ipairs(assessment.sources(nil, true)) do
  found[source.id] = source.family
end
T.eq("neither the BP Blinds nor the BP Garage Door is offered", found, {})
T.eq("an original BP Garage Door is not assessed for migration", assessment.assess(85, { skipPrograms = true }), nil)

T.finish()
