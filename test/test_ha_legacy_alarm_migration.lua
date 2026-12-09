-- The legacy Alarm migrates to the suite Alarm Panel, which has two proxies: its
-- events, partition room selection and settings each land on the right one.
local T = require("testlib")
local fixtures = require("ha_fixtures")
local legacy = require("ha.legacy-driver-profile")
local identity = require("ha.legacy-identity")
local relays = require("ha.migration-relays")
local shared = require("ha.upgrade-shared")

local file = identity.file("alarm")
local sensorFile = identity.file("binarysensor")
local alarm = legacy.identify(file, "Home Assistant Alarm Control Panel", identity.vendor, "20261008")

-- A legacy alarm (60) with its panel (61) and partition (62) proxies, two
-- legacy binary sensors (70, 71), the suite Binary Sensor that replaced the
-- first (80), a replacement Alarm Panel (90) with its proxies (91, 92) and
-- the Basement room (244).
local function selected(entity)
  return { ["1"] = { name = "Selected Endpoint", value = entity } }
end
ShimSetDevices({
  [70] = { driverFileName = sensorFile, deviceName = "Front Door" },
  [71] = { driverFileName = sensorFile, deviceName = "Back Door" },
  [80] = {
    driverFileName = "HA.Binary.Sensor.c4z",
    deviceName = "Front Door",
    variables = selected("binary_sensor.front"),
  },
  [90] = {
    driverFileName = "HA.Alarm.Panel.c4z",
    deviceName = "Front Alarm",
    proxies = { [91] = { driverFileName = "securitypanel.c4i" }, [92] = { driverFileName = "security.c4i" } },
  },
  [91] = { driverFileName = "securitypanel.c4i", deviceName = "Front Alarm", protocol = { [90] = true } },
  [92] = { driverFileName = "security.c4i", deviceName = "Security System", protocol = { [90] = true } },
})
local sensorProperties = {
  [70] = { ["Device Address Selection"] = "Manual", ["Entity ID"] = "binary_sensor.front" },
  [71] = { ["Device Address Selection"] = "Manual", ["Entity ID"] = "binary_sensor.back" },
}
function GetDeviceProperties(id)
  return sensorProperties[id]
end

T.section("The legacy Alarm is recognized with its two proxies")
T.truthy("a legacy Alarm is recognized", alarm)
T.eq("it declares both proxies in order", alarm.proxies, { "securitypanel.c4i", "security.c4i" })
T.eq("the suite Alarm Panel has two proxies", require("ha.migration-assessment").proxyCount("alarm_control_panel"), 2)
T.eq("every other family has one", require("ha.migration-assessment").proxyCount("lock"), 1)

T.section("Programming on each event lands on the replacement's same event")
local source = {
  id = 60,
  file = file,
  family = "alarm_control_panel",
  origin = require("ha.migration-states").origin.legacy,
  proxies = { { id = 61, file = "securitypanel.c4i" }, { id = 62, file = "security.c4i" } },
}
for event, mapped in pairs({ [1] = 1002, [2] = 1010, [3] = 1011, [4] = 1012, [5] = 1013 }) do
  T.eq("driver event " .. event, legacy.replacementEvent(source, { device = 60, event = event }), { event = mapped })
end
T.eq(
  "an event on the panel proxy stays on the panel proxy",
  legacy.replacementEvent(source, { device = 61, event = 7 }),
  { event = 7, onProxy = "securitypanel.c4i" }
)
T.eq(
  "an event on the partition proxy stays on the partition proxy",
  legacy.replacementEvent(source, { device = 62, event = 3 }),
  { event = 3, onProxy = "security.c4i" }
)
T.eq("the replacement's panel proxy is found by type", relays.replacementProxy(90, "securitypanel.c4i"), 91)
T.eq("the replacement's partition proxy is found by type", relays.replacementProxy(90, "security.c4i"), 92)
T.eq("true still names the first proxy", relays.replacementProxy(90, true), 91)
T.eq("a type the replacement lacks has no proxy", relays.replacementProxy(90, "lock.c4i"), nil)

