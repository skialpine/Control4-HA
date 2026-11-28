-- Original BP Garage Door is assessed for migration; BP Blinds updates in place instead.
local T = require("testlib")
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
local function binding(class, provider)
  return { bindingclasses = { { class = class } }, provider = provider }
end
local bindings = {
  [83] = {
    [999] = binding("HA_DEVICE", false),
    [5001] = binding("BLIND", true),
    [200] = binding("BUTTON_LINK", true),
    [201] = binding("BUTTON_LINK", true),
    [202] = binding("BUTTON_LINK", true),
  },
  [85] = {
    [999] = binding("HA_DEVICE", false),
    [1] = binding("RELAY", true),
    [2] = binding("CONTACT_SENSOR", true),
    [3] = binding("CONTACT_SENSOR", true),
    [200] = binding("BUTTON_LINK", true),
    [201] = binding("BUTTON_LINK", true),
    [202] = binding("BUTTON_LINK", true),
  },
}

function C4:GetDevices(filter)
  local found = {}
  for id, row in pairs(devices) do
    if filter.DeviceIds == tostring(id) or filter.C4iNames and filter.C4iNames:find(row.driverFileName, 1, true) then
      found[id] = row
    end
  end
  if filter.DeviceIds == "84" then
    found[84] = { protocol = { [83] = true }, driverFileName = "blind.c4i" }
  end
  return found
end

function C4:GetDeviceData(id, field)
  return metadata[id] and metadata[id][field]
end

function GetDeviceBindings(id)
  return bindings[id] or {}
end

function GetDeviceProperties(id)
  return properties[id]
end

T.section("Migration review offers only the cover that needs a new proxy")
local found = {}
for _, source in ipairs(assessment.sources(nil, true)) do
  found[source.id] = source.family
end
T.eq("the Garage Door is offered and the Blinds, which updates in place, is not", found, { [85] = "garage" })

T.section("An original BP Garage Door has no proxy and keeps its relay and contacts")
local garage = assessment.assess(85, { skipPrograms = true })
T.truthy("a driver without a proxy is recognized", garage.interfaces)
T.eq("it keeps its saved target", { garage.family, garage.entity }, { "garage", "cover.garage_door" })
T.eq("the relay and limit contacts land on the suite ports", {
  assessment.destination(1, garage).new,
  assessment.destination(2, garage).new,
  assessment.destination(3, garage).new,
}, { 4, 2, 3 })

T.section("Anything the profile does not declare blocks automatic migration")
bindings[85][204] = binding("BUTTON_LINK", true)
T.falsy(
  "an undeclared connection leaves the original for review",
  assessment.assess(85, { skipPrograms = true }).interfaces
)
bindings[85][204] = nil
properties[85]["Entity ID"] = "light.garage"
T.eq(
  "a saved target outside the cover domain is not carried over",
  assessment.assess(85, { skipPrograms = true }).entity,
  nil
)
properties[85]["Entity ID"] = "cover.garage_door"
metadata[85].version = "102"
T.eq("an unqualified Garage Door version is not assessed", assessment.assess(85, { skipPrograms = true }), nil)

T.finish()
