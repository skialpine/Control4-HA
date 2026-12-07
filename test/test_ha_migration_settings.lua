-- Every legacy profile that carries settings lands on a driver that takes them,
-- and a refused transfer tells the installer why.
local T = require("testlib")
require("ha_fixtures")
local root = require("c4_fixtures").repoRoot()
local legacyProfile = require("ha.legacy-driver-profile")
local shared = require("ha.upgrade-shared")

T.section("Each family a legacy profile hands settings to accepts them")
local adapters = {}
for path in io.popen(string.format("ls %q/drivers/*/driver.lua", root)):lines() do
  local source = io.open(path):read("*a")
  local family = source:match('install%("([%w_]+)"')
  local module = source:match('require%("(ha%.[%w%-]+%-adapter)"%)')
  if family and module then
    adapters[family] = module
  end
end
local missing = {}
for filename in legacyProfile.files():gmatch("[^,]+") do
  local profile = legacyProfile.byFile(filename)
  if profile.settings then
    local module = adapters[profile.family]
    local adapter = module and require(module)
    if not (adapter and (adapter.stageMigrationSettings or adapter.new().stageMigrationSettings)) then
      missing[#missing + 1] = profile.family
    end
  end
end
table.sort(missing)
T.eq("no family drops a migrating driver's settings", missing, {})

T.section("A legacy Binary Sensor's alerts and address stage on the suite Binary Sensor")
function C4:UpdateProperty(name, value)
  Properties[name] = value
end
local names = {
  "Notify when active",
  "Notify when inactive",
  "Notify when unavailable",
  "Notification email",
  "Notification status",
}
for _, name in ipairs(names) do
  Properties[name] = name == "Notification email" and "" or "Off"
end
local adapter = require("ha.binary-sensor-adapter").new()
local settings = { ["Notify when active"] = "Push", ["Notification email"] = "owner@example.com" }
local applied
adapter.stageMigrationSettings("binary_sensor.basement_floor_wet", settings, function(ok)
  applied = ok
end)
T.truthy("the alert and address are staged", applied)
T.eq("they are written to Properties", { Properties["Notify when active"], Properties["Notification email"] }, {
  "Push",
  "owner@example.com",
})
T.truthy("Notification status follows the staged alerts", Properties["Notification status"] ~= "Off")
local rejected
adapter.stageMigrationSettings(
  "binary_sensor.basement_floor_wet",
  { ["Notify when active"] = "Loud" },
  function(ok, names)
    applied, rejected = ok, names
  end
)
T.eq("an unknown choice is refused by name", { applied, rejected }, { false, { "Notify when active" } })
adapter:destroy()
for _, name in ipairs(names) do
  Properties[name] = nil
end

T.section("A legacy Climate's custom setpoint limits stage on the suite Climate")
local limits =
  { ["Custom setpoint limits"] = "On", ["Custom setpoint minimum"] = "60", ["Custom setpoint maximum"] = "80" }
for name in pairs(limits) do
  Properties[name] = name == "Custom setpoint limits" and "Off" or "0"
end
local climate = require("ha.climate-adapter").new()
climate.stageMigrationSettings("climate.hall", limits, function(ok)
  applied = ok
end)
T.truthy("the limits are staged", applied)
climate.stageMigrationSettings("climate.hall", { ["Custom setpoint maximum"] = "300" }, function(ok, names)
  applied, rejected = ok, names
end)
T.eq("an out-of-range limit is refused by name", { applied, rejected }, { false, { "Custom setpoint maximum" } })
climate:destroy()
for name in pairs(limits) do
  Properties[name] = nil
end

T.section("A legacy Alarm's arm, delay, zone and alert settings stage on the suite Alarm Panel")
ShimSetDevices({ [80] = { driverFileName = "HA.Binary.Sensor.c4z", deviceName = "Front Door" } })
local alarmSettings = {
  ["Require code to arm"] = "On",
  ["Offer arm vacation"] = "Off",
  ["Exit delay (seconds)"] = "30",
  ["Alarm zones"] = "80",
  ["Notify when the alarm goes off"] = "Push",
}
for name in pairs(alarmSettings) do
  Properties[name] = ""
end
Properties["Notification status"], Properties["Notification email"] = "Off", ""
local alarm = require("ha.alarm-adapter").new()
alarm:start()
local zonesRefreshed = 0
local zonesHandler = OPC.Alarm_zones
OPC.Alarm_zones = function()
  zonesRefreshed = zonesRefreshed + 1
end
alarm.stageMigrationSettings("alarm_control_panel.home", alarmSettings, function(ok)
  applied = ok
end)
T.truthy("the settings are staged", applied)
T.eq("Alarm zones is written", Properties["Alarm zones"], "80")
T.eq("the zones are read again after the write", zonesRefreshed, 1)
for name, value in pairs({
  ["Alarm zones"] = "81",
  ["Exit delay (seconds)"] = "601",
  ["Alarm Code"] = "2468",
}) do
  alarm.stageMigrationSettings("alarm_control_panel.home", { [name] = value }, function(ok, names)
    applied, rejected = ok, names
  end)
  T.eq(name .. " outside the declared values is refused by name", { applied, rejected }, { false, { name } })
end
OPC.Alarm_zones = zonesHandler
alarm:destroy()
for name in pairs(alarmSettings) do
  Properties[name] = nil
end
Properties["Notification status"], Properties["Notification email"] = nil, nil

T.section("A refused settings transfer names its cause")
local issue = shared.settingsTransferIssue
local carried = { ["Notify when active"] = "Push", ["Notification email"] = "owner@example.com" }
T.contains(
  "a rejected setting is named with its value",
  issue({ kind = "configuration_unconfirmed", rejected = { "Notify when active" } }, carried, "Continue migration"),
  "did not keep Notify when active (Push)"
)
T.eq(
  "a refusal that names no setting blames none",
  issue({ kind = "configuration_unconfirmed" }, carried, "Continue migration"),
  "The new driver did not confirm the original’s settings."
    .. " In Composer, check that it shows Connected and that its Home Assistant input is connected to the Coordinator."
    .. " The original stays connected. Then choose Continue migration."
)
T.eq(
  "an empty rejected list blames none either",
  issue({ kind = "configuration_unconfirmed", rejected = {} }, carried, "Continue migration"),
  issue({ kind = "configuration_unconfirmed" }, carried, "Continue migration")
)
T.contains(
  "a driver that cannot take settings asks for an update",
  issue({ kind = "target_changed", reason = "settings_unsupported" }, carried, "Continue migration"),
  "Update the new driver to this suite’s release"
)
T.contains(
  "a driver with its own device asks to clear it",
  issue({ kind = "target_changed", reason = "target_refused" }, carried, "Continue migration"),
  "Clear its Entity ID"
)
T.contains("a silent driver is reported", issue({ kind = "timeout" }, carried, "Continue migration"), "45 seconds")
T.contains(
  "an unlinked driver is reported",
  issue({ kind = "configuration_unconfirmed", step = "unverified_binding" }, carried, "Continue migration"),
  "connect its Home Assistant input to the Coordinator"
)
T.contains(
  "every message names the button",
  issue({ kind = "timeout" }, carried, "Continue migration"),
  "Then choose Continue migration."
)

T.finish()