T.section("Settings carry to the suite Alarm Panel's own properties")
T.eq("the original's defaults need no settings", { alarm.settings({}) }, { nil, true })
local settings, mapped, original = alarm.settings({
  ["PIN Required to Arm"] = "True",
  ["Supports Arm Vacation"] = "False",
  ["Exit Delay(seconds)"] = "30",
  ["Automatic Notifications (4Sight Required)"] = "On",
  ["Notify On Alarm"] = "Push Only",
  ["Alarm Zones (Binary Sensors)"] = "70",
})
T.truthy("the settings map", mapped)
T.eq("each lands on the suite property", settings, {
  ["Require code to arm"] = "On",
  ["Offer arm home"] = "On",
  ["Offer arm away"] = "On",
  ["Offer arm night"] = "On",
  ["Offer arm vacation"] = "Off",
  ["Offer arm custom bypass"] = "On",
  ["Exit delay (seconds)"] = "30",
  ["Alarm zones"] = "80",
  ["Notify when armed"] = "Off",
  ["Notify when disarmed"] = "Off",
  ["Notify when the alarm goes off"] = "Push",
  ["Notify when unavailable"] = "Off",
})
T.eq("the review names the original's zone", original["Alarm Zones (Binary Sensors)"], "Front Door")
T.eq("and the new driver's zone by name", alarm.describe(settings)["Alarm zones"], "Front Door")
T.eq(
  "not asking for a code to arm leaves the suite's Automatic",
  (alarm.settings({ ["PIN Required to Arm"] = "False", ["Exit Delay(seconds)"] = "30" })),
  { ["Exit delay (seconds)"] = "30" }
)
T.eq(
  "a delay out of range keeps the original for review",
  select(2, alarm.settings({ ["Entry Delay(seconds)"] = "900" })),
  false
)

T.section("A setting with no equivalent says what to change")
local _, pinMapped, pinOriginal, pinIssue = alarm.settings({ ["PIN Code Authentication"] = "2468" })
T.eq("a saved PIN keeps the original for review", { pinMapped, pinOriginal }, { false, nil })
T.contains("the advice names the PIN setting", pinIssue, "PIN Code Authentication")
T.excludes("the advice never shows the PIN", pinIssue, "2468")
local _, zoneMapped, _, issue = alarm.settings({ ["Alarm Zones (Binary Sensors)"] = "70,71" })
T.eq("a zone whose sensor has not migrated keeps the original", zoneMapped, false)
T.contains("the advice says to migrate the zone's sensor first", issue, "Migrate each binary sensor")
T.eq(
  "the profile's advice reaches the review",
  select(4, legacy.familySettings({ ["PIN Code Authentication"] = "2468" }, alarm)) ~= nil,
  true
)

T.eq(
  "an empty PIN, which reads back as an empty table, is no PIN",
  { legacy.familySettings({ ["PIN Code Authentication"] = {}, ["Alarm Zones (Binary Sensors)"] = {} }, alarm) },
  { nil, true }
)

