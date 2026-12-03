-- Legacy Event, Select, Humidifier and Lock drivers are assessed for migration,
-- and their saved Programming is matched to the replacement by event name, by a
-- fixed event, or by an unchanged script and action.
local T = require("testlib")
local fixtures = require("ha_fixtures")
local assessment = require("ha.migration-assessment")
local legacyProfile = require("ha.legacy-driver-profile")
local identity = require("ha.legacy-identity")

-- Each legacy driver publishes event n's name in a numbered variable.
local published = {}
function C4:GetDeviceVariables(id)
  local variables = {}
  for n, name in pairs(published[id] or {}) do
    variables[1000 + n] = {
      name = (id == 70 and "STATUS_EVENT_ATTRIBUTES_EVENT_TYPES_" or "STATUS_SELECT_ATTRIBUTES_OPTIONS_") .. n,
      value = name,
    }
  end
  variables[999] = { name = "STATUS_EVENT_STATE", value = "2026-11-30T15:00:00+00:00" }
  return published[id] and variables or nil
end
local function legacy(model)
  return { manufacturer = "Home Assistant", model = model, version = "20261008" }
end
local function selected(entity)
  return { ["Device Address Selection"] = "Manual", ["Entity ID Selected"] = "", ["Entity ID"] = entity }
end
local link = { "HOMEASSISTANT_DEVICES", false }
published[70] = { [1] = "KeyPressed1x", [2] = "KeyReleased" }
published[71] = { [1] = "light_speed", [2] = "ludicrous_speed" }
local drivers = {
  [70] = {
    row = {
      roomId = 5,
      roomName = "Hall",
      deviceName = "Paddle",
      driverFileName = identity.file("event"),
      proxies = {},
    },
    metadata = legacy("Home Assistant Event"),
    properties = selected("event.paddle"),
    bindings = { [5] = link },
  },
  [71] = {
    row = {
      roomId = 5,
      roomName = "Hall",
      deviceName = "Speed",
      driverFileName = identity.file("select"),
      proxies = {},
    },
    metadata = legacy("Home Assistant Select"),
    properties = selected("select.speed"),
    bindings = { [5] = link },
  },
  [72] = {
    row = {
      roomId = 5,
      roomName = "Hall",
      deviceName = "Hygrostat",
      driverFileName = identity.file("humidifier"),
      proxies = { [73] = { driverFileName = "thermostatV2.c4i" } },
    },
    -- The legacy archive's model carries a trailing space.
    metadata = legacy("Home Assistant Humidifier "),
    properties = selected("humidifier.hygrostat"),
    bindings = { [5] = link, [5001] = { "THERMOSTAT", true } },
  },
  [74] = {
    row = {
      roomId = 5,
      roomName = "Hall",
      deviceName = "Front door",
      driverFileName = identity.file("lock"),
      proxies = {},
    },
    metadata = legacy("Home Assistant Lock"),
    properties = selected("lock.front_door"),
    bindings = { [5] = link },
  },
  [90] = {
    row = { roomId = 5, deviceName = "Paddle (new driver)", driverFileName = "Control4.HA.Event.c4z", proxies = {} },
    metadata = {},
  },
  [91] = {
    row = { roomId = 5, deviceName = "Speed (new driver)", driverFileName = "Control4.HA.Select.c4z", proxies = {} },
    metadata = {},
  },
  [94] = {
    row = {
      roomId = 5,
      deviceName = "Front door (new driver)",
      driverFileName = "Control4.HA.Lock.c4z",
      proxies = { [95] = { driverFileName = "lock.c4i" } },
    },
    metadata = {},
  },
  [92] = {
    row = {
      roomId = 5,
      deviceName = "Hygrostat (new driver)",
      driverFileName = "Control4.HA.Humidifier.c4z",
      proxies = { [93] = { driverFileName = "thermostatV2.c4i" } },
    },
    metadata = {},
  },
}
fixtures.project(drivers)

T.section("Legacy Event, Select and Humidifier drivers are recognized with their connections")
local event = assessment.assess(70, { skipPrograms = true })
local select = assessment.assess(71, { skipPrograms = true })
local humidifier = assessment.assess(72, { skipPrograms = true })
T.eq("each keeps its family and saved target", {
  { event.family, event.entity, event.interfaces },
  { select.family, select.entity, select.interfaces },
  { humidifier.family, humidifier.entity, humidifier.interfaces },
}, {
  { "event", "event.paddle", true },
  { "select", "select.speed", true },
  { "humidifier", "humidifier.hygrostat", true },
})
drivers[71].properties = selected("light.lamp")
T.eq("a target outside the family's domain is not carried", assessment.assess(71, { skipPrograms = true }).entity, nil)
drivers[71].properties = selected("select.speed")

