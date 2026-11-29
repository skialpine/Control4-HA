local T = require("testlib")
local fixtures = require("ha_fixtures")
local codec = require("ha.codec")
local deferred = require("deferred")
local operations = require("ha.operations")
local projection = require("ha.endpoint-state")
local values = require("lib.values")
require("drivers-common-public.global.handlers")

local notes, requests, results, events = {}, {}, {}, {}
function C4:SendToProxy(binding, command, params)
  notes[#notes + 1] = { binding = binding, command = command, params = params }
end
function C4:FireEventByID(id)
  events[#events + 1] = id
end

local function notification(command)
  for i = #notes, 1, -1 do
    if notes[i].command == command then
      return notes[i].params
    end
  end
  return {}
end

local function navigatorEvent(name)
  for i = #notes, 1, -1 do
    local note = notes[i]
    if note.command == "SEND_EVENT" and note.params.NAME == name then
      return note.params
    end
  end
  return {}
end

local function bind(owner, target)
  local consumer = fixtures.consumer(requests, target)
  owner:bind(consumer, target, function(status)
    results[#results + 1] = status
  end)
end

local function state(owner, kind, entity, label, attributes)
  local domain = entity:match("^[^.]+")
  owner:message(
    kind,
    projection.project(
      codec.object({
        entity_id = entity,
        state = label,
        attributes = codec.object(attributes or {}),
      }),
      domain
    )
  )
end

T.section("Native Lock uses only the selected endpoint and reports confirmed feedback")
local lock = require("ha.lock-adapter").new()
lock:start()
bind(lock, "lock.fixture")
T.eq("no lock request before feedback", ReceivedFromProxy(5001, "LOCK"), false)
state(lock, "snapshot", "lock.foreign", "locked")
T.eq("foreign lock does not update native state", notification("LOCK_STATUS_CHANGED").LOCK_STATUS, "unknown")
state(lock, "snapshot", "lock.fixture", "unlocked", { lock_battery = 0 })
T.eq("unlocked", notification("LOCK_STATUS_CHANGED").LOCK_STATUS, "unlocked")
T.eq("zero battery is a reported critical state", notification("BATTERY_STATUS_CHANGED").BATTERY_STATUS, "critical")
T.eq("native toggle transitions from confirmed unlocked", ReceivedFromProxy(5001, "TOGGLE"), true)
T.eq(
  "exact target and service",
  { requests[1].rpc.target.entity_id, requests[1].rpc.service },
  { "lock.fixture", "lock" }
)
requests[1].promise:resolve({})
T.eq("acceptance does not publish locked state", notification("LOCK_STATUS_CHANGED").LOCK_STATUS, "unlocked")
state(lock, "state", "lock.fixture", "locking")
T.eq(
  "transition maps to native unknown and explicit label",
  notification("LOCK_STATUS_CHANGED").LAST_ACTION_DESCRIPTION,
  "Locking"
)
state(lock, "state", "lock.fixture", "jammed")
T.eq("jam is a native fault", notification("LOCK_STATUS_CHANGED").LOCK_STATUS, "fault")
T.eq("jam condition true", TestCondition("IS_JAMMED"), true)
state(lock, "state", "lock.fixture", "jammed")
T.eq("one jam event for one transition", events, { 1000 })
state(lock, "state", "lock.fixture", "unavailable")
T.eq("unavailable clears jam confirmation", TestCondition("IS_JAMMED"), false)
T.eq("no inferred access action from stale state", ReceivedFromProxy(5001, "UNLOCK"), false)
state(lock, "snapshot", "lock.fixture", "locked", { code_format = "^[0-9]{4}$" })
T.eq("native unlock delegates default code to Home Assistant", ReceivedFromProxy(5001, "UNLOCK"), true)
T.eq("no code copied to the driver", requests[2].rpc.service_data, {})
requests[2].promise:reject({ kind = "invalid_code" })
T.eq(
  "lock advises where to verify code settings",
  values:getValue("Last Command Result").value,
  "Enter the Lock Code in Properties, or set a default code for this lock in Home Assistant."
)
Properties["Lock Code"] = "4821"
T.eq("a saved Lock Code accompanies the request", ReceivedFromProxy(5001, "UNLOCK"), true)
T.eq("the code is sent only to this lock", {
  requests[#requests].rpc.service_data,
  requests[#requests].rpc.target,
}, { { code = "4821" }, { entity_id = "lock.fixture" } })
requests[#requests].promise:reject({ kind = "invalid_code" })
T.eq(
  "a rejected saved code points to Properties without echoing it",
  values:getValue("Last Command Result").value,
  "Home Assistant rejected the lock code. Check Lock Code in Properties."
)
T.truthy("changing the Lock Code is not traced", OPC.suppressDebug["Lock Code"])
Properties["Lock Code"] = nil
table.remove(requests)
table.remove(results)
state(lock, "state", "lock.fixture", "opening", { lock_battery = 50 })
T.eq("opening remains unknown to the native Lock", notification("LOCK_STATUS_CHANGED").LOCK_STATUS, "unknown")
T.eq("50 percent is a battery warning", notification("BATTERY_STATUS_CHANGED").BATTERY_STATUS, "warning")
state(lock, "state", "lock.fixture", "open", { lock_battery = 51 })
T.eq("open maps to a native unlocked Lock", notification("LOCK_STATUS_CHANGED").LOCK_STATUS, "unlocked")
T.eq("51 percent is a normal battery", notification("BATTERY_STATUS_CHANGED").BATTERY_STATUS, "normal")
T.eq("explicit Lock accepts the open endpoint", ReceivedFromProxy(5001, "LOCK"), true)
T.eq("explicit Lock has one selected target", requests[3].rpc.target, { entity_id = "lock.fixture" })
state(lock, "state", "lock.fixture", "locked", { lock_battery = -1 })
T.eq("confirmed lock feedback reaches the native Lock", notification("LOCK_STATUS_CHANGED").LOCK_STATUS, "locked")
T.eq("invalid battery level is ignored", notification("BATTERY_STATUS_CHANGED").BATTERY_STATUS, "normal")
lock:message("readiness", { entity_id = "lock.fixture", transport = false })
requests[3].promise:reject({ kind = "timeout" })
T.eq("connection loss retires pending lock outcomes", results, { "accepted", "invalid_code" })
T.eq("connection loss marks the lock unavailable", values:getValue("Available").value, false)
T.eq("lock commands pause until fresh feedback", ReceivedFromProxy(5001, "LOCK"), false)
state(lock, "snapshot", "lock.fixture", "jammed")
local jams = 0
for _, event in ipairs(events) do
  jams = jams + (event == 1000 and 1 or 0)
end
T.eq("recovering into an existing jam does not fire another jam event", jams, 1)
T.eq("each loss of the lock fired the unavailable event", events[#events], 1002)
lock:destroy()
T.eq("destroy removes native lock control", ReceivedFromProxy(5001, "LOCK"), nil)

T.section("The legacy lock's relay, Set Lock State and battery level are on every Lock")
notes, requests, results = {}, {}, {}
function C4:UpdateProperty(name, value)
  Properties[name] = value
end
Properties["Lock state"], Properties["Battery level"] = "", ""
lock = require("ha.lock-adapter").new()
lock:start()
bind(lock, "lock.fixture")
local function relayNotes()
  local seen = {}
  for _, note in ipairs(notes) do
    if note.binding == 10 then
      seen[#seen + 1] = note.command
    end
  end
  return seen
end
state(lock, "snapshot", "lock.fixture", "unlocked", { battery_level = 64 })
T.eq("the relay output starts with the unlocked state", relayNotes(), { "STATE_OPENED" })
OnBindingChanged(10, "RELAY", true, 25, 1)
T.eq("a newly connected relay is told the current state", relayNotes(), { "STATE_OPENED", "STATE_OPENED" })
state(lock, "state", "lock.fixture", "locked", { battery_level = 64 })
state(lock, "state", "lock.fixture", "jammed", { battery_level = 64 })
state(lock, "state", "lock.fixture", "unlocked", { battery_level = 64 })
T.eq(
  "locking and unlocking close and open the relay; a jam leaves it",
  relayNotes(),
  { "STATE_OPENED", "STATE_OPENED", "CLOSED", "OPENED" }
)
T.eq("the battery level is a Programming variable and a property", {
  values:getValue("Battery Level").value,
  Properties["Battery level"],
  Properties["Lock state"],
}, { 64, "64%", "Unlocked" })
state(lock, "state", "lock.fixture", "unlocked", {})
T.eq("a lock that stops reporting its battery shows it unknown", Properties["Battery level"], "Unknown")
T.eq("and Programming no longer sees the old reading", values:getValue("Battery Level").value, -1)
state(lock, "state", "lock.fixture", "unlocked", { battery_level = 64 })
T.truthy("a closed relay locks", ReceivedFromProxy(10, "CLOSE"))
T.eq("the relay sends Lock", requests[#requests].rpc.service, "lock")
T.truthy("an opened relay unlocks", ReceivedFromProxy(10, "OPEN"))
T.eq("the relay sends Unlock", requests[#requests].rpc.service, "unlock")
T.truthy("a relay pulse toggles from unlocked", ReceivedFromProxy(10, "PULSE"))
T.eq("the pulse locks the unlocked lock", requests[#requests].rpc.service, "lock")
T.truthy("Set Lock State Unlock is a Programming command", ExecuteCommand("Set Lock State", { State = "Unlock" }))
T.eq("it sends Unlock", requests[#requests].rpc.service, "unlock")
state(lock, "state", "lock.fixture", "locked", { battery_level = 64 })
T.truthy("Set Lock State Toggle flips a locked lock", ExecuteCommand("Set Lock State", { State = "Toggle" }))
T.eq("the toggle unlocks", requests[#requests].rpc.service, "unlock")
T.falsy("an unknown state sends nothing", ExecuteCommand("Set Lock State", { State = "Open" }))
lock:destroy()
T.eq("destroy removes the relay handler", RFP[10], nil)
Properties["Lock state"], Properties["Battery level"] = nil, nil

T.section("A superseded security reply cannot replace the current result")
notes, requests, results = {}, {}, {}
lock = require("ha.lock-adapter").new()
lock:start()
bind(lock, "lock.fixture")
state(lock, "snapshot", "lock.fixture", "unlocked", { code_format = "^[0-9]{4}$" })
values:update("Last Command Result", "", "STRING")
T.truthy("an older lock command can be followed by unlock", ReceivedFromProxy(5001, "LOCK"))
T.truthy("unlock sends immediately on a known target", ReceivedFromProxy(5001, "UNLOCK"))
requests[2].promise:resolve({})
requests[1].promise:reject({ kind = "rejected" })
T.eq("newer acceptance remains current", results, { "accepted" })
T.falsy(
  "an older rejection does not show a default-code warning",
  tostring(values:getValue("Last Command Result").value):find("default code", 1, true)
)
lock:destroy()

T.section("Alarm guards credentials, exact target, and stale outcomes")
notes, requests, results = {}, {}, {}
local alarm = require("ha.alarm-adapter").new()
alarm:start()
bind(alarm, "alarm_control_panel.fixture")
local policy = { supported_features = 3, code_format = "number", code_arm_required = true }
state(alarm, "snapshot", "alarm_control_panel.fixture", "disarmed", policy)
T.eq("initial snapshot is state initialization", notification("PARTITION_STATE_INIT").STATE, "DISARMED_READY")
T.eq("supported modes reported", values:getValue("Supported arm modes").value, "Home, Away")
T.eq("native code prompt", notification("CODE_REQUIRED").CODE_REQUIRED_TO_ARM, true)
T.eq(
  "unsupported native mode",
  ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Night", UserCode = "7913" }),
  false
)
T.eq("no request for invalid partition", ReceivedFromProxy(5001, "PARTITION_ARM", { ArmType = "Home" }), nil)
T.eq("required code unavailable", ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Home" }), false)
T.eq("native missing-code prompt", notification("ARM_FAILED").ACTION, "keypad")
T.eq("malformed code", ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Home", UserCode = "bad-input" }), false)
T.eq("only explicit valid action may send", #requests, 0)
DEBUGPRINT = true
local captured, captureError, logs = T.capture(function()
  T.eq(
    "code submitted via native prompt",
    ReceivedFromProxy(5002, "PARTITION_ARM", {
      ArmType = "Away",
      UserCode = "07913",
      InterfaceID = "fixture-interface",
    }),
    true
  )
  T.eq(
    "the panel binding cannot arm a partition",
    ReceivedFromProxy(5001, "PARTITION_ARM", { ArmType = "Home", UserCode = "913079" }),
    nil
  )
  T.eq(
    "the panel binding cannot disarm a partition",
    ReceivedFromProxy(5001, "PARTITION_DISARM", { UserCode = "913079" }),
    nil
  )
end)
DEBUGPRINT = false
T.check("debug capture completed", captured, captureError)
T.eq("synthetic code is absent from debug logs", logs:find("07913", 1, true), nil)
T.eq("the wrongly routed synthetic code is absent from debug logs", logs:find("913079", 1, true), nil)
T.eq("only the valid partition command dispatches", #requests, 1)
local arm = requests[1]
T.eq("code stays unchanged in service data", arm.rpc.service_data, { code = "07913" })
T.eq(
  "target and mode match",
  { arm.rpc.target.entity_id, arm.rpc.service },
  { "alarm_control_panel.fixture", "alarm_arm_away" }
)
arm.promise:reject({ kind = "invalid_code" })
T.eq("rejection reports back to the origin", notification("ARM_FAILED").INTERFACE_ID, "fixture-interface")
T.eq("a rejected code asks the keypad for it again", notification("ARM_FAILED").ACTION, "keypad")
T.eq(
  "a rejected code names the code, not setup, and does not echo it",
  values:getValue("Last Command Result").value,
  "Home Assistant rejected the alarm code. Enter the code again."
)
ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Away", UserCode = "07913" })
values:update("Last Command Result", "", "STRING")
requests[#requests].promise:reject({ kind = "rejected" })
T.eq("another refusal reports back without asking for the code", notification("ARM_FAILED").ACTION, nil)
T.falsy(
  "and does not blame the code",
  tostring(values:getValue("Last Command Result").value):find("alarm code", 1, true)
)
ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Away", UserCode = "07913" })
local stale = requests[#requests]
bind(alarm, "alarm_control_panel.replacement")
stale.promise:reject({ kind = "timeout" })
T.eq("stale rejection is ignored", results, { "invalid_code", "rejected" })
state(alarm, "snapshot", "alarm_control_panel.replacement", "armed_away", policy)
state(alarm, "state", "alarm_control_panel.replacement", "triggered", policy)
T.eq("triggered state is native", notification("PARTITION_STATE").STATE, "ALARM")
T.eq("disarm cannot send without required code", ReceivedFromProxy(5002, "PARTITION_DISARM"), false)
T.eq("disarm after prompt", ReceivedFromProxy(5002, "PARTITION_DISARM", { UserCode = "07913" }), true)
T.eq("disarm targets replacement", requests[#requests].rpc.target.entity_id, "alarm_control_panel.replacement")
requests[3].promise:resolve({})
T.eq("disarm acceptance does not clear triggered state", notification("PARTITION_STATE").STATE, "ALARM")
state(alarm, "state", "alarm_control_panel.replacement", "disarmed", policy)
T.eq("confirmed disarm clears triggered state", notification("PARTITION_STATE").STATE, "DISARMED_READY")
alarm:destroy()

T.section("Alarm modes and connection recovery follow native partition feedback")
notes, requests, results = {}, {}, {}
alarm = require("ha.alarm-adapter").new()
alarm:start()
bind(alarm, "alarm_control_panel.fixture")
T.eq("the panel initializes its native partition", notification("PARTITION_ENABLED").ENABLED, "true")
T.eq("offline partition cannot arm", ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Home" }), false)
local modes = {
  { "Home", "home", 1 },
  { "Away", "away", 2 },
  { "Night", "night", 4 },
  { "Vacation", "vacation", 32 },
  { "Custom Bypass", "custom_bypass", 16 },
}
for i, mode in ipairs(modes) do
  local label, action, bit = unpack(mode)
  local policyForMode = { supported_features = bit }
  state(alarm, "snapshot", "alarm_control_panel.fixture", "disarmed", policyForMode)
  T.eq(label .. " is the only available mode", values:getValue("Supported arm modes").value, label)
  T.eq(label .. " without a code", ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = label }), true)
  T.eq(
    label .. " sends the exact mode without credentials",
    { requests[i].rpc.service, requests[i].rpc.service_data },
    {
      "alarm_arm_" .. action,
      {},
    }
  )
  requests[i].promise:resolve({})
  T.eq(label .. " acceptance leaves confirmed state disarmed", values:getValue("State").value, "Disarmed")
  state(alarm, "state", "alarm_control_panel.fixture", "armed_" .. action, policyForMode)
  T.eq(label .. " reaches the named native arm state", notification("PARTITION_STATE").TYPE, label)
end
state(alarm, "state", "alarm_control_panel.fixture", "arming")
T.eq("arming reports exit delay", notification("PARTITION_STATE").STATE, "EXIT_DELAY")
state(alarm, "state", "alarm_control_panel.fixture", "pending")
T.eq("pending reports entry delay", notification("PARTITION_STATE").STATE, "ENTRY_DELAY")
state(alarm, "state", "alarm_control_panel.fixture", "disarming")
T.eq("disarm transition keeps native armed state", notification("PARTITION_STATE").STATE, "ARMED")
state(alarm, "state", "alarm_control_panel.fixture", "armed_away", { code_format = "text" })
T.eq("text-based panels advertise a required disarm code", notification("PARTITION_STATE").CODE_REQUIRED_TO_CLEAR, true)
T.eq(
  "native prompt preserves a text code",
  ReceivedFromProxy(5002, "PARTITION_DISARM", { UserCode = "Fixture Code" }),
  true
)
T.eq("only the current disarm submits its text code", requests[#requests].rpc.service_data, { code = "Fixture Code" })
requests[#requests].promise:reject({ kind = "timeout" })
T.eq("active timeout leaves the alarm armed", values:getValue("State").value, "Armed away")
alarm:message("readiness", { entity_id = "alarm_control_panel.fixture", transport = false })
T.eq("loss marks the native partition offline", notification("PARTITION_STATE_INIT").STATE, "OFFLINE")
T.eq("offline panel cannot disarm", ReceivedFromProxy(5002, "PARTITION_DISARM", { UserCode = "Fixture Code" }), false)
state(alarm, "snapshot", "alarm_control_panel.fixture", "disarmed")
T.eq("restored snapshot initializes the native partition", notification("PARTITION_STATE_INIT").STATE, "DISARMED_READY")
T.eq("restored snapshot does not replay the last action", #requests, 6)
alarm:destroy()

T.section("The legacy alarm's delays, mode choices, saved code and zones are on every Alarm Panel")
notes, requests, results = {}, {}, {}
local parseList, deviceVariables = ParseDeviceIdPropertyList, C4.GetDeviceVariables
local zoneSignals, zoneAvailable = { [33] = "0" }, { [33] = "1" }
function ParseDeviceIdPropertyList(name, callback)
  if name == "Alarm zones" then
    for device in pairs(zoneSignals) do
      callback(device, { deviceName = "Front door" }, 1)
    end
  end
end
function C4:GetDeviceVariables(device)
  if zoneSignals[device] then
    return {
      ["1001"] = { name = "Signal Active", variableId = 1001, value = zoneSignals[device] },
      ["1002"] = { name = "Available", variableId = 1002, value = zoneAvailable[device] },
    }
  end
  return deviceVariables(self, device)
end
Properties["Exit delay (seconds)"], Properties["Entry delay (seconds)"] = "45", "30"
Properties["Offer arm night"], Properties["Require code to arm"], Properties["Alarm Code"] = "Off", "Off", "2468"
alarm = require("ha.alarm-adapter").new()
alarm:start()
T.eq("a selected binary sensor becomes a panel zone", {
  notification("PANEL_ZONE_INFO").ID,
  notification("PANEL_ZONE_INFO").NAME,
  notification("HAS_ZONE").ZONE_ID,
}, { 33, "Front door", 33 })
T.eq("a closed sensor's zone reads closed", notification("ZONE_STATE").ZONE_OPEN, false)
zoneSignals[33] = "1"
OnWatchedVariableChanged(33, 1001, "1")
T.eq(
  "the zone follows the sensor",
  { notification("ZONE_STATE").ZONE_OPEN, notification("PANEL_ZONE_STATE").ZONE_OPEN },
  {
    true,
    true,
  }
)
zoneSignals[33], zoneAvailable[33] = "0", "0"
OnWatchedVariableChanged(33, 1002, "0")
T.eq("a sensor that stops reporting reads open, not its last reading", notification("ZONE_STATE").ZONE_OPEN, true)
zoneAvailable[33] = "1"
OnWatchedVariableChanged(33, 1002, "1")
T.eq("it reads closed again once it reports", notification("ZONE_STATE").ZONE_OPEN, false)
bind(alarm, "alarm_control_panel.fixture")
local legacyPolicy = { supported_features = 7, code_format = "number", code_arm_required = true }
state(alarm, "snapshot", "alarm_control_panel.fixture", "disarmed", legacyPolicy)
T.eq("a mode the installer turned off is not offered", values:getValue("Supported arm modes").value, "Home, Away")
T.eq("the code-to-arm choice overrides Home Assistant", notification("CODE_REQUIRED").CODE_REQUIRED_TO_ARM, false)
local notesBefore, requestsBefore = #notes, #requests
T.falsy("a mode turned off cannot be armed", ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Night" }))
local told = false
for i = notesBefore + 1, #notes do
  told = told or notes[i].command == "ARM_FAILED"
end
T.truthy("the keypad is told arming failed", told)
T.eq("nothing reaches Home Assistant", #requests, requestsBefore)
T.eq("the result names the setting", Variables["Last Command Result"], "Arm night is turned off in Offer arm night.")
ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Vacation" })
T.eq(
  "a mode Home Assistant lacks is not blamed on the setting",
  Variables["Last Command Result"],
  "Choose an arm mode supported by this alarm in Home Assistant."
)
T.truthy(
  "arming without a keypad code uses the saved code",
  ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Away" })
)
T.eq("the saved code accompanies the request", requests[#requests].rpc.service_data, { code = "2468" })
events = {}
state(alarm, "state", "alarm_control_panel.fixture", "arming", legacyPolicy)
T.eq("the exit countdown uses the installer's delay", {
  notification("PARTITION_STATE").DELAY_TIME_TOTAL,
  notification("PARTITION_STATE").DELAY_TIME_REMAINING,
}, { 45, 45 })
state(alarm, "state", "alarm_control_panel.fixture", "armed_away", legacyPolicy)
state(alarm, "state", "alarm_control_panel.fixture", "pending", legacyPolicy)
T.eq("the entry countdown uses the installer's delay", notification("PARTITION_STATE").DELAY_TIME_TOTAL, 30)
state(alarm, "state", "alarm_control_panel.fixture", "disarmed", legacyPolicy)
local before = #requests
T.truthy("an emergency button is accepted", ReceivedFromProxy(5002, "EXECUTE_EMERGENCY", { EmergencyType = "Police" }))
T.eq("an emergency never triggers the alarm in Home Assistant", #requests, before)
state(alarm, "state", "alarm_control_panel.fixture", "disarmed", legacyPolicy)
state(alarm, "state", "alarm_control_panel.fixture", "unavailable", legacyPolicy)
T.eq("delay start and end events and the unavailable event fire in order", events, { 1010, 1011, 1012, 1013, 1002 })
T.truthy("the saved code is not traced", OPC.suppressDebug["Alarm Code"])
alarm:destroy()
T.eq("destroying the panel removes the zone list handler", OPC.Alarm_zones, nil)
T.eq("destroy stops following the zones", OWVC[33] and OWVC[33][1001], nil)
ParseDeviceIdPropertyList, C4.GetDeviceVariables = parseList, deviceVariables
for _, name in ipairs({
  "Exit delay (seconds)",
  "Entry delay (seconds)",
  "Offer arm night",
  "Require code to arm",
  "Alarm Code",
}) do
  Properties[name] = nil
end

T.section("Media dashboard, playback payloads and exact source selection")
notes, requests, results = {}, {}, {}
local media = require("ha.media-player-adapter").new()
media:start()
bind(media, "media_player.fixture")
state(media, "snapshot", "media_player.fixture", "playing", {
  supported_features = 1 + 4 + 8 + 2048 + 4096 + 32768 + 262144,
  volume_level = 0,
  is_volume_muted = false,
  shuffle = false,
  media_title = "Fixture Track",
  media_artist = "Fixture Artist",
  media_album_name = "https://artwork.invalid/ignored?secret=synthetic",
  entity_picture = "/api/media_player_proxy/ignored?token=synthetic",
  source_list = codec.array({ "Radio", "Line In", "/secret" }),
  source = "Line In",
  media_position = 3,
  media_duration = 60,
})
T.eq("Now Playing retains supported text and omits media URLs", notification("UPDATE_MEDIA_INFO"), {
  STATE = "playing",
  TITLE = "Fixture Track",
  ARTIST = "Fixture Artist",
  ALBUM = "",
  IMAGEURL = "",
})
T.eq("volume readback preserves zero", ReceivedFromProxy(7000, "GET_VOLUME_LEVEL"), 0)
ReceivedFromProxy(5001, "GetDashboard")
T.eq("dashboard shows only Pause and Stop", notes[#notes - 1].params.EVTARGS, "<Items>Pause Stop</Items>")
T.eq("discrete volume accepts bounded level", ReceivedFromProxy(7000, "SET_VOLUME_LEVEL", { LEVEL = 40 }), true)
T.eq("normalized volume", requests[1].rpc.service_data, { volume_level = 0.4 })
T.eq("invalid level rejected", ReceivedFromProxy(7000, "SET_VOLUME_LEVEL", { LEVEL = -1 }), false)
T.eq("unsupported skip rejected", ReceivedFromProxy(5001, "SKIP_FWD"), false)
T.eq("valid source forwarded", ExecuteCommand("Select Source", { Source = "Radio" }), true)
T.eq("exact source parameter", requests[2].rpc.service_data, { source = "Radio" })
T.eq("unlisted source rejected", ExecuteCommand("Select Source", { Source = "Line Out" }), false)
T.eq("unsafe source rejected", ExecuteCommand("Select Source", { Source = "/secret" }), false)
T.eq("mute uses reported unmuted state", ReceivedFromProxy(5001, "MUTE"), true)
T.eq("mute payload", requests[3].rpc.service_data, { is_volume_muted = true })
T.eq("shuffle uses reported false", ReceivedFromProxy(5001, "ToggleShuffle"), true)
T.eq("shuffle payload", requests[4].rpc.service_data, { shuffle = true })
T.eq("repeat one supported", ReceivedFromProxy(5001, "ToggleRepeatOne"), true)
T.eq("repeat payload", requests[5].rpc.service_data, { ["repeat"] = "one" })
state(media, "state", "media_player.fixture", "idle", { media_title = "Stale title" })
T.eq("idle clears stale Now Playing", notification("UPDATE_MEDIA_INFO").TITLE, "")
T.eq("capability loss drops source choices", ExecuteCommand("Select Source", { Source = "Radio" }), false)
media:destroy()

T.section("Media transport, room audio and Navigator readback use fresh state")
notes, requests, results = {}, {}, {}
media = require("ha.media-player-adapter").new()
media:start()
bind(media, "media_player.fixture")
local powered = 128 + 256
state(media, "snapshot", "media_player.fixture", "standby", { supported_features = powered })
ReceivedFromProxy(5001, "DEVICE_SELECTED")
T.eq("selecting a standby player asks Home Assistant to turn on", requests[1].rpc.service, "turn_on")
requests[1].promise:resolve({})
T.eq("accepted power does not promote standby to on", values:getValue("State").value, "Standby")
T.eq("deselection uses power off if stop is unavailable", ReceivedFromProxy(5001, "DEVICE_DESELECTED"), true)
T.eq("deselection requests power off", requests[2].rpc.service, "turn_off")
requests[2].promise:resolve({})
do
  local rooms, woken = require("ha.media-rooms"), 0
  local savedCommanded = rooms.commanded
  rooms.commanded = function()
    woken = woken + 1
  end
  ReceivedFromProxy(5001, "ON")
  rooms.commanded = savedCommanded
  T.eq("the proxy's ON is a Control4 wake, so Auto Power Rooms stay as they are", woken, 1)
  table.remove(requests).promise:resolve({})
end
local active = {
  supported_features = powered + 1 + 4 + 8 + 16 + 32 + 1024 + 2048 + 4096 + 16384 + 32768 + 262144,
  volume_level = 0.419,
  is_volume_muted = true,
  shuffle = true,
  ["repeat"] = "all",
  app_name = "Fixture App",
  media_artist = "Fixture Artist",
  media_album_name = "Fixture Album",
  media_duration = 75,
  media_position = 91,
  source = "Radio",
  source_list = codec.array({ "Radio", "Line In" }),
}
state(media, "state", "media_player.fixture", "playing", active)
T.eq("the current app supplies title if no track is reported", notification("UPDATE_MEDIA_INFO").TITLE, "Fixture App")
T.eq("the current album has safe source text", values:getValue("MEDIA_ALBUM").value, "Fixture Album")
T.eq("the current source appears in Programming", values:getValue("Media source").value, "Radio")
T.eq("volume uses the room output and rounds to the nearest level", notification("VOLUME_LEVEL_CHANGED"), {
  LEVEL = 42,
  OUTPUT = 7000,
})
T.eq("room output exposes the reported volume", ReceivedFromProxy(7000, "GET_VOLUME_LEVEL"), 42)
T.eq("room output reports support for discrete volume", ReceivedFromProxy(7000, "GET_HAS_DISCRETE_VOLUME"), true)
T.eq("confirmed mute uses the room output", notification("MUTE_CHANGED"), { MUTE = true, OUTPUT = 7000 })
local function capability(name)
  for i = #notes, 1, -1 do
    if notes[i].command == "CAPABILITIES_CHANGED" and notes[i].params.NAME == name then
      return notes[i].params.VALUE
    end
  end
end
local silent = {}
for key, value in pairs(active) do
  silent[key] = value
end
silent.volume_level, silent.is_volume_muted = nil, nil
state(media, "state", "media_player.fixture", "playing", silent)
T.eq("a player that stops reporting volume and mute withdraws the slider and mute toggle", {
  capability("has_discrete_volume_control"),
  capability("has_toggle_mute_control"),
  ReceivedFromProxy(7000, "GET_HAS_DISCRETE_VOLUME"),
}, { false, false, false })
T.eq("volume steps and discrete mute stay available", {
  capability("has_up_down_volume_control"),
  capability("has_discrete_mute_control"),
}, { true, true })
state(media, "state", "media_player.fixture", "playing", active)
T.eq("they return with the next reported values", {
  capability("has_discrete_volume_control"),
  capability("has_toggle_mute_control"),
}, { true, true })
ReceivedFromProxy(5001, "GetQueue", { NAVID = "fixture-nav", ROOMID = "fixture-room" })
for _, eventName in ipairs({ "QueueChanged", "DashboardChanged", "ProgressChanged" }) do
  local event = navigatorEvent(eventName)
  T.eq(eventName .. " targets the requesting Navigator and room", { event.NAVID, event.ROOMS }, {
    "fixture-nav",
    "fixture-room",
  })
end
T.eq(
  "playing mode shows Pause and both track directions",
  navigatorEvent("DashboardChanged").EVTARGS,
  "<Items>SkipRev Pause Stop SkipFwd</Items>"
)
T.truthy(
  "queue exposes confirmed shuffle in the native response",
  navigatorEvent("QueueChanged").EVTARGS:find("shufflemode", 1, true)
)
T.truthy(
  "progress clamps to the track duration",
  navigatorEvent("ProgressChanged").EVTARGS:find("1:15 / -0:00", 1, true)
)
state(media, "state", "media_player.fixture", "paused", active)
T.eq(
  "paused mode shows Play without Pause",
  navigatorEvent("DashboardChanged").EVTARGS,
  "<Items>SkipRev Play Stop SkipFwd</Items>"
)
state(media, "state", "media_player.fixture", "buffering", active)
T.eq("buffering mode shows its reported state", values:getValue("State").value, "Buffering")
local commands = {
  { 5001, "PLAY", "media_play" },
  { 5001, "PAUSE", "media_pause" },
  { 5001, "SKIP_FWD", "media_next_track" },
  { 5001, "SKIP_REV", "media_previous_track" },
  { 5001, "STOP", "media_stop" },
  { 5001, "OFF", "media_stop" },
  { 7000, "PULSE_VOL_UP", "volume_up" },
  { 7000, "PULSE_VOL_DOWN", "volume_down" },
  { 7000, "MUTE_OFF", "volume_mute", { is_volume_muted = false } },
  { 7000, "MUTE_ON", "volume_mute", { is_volume_muted = true } },
  { 7000, "MUTE_TOGGLE", "volume_mute", { is_volume_muted = false } },
  { 5001, "ToggleShuffle", "shuffle_set", { shuffle = false } },
  { 5001, "ToggleRepeat", "repeat_set", { ["repeat"] = "off" } },
  { 5001, "ToggleRepeatOne", "repeat_set", { ["repeat"] = "one" } },
}
for i, row in ipairs(commands) do
  local binding, native, action, parameters = unpack(row)
  T.eq(native .. " dispatches once", ReceivedFromProxy(binding, native), true)
  local request = requests[i + 2]
  T.eq(native .. " sends one service and targets the selected player", {
    request.rpc.service,
    request.rpc.target.entity_id,
    request.rpc.service_data,
  }, { action, "media_player.fixture", parameters or {} })
  request.promise:resolve({})
end
T.eq("room audio does not handle player transport commands", ReceivedFromProxy(7000, "PLAY"), nil)
T.eq("service acceptance does not replace buffering feedback", values:getValue("State").value, "Buffering")
T.eq("service acceptance does not replace confirmed mute", notification("MUTE_CHANGED").MUTE, true)
T.eq("source preview exact-match rejects different case", ExecuteCommand("Select Source", { Source = "radio" }), false)
T.eq("foreign player state cannot change Now Playing", values:getValue("MEDIA_APP_NAME").value, "Fixture App")
state(media, "state", "media_player.foreign", "playing", { app_name = "Foreign App" })
T.eq("the local player still owns the current track", values:getValue("MEDIA_APP_NAME").value, "Fixture App")
media:message("readiness", { entity_id = "media_player.fixture", transport = false })
T.eq("loss clears Now Playing", notification("UPDATE_MEDIA_INFO").STATE, "offline")
T.eq("loss removes room volume", ReceivedFromProxy(7000, "GET_VOLUME_LEVEL"), nil)
T.eq("loss blocks Play", ReceivedFromProxy(5001, "PLAY"), false)
T.eq("loss clears active source", values:getValue("Media source").value, "")
state(media, "snapshot", "media_player.fixture", "on", { supported_features = 16384 })
T.eq("fresh feedback restores normal control", ReceivedFromProxy(5001, "PLAY"), true)
T.eq("warm player recovery does not add a command by itself", #requests, #commands + 3)
media:destroy()
T.eq("destroy removes the room control handler", ReceivedFromProxy(7000, "MUTE_ON"), nil)

T.section("Coordinator allowlist rejects malformed credentials and media parameters")
for _, case in ipairs({
  { "alarm_control_panel.fixture", "alarm_trigger", {} },
  { "alarm_control_panel.fixture", "alarm_arm_away", { code = 119 } },
  { "alarm_control_panel.fixture", "alarm_disarm", { code = "line\nfeed" } },
  { "lock.fixture", "lock", { entity_id = "lock.foreign" } },
  { "lock.fixture", "alarm_disarm", {} },
  { "media_player.fixture", "play_media", { media_content_id = "fixture" } },
  { "media_player.fixture", "volume_set", { volume_level = 1.01 } },
  { "media_player.fixture", "volume_mute", { is_volume_muted = "false" } },
  { "media_player.fixture", "repeat_set", { ["repeat"] = "loop" } },
}) do
  local entity, action, params = unpack(case)
  T.eq(
    entity .. " rejects invalid " .. action,
    operations.build(
      "service",
      entity,
      codec.object({
        action = action,
        parameters = codec.object(params),
      })
    ),
    nil
  )
end
T.finish()