T.section("The partition's room selection moves to the replacement's partition")
local room = 244
local links = { [room .. ".14"] = { 62, 7002 } }
fixtures.deviceBindings(function(device)
  if device == 92 then
    local consumers = {}
    for key, link in pairs(links) do
      if link[1] == 92 then
        local id, port = key:match("^(%d+)%.(%d+)$")
        consumers[#consumers + 1] = { deviceid = tonumber(id), bindingid = tonumber(port) }
      end
    end
    return { [7002] = { class = "SECURITY_SYSTEM", provider = true, boundconsumers = consumers } }
  elseif device == 90 then
    return {
      [999] = { class = "SKIALPINE_HA_SUITE_V1", provider = false },
      [5001] = { class = "SECURITY_PANEL", provider = true, boundconsumers = { { deviceid = 91, bindingid = 5001 } } },
      [5002] = { class = "SECURITY", provider = true, boundconsumers = { { deviceid = 92, bindingid = 5001 } } },
    }
  end
end)
local role = alarm.proxyBindings["security.c4i"][7002]
local plan = {
  source = source,
  mappedConnections = {
    {
      from = 7002,
      to = role.new,
      device = room,
      port = 14,
      class = role.class,
      proxy = role.onProxy,
      autobind = role.autobind,
      owner = 62,
    },
  },
}
T.eq("the room's link targets the new partition", relays.target(plan.mappedConnections[1], 90), 92)
T.eq(
  "the driver's links to its own two proxies are not extra connections",
  relays.destinationIssue(plan, 90, false),
  nil
)
links["245.14"] = { 92, 7002 }
T.eq(
  "another room already on the new partition must be reviewed first",
  relays.destinationIssue(plan, 90, false),
  "Review the extra connections on the replacement in Composer, then recheck migration."
)
links["245.14"] = nil

T.section("Rooms Director connected to the new partition on its own are released")
function C4:Unbind(device, port)
  links[device .. "." .. port] = nil
end
local outputs = legacy.autobindOutputs(alarm)
T.eq("the partition's room selection is the autobind output", outputs, { { proxy = "security.c4i", port = 7002 } })
links["245.14"], links[room .. ".14"] = { 92, 7002 }, { 92, 7002 }
T.eq("the release reads back clean", relays.releaseAutobound(plan, 90, outputs), true)
T.eq("a room the original never fed is released", links["245.14"], nil)
T.eq("the reviewed room keeps its link", links[room .. ".14"], { 92, 7002 })
relays.releaseAutobound({ source = source, mappedConnections = {} }, 90, outputs)
T.eq("an original in no room leaves the replacement in none", links[room .. ".14"], nil)
local unbind = C4.Unbind
function C4:Unbind() end
links["245.14"] = { 92, 7002 }
T.eq("a link Director keeps stops the migration", relays.releaseAutobound(plan, 90, outputs), false)
C4.Unbind, links["245.14"] = unbind, nil
links[room .. ".14"] = { 62, 7002 }

T.section("Actions from other programs on the partition carry over by proxy type")
local assessment = require("ha.migration-assessment")
local function command(device, name, params)
  local xml = '<devicecommand owneridtype="" owneriditem="-1"><command>' .. name .. "</command><params>"
  for _, param in ipairs(params) do
    xml = xml
      .. "<param><name>"
      .. param[1]
      .. '</name><value type="string"><static>'
      .. param[2]
      .. "</static></value></param>"
  end
  return { id = 7, device = device, type = 1, enabled = true, cmdcond = { xml = xml .. "</params></devicecommand>" } }
end
local savedSnapshot = assessment.programmingSnapshot
local function positions(action, path)
  assessment.programmingSnapshot = function()
    return {
      event_mgr = {
        { deviceid = 99, eventid = 3, codeitem = { id = 0, cmdcond = { xml = "" }, subitems = { action } } },
      },
    }
  end
  local incoming = assessment.deviceProgramming(90, "alarm_control_panel").incoming[1]
  return incoming and incoming.positions[path or "1"]
end
local function arm(device, code, mode)
  return command(device, "PARTITION_ARM", { { "ArmType", mode or "Away" }, { "UserCode", code } })
end
local armed = positions(arm(92, "2468"))
T.eq("an arm action on the partition is named by its arm type", armed, 'security.c4i PARTITION_ARM ["ArmType=Away"]')
T.eq("its code is never kept or compared", positions(arm(92, "1357")), armed)
T.falsy("another arm type reads differently", positions(arm(92, "2468", "Home")) == armed)
T.eq(
  "a disarm action is named without its code",
  positions(command(92, "PARTITION_DISARM", { { "UserCode", "2468" } })),
  "security.c4i PARTITION_DISARM []"
)
T.eq(
  "a partition command the Alarm Panel does not carry out is not mapped",
  positions(command(92, "SET_DEFAULT_USER_CODE", { { "UserCode", "2468" } })),
  nil
)
T.eq("the same action on the panel is not mapped", positions(arm(91, "2468")), nil)
local loop = { id = 8, device = 0, type = 2, subitems = { [1] = { id = 9, subitems = { [2] = arm(92, "2468") } } } }
T.eq("an action inside nested blocks is named by its path", positions(loop, "1.1.2"), armed)
assessment.programmingSnapshot = savedSnapshot

T.section("A replacement is checked against its family's proxy count")
local _, proxy, wrongCount = shared.replacementDevice({ destination = 90, source = { family = "alarm_control_panel" } })
T.eq("an Alarm Panel with both proxies passes", { proxy, wrongCount }, { 91, false })
_, proxy, wrongCount = shared.replacementDevice({ destination = 90, source = { family = "lock" } })
T.eq("a second proxy on a one-proxy family is refused", wrongCount, true)

T.finish()