T.section("The replacement declares the original's event names before review")
T.eq("the Event's types become the replacement's Programming events", {
  event.settings,
  event.settingsMapped,
  event.settingsOriginal,
}, {
  { ["Programming events"] = "KeyPressed1x, KeyReleased" },
  true,
  { ["Event types"] = "KeyPressed1x, KeyReleased" },
})
T.truthy(
  "the settings go to the replacement as a JSON object, as staging requires",
  require("ha.codec").isObject(event.settings)
)
T.eq("the Select's options are shown as options", select.settingsOriginal, { Options = "light_speed, ludicrous_speed" })
T.eq("the Humidifier carries no settings", { humidifier.settings, humidifier.settingsMapped }, { nil, true })
local saved = published[70]
published[70] = { [1] = "KeyPressed1x", [2] = "Pressed, held" }
T.eq("a name the list cannot carry keeps the original for review", {
  assessment.assess(70, { skipPrograms = true }).settingsMapped,
}, { false })
published[70] = { [1] = "KeyPressed1x", [2] = "" }
T.eq("a name that cannot be shown keeps the original for review", {
  assessment.assess(70, { skipPrograms = true }).settingsMapped,
}, { false })
published[70] = {}
T.eq("an original with no events yet needs none", {
  assessment.assess(70, { skipPrograms = true }).settings,
  assessment.assess(70, { skipPrograms = true }).settingsMapped,
}, { nil, true })
published[70] = nil
T.eq("unreadable variables keep the original for review", {
  assessment.assess(70, { skipPrograms = true }).settingsMapped,
}, { false })
published[70] = saved

T.section("Each of the original's events has at most one equivalent")
T.eq("an Event's event n is named by its published type n", {
  assessment.programReference({ device = 70, event = 2 }, event).event,
  assessment.programReference({ device = 70, event = 2 }, event).target,
  assessment.programReference({ device = 70, event = 2 }, event).moveTo,
}, { "KeyReleased", { name = "KeyReleased" }, "KeyReleased" })
T.eq(
  "an event with no published name has no equivalent",
  assessment.programReference({ device = 70, event = 5 }, event).target,
  nil
)
T.eq(
  "the Humidifier's unavailable event maps to the replacement's",
  assessment.programReference({ device = 72, event = 1 }, humidifier).target,
  { event = 1000 }
)
T.eq(
  "a thermostat event on the Humidifier's proxy has none",
  assessment.programReference({ device = 73, event = 5 }, humidifier).target,
  nil
)

T.section("Names saved at assessment still map events after the original clears them")
T.eq("the assessment saves the published names", event.eventNames and event.eventNames["2"], "KeyReleased")
do
  local live = published[70]
  -- At cutover the legacy driver loses its gateway and empties its variables.
  published[70] = { [1] = "", [2] = "" }
  T.eq(
    "event 2 still maps to its saved name",
    assessment.programReference({ device = 70, event = 2 }, event).target,
    { name = "KeyReleased" }
  )
  published[70] = live
end

T.section("A moved script is recognized by its content, not its item IDs")
local function action(device, xml, id, display)
  return {
    id = id,
    device = device,
    type = 1,
    display = display,
    creator = id,
    enabled = true,
    cmdcond = { xml = xml },
    subitems = {},
  }
end
local function eventScript(device, trigger, actions)
  return { deviceid = device, eventid = trigger, codeitem = { id = 0, cmdcond = { xml = "" }, subitems = actions } }
end
local turnOn = '<devicecommand owneridtype="" owneriditem="-1"><command>ON</command><params/></devicecommand>'
local snapshot = {
  event_mgr = {
    eventScript(70, 1, { action(99, turnOn, 4, "Turn on Hall light"), action(70, turnOn, 5, "Paddle") }),
  },
}
local original = assessment.assess(70, { programming = snapshot, skipLighting = true })
local savedSnapshot = assessment.programmingSnapshot
local function moved(actions)
  assessment.programmingSnapshot = function()
    return { event_mgr = { eventScript(90, 20, actions) } }
  end
  return assessment.deviceProgramming(90, "event").attached[1].script
end
T.truthy("the original event's script is fingerprinted", original.programs.attached[1].script)
T.eq(
  "a copy with new item IDs and display text matches, including actions on the driver itself",
  moved({ action(99, turnOn, 40, "Turn on Hall light (copy)"), action(90, turnOn, 41, "Paddle (new driver)") }),
  original.programs.attached[1].script
)
T.truthy(
  "a changed action does not match",
  moved({ action(99, turnOn:gsub("ON", "OFF"), 40), action(90, turnOn, 41) }) ~= original.programs.attached[1].script
)
T.truthy(
  "reordered actions do not match",
  moved({ action(90, turnOn, 41), action(99, turnOn, 40) }) ~= original.programs.attached[1].script
)

