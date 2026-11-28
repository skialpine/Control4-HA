-- Legacy 2-6 speed fans are assessed for migration to the suite Fan with their speed settings.
local T = require("testlib")
local assessment = require("ha.migration-assessment")
local legacyProfile = require("ha.legacy-driver-profile")
local identity = require("ha.legacy-identity")

local file = identity.file("fan_6_speed")
local devices = {
  [60] = {
    roomId = 3,
    roomName = "Porch",
    deviceName = "Porch fan driver",
    driverFileName = file,
    proxies = { [61] = { driverFileName = "fan.c4i", deviceName = "Porch fan" } },
  },
}
local metadata = { manufacturer = identity.vendor, model = "Home Assistant", version = "20261008" }
local properties = {
  ["Device Address Selection"] = "Manual",
  ["Entity ID"] = "fan.porch",
  ["Speed 1 Threshold (1-100)"] = "15",
  ["Speed 2 Threshold (1-100)"] = "30",
  ["Speed 3 Threshold (1-100)"] = "45",
  ["Speed 4 Threshold (1-100)"] = "60",
  ["Speed 5 Threshold (1-100)"] = "75",
  ["Default Fan Power State"] = "Preset",
}
local function binding(class, provider)
  return { bindingclasses = { { class = class } }, provider = provider }
end
local bindings = {
  [5] = binding("HOMEASSISTANT_DEVICES", false),
  [5001] = binding("FAN", true),
  [90] = binding("BUTTON_LINK", true),
  [91] = binding("BUTTON_LINK", true),
  [92] = binding("BUTTON_LINK", true),
}

function C4:GetDevices(filter)
  local found = {}
  for id, row in pairs(devices) do
    if filter.DeviceIds == tostring(id) or filter.C4iNames and filter.C4iNames:find(row.driverFileName, 1, true) then
      found[id] = row
    end
  end
  if filter.DeviceIds == "61" then
    found[61] = { protocol = { [60] = true }, driverFileName = "fan.c4i" }
  end
  return found
end

function C4:GetDeviceData(id, field)
  return id == 60 and metadata[field] or nil
end

function GetDeviceBindings(id)
  return id == 60 and bindings or {}
end

function GetDeviceProperties(id)
  return id == 60 and properties or nil
end

T.section("A legacy 6-speed fan is assessed for staged replacement")
local fan = assessment.assess(61, { skipPrograms = true })
T.truthy("its declared connections and fan proxy are recognized", fan and fan.interfaces)
T.eq("it keeps its family and saved target", { fan.family, fan.entity }, { "fan", "fan.porch" })
T.eq("Cycle Up and Cycle Down land on the suite links", {
  assessment.destination(91, fan).new,
  assessment.destination(92, fan).new,
}, { 203, 204 })
T.eq("its speed count, thresholds and power-on behavior carry over", fan.settings, {
  Speeds = "6",
  ["Speed thresholds"] = "15,30,45,60,75",
  ["Power on speed"] = "Preset speed",
})
T.eq("its unavailable event maps to the suite event", legacyProfile.forSource(fan).events[1], 1002)

T.section("Settings without a verified equivalent keep the original")
properties["Speed 3 Threshold (1-100)"] = "20"
T.eq(
  "thresholds that do not rise are not guessed",
  assessment.assess(61, { skipPrograms = true }).settingsMapped,
  false
)
properties["Speed 3 Threshold (1-100)"] = "45"
properties["Default Fan Power State"] = "Turbo"
T.eq("an unknown power state is not guessed", assessment.assess(61, { skipPrograms = true }).settingsMapped, false)
properties["Default Fan Power State"] = "Preset"

T.section("The combined Toggle / Cycle link moves to the suite Cycle Button Link")
T.eq("it lands on the Cycle Button Link", assessment.destination(90, fan).new, 205)
bindings[94] = binding("BUTTON_LINK", true)
T.falsy(
  "an undeclared connection still leaves the original in place",
  assessment.assess(61, { skipPrograms = true }).interfaces
)
bindings[94] = nil

T.section("Every legacy speed variant has a profile")
local counts = {}
for count = 2, 6 do
  local profile =
    legacyProfile.identify(identity.file(("fan_%d_speed"):format(count)), "Home Assistant", identity.vendor, "20261008")
  counts[#counts + 1] = profile and profile.family
end
T.eq("the 2- to 6-speed fans migrate to Fan", counts, { "fan", "fan", "fan", "fan", "fan" })

T.section("The suite Fan stages the reviewed settings")
function C4:UpdateProperty(name, value)
  Properties[name] = value
end
Properties["Speeds"], Properties["Speed thresholds"], Properties["Power on speed"] = "Automatic", "", "Previous speed"
local adapter = require("ha.fan-adapter").new()
local staged
adapter.stageMigrationSettings("fan.porch", fan.settings, function(applied)
  staged = applied
end)
T.truthy("staging succeeds", staged)
T.truthy("the readback verifies the staged settings", adapter.verifyMigrationSettings("fan.porch", fan.settings))
local refused
adapter.stageMigrationSettings("fan.porch", { ["Speed thresholds"] = "15;30" }, function(applied)
  refused = applied
end)
T.eq("a malformed threshold list is refused", refused, false)
adapter:destroy()
Properties["Speeds"], Properties["Speed thresholds"], Properties["Power on speed"] = nil, nil, nil

T.finish()