do
  local onProxy = { event_mgr = { eventScript(73, 5, { action(73, turnOn, 4) }) } }
  local proxyScript = assessment.assess(72, { programming = onProxy, skipLighting = true }).programs.attached[1].script
  local function copied(target)
    assessment.programmingSnapshot = function()
      return { event_mgr = { eventScript(93, 5, { action(target, turnOn, 40) }) } }
    end
    return assessment.deviceProgramming(92, "humidifier").attached[1].script
  end
  T.eq("an action on the proxy matches the same action on the replacement's proxy", copied(93), proxyScript)
  T.truthy("the same action aimed at the replacement's driver does not match", copied(92) ~= proxyScript)
  assessment.programmingSnapshot = savedSnapshot
end

T.section("The replacement reports its event IDs by name")
for _, reply in ipairs({
  {
    "<events>" .. C4:Base64Encode('{"KeyPressed1x":20,"KeyReleased":21}') .. "</events>",
    { KeyPressed1x = 20, KeyReleased = 21 },
  },
  { "<events>" .. C4:Base64Encode('{"KeyPressed1x":"x"}') .. "</events>", nil },
  { "<selection>e30=</selection>", nil },
}) do
  local saved = SendUIRequest
  function SendUIRequest(id, request)
    T.eq("the replacement is asked for its events", { id, request }, { 90, "HA_PROGRAMMING_EVENTS" })
    return reply[1]
  end
  T.eq("an answer is accepted only when well formed", assessment.replacementEvents(90), reply[2])
  SendUIRequest = saved
end

T.section("Set Option actions from other programs carry over with their option")
local function setOption(device, value)
  return action(
    device,
    '<devicecommand owneridtype="" owneriditem="-1"><command>Set Option</command><params><param><name>Option</name>'
      .. value
      .. "</param></params></devicecommand>",
    7
  )
end
local fixed = '<value type="string"><static>light_speed</static></value>'
local function incoming(device, value, read)
  local programs = { event_mgr = { eventScript(99, 3, { setOption(device, value) }) } }
  if read then
    assessment.programmingSnapshot = function()
      return programs
    end
    return assessment.deviceProgramming(device, "select").incoming[1].positions
  end
  return assessment.assess(71, { programming = programs, skipLighting = true }).programs.incoming[1].positions
end
T.eq("a fixed option is named with the command", incoming(71, fixed), { ["1"] = 'Set Option ["Option=light_speed"]' })
T.eq("the replacement's action reads the same", incoming(91, fixed, true), incoming(71, fixed))
T.eq(
  "an option taken from a variable has no verified mapping",
  incoming(71, '<value type="string"><variable>12</variable></value>'),
  {}
)

T.section("A legacy Lock's Set Lock State actions match the replacement's own Lock, Unlock and Toggle")
local function lockActions(device)
  local actions = {}
  for slot, state in ipairs({ "Lock", "Unlock", "Toggle" }) do
    actions[slot] = action(
      device,
      '<devicecommand owneridtype="" owneriditem="-1"><command>Set Lock State</command><params><param><name>State</name>'
        .. '<value type="string"><static>'
        .. state
        .. "</static></value></param></params></devicecommand>",
      7 + slot
    )
  end
  return { event_mgr = { eventScript(99, 3, actions) } }
end
local lockIncoming = assessment.assess(74, { programming = lockActions(74), skipLighting = true }).programs.incoming[1]
T.eq("every action is named with its state, so none is left unverified", {
  lockIncoming.actionCount,
  lockIncoming.positions,
}, {
  3,
  {
    ["1"] = 'Set Lock State ["State=Lock"]',
    ["2"] = 'Set Lock State ["State=Unlock"]',
    ["3"] = 'Set Lock State ["State=Toggle"]',
  },
})
assessment.programmingSnapshot = function()
  local actions = {}
  for slot, command in ipairs({ "LOCK", "UNLOCK", "TOGGLE" }) do
    actions[slot] = action(
      95,
      '<devicecommand owneridtype="" owneriditem="-1"><command>' .. command .. "</command><params/></devicecommand>",
      7 + slot
    )
  end
  return { event_mgr = { eventScript(99, 3, actions) } }
end
T.eq(
  "the lock proxy's Lock, Unlock and Toggle read the same",
  assessment.deviceProgramming(94, "lock").incoming[1].positions,
  lockIncoming.positions
)
assessment.programmingSnapshot = savedSnapshot

T.finish()
