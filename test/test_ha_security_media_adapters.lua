local T = require("testlib")
local fixtures = require("ha_fixtures")
local codec = require("ha.codec")
local contract = require("ha.contract")
local lockSources = require("ha.lock-sources")
local operations = require("ha.operations")
local values = require("lib.values")
require("drivers-common-public.global.handlers")

local rig

-- Starts, binds and records an adapter whose states pass through the endpoint
-- projection, as the Coordinator sends them.
local function adapter(module, entity, opts)
  opts = opts or {}
  opts.project = true
  -- A Lock reads its users when the lock is first reported; unless a test
  -- answers them itself, Lock Code Manager does not manage it.
  if opts.answers == nil then
    opts.answers = { lock_users = { managed = false, users = {} } }
  end
  rig = fixtures.adapter(module, entity, opts)
  return rig.owner
end

local function notification(command)
  return rig.lastNote(command) or {}
end

-- The Lock proxy's last status notice: a change, or the quiet one the driver
-- sends on start, reconnect and loss.
local function lockStatus()
  for i = #rig.notes, 1, -1 do
    local command = rig.notes[i].command
    if command == "LOCK_STATUS_CHANGED" or command == "LOCK_STATUS_INITIALIZE" then
      return rig.notes[i].params, command
    end
  end
  return {}
end

-- The capabilities the Lock last sent Control4, by name, from note `from` on.
local function lockCapabilities(from)
  local found = {}
  for i = (from or 0) + 1, #rig.notes do
    local note = rig.notes[i]
    if note.command == "CAPABILITY_CHANGED" then
      found[note.params.NAME] = note.params.VALUE
    end
  end
  return found
end

-- What Now Playing shows for an item without a picture: the player's icon,
-- so the last item's picture does not stay.
local PLAYER_ICON = "controller://driver/HA.Media.Player/icons/device/experience_512.png"
local function navigatorEvent(name)
  for i = #rig.notes, 1, -1 do
    local note = rig.notes[i]
    if note.command == "SEND_EVENT" and note.params.NAME == name then
      return note.params
    end
  end
  return {}
end

T.section("Native Lock uses only the selected endpoint and reports confirmed feedback")
local lock = adapter("ha.lock-adapter", "lock.fixture")
T.eq("no lock request before feedback", ReceivedFromProxy(5001, "LOCK"), false)
rig.send("snapshot", "locked", nil, "lock.foreign")
T.eq("foreign lock does not update native state", lockStatus().LOCK_STATUS, "unknown")
rig.send("snapshot", "unlocked", { lock_battery = 0 })
T.eq("unlocked", lockStatus().LOCK_STATUS, "unlocked")
T.eq("zero battery is a reported critical state", notification("BATTERY_STATUS_CHANGED").BATTERY_STATUS, "critical")
T.eq("native toggle transitions from confirmed unlocked", ReceivedFromProxy(5001, "TOGGLE"), true)
T.eq(
  "exact target and service",
  { rig.requests[1].rpc.target.entity_id, rig.requests[1].rpc.service },
  { "lock.fixture", "lock" }
)
rig.requests[1].promise:resolve({})
T.eq("acceptance does not publish locked state", lockStatus().LOCK_STATUS, "unlocked")
rig.send("state", "locking")
T.eq("a moving lock keeps its settled status and names the movement", {
  lockStatus().LOCK_STATUS,
  lockStatus().LAST_ACTION_DESCRIPTION,
}, { "unlocked", "Locking…" })
rig.send("state", "jammed")
T.eq("jam is a native fault", lockStatus().LOCK_STATUS, "fault")
T.eq("jam condition true", TestCondition("IS_JAMMED"), true)
rig.send("state", "jammed")
T.eq("one jam event for one transition", rig.events, { 1000 })
rig.send("state", "unavailable")
T.eq("unavailable clears jam confirmation", TestCondition("IS_JAMMED"), false)
T.eq("no inferred access action from stale state", ReceivedFromProxy(5001, "UNLOCK"), false)
rig.send("snapshot", "locked", { code_format = "^[0-9]{4}$" })
T.eq("native unlock delegates default code to Home Assistant", ReceivedFromProxy(5001, "UNLOCK"), true)
T.eq("no code copied to the driver", rig.requests[2].rpc.service_data, {})
rig.requests[2].promise:reject({ kind = "invalid_code" })
T.eq(
  "lock advises where to verify code settings",
  values:getValue("Last Command Result").value,
  "Enter the Lock Code in Properties, or set a default code for this lock in Home Assistant."
)
Properties["Lock Code"] = "4821"
T.eq("a saved Lock Code accompanies the request", ReceivedFromProxy(5001, "UNLOCK"), true)
T.eq("the code is sent only to this lock", {
  rig.requests[#rig.requests].rpc.service_data,
  rig.requests[#rig.requests].rpc.target,
}, { { code = "4821" }, { entity_id = "lock.fixture" } })
rig.requests[#rig.requests].promise:reject({ kind = "invalid_code" })
T.eq(
  "a rejected saved code points to Properties without echoing it",
  values:getValue("Last Command Result").value,
  "Home Assistant rejected the lock code. Check Lock Code in Properties."
)
T.truthy("changing the Lock Code is not traced", OPC.suppressDebug["Lock Code"])
Properties["Lock Code"] = nil
table.remove(rig.requests)
table.remove(rig.results)
rig.send("state", "opening", { lock_battery = 50 })
T.eq("opening keeps the settled status", lockStatus().LOCK_STATUS, "locked")
T.eq("50 percent is a battery warning", notification("BATTERY_STATUS_CHANGED").BATTERY_STATUS, "warning")
rig.send("state", "open", { lock_battery = 51 })
T.eq("open maps to a native unlocked Lock", lockStatus().LOCK_STATUS, "unlocked")
T.eq("51 percent is a normal battery", notification("BATTERY_STATUS_CHANGED").BATTERY_STATUS, "normal")
T.eq("explicit Lock accepts the open endpoint", ReceivedFromProxy(5001, "LOCK"), true)
T.eq("explicit Lock has one selected target", rig.requests[3].rpc.target, { entity_id = "lock.fixture" })
rig.send("state", "locked", { lock_battery = -1 })
T.eq("confirmed lock feedback reaches the native Lock", lockStatus().LOCK_STATUS, "locked")
T.eq("invalid battery level is ignored", notification("BATTERY_STATUS_CHANGED").BATTERY_STATUS, "normal")
lock:message("readiness", { entity_id = "lock.fixture", transport = false })
rig.requests[3].promise:reject({ kind = "timeout" })
-- The commands sent before feedback and while unavailable each said why.
T.eq(
  "connection loss retires pending lock outcomes",
  rig.results,
  { "disconnected", "accepted", "unavailable", "invalid_code" }
)
T.eq("connection loss marks the lock unavailable", values:getValue("Available").value, false)
T.eq("lock commands pause until fresh feedback", ReceivedFromProxy(5001, "LOCK"), false)
rig.send("snapshot", "jammed")
local jams = 0
for _, event in ipairs(rig.events) do
  jams = jams + (event == 1000 and 1 or 0)
end
T.eq("recovering into an existing jam does not fire another jam event", jams, 1)
T.eq("each loss of the lock fired the unavailable event", rig.events[#rig.events], 1002)
lock:destroy()
T.eq("destroy removes native lock control", ReceivedFromProxy(5001, "LOCK"), nil)

T.section("The legacy lock's relay and battery level are on every Lock")
function C4:UpdateProperty(name, value)
  Properties[name] = value
end
Properties["Lock state"], Properties["Battery level"] = "", ""
lock = adapter("ha.lock-adapter", "lock.fixture")
local function relayNotes()
  local seen = {}
  for _, note in ipairs(rig.notes) do
    if note.binding == 10 then
      seen[#seen + 1] = note.command
    end
  end
  return seen
end
rig.send("snapshot", "unlocked", { battery_level = 64 })
T.eq("the relay output starts with the unlocked state", relayNotes(), { "STATE_OPENED" })
OnBindingChanged(10, "RELAY", true, 25, 1)
T.eq("a newly connected relay is told the current state", relayNotes(), { "STATE_OPENED", "STATE_OPENED" })
rig.send("state", "locked", { battery_level = 64 })
rig.send("state", "jammed", { battery_level = 64 })
rig.send("state", "unlocked", { battery_level = 64 })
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
rig.send("state", "unlocked", {})
T.eq("a lock that stops reporting its battery shows it unknown", Properties["Battery level"], "Unknown")
T.eq("and Programming no longer sees the old reading", values:getValue("Battery Level").value, -1)
rig.send("state", "unlocked", { battery_level = 64 })
T.truthy("a closed relay locks", ReceivedFromProxy(10, "CLOSE"))
T.eq("the relay sends Lock", rig.requests[#rig.requests].rpc.service, "lock")
T.truthy("an opened relay unlocks", ReceivedFromProxy(10, "OPEN"))
T.eq("the relay sends Unlock", rig.requests[#rig.requests].rpc.service, "unlock")
T.truthy("a relay pulse toggles from unlocked", ReceivedFromProxy(10, "PULSE"))
T.eq("the pulse locks the unlocked lock", rig.requests[#rig.requests].rpc.service, "lock")
local sentBefore = #rig.requests
ExecuteCommand("Set Lock State", { State = "Unlock" })
T.eq("Set Lock State is gone; the lock's own Lock, Unlock and Toggle replace it", #rig.requests, sentBefore)
lock:destroy()
T.eq("destroy removes the relay handler", RFP[10], nil)
Properties["Lock state"], Properties["Battery level"] = nil, nil

T.section("Toggle acts in every state, and the saved Lock Code goes with each request")
lock = adapter("ha.lock-adapter", "lock.fixture")
local function lastService()
  return rig.requests[#rig.requests].rpc.service
end
for _, case in ipairs({
  { "locked", "unlock" },
  { "unlocked", "lock" },
  { "open", "lock" },
  { "locking", "unlock" },
  { "unlocking", "lock" },
  { "opening", "lock" },
  { "jammed", "lock" },
}) do
  rig.send("snapshot", case[1])
  local before = #rig.requests
  ReceivedFromProxy(5001, "TOGGLE")
  T.eq(
    "Toggle on a " .. case[1] .. " lock sends " .. case[2],
    { #rig.requests - before, lastService() },
    { 1, case[2] }
  )
end
rig.send("snapshot", "unknown")
T.eq("a lock Home Assistant reports unknown shows unknown", lockStatus().LOCK_STATUS, "unknown")
local beforeUnknown = #rig.requests
T.falsy("Toggle on an unknown lock is declined, as every unknown device is", ReceivedFromProxy(5001, "TOGGLE"))
T.eq("and sends nothing", #rig.requests, beforeUnknown)

Properties["Lock Code"] = "4821"
rig.send("snapshot", "locked")
ReceivedFromProxy(5001, "UNLOCK")
T.eq("the saved Lock Code goes with the request", rig.requests[#rig.requests].rpc.service_data, { code = "4821" })
rig.requests[#rig.requests].promise:reject({ kind = "invalid_code" })
T.eq(
  "a rejected code points to Lock Code",
  values:getValue("Last Command Result").value,
  "Home Assistant rejected the lock code. Check Lock Code in Properties."
)
do
  local log = require("lib.logging")
  Properties["Lock Code"] = "FAKE-CODE-5150"
  log:setLogLevel("5 - Trace")
  log:setLogMode("Print")
  local debugPrint = DEBUGPRINT
  DEBUGPRINT = true
  local ok, err, output = T.capture(function()
    OnPropertyChanged("Lock Code")
    ReceivedFromProxy(5001, "LOCK")
  end)
  DEBUGPRINT = debugPrint
  log:setLogMode("")
  T.truthy("the traced request runs", ok, err)
  T.eq("with the saved code", rig.requests[#rig.requests].rpc.service_data, { code = "FAKE-CODE-5150" })
  T.excludes("and the trace never shows the code", output, "FAKE-CODE-5150")
  T.falsy(
    "nor Last Command Result",
    tostring(values:getValue("Last Command Result").value):find("FAKE-CODE-5150", 1, true)
  )
end
Properties["Lock Code"] = nil
lock:destroy()

T.section("A lock first seen moving after a reconnect shows unknown and names the movement")
lock = adapter("ha.lock-adapter", "lock.fixture")
rig.send("snapshot", "locking")
T.eq("unknown status, with the movement as the last action", {
  lockStatus().LOCK_STATUS,
  lockStatus().LAST_ACTION_DESCRIPTION,
}, { "unknown", "Locking…" })
rig.send("state", "locked")
T.eq("then the settled status", lockStatus().LOCK_STATUS, "locked")
Properties["Lock Code"] = nil
lock:destroy()

T.section("The Lock tells Control4 whether a change came from a Control4 request or from the lock")
local now = 1000000
ShimSetClock(function()
  return now
end)
lock = adapter("ha.lock-adapter", "lock.fixture")
rig.send("snapshot", "unlocked")
local params, command = lockStatus()
T.eq("the first state after start sets the status without a lock event", { command, params.LOCK_STATUS }, {
  "LOCK_STATUS_INITIALIZE",
  "unlocked",
})
T.truthy("Control4 locks", ReceivedFromProxy(5001, "LOCK"))
rig.requests[#rig.requests].promise:resolve({})
rig.send("state", "locking")
params, command = lockStatus()
T.eq("the movement is a change with no source", { command, params.MANUAL, params.SOURCE }, {
  "LOCK_STATUS_CHANGED",
  nil,
  nil,
})
now = now + 3000
rig.send("state", "locked")
params = lockStatus()
T.eq("the change Control4 asked for comes from Control4", { params.MANUAL, params.SOURCE }, { false, "Control4" })
rig.send("state", "unlocked", { changed_by = "Thumbturn" })
params = lockStatus()
T.eq(
  "a change no request asked for was made at the lock, with who changed it as the History's source",
  { params.MANUAL, params.SOURCE, params.LAST_ACTION_DESCRIPTION },
  { true, "Thumbturn", "Unlocked by Thumbturn" }
)
T.truthy("Control4 locks again", ReceivedFromProxy(5001, "LOCK"))
now = now + 31000
rig.send("state", "locked")
T.eq("a change long after the request is the lock's own", lockStatus().MANUAL, true)
T.truthy("Control4 unlocks", ReceivedFromProxy(5001, "UNLOCK"))
rig.requests[#rig.requests].promise:reject({ kind = "rejected" })
rig.send("state", "unlocked")
T.eq("after a declined request, the change is the lock's own", lockStatus().MANUAL, true)
rig.send("state", "open")
rig.send("state", "unlocked")
params = lockStatus()
T.eq("an open lock settling to unlocked is no one's change", { params.LOCK_STATUS, params.MANUAL }, {
  "unlocked",
  nil,
})
T.truthy("Control4 locks", ReceivedFromProxy(5001, "LOCK"))
rig.send("state", "locking")
rig.send("state", "unlocked")
T.eq("a lock that fails back to unlocked is no one's change either", lockStatus().MANUAL, nil)
rig.send("state", "locked", { changed_by = "https://example.com/?token=1" })
params = lockStatus()
T.eq("so locking it by hand next is the lock's own change", params.MANUAL, true)
T.eq(
  "a changed_by that could carry a link is dropped before it reaches the driver",
  params.LAST_ACTION_DESCRIPTION,
  "Locked"
)
rig.send("state", "unlocked")
T.truthy("Control4 locks once more", ReceivedFromProxy(5001, "LOCK"))
rig.send("state", "locking")
T.truthy("and toggles while it moves", ReceivedFromProxy(5001, "TOGGLE"))
T.eq("which unlocks", rig.lastRequest().service, "unlock")
rig.send("state", "locked")
T.eq("the lock finishing the first request is Control4's change", lockStatus().SOURCE, "Control4")
rig.send("state", "unlocked")
T.eq("and so is the toggle's", lockStatus().SOURCE, "Control4")
rig.send("state", "locked")
T.truthy("Control4 locks a lock that is already locked", ReceivedFromProxy(5001, "LOCK"))
rig.requests[#rig.requests].promise:resolve({})
rig.send("state", "unlocked")
rig.send("state", "locked")
T.eq("so unlocking and locking it by hand next are the lock's own", lockStatus().MANUAL, true)
T.truthy("Control4 unlocks", ReceivedFromProxy(5001, "UNLOCK"))
lock:message("readiness", { entity_id = "lock.fixture", transport = false })
rig.send("snapshot", "locked")
rig.send("state", "unlocked")
T.eq("a request asked before the lock was lost is not waited for after", lockStatus().MANUAL, true)
T.truthy("Control4 locks", ReceivedFromProxy(5001, "LOCK"))
T.truthy("and unlocks before the lock reports moving", ReceivedFromProxy(5001, "UNLOCK"))
rig.send("state", "locked")
T.eq("the lock locking first is Control4's change", lockStatus().SOURCE, "Control4")
rig.send("state", "unlocked")
T.eq("and unlocking after it too", lockStatus().SOURCE, "Control4")
T.truthy("Control4 locks a lock that then jams", ReceivedFromProxy(5001, "LOCK"))
rig.send("state", "locking")
rig.send("state", "jammed")
rig.send("state", "unlocked")
rig.send("state", "locked")
T.eq("so locking it by hand after clearing the jam is the lock's own", lockStatus().MANUAL, true)
lock:message("readiness", { entity_id = "lock.fixture", transport = false })
params, command = lockStatus()
T.eq("losing the lock sets unknown without a lock event", { command, params.LOCK_STATUS }, {
  "LOCK_STATUS_INITIALIZE",
  "unknown",
})
rig.send("snapshot", "locked")
params, command = lockStatus()
T.eq("the first state after reconnecting sets the status quietly", { command, params.LOCK_STATUS }, {
  "LOCK_STATUS_INITIALIZE",
  "locked",
})
lock:destroy()
ShimSetClock(nil)

T.section("A superseded security reply cannot replace the current result")
lock = adapter("ha.lock-adapter", "lock.fixture")
rig.send("snapshot", "unlocked", { code_format = "^[0-9]{4}$" })
values:update("Last Command Result", "", "STRING")
T.truthy("an older lock command can be followed by unlock", ReceivedFromProxy(5001, "LOCK"))
T.truthy("unlock sends immediately on a known target", ReceivedFromProxy(5001, "UNLOCK"))
rig.requests[2].promise:resolve({})
rig.requests[1].promise:reject({ kind = "rejected" })
T.eq("newer acceptance remains current", rig.results, { "accepted" })
T.falsy(
  "an older rejection does not show a default-code warning",
  tostring(values:getValue("Last Command Result").value):find("default code", 1, true)
)
lock:destroy()

T.section("Alarm guards credentials, exact target, and stale outcomes")
-- Only the panel currently bound is ready, as when the rebind made a new consumer.
local alarmTarget = "alarm_control_panel.fixture"
local alarm = adapter("ha.alarm-adapter", alarmTarget, {
  ready = function()
    return alarmTarget
  end,
})
local policy = { supported_features = 3, code_format = "number", code_arm_required = true }
rig.send("snapshot", "disarmed", policy)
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
T.eq("only explicit valid action may send", #rig.requests, 0)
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
T.eq("only the valid partition command dispatches", #rig.requests, 1)
local arm = rig.requests[1]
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
rig.requests[#rig.requests].promise:reject({ kind = "rejected" })
T.eq("another refusal reports back without asking for the code", notification("ARM_FAILED").ACTION, nil)
T.falsy(
  "and does not blame the code",
  tostring(values:getValue("Last Command Result").value):find("alarm code", 1, true)
)
ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Away", UserCode = "07913" })
local stale = rig.requests[#rig.requests]
alarmTarget = "alarm_control_panel.replacement"
rig.bind(alarmTarget)
stale.promise:reject({ kind = "timeout" })
T.eq("stale rejection is ignored", rig.results, { "invalid_code", "rejected" })
rig.send("snapshot", "armed_away", policy, "alarm_control_panel.replacement")
rig.send("state", "triggered", policy, "alarm_control_panel.replacement")
T.eq("triggered state is native", notification("PARTITION_STATE").STATE, "ALARM")
T.eq("disarm cannot send without required code", ReceivedFromProxy(5002, "PARTITION_DISARM"), false)
T.eq("disarm after prompt", ReceivedFromProxy(5002, "PARTITION_DISARM", { UserCode = "07913" }), true)
T.eq("disarm targets replacement", rig.requests[#rig.requests].rpc.target.entity_id, "alarm_control_panel.replacement")
rig.requests[3].promise:resolve({})
T.eq("disarm acceptance does not clear triggered state", notification("PARTITION_STATE").STATE, "ALARM")
rig.send("state", "disarmed", policy, "alarm_control_panel.replacement")
T.eq("confirmed disarm clears triggered state", notification("PARTITION_STATE").STATE, "DISARMED_READY")
alarm:destroy()

T.section("Alarm modes and connection recovery follow native partition feedback")
alarm = adapter("ha.alarm-adapter", "alarm_control_panel.fixture")
T.eq("the panel initializes its native partition", notification("PARTITION_ENABLED").ENABLED, "true")
T.eq("offline partition cannot arm", ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Home" }), false)
T.truthy("the keypad hears that arming failed", rig.lastNote("ARM_FAILED"))
T.eq("and Last Command Result says why", rig.results[#rig.results], "disconnected")
ReceivedFromProxy(5002, "PARTITION_DISARM", { UserCode = "1234" })
T.truthy("a disarm then fails the same way", notification("DISARM_FAILED"))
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
  rig.send("snapshot", "disarmed", policyForMode)
  T.eq(label .. " is the only available mode", values:getValue("Supported arm modes").value, label)
  T.eq(label .. " without a code", ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = label }), true)
  T.eq(
    label .. " sends the exact mode without credentials",
    { rig.requests[i].rpc.service, rig.requests[i].rpc.service_data },
    {
      "alarm_arm_" .. action,
      {},
    }
  )
  rig.requests[i].promise:resolve({})
  T.eq(label .. " acceptance leaves confirmed state disarmed", values:getValue("State").value, "Disarmed")
  rig.send("state", "armed_" .. action, policyForMode)
  T.eq(label .. " reaches the named native arm state", notification("PARTITION_STATE").TYPE, label)
end
rig.send("state", "arming")
T.eq("arming reports exit delay", notification("PARTITION_STATE").STATE, "EXIT_DELAY")
rig.send("state", "pending")
T.eq("pending reports entry delay", notification("PARTITION_STATE").STATE, "ENTRY_DELAY")
rig.send("state", "disarming")
T.eq("disarm transition keeps native armed state", notification("PARTITION_STATE").STATE, "ARMED")
rig.send("state", "armed_away", { code_format = "text" })
T.eq("text-based panels advertise a required disarm code", notification("PARTITION_STATE").CODE_REQUIRED_TO_CLEAR, true)
T.eq(
  "native prompt preserves a text code",
  ReceivedFromProxy(5002, "PARTITION_DISARM", { UserCode = "Fixture Code" }),
  true
)
T.eq(
  "only the current disarm submits its text code",
  rig.requests[#rig.requests].rpc.service_data,
  { code = "Fixture Code" }
)
rig.requests[#rig.requests].promise:reject({ kind = "timeout" })
T.eq("active timeout leaves the alarm armed", values:getValue("State").value, "Armed away")
alarm:message("readiness", { entity_id = "alarm_control_panel.fixture", transport = false })
T.eq("loss marks the native partition offline", notification("PARTITION_STATE_INIT").STATE, "OFFLINE")
T.eq("offline panel cannot disarm", ReceivedFromProxy(5002, "PARTITION_DISARM", { UserCode = "Fixture Code" }), false)
rig.send("snapshot", "disarmed")
T.eq("restored snapshot initializes the native partition", notification("PARTITION_STATE_INIT").STATE, "DISARMED_READY")
T.eq("restored snapshot does not replay the last action", #rig.requests, 6)
alarm:destroy()

T.section("The legacy alarm's delays, mode choices, saved code and zones are on every Alarm Panel")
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
alarm = adapter("ha.alarm-adapter", "alarm_control_panel.fixture", { bind = false })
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
rig.bind()
local legacyPolicy = { supported_features = 7, code_format = "number", code_arm_required = true }
rig.send("snapshot", "disarmed", legacyPolicy)
T.eq("a mode the installer turned off is not offered", values:getValue("Supported arm modes").value, "Home, Away")
T.eq("the code-to-arm choice overrides Home Assistant", notification("CODE_REQUIRED").CODE_REQUIRED_TO_ARM, false)
local notesBefore, requestsBefore = #rig.notes, #rig.requests
T.falsy("a mode turned off cannot be armed", ReceivedFromProxy(5002, "PARTITION_ARM", { ArmType = "Night" }))
local told = false
for i = notesBefore + 1, #rig.notes do
  told = told or rig.notes[i].command == "ARM_FAILED"
end
T.truthy("the keypad is told arming failed", told)
T.eq("nothing reaches Home Assistant", #rig.requests, requestsBefore)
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
T.eq("the saved code accompanies the request", rig.requests[#rig.requests].rpc.service_data, { code = "2468" })
rig.events = {}
rig.send("state", "arming", legacyPolicy)
T.eq("the exit countdown uses the installer's delay", {
  notification("PARTITION_STATE").DELAY_TIME_TOTAL,
  notification("PARTITION_STATE").DELAY_TIME_REMAINING,
}, { 45, 45 })
rig.send("state", "armed_away", legacyPolicy)
rig.send("state", "pending", legacyPolicy)
T.eq("the entry countdown uses the installer's delay", notification("PARTITION_STATE").DELAY_TIME_TOTAL, 30)
rig.send("state", "disarmed", legacyPolicy)
local before = #rig.requests
T.truthy("an emergency button is accepted", ReceivedFromProxy(5002, "EXECUTE_EMERGENCY", { EmergencyType = "Police" }))
T.eq("an emergency never triggers the alarm in Home Assistant", #rig.requests, before)
rig.send("state", "disarmed", legacyPolicy)
rig.send("state", "unavailable", legacyPolicy)
T.eq("delay start and end events and the unavailable event fire in order", rig.events, { 1010, 1011, 1012, 1013, 1002 })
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
local media = adapter("ha.media-player-adapter", "media_player.fixture")
rig.send("snapshot", "playing", {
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
  IMAGEURL = C4:Base64Encode(PLAYER_ICON),
})
T.eq("volume readback preserves zero", ReceivedFromProxy(7000, "GET_VOLUME_LEVEL"), 0)
ReceivedFromProxy(5001, "GetDashboard")
T.eq("dashboard shows only Pause and Stop", rig.notes[#rig.notes - 1].params.EVTARGS, "<Items>Pause Stop</Items>")
T.eq("discrete volume accepts bounded level", ReceivedFromProxy(7000, "SET_VOLUME_LEVEL", { LEVEL = 40 }), true)
T.eq("normalized volume", rig.requests[1].rpc.service_data, { volume_level = 0.4 })
T.eq("invalid level rejected", ReceivedFromProxy(7000, "SET_VOLUME_LEVEL", { LEVEL = -1 }), false)
T.eq("unsupported skip rejected", ReceivedFromProxy(5001, "SKIP_FWD"), false)
T.eq(
  "and Last Command Result says the player can't",
  values:getValue("Last Command Result").value,
  "This player cannot skip to the next track."
)
T.eq(
  "Select Source lists the player's sources in Home Assistant's order, without unsafe names",
  GetCommandParamList("Select Source", "Source"),
  { "Radio", "Line In" }
)
T.eq("valid source forwarded", ExecuteCommand("Select Source", { Source = "Radio" }), true)
T.eq("exact source parameter", rig.requests[2].rpc.service_data, { source = "Radio" })
T.eq("unlisted source rejected", ExecuteCommand("Select Source", { Source = "Line Out" }), false)
T.eq("unsafe source rejected", ExecuteCommand("Select Source", { Source = "/secret" }), false)
T.eq("mute uses reported unmuted state", ReceivedFromProxy(5001, "MUTE"), true)
T.eq("mute payload", rig.requests[3].rpc.service_data, { is_volume_muted = true })
T.eq("shuffle uses reported false", ReceivedFromProxy(5001, "ToggleShuffle"), true)
T.eq("shuffle payload", rig.requests[4].rpc.service_data, { shuffle = true })
T.eq("repeat one supported", ReceivedFromProxy(5001, "ToggleRepeatOne"), true)
T.eq("repeat payload", rig.requests[5].rpc.service_data, { ["repeat"] = "one" })
local asked = {}
rig.artwork = function(id, picture)
  asked[#asked + 1] = { id, picture }
  return picture and "controller://driver/HA.Coordinator/artwork-1.jpg" or nil
end
rig.send("state", "playing", {
  supported_features = 1 + 2048,
  media_title = "Fixture Track",
  entity_picture = "/api/media_player_proxy/media_player.fixture?token=0a1b",
})
T.eq(
  "Now Playing shows the artwork the Coordinator supplies, Base64 encoded as a device requires",
  notification("UPDATE_MEDIA_INFO").IMAGEURL,
  C4:Base64Encode("controller://driver/HA.Coordinator/artwork-1.jpg")
)
rig.send("state", "idle", { media_title = "Stale title" })
T.eq("idle clears stale Now Playing", notification("UPDATE_MEDIA_INFO").TITLE, "")
T.eq("and its artwork, for the player's icon", notification("UPDATE_MEDIA_INFO").IMAGEURL, C4:Base64Encode(PLAYER_ICON))
T.eq("a stopped player asks for no picture, so its file goes", asked[#asked][2], nil)
rig.artwork = nil
T.eq("capability loss drops source choices", ExecuteCommand("Select Source", { Source = "Radio" }), false)
media:destroy()

T.section("Media transport, room audio and Navigator readback use fresh state")
media = adapter("ha.media-player-adapter", "media_player.fixture")
local powered = 128 + 256
rig.send("snapshot", "standby", { supported_features = powered })
ReceivedFromProxy(5001, "DEVICE_SELECTED")
T.eq("selecting a standby player asks Home Assistant to turn on", rig.requests[1].rpc.service, "turn_on")
rig.requests[1].promise:resolve({})
T.eq("accepted power does not promote standby to on", values:getValue("State").value, "Standby")
T.eq("deselection uses power off if stop is unavailable", ReceivedFromProxy(5001, "DEVICE_DESELECTED"), true)
T.eq("deselection requests power off", rig.requests[2].rpc.service, "turn_off")
rig.requests[2].promise:resolve({})
do
  local rooms, woken = require("ha.media-rooms"), 0
  local savedCommanded = rooms.commanded
  rooms.commanded = function()
    woken = woken + 1
  end
  ReceivedFromProxy(5001, "ON")
  rooms.commanded = savedCommanded
  T.eq("the proxy's ON is a Control4 wake, so Auto Power Rooms stay as they are", woken, 1)
  table.remove(rig.requests).promise:resolve({})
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
rig.send("state", "playing", active)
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
  for i = #rig.notes, 1, -1 do
    if rig.notes[i].command == "CAPABILITIES_CHANGED" and rig.notes[i].params.NAME == name then
      return rig.notes[i].params.VALUE
    end
  end
end
local silent = {}
for key, value in pairs(active) do
  silent[key] = value
end
silent.volume_level, silent.is_volume_muted = nil, nil
rig.send("state", "playing", silent)
T.eq("a player that stops reporting volume and mute withdraws the slider and mute toggle", {
  capability("has_discrete_volume_control"),
  capability("has_toggle_mute_control"),
  ReceivedFromProxy(7000, "GET_HAS_DISCRETE_VOLUME"),
}, { false, false, false })
T.eq("volume steps and discrete mute stay available", {
  capability("has_up_down_volume_control"),
  capability("has_discrete_mute_control"),
}, { true, true })
rig.send("state", "playing", active)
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
rig.send("state", "paused", active)
T.eq(
  "paused mode shows Play without Pause",
  navigatorEvent("DashboardChanged").EVTARGS,
  "<Items>SkipRev Play Stop SkipFwd</Items>"
)
rig.send("state", "buffering", active)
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
  local request = rig.requests[i + 2]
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
T.eq(
  "and Last Command Result says to use the listed name",
  values:getValue("Last Command Result").value,
  "That source is not available on this player."
)
T.eq("foreign player state cannot change Now Playing", values:getValue("MEDIA_APP_NAME").value, "Fixture App")
rig.send("state", "playing", { app_name = "Foreign App" }, "media_player.foreign")
T.eq("the local player still owns the current track", values:getValue("MEDIA_APP_NAME").value, "Fixture App")
media:message("readiness", { entity_id = "media_player.fixture", transport = false })
T.eq("loss clears Now Playing", notification("UPDATE_MEDIA_INFO").STATE, "offline")
T.eq("loss removes room volume", ReceivedFromProxy(7000, "GET_VOLUME_LEVEL"), nil)
T.eq("loss blocks Play", ReceivedFromProxy(5001, "PLAY"), false)
T.eq("and Last Command Result says why", rig.results[#rig.results], "disconnected")
rig.results = {}
T.eq("the room's On is refused while the player is lost", ReceivedFromProxy(5001, "ON"), false)
T.eq("Launch App is refused while the player is lost", ExecuteCommand("Launch App", { App = "Netflix" }), false)
T.eq("and each says why in Last Command Result", rig.results, { "disconnected", "disconnected" })
for _, command in ipairs({ "MUTE_TOGGLE", "ToggleShuffle", "ToggleRepeat" }) do
  rig.results = {}
  T.eq(command .. " is refused while the player is lost", ReceivedFromProxy(5001, command), false)
  T.eq(command .. " says why in Last Command Result", rig.results, { "disconnected" })
end
T.eq("loss clears active source", values:getValue("Media source").value, "")
rig.send("snapshot", "on", { supported_features = 16384 })
T.eq("fresh feedback restores normal control", ReceivedFromProxy(5001, "PLAY"), true)
T.eq("warm player recovery does not add a command by itself", #rig.requests, #commands + 3)
T.eq(
  "leaving a player that can neither stop nor turn off asks nothing",
  ReceivedFromProxy(5001, "DEVICE_DESELECTED"),
  false
)
do
  local before = values:getValue("Last Command Result").value
  T.eq("nor does the room's Off", ReceivedFromProxy(5001, "OFF"), false)
  T.eq(
    "and neither reports a failure",
    { values:getValue("Last Command Result").value, #rig.requests },
    { before, #commands + 3 }
  )
end
do
  -- Play (16384) only: Skip is a refusal.
  rig.send("state", "on", { supported_features = 16384 })
  local pending = #rig.requests
  T.eq("Play goes to Home Assistant", ReceivedFromProxy(5001, "PLAY"), true)
  T.eq("Skip is refused while Play waits", ReceivedFromProxy(5001, "SKIP_FWD"), false)
  rig.results = {}
  rig.requests[pending + 1].promise:resolve({})
  T.eq("Play's later answer does not replace the newer refusal", rig.results, {})
  table.remove(rig.requests, pending + 1)
end
-- Set volume (4) without volume step: Home Assistant still steps the volume.
rig.send("state", "on", { supported_features = 16384 + 4 })
T.eq("a player that only sets its volume still takes Volume Up", ReceivedFromProxy(5001, "PULSE_VOL_UP"), true)
T.eq("as a volume_up request", rig.requests[#rig.requests].rpc.service, "volume_up")
table.remove(rig.requests)
-- Mute (8) and shuffle (32768), with neither reported.
rig.send("state", "on", { supported_features = 16384 + 8 + 32768 })
T.eq("a mute toggle without a reported mute is refused", ReceivedFromProxy(5001, "MUTE_TOGGLE"), false)
T.eq(
  "and says Mute has nothing to toggle yet",
  values:getValue("Last Command Result").value,
  "This player has not reported whether it is muted yet, so Mute cannot toggle it. Try again in a moment."
)
T.eq("a shuffle toggle without a reported shuffle is refused", ReceivedFromProxy(5001, "ToggleShuffle"), false)
T.eq(
  "and says why",
  values:getValue("Last Command Result").value,
  "Home Assistant has not reported whether shuffle is on for this player, so it cannot be toggled."
)
T.eq("neither toggle sends anything", #rig.requests, #commands + 3)
do
  local log = require("lib.logging")
  log:setLogLevel("5 - Trace")
  log:setLogMode("Print")
  local ok, err, output = T.capture(function()
    ReceivedFromProxy(5001, "PLAY", { NAVID = "fixture-nav", SEARCH = "fixture-private-search" })
  end)
  log:setLogMode("")
  T.truthy("a traced room command runs", ok, err)
  T.contains("its trace names the command", output, "Room command PLAY")
  T.excludes("but not its parameters", output, "fixture-private-search")
end
media:destroy()
T.eq("destroy removes the room control handler", ReceivedFromProxy(7000, "MUTE_ON"), nil)

T.section("The progress bar moves on from Home Assistant's last position while the player plays")
local endpointState = require("ha.endpoint-state")
local function projectedItem(entity, state, contentId)
  return endpointState.project({
    entity_id = entity,
    state = state,
    attributes = { media_content_id = contentId },
  }, "media_player").attributes.media_item
end
local fingerprint = projectedItem("media_player.lab", "playing", "https://radio.example/stream?token=0a1b")
T.truthy("the room gets a fingerprint of what plays", type(fingerprint) == "string" and #fingerprint == 16)
T.falsy("never its address", fingerprint:find("radio", 1, true) or fingerprint:find("token", 1, true))
T.eq(
  "the same item keeps it",
  projectedItem("media_player.lab", "playing", "https://radio.example/stream?token=0a1b"),
  fingerprint
)
T.eq("a stopped player has none", projectedItem("media_player.lab", "idle", "https://radio.example/stream"), nil)
T.eq("Home Assistant's time is read as seconds since the epoch", {
  endpointState.isoSeconds("1970-01-01T00:00:00+00:00"),
  endpointState.isoSeconds("2026-12-02T20:15:04.5+00:00"),
  endpointState.isoSeconds("2026-12-02T13:15:04.5-07:00"),
  endpointState.isoSeconds("2026-12-02T20:15:04Z"),
  endpointState.isoSeconds("yesterday"),
}, { 0, 1796242504.5, 1796242504.5, 1796242504, nil })
local clockMs = 1796242504500 + 10000
ShimSetClock(function()
  return clockMs
end)
media = adapter("ha.media-player-adapter", "media_player.fixture")
local playing = {
  supported_features = 1 + 16384,
  media_title = "Fixture Track",
  media_duration = 200,
  media_position = 60,
  media_position_updated_at = "2026-12-02T20:15:04.5+00:00",
}
rig.send("snapshot", "playing", playing)
local function offset()
  return tonumber(navigatorEvent("ProgressChanged").EVTARGS:match("<offset>([%d.]+)</offset>"))
end
T.eq("ten seconds after Home Assistant read 60 s, the bar shows 70 s", offset(), 70)
clockMs = clockMs + 5000
ShimFireTimers()
T.eq("and keeps moving once a second without a new report", offset(), 75)
clockMs = clockMs + 500000
ShimFireTimers()
T.eq("never past the item's end", offset(), 200)
local paused = {}
for key, value in pairs(playing) do
  paused[key] = value
end
paused.media_position = 80
rig.send("state", "paused", paused)
T.eq("paused shows the reported position", offset(), 80)
local before = #rig.notes
ShimFireTimers()
T.eq("and the bar stops while paused", #rig.notes, before)
media:destroy()

T.section("Skip buttons and Seek move within the playing item")
media = adapter("ha.media-player-adapter", "media_player.fixture")
local seekable = {}
for key, value in pairs(playing) do
  seekable[key] = value
end
seekable.supported_features = 1 + 2 + 16384
rig.send("snapshot", "playing", seekable)
T.eq(
  "a player that can seek gets the skip buttons",
  navigatorEvent("DashboardChanged").EVTARGS,
  "<Items>SkipBack15 Pause SkipFwd30</Items>"
)
local unplaced = {}
for key, value in pairs(seekable) do
  unplaced[key] = value
end
unplaced.media_position = nil
rig.send("state", "playing", unplaced)
T.eq(
  "without a reported position it gets none, as a skip moves from where it is",
  navigatorEvent("DashboardChanged").EVTARGS,
  "<Items>Pause</Items>"
)
rig.send("state", "playing", seekable)
local function seekTo(command, params)
  local count = #rig.requests
  local accepted = command == "Seek" and ExecuteCommand("Seek", params) or ReceivedFromProxy(5001, command, {})
  local request = rig.requests[#rig.requests]
  if #rig.requests == count then
    return accepted
  end
  request.promise:resolve({})
  return request.rpc.service .. " " .. request.rpc.service_data.seek_position
end
clockMs = 1796242504500 + 10000
T.eq("skip forward moves 30 s on from where playback is now", seekTo("SKIP_FWD_30"), "media_seek 100")
T.eq("skip back moves 15 s back", seekTo("SKIP_BACK_15"), "media_seek 55")
clockMs = clockMs + 125000
T.eq("skip forward near the end stops at the end", seekTo("SKIP_FWD_30"), "media_seek 200")
clockMs = 1796242504500 - 50000
T.eq("skip back near the start stops at the start", seekTo("SKIP_BACK_15"), "media_seek 45")
T.eq("Seek in Programming goes to the position", seekTo("Seek", { Seconds = "90" }), "media_seek 90")
T.eq("and never past the end", seekTo("Seek", { Seconds = "5000" }), "media_seek 200")
local fixed = {}
for key, value in pairs(seekable) do
  fixed[key] = value
end
fixed.supported_features = 1 + 16384
rig.send("state", "playing", fixed)
T.eq(
  "a player that cannot seek gets no skip buttons",
  navigatorEvent("DashboardChanged").EVTARGS,
  "<Items>Pause</Items>"
)
local sent = #rig.requests
seekTo("SKIP_FWD_30")
seekTo("Seek", { Seconds = "90" })
T.eq("and its skip and Seek send nothing", #rig.requests, sent)
T.eq("and Seek says why", values:getValue("Last Command Result").value, "This player cannot seek.")
media:destroy()
ShimSetClock(nil)

T.section("Sound modes, Clear Playlist and grouping in Programming")
media = adapter("ha.media-player-adapter", "media_player.fixture")
local receiver = {
  supported_features = 1 + 8192 + 65536 + 524288,
  sound_mode = "Stereo",
  sound_mode_list = codec.array({ "Stereo", "Movie", "/secret", "Movie" }),
  group_members = codec.array({ "media_player.fixture", "media_player.den", "https://not.a.player" }),
}
rig.send("snapshot", "playing", receiver)
T.eq("Sound Mode lists the player's modes", GetCommandParamList("Sound Mode", "Mode"), { "Stereo", "Movie" })
T.eq("the current sound mode and group are shown", {
  values:getValue("Sound mode").value,
  values:getValue("Media group").value,
}, { "Stereo", "media_player.fixture, media_player.den" })
receiver.group_members = codec.array({})
rig.send("state", "playing", receiver)
T.eq(
  "a player that can group but lists no members shows itself",
  values:getValue("Media group").value,
  "media_player.fixture"
)
local function lastRequest()
  local request = rig.requests[#rig.requests]
  request.promise:resolve({})
  return { request.rpc.service, request.rpc.service_data }
end
ExecuteCommand("Sound Mode", { Mode = "Movie" })
T.eq("Sound Mode sets a listed mode", lastRequest(), { "select_sound_mode", { sound_mode = "Movie" } })
local count = #rig.requests
ExecuteCommand("Sound Mode", { Mode = "Night" })
T.eq("an unlisted mode sends nothing and says why", {
  #rig.requests,
  values:getValue("Last Command Result").value,
}, { count, "Choose a sound mode Home Assistant lists for this player." })
ExecuteCommand("Clear Playlist", {})
T.eq("Clear Playlist clears it", lastRequest(), { "clear_playlist", {} })
ShimSetDevices({
  [301] = {
    deviceName = "Kitchen Player",
    driverFileName = "HA.Media.Player.c4z",
    variables = { ["1"] = { name = "Media group", value = "media_player.kitchen" } },
  },
  [302] = {
    deviceName = "Garage Radio",
    driverFileName = "HA.Media.Player.c4z",
    variables = { ["1"] = { name = "Media group", value = "" } },
  },
})
ShimSetUIRequest(function(id, request)
  if request:find("GET_PROPERTIES", 1, true) then
    local entity = id == 301 and "media_player.kitchen" or "media_player.garage"
    return "<properties><property><name>Player Type</name><value>Other</value></property>"
      .. "<property><name>Entity ID</name><value>"
      .. entity
      .. "</value></property></properties>"
  end
  return ""
end)
T.eq("Join lists only the other players that can group", GetCommandParamList("Join", "Player"), { "Kitchen Player" })
ExecuteCommand("Join", { Player = "Kitchen Player" })
T.eq("Join groups that player with this one", lastRequest(), {
  "join",
  { group_members = { "media_player.kitchen" } },
})
count = #rig.requests
ExecuteCommand("Join", { Player = "Garage Radio" })
T.eq("a player that cannot group is refused", {
  #rig.requests,
  values:getValue("Last Command Result").value,
}, { count, "Choose another HA Media Player whose player can group." })
ExecuteCommand("Unjoin", {})
T.eq("Unjoin takes this player out of its group", lastRequest(), { "unjoin", {} })
rig.send("state", "playing", { supported_features = 1 })
count = #rig.requests
ExecuteCommand("Clear Playlist", {})
ExecuteCommand("Join", { Player = "Kitchen Player" })
T.eq("a player without these actions sends nothing and says why", {
  #rig.requests,
  values:getValue("Last Command Result").value,
  values:getValue("Sound mode").value,
  values:getValue("Media group").value,
  GetCommandParamList("Sound Mode", "Mode"),
}, { count, "This player cannot group.", "", "", {} })
ShimSetUIRequest(nil)
ShimResetDevices()
media:destroy()

T.section("A failed room action tells the touch screen why")
media = adapter("ha.media-player-adapter", "media_player.fixture")
rig.send("snapshot", "paused", {
  supported_features = 1 + 2048 + 16384,
  source_list = codec.array({ "Radio" }),
})
local navigator = { NAVID = "fixture-nav", ROOMID = "fixture-room" }
local function failures()
  local found = 0
  for _, note in ipairs(rig.notes) do
    if note.command == "SEND_EVENT" and note.params.NAME == "DriverNotification" then
      found = found + 1
    end
  end
  return found
end
ReceivedFromProxy(
  5001,
  "SELECT_SOURCE",
  { PATH_TYPE = "AUDIO", MEDIA_ID = "1", NAVID = "fixture-nav", ROOMID = "fixture-room" }
)
T.eq("a room choosing the player is not a failed action", failures(), 0)
ReceivedFromProxy(5001, "SelectSource", {
  NAVID = "fixture-nav",
  ROOMID = "fixture-room",
  SEQ = "1",
  ARGS = '<args><arg name="cid">Spotify</arg></args>',
})
local notice = navigatorEvent("DriverNotification")
T.eq("an unknown source shows its reason on that Navigator", {
  notice.NAVID,
  notice.ROOMS,
  notice.EVTARGS:match("<Message>(.-)</Message>"),
}, { "fixture-nav", "fixture-room", "That source is not available on this player." })
ReceivedFromProxy(5001, "PLAY", navigator)
rig.requests[#rig.requests].promise:reject({ kind = "rejected" })
T.eq("a request Home Assistant refuses shows too", failures(), 2)
rig.send("state", "playing", {
  supported_features = 1 + 2 + 2048 + 16384,
  source_list = codec.array({ "Radio" }),
  media_duration = 200,
  media_position = 10,
})
ReceivedFromProxy(5001, "SKIP_FWD_30", navigator)
rig.requests[#rig.requests].promise:reject({ kind = "rejected" })
T.eq("so does a refused skip", failures(), 3)
ReceivedFromProxy(5001, "PLAY", navigator)
rig.requests[#rig.requests].promise:resolve({})
T.eq("an accepted one shows nothing", failures(), 3)
ExecuteCommand("Select Source", { Source = "Spotify" })
T.eq("Programming's failures stay in Last Command Result", failures(), 3)
media:destroy()

T.section("A room browses the player's library, favorites and sources and plays a choice")
media = adapter("ha.media-player-adapter", "media_player.fixture")
local BROWSE, PLAY, ENQUEUE, SOURCE = 131072, 512, 2097152, 2048
rig.send("snapshot", "idle", {
  supported_features = BROWSE + PLAY + ENQUEUE + SOURCE,
  source_list = codec.array({ "Radio", "TV" }),
  source = "TV",
})
local seq = 0
local function ask(command, args)
  seq = seq + 1
  local list = {}
  for name, value in pairs(args or {}) do
    list[#list + 1] = '<arg name="' .. name .. '">' .. XMLEncode(value) .. "</arg>"
  end
  table.sort(list)
  local handled = ReceivedFromProxy(5001, command, {
    NAVID = "nav-1",
    SEQ = tostring(seq),
    ROOMID = "12",
    ARGS = "<args>" .. table.concat(list) .. "</args>",
  })
  return handled
end
local function answer()
  local note = rig.lastNote("DATA_RECEIVED") or {}
  rig.notes = {}
  return note
end
local function folder(children)
  for i, child in ipairs(children) do
    children[i] = codec.object(child)
  end
  -- A page from the Coordinator: the rows from the start, with the folder's length.
  return { title = "Library", children = codec.array(children), children_total = #children, start = 0 }
end
local root = folder({
  { title = "Favorites", media_content_id = "fav", media_content_type = "favorites", can_expand = true },
  { title = "Radio", media_content_id = "media-source://radio", media_content_type = "app", can_expand = true },
  { title = "Song", media_content_id = "song-1", media_content_type = "music", can_play = true },
})
local before = #rig.requests
T.truthy("the touch screen asks which tabs to show", ask("GetTabs"))
T.eq("the player's library is read to look for favorites", rig.lastRequest(), {
  type = "media_player/browse_media",
  entity_id = "media_player.fixture",
})
rig.requests[#rig.requests].promise:resolve(root)
local tabs = answer()
T.eq("a player that browses and has sources shows all three tabs, for that touch screen", {
  tabs.NAVID,
  tabs.SEQ,
  select(2, tabs.DATA:gsub("<Tab>", "")),
}, { "nav-1", tostring(seq), 3 })
T.eq("in the order Browse, Favorites, Sources", { tabs.DATA:match("<Id>(%w+)</Id>.-<Id>(%w+)</Id>.-<Id>(%w+)</Id>") }, {
  "Browse",
  "Favorites",
  "Sources",
})
ask("Browse", { tabId = "Browse", start = "0", count = "50" })
local list = answer()
T.eq("the library's top level is read once and listed", {
  #rig.requests - before,
  list.DATA:match('^<List length="(%d+)">'),
  select(2, list.DATA:gsub("<item>", "")),
}, { 1, "3", 3 })
T.truthy(
  "a folder opens, and a playable item plays with queue choices",
  list.DATA:find(
    "<title>Radio</title><cid>media-source://radio</cid><ctype>app</ctype><isLink>true</isLink>"
      .. "<default_action>Open</default_action><actions_list>Open</actions_list>",
    1,
    true
  )
    and list.DATA:find(
      "<default_action>Play</default_action><actions_list>Play PlayNext AddToQueue</actions_list>",
      1,
      true
    )
)
rig.send("state", "idle", {
  supported_features = BROWSE + SOURCE,
  source_list = codec.array({ "Radio", "TV" }),
  source = "TV",
})
ask("Browse", { tabId = "Browse", start = "0", count = "50" })
T.falsy("a player that can browse but not play offers no Play", answer().DATA:find("Play", 1, true))
rig.send("state", "idle", {
  supported_features = BROWSE + PLAY + ENQUEUE + SOURCE,
  source_list = codec.array({ "Radio", "TV" }),
  source = "TV",
})
ask("Browse", { tabId = "Browse", start = "1", count = "1" })
list = answer()
T.eq("a later page comes from the kept folder", {
  #rig.requests - before,
  list.DATA:match('^<List length="(%d+)">'),
  list.DATA:match("<title>(.-)</title>"),
  select(2, list.DATA:gsub("<item>", "")),
}, { 1, "3", "Radio", 1 })
ask("OpenItem", { cid = "media-source://radio", ctype = "app" })
T.eq("opening a folder shows the list screen again", answer().DATA, "<NextScreen>BrowseScreen</NextScreen>")
ask("Browse", { tabId = "Browse", cid = "media-source://radio", ctype = "app", start = "0", count = "50" })
T.eq("the next list reads that folder", rig.lastRequest(), {
  type = "media_player/browse_media",
  entity_id = "media_player.fixture",
  media_content_id = "media-source://radio",
  media_content_type = "app",
})
rig.requests[#rig.requests].promise:reject({ kind = "too_large" })
local tooLarge = rig.lastNote("SEND_EVENT") or {}
T.eq("a folder too large to read says so", answer().ERROR, "This folder is too large to show here.")
T.eq("and shows that in the player's notice on that touch screen", {
  tooLarge.NAME,
  tooLarge.NAVID,
  tooLarge.ROOMS,
  tooLarge.EVTARGS:match("<Message>(.-)</Message>"),
}, { "DriverNotification", "nav-1", "12", "This folder is too large to show here." })
ask("Browse", { tabId = "Favorites", start = "0", count = "50" })
T.eq("the Favorites tab opens the favorites folder found at the top", {
  rig.lastRequest().media_content_id,
  rig.lastRequest().media_content_type,
}, { "fav", "favorites" })
rig.requests[#rig.requests].promise:resolve(
  folder({ { title = "Café Jazz", media_content_id = "fav-1", media_content_type = "playlist", can_play = true } })
)
T.eq("and lists them", answer().DATA:match("<title>(.-)</title>"), "Café Jazz")
ask("PlayItem", { cid = "fav-1", ctype = "playlist" })
T.eq("Play sends exactly the chosen item", rig.lastRequest().service_data, {
  media_content_id = "fav-1",
  media_content_type = "playlist",
})
T.eq(
  "and shows Now Playing without waiting for the player to start",
  answer().DATA,
  "<NextScreen>#nowplaying</NextScreen>"
)
rig.requests[#rig.requests].promise:resolve({})
ask("PlayItem", { cid = "fav-1", ctype = "playlist", enqueue = "next" })
T.eq("Play next queues it next", rig.lastRequest().service_data.enqueue, "next")
T.eq("and leaves the list open", { answer().DATA }, { "" })
rig.requests[#rig.requests].promise:resolve({})
ask("PlayItem", { cid = "fav-1", ctype = "playlist" })
rig.requests[#rig.requests].promise:reject({ kind = "rejected" })
T.truthy(
  "a play Home Assistant refuses later says why on the touch screen",
  (navigatorEvent("DriverNotification").EVTARGS:match("<Message>(.-)</Message>") or "") ~= ""
)
ask("Browse", { tabId = "Sources", start = "0", count = "50" })
list = answer()
T.eq("Sources lists the player's sources and marks the current one", {
  list.DATA:match('^<List length="(%d+)">'),
  list.DATA:match("<title>TV</title><subtitle>(%w+)</subtitle>"),
}, { "2", "Current" })
ask("SelectSource", { cid = "Radio" })
T.eq("choosing a source selects it", rig.lastRequest().service_data, { source = "Radio" })
rig.requests[#rig.requests].promise:resolve({})
T.eq("and shows Now Playing", answer().DATA, "<NextScreen>#nowplaying</NextScreen>")
ask("SelectSource", { cid = "Radio" })
local firstChoice = rig.requests[#rig.requests]
answer()
ask("SelectSource", { cid = "TV" })
firstChoice.promise:reject({ kind = "rejected" })
T.eq("a refusal of an earlier source choice shows no failure", answer().ERROR, nil)
rig.requests[#rig.requests].promise:resolve({})
T.eq("and the newer choice shows Now Playing", answer().DATA, "<NextScreen>#nowplaying</NextScreen>")
before = #rig.requests
ask("SelectSource", { cid = "Phono" })
T.eq("an unlisted source is refused without a request", { #rig.requests - before, answer().ERROR }, {
  0,
  "That source is not available on this player.",
})
local longRows = {}
for i = 1, 50 do
  longRows[i] = { title = "Row " .. i, media_content_id = "r" .. i, media_content_type = "music" }
end
ask("Browse", { tabId = "Browse", cid = "long", ctype = "app", start = "0", count = "50" })
local firstAsk = rig.requests[#rig.requests].arguments.parameters
local longPage = folder(longRows)
longPage.children_total = 120
rig.requests[#rig.requests].promise:resolve(longPage)
list = answer()
T.eq("a long folder's first page asks the Coordinator for those rows only, and says how long it is", {
  firstAsk.start,
  firstAsk.count,
  list.DATA:match('^<List length="(%d+)">'),
  select(2, list.DATA:gsub("<item>", "")),
}, { 0, 50, "120", 50 })
ask("Browse", { tabId = "Browse", cid = "long", ctype = "app", start = "50", count = "50" })
local nextAsk = rig.requests[#rig.requests].arguments.parameters
T.eq("scrolling asks for the next rows", { nextAsk.start, nextAsk.count }, { 50, 50 })
local more = {}
for i = 51, 100 do
  more[#more + 1] = { title = "Row " .. i, media_content_id = "r" .. i, media_content_type = "music" }
end
local nextPage = folder(more)
nextPage.children_total, nextPage.start = 120, 50
rig.requests[#rig.requests].promise:resolve(nextPage)
T.eq("and lists them", answer().DATA:match("<title>(.-)</title>"), "Row 51")
before = #rig.requests
ask("Browse", { tabId = "Browse", cid = "long", ctype = "app", start = "40", count = "50" })
T.eq("rows the touch screen already has come without asking", {
  #rig.requests - before,
  answer().DATA:match("<title>(.-)</title>"),
}, { 0, "Row 41" })
ask("Browse", { tabId = "Browse", cid = "long", ctype = "app", start = "90", count = "50" })
local overlap = rig.requests[#rig.requests].arguments.parameters
T.eq("and only the missing rows are asked for, up to the folder's end", {
  #rig.requests - before,
  overlap.start,
  overlap.count,
}, { 1, 100, 20 })
local LOCAL_ID, LATER_ID = string.rep("a", 32), string.rep("b", 32)
local THUMB = "controller://driver/HA.Coordinator/thumb-1-local.png"
ask("Browse", { tabId = "Browse", cid = "stations", ctype = "app", start = "0", count = "2" })
rig.requests[#rig.requests].promise:resolve(folder({
  { title = "Public", media_content_id = "s1", media_content_type = "music", image = "https://img.example/s1.png" },
  { title = "Local", media_content_id = "s2", media_content_type = "music", image_id = LOCAL_ID },
  { title = "Later", media_content_id = "s3", media_content_type = "music", image_id = LATER_ID },
}))
local asked = rig.lastRequest()
T.eq("a page asks the Coordinator only for its own rows' Home Assistant pictures", {
  asked.read,
  asked.parameters.ids[1],
  #asked.parameters.ids,
}, { "thumbnails", LOCAL_ID, 1 })
rig.requests[#rig.requests].promise:resolve({ [LOCAL_ID] = THUMB })
list = answer()
T.eq("a public picture shows as it is, and Home Assistant's through the controller", {
  list.DATA:match('<title>Public</title><image_list width="512" height="512">(.-)</image_list>'),
  list.DATA:match("<title>Local</title><image_list[^>]*>(.-)</image_list>"),
}, { "https://img.example/s1.png", THUMB })
before = #rig.requests
ask("Browse", { tabId = "Browse", cid = "stations", ctype = "app", start = "0", count = "2" })
T.eq("a picture already given is not asked for again", {
  #rig.requests - before,
  answer().DATA:match("<title>Local</title><image_list[^>]*>(.-)</image_list>"),
}, { 0, THUMB })
ask("Browse", { tabId = "Browse", cid = "stations", ctype = "app", start = "2", count = "2" })
rig.requests[#rig.requests].promise:reject({ kind = "timeout" })
list = answer()
T.eq("a picture that cannot be read leaves the row without one", {
  list.DATA:match("<title>(.-)</title>"),
  list.DATA:find("<image_list", 1, true),
  list.ERROR,
}, { "Later", nil, nil })
before = #rig.requests
ask("Browse", { tabId = "Browse", cid = "stations", ctype = "app", start = "2", count = "2" })
T.eq("that picture is asked for again when its row next shows", {
  #rig.requests - before,
  rig.lastRequest().read,
}, { 1, "thumbnails" })
rig.requests[#rig.requests].promise:resolve({ [LATER_ID] = THUMB })
T.eq("and shows once read", answer().DATA:match("<title>Later</title><image_list[^>]*>(.-)</image_list>"), THUMB)
local stationClock = 1796242504500
ShimSetClock(function()
  return stationClock
end)
-- The picture Now Playing last got; a touch screen's reply clears the notes.
local lastShown = ""
local function shownImage()
  local info = rig.lastNote("UPDATE_MEDIA_INFO")
  if info then
    lastShown = info.IMAGEURL ~= "" and C4:Base64Decode(info.IMAGEURL) or ""
  end
  return lastShown
end
local stationAttrs =
  { supported_features = BROWSE + PLAY + ENQUEUE + SOURCE, source_list = codec.array({ "Radio", "TV" }) }
local function playingItem(item, artwork)
  local attrs = {}
  for key, value in pairs(stationAttrs) do
    attrs[key] = value
  end
  attrs.media_content_id, attrs.entity_picture = item, artwork
  rig.send("state", "playing", attrs)
end
playingItem("station-a")
ask("Browse", { tabId = "Browse", cid = "stations", ctype = "app", start = "0", count = "2" })
answer()
ask("PlayItem", { cid = "s1", ctype = "music" })
T.eq("a station played from Browse shows its logo in Now Playing at once", shownImage(), "https://img.example/s1.png")
answer()
rig.requests[#rig.requests].promise:reject({ kind = "rejected" })
T.eq("and takes it back if Home Assistant refuses", shownImage(), PLAYER_ICON)
ask("PlayItem", { cid = "s2", ctype = "music" })
answer()
local earlier = rig.requests[#rig.requests]
ask("PlayItem", { cid = "s1", ctype = "music" })
shownImage()
answer()
rig.requests[#rig.requests].promise:resolve({})
earlier.promise:reject({ kind = "rejected" })
T.eq("a refusal of an earlier choice leaves the newer one's picture", shownImage(), "https://img.example/s1.png")
T.eq("and says nothing", rig.lastNote("SEND_EVENT"), nil)
T.eq("an accepted play keeps it", shownImage(), "https://img.example/s1.png")
playingItem("station-b")
T.eq("and keeps it once the player starts that station", shownImage(), "https://img.example/s1.png")
rig.artwork = function(_, picture)
  return picture and "controller://driver/HA.Coordinator/artwork-1.jpg" or nil
end
playingItem("station-b", "/api/media_player_proxy/media_player.fixture?token=0a1b")
T.eq("the player's own picture comes first", shownImage(), "controller://driver/HA.Coordinator/artwork-1.jpg")
rig.artwork = nil
playingItem("station-b")
T.eq("and the logo returns without it", shownImage(), "https://img.example/s1.png")
playingItem("station-c")
T.eq("another item playing drops the logo", shownImage(), PLAYER_ICON)
playingItem("station-b")
T.eq("for good", shownImage(), PLAYER_ICON)
ask("PlayItem", { cid = "s1", ctype = "music" })
shownImage()
answer()
rig.requests[#rig.requests].promise:resolve({})
T.eq("playing the station already playing shows its logo", shownImage(), "https://img.example/s1.png")
stationClock = stationClock + 15001
playingItem("station-b")
T.eq("and keeps it while that station plays", shownImage(), "https://img.example/s1.png")
playingItem("station-d")
T.eq("a later change is something else playing, so the logo goes", shownImage(), PLAYER_ICON)
ShimSetClock(nil)
playingItem(nil)
ask("PlayItem", { cid = "s1", ctype = "music" })
T.eq("a player that reports no item yet shows the logo at once too", shownImage(), "https://img.example/s1.png")
answer()
rig.requests[#rig.requests].promise:resolve({})
ask("PlayItem", { cid = "s1", ctype = "music" })
answer()
local refused = rig.requests[#rig.requests]
local sentBefore = #rig.requests
ask("SelectSource", { cid = "Radio" })
T.eq("another command goes to the player meanwhile", #rig.requests - sentBefore, 1)
rig.requests[#rig.requests].promise:resolve({})
T.eq("its own choice still shows Now Playing", answer().DATA, "<NextScreen>#nowplaying</NextScreen>")
refused.promise:reject({ kind = "rejected" })
T.truthy("and a refused play still says why", rig.lastNote("SEND_EVENT"))
rig.notes = {}
do
  local many = {}
  for i = 1, 70 do
    many[i] = {
      title = "Local " .. i,
      media_content_id = "l" .. i,
      media_content_type = "music",
      image_id = string.format("%032x", i),
    }
  end
  local thumbAsks = #rig.requests
  ask("Browse", { tabId = "Browse", cid = "pictured", ctype = "app", start = "0", count = "70" })
  rig.requests[#rig.requests].promise:resolve(folder(many))
  T.eq("a page with more pictures than one read takes asks in reads the Coordinator accepts", {
    #rig.requests - thumbAsks - 1,
    #rig.requests[#rig.requests - 1].arguments.parameters.ids,
    #rig.requests[#rig.requests].arguments.parameters.ids,
  }, { 2, 64, 6 })
  rig.requests[#rig.requests - 1].promise:resolve({})
  rig.requests[#rig.requests].promise:resolve({ [string.format("%032x", 70)] = THUMB })
  T.contains("and the page shows once both answer", answer().DATA, THUMB)
end
before = #rig.requests
rig.send("state", "idle", { supported_features = PLAY })
ask("GetTabs")
T.eq("a player that neither browses nor has sources shows no tabs, without a read", {
  #rig.requests - before,
  answer().DATA,
}, { 0, "<Tabs></Tabs>" })
ask("Browse", { tabId = "Browse" })
T.eq("and its list refuses", answer().ERROR, "This player cannot browse its media.")
ask("Search", { search = "Beatles", search_filter = "all" })
T.eq("nor can it search", answer().ERROR, "This player cannot search its media.")
media:destroy()
media = adapter("ha.media-player-adapter", "media_player.fixture")
ask("PlayItem", { cid = "s1", ctype = "music" })
T.eq(
  "a player Home Assistant has not reported says it is not connected",
  answer().ERROR,
  "Home Assistant is not connected."
)
media:destroy()

T.section("A room searches a player that can search and opens or plays a result")
media = adapter("ha.media-player-adapter", "media_player.fixture")
local SEARCH = 4194304
rig.send("snapshot", "idle", { supported_features = BROWSE + PLAY + SEARCH })
before = #rig.requests
ask("Search", { search_filter = "all", start = "0", count = "50" })
T.eq("the results screen opens empty until something is typed, without a read", {
  #rig.requests - before,
  answer().DATA,
}, { 0, '<List length="0"></List>' })
ask("Search", { search = "  The Beatles\n", search_filter = "albums", start = "0", count = "50" })
T.eq("a search asks Home Assistant with the trimmed words and the filter's class", rig.lastRequest(), {
  type = "media_player/search_media",
  entity_id = "media_player.fixture",
  search_query = "The Beatles",
  media_filter_classes = { "album" },
})
rig.requests[#rig.requests].promise:resolve({
  children = codec.array({
    codec.object({
      title = "Abbey Road",
      media_content_id = "album/1",
      media_content_type = "album",
      can_expand = true,
      can_play = true,
    }),
    codec.object({
      title = "Help!",
      media_content_id = "album/2",
      media_content_type = "album",
      can_expand = true,
      can_play = true,
    }),
  }),
  children_total = 2,
  start = 0,
})
list = answer()
T.eq("the results are listed like a folder", {
  list.DATA:match('^<List length="(%d+)">'),
  list.DATA:match("<title>(.-)</title>"),
  list.DATA:match("<default_action>(.-)</default_action>"),
}, { "2", "Abbey Road", "Open" })
before = #rig.requests
ask("Search", { search = "The Beatles", search_filter = "albums", start = "1", count = "1" })
T.eq("a later page of the results comes from those kept", {
  #rig.requests - before,
  answer().DATA:match("<title>(.-)</title>"),
}, { 0, "Help!" })
ask("Search", { search = "Beatles", search_filter = "all", start = "0", count = "50" })
T.eq("All narrows to no class", rig.lastRequest().media_filter_classes, nil)
ask("GetSearchHistory", { filter = "all" })
T.eq(
  "opening search offers the recent searches, newest first, each once",
  answer().DATA,
  "<List><item><name>Beatles</name></item><item><name>The Beatles</name></item></List>"
)
rig.requests[#rig.requests].promise:reject({ kind = "timeout" })
T.eq("a search that fails says why", answer().ERROR, "Home Assistant did not answer. Try again.")
media:destroy()

T.section("Now Playing lists a Music Assistant queue, and a room plays an item from it")
do
  local dataReads = require("ha.data-reads")
  local directory = arg[0]:match("^(.*[/])") or ""
  -- A Music Assistant queue as Home Assistant 2026.12 returned it in the lab.
  local recorded = codec.decode(assert(io.open(directory .. "fixtures/music-assistant-get-queue.json")):read("*a"))
  local function fromCoordinator(reply, parameters)
    local copy = codec.decode(codec.encode(reply))
    copy.response = codec.object({ ["media_player.fixture"] = copy.response["media_player.lab_speaker"] })
    local read = dataReads.build(
      "media_player.fixture",
      codec.object({ read = "get_queue", parameters = codec.object(parameters or {}) })
    )
    return codec.decode(codec.encode(read.result(copy, {})))
  end
  local function queueEvent()
    return navigatorEvent("QueueChanged").EVTARGS or ""
  end
  local function titles(list)
    local found = {}
    for title in list:gmatch("<title>(.-)</title>") do
      found[#found + 1] = title
    end
    return table.concat(found, ", ")
  end

  media = adapter("ha.media-player-adapter", "media_player.fixture")
  local playing = {
    supported_features = PLAY,
    media_title = "Morning",
    media_artist = "Lab Quartet",
    media_duration = 40,
  }
  before = #rig.requests
  rig.send("snapshot", "playing", playing)
  T.eq("a player without a Music Assistant queue reads none", #rig.requests - before, 0)
  T.eq("and its queue is what it plays", titles(queueEvent()), "Now playing, Morning")
  T.contains("marked as playing", queueEvent(), "<NowPlayingIndex>1</NowPlayingIndex>")
  T.eq("which cannot be chosen", queueEvent():find("default_action", 1, true), nil)
  local long = {}
  for key, value in pairs(playing) do
    long[key] = value
  end
  long.media_duration = 3725
  rig.send("state", "playing", long)
  T.contains("an item over an hour long shows hours", queueEvent(), "<duration>1:02:05</duration>")
  media:destroy()

  media = adapter("ha.media-player-adapter", "media_player.fixture")
  local queued = {}
  for key, value in pairs(playing) do
    queued[key] = value
  end
  queued.active_queue = "02:00:00:c4:1a:b1"
  rig.send("snapshot", "playing", queued)
  T.eq("a Music Assistant player's queue is read with its upcoming items", rig.lastRequest().service_data, {
    limit = 51,
    offset = 0,
  })
  local asked = rig.lastRequest().service_data
  rig.requests[#rig.requests].promise:resolve(fromCoordinator(recorded, asked))
  local list = queueEvent()
  T.eq(
    "Now Playing lists the playing item, then what plays next",
    titles(list),
    "Now playing, Morning, Up next, Open Road, Harbor, Last Call"
  )
  T.contains("with the playing item marked", list, "<NowPlayingIndex>1</NowPlayingIndex>")
  T.truthy("each with its artists and length", list:find("<subtitle>Lab Quartet</subtitle>.-<duration>0:40</duration>"))
  local rows, pictured = 0, 0
  for item in list:gmatch("<item>(.-)</item>") do
    rows = rows + 1
    pictured = pictured + (item:find("<image_list", 1, true) and 1 or 0)
  end
  T.eq("and every row a picture, as the SDK's queue has", pictured, rows)
  T.truthy(
    "the player's icon where an item has none",
    list:find("controller://driver/HA.Media.Player/icons/device/experience_300.png", 1, true)
  )
  T.contains("a public picture shows as it is", list, "imageproxy?path=cover.jpg&amp;size=256")
  T.truthy(
    "an upcoming item plays when chosen",
    list:find("<qid>b779381cd7734c2fa1e63dfdcfe9fba7</qid><default_action>PlayQueueItem</default_action>", 1, true)
  )

  before = #rig.requests
  rig.send("state", "playing", queued)
  T.eq("an unchanged item reads nothing more", #rig.requests - before, 0)
  ReceivedFromProxy(5001, "GetQueue", { NAVID = "nav-1", ROOMID = "12" })
  T.eq("a room opening Now Playing reads it again", rig.lastRequest().service, "get_queue")
  rig.requests[#rig.requests].promise:resolve(fromCoordinator(recorded, asked))

  local moved = codec.decode(codec.encode(recorded))
  local reply = moved.response["media_player.lab_speaker"]
  reply.current_index, reply.current_item = 2, reply.queue_items[3]
  -- A stream's title can carry control characters, which a list cannot show.
  reply.queue_items[4].media_item.name = "Last\27Call"
  queued.media_title = "Harbor"
  rig.send("state", "playing", queued)
  rig.requests[#rig.requests].promise:resolve(fromCoordinator(moved, asked))
  T.eq("a new item shows what is left to play", titles(queueEvent()), "Now playing, Harbor, Up next, Last Call")

  ask("PlayQueueItem", { qid = "b779381cd7734c2fa1e63dfdcfe9fba7" })
  T.eq("choosing an item plays it from the queue", rig.lastRequest().service, "play_queue_item")
  T.eq("by its ID", rig.lastRequest().service_data, { queue_item_id = "b779381cd7734c2fa1e63dfdcfe9fba7" })
  rig.requests[#rig.requests].promise:resolve({ played = true })
  T.eq("the room's choice is answered", answer().ERROR, nil)
  T.eq("and the queue is read again", rig.lastRequest().service, "get_queue")
  rig.requests[#rig.requests].promise:resolve(fromCoordinator(recorded, asked))

  ask("PlayQueueItem", { qid = "b779381cd7734c2fa1e63dfdcfe9fba7" })
  rig.requests[#rig.requests].promise:reject({ kind = "not_found" })
  T.eq(
    "a Home Assistant without play_queue_item says what it needs",
    answer().ERROR,
    "Choosing an item in the queue needs Home Assistant 2027.1 or later."
  )
  media:destroy()

  media = adapter("ha.media-player-adapter", "media_player.fixture")
  rig.send("snapshot", "playing", queued)
  rig.requests[#rig.requests].promise:reject({ kind = "unsupported" })
  T.eq("before Home Assistant 2026.12 the queue is read without items", rig.lastRequest().service_data, nil)
  local older = codec.decode(codec.encode(recorded))
  older.response["media_player.lab_speaker"].queue_items = nil
  rig.requests[#rig.requests].promise:resolve(fromCoordinator(older))
  T.eq("and shows the playing and next items", titles(queueEvent()), "Now playing, Morning, Up next, Open Road")
  queued.media_title = "Open Road"
  rig.send("state", "playing", queued)
  T.eq("and keeps reading it that way", rig.lastRequest().service_data, nil)
  rig.requests[#rig.requests].promise:reject({ kind = "timeout" })
  T.eq("a queue that cannot be read shows what plays", titles(queueEvent()), "Now playing, Open Road")
  media:destroy()

  media = adapter("ha.media-player-adapter", "media_player.fixture")
  rig.send("snapshot", "playing", queued)
  local long = codec.decode(codec.encode(recorded))
  local longReply = long.response["media_player.lab_speaker"]
  local items = {}
  for i = 1, 51 do
    local item = codec.decode(codec.encode(longReply.queue_items[2]))
    item.queue_item_id = string.format("%032x", i)
    items[i] = item
  end
  longReply.queue_items, longReply.items = codec.array(items), 120
  longReply.current_index, longReply.current_item = 30, items[31]
  rig.requests[#rig.requests].promise:resolve(fromCoordinator(long, asked))
  T.eq(
    "a long queue played well into the items read is read again from the playing item",
    rig.lastRequest().service_data,
    {
      limit = 51,
      offset = 30,
    }
  )
  media:destroy()

  media = adapter("ha.media-player-adapter", "media_player.fixture")
  rig.send("snapshot", "playing", queued)
  local pendingRead = rig.requests[#rig.requests]
  local leaving = {}
  for key, value in pairs(queued) do
    leaving[key] = value
  end
  leaving.active_queue = nil
  rig.send("state", "playing", leaving)
  pendingRead.promise:resolve(fromCoordinator(recorded, asked))
  T.eq(
    "a queue read that answers after the player left that queue is dropped",
    titles(queueEvent()),
    "Now playing, Open Road"
  )
  media:destroy()
end

T.section("The Coordinator keeps only what the lists use from a browse reply")
local dataReads = require("ha.data-reads")
local browseRead = dataReads.build("media_player.fixture", codec.object({ read = "browse_media" }))
local function browsed(reply, context, read)
  read = read or browseRead
  return read.slice(read.keep(reply), context)
end
T.eq(
  "a browse reply is trimmed to the listed fields",
  browsed(codec.object({
    title = "Top",
    can_search = false,
    children_media_class = "app",
    thumbnail = codec.null,
    children = codec.array({
      codec.object({
        title = "A",
        media_content_id = "a",
        media_content_type = "app",
        can_expand = true,
        search_media_classes = codec.null,
      }),
    }),
  })),
  {
    title = "Top",
    children = { { title = "A", media_content_id = "a", media_content_type = "app", can_expand = true } },
    children_total = 1,
    start = 0,
  }
)
local rows = {}
for i = 1, 450 do
  rows[i] = codec.object({ title = "Station " .. i, media_content_id = "s" .. i, media_content_type = "music" })
end
local paged = dataReads.build(
  "media_player.fixture",
  codec.object({ read = "browse_media", parameters = codec.object({ start = 200, count = 50 }) })
)
local slice = browsed(codec.object({ title = "Germany", children = codec.array(rows) }), {}, paged)
T.eq("a page holds only the rows asked for, with the folder's length", {
  #slice.children,
  slice.children[1].title,
  slice.children[50].title,
  slice.children_total,
  slice.start,
}, { 50, "Station 201", "Station 250", 450, 200 })
T.truthy("the first page is read fresh, a later one from the kept folder", browseRead.fresh and not paged.fresh)
T.eq("the same folder has the same key whatever the page", paged.key, browseRead.key)
for _, refused in ipairs({ { count = 201 }, { start = -1 }, { start = 1.5 }, { count = "50" } }) do
  T.eq(
    "a page outside the limits is refused",
    dataReads.build("media_player.fixture", codec.object({ read = "browse_media", parameters = codec.object(refused) })),
    nil
  )
end
local function searchRead(parameters)
  return dataReads.build(
    "media_player.fixture",
    codec.object({ read = "search_media", parameters = codec.object(parameters) })
  )
end
local searching = searchRead({ search_query = "Beatles", media_filter_classes = codec.array({ "track" }) })
T.eq("a search asks Home Assistant to search this player", searching.rpc, {
  type = "media_player/search_media",
  entity_id = "media_player.fixture",
  search_query = "Beatles",
  media_filter_classes = { "track" },
})
local found = browsed(
  codec.object({
    result = codec.array({
      codec.object({ title = "Yesterday", media_content_id = "track/1", media_content_type = "track", can_play = true }),
    }),
  }),
  {},
  searching
)
T.eq("its results are kept and paged like a folder", {
  #found.children,
  found.children[1].title,
  found.children_total,
}, { 1, "Yesterday", 1 })
T.truthy(
  "a search is kept apart from a folder and from the same words in another filter",
  searching.key ~= browseRead.key and searching.key ~= searchRead({ search_query = "Beatles" }).key
)
for _, refused in ipairs({
  {},
  { search_query = "" },
  { search_query = string.rep("a", 257) },
  { search_query = "a", media_filter_classes = codec.array({ "movie" }) },
  { search_query = "a", media_filter_classes = codec.array({ "track", "album" }) },
  { search_query = "a", media_content_id = "x" },
}) do
  T.eq("a search outside the limits is refused", searchRead(refused), nil)
end
local kept = dataReads.folders()
local big = { children = {} }
for i = 1, 30000 do
  big.children[i] = {}
end
kept.put("a", big)
kept.put("b", big)
T.eq("kept folders stay within the row limit, dropping the oldest", { kept.get("a"), kept.get("b") == big }, {
  nil,
  true,
})
kept.put("c", { children = {} })
for i = 1, 8 do
  kept.put("f" .. i, { children = {} })
end
T.eq("and within the folder limit", { kept.get("b"), kept.get("f8") ~= nil }, { nil, true })
kept.put("huge", { children = setmetatable({}, {
  __len = function()
    return 60000
  end,
}) })
T.truthy("the newest folder is kept even when it alone is over the limit", kept.get("huge") ~= nil)

local images = {}
local context = {
  origin = "https://ha.example:8123",
  images = {
    register = function(_, entity, path)
      images[#images + 1] = { entity, path }
      return "id-" .. #images
    end,
  },
}
local function shownAs(thumbnail)
  local item = browsed(
    codec.object({ children = codec.array({ codec.object({ title = "T", thumbnail = thumbnail }) }) }),
    context
  ).children[1]
  return { item.image, item.image_id }
end
T.eq("a public picture is passed on as it is", shownAs("https://cdn.example/a.png?w=300"), {
  "https://cdn.example/a.png?w=300",
})
T.eq("Home Assistant's own path becomes an ID", shownAs("/api/brands/integration/radio_browser/logo.png"), {
  nil,
  "id-1",
})
T.eq("as does an address on Home Assistant itself", shownAs("https://HA.example:8123/api/media_player_proxy/x"), {
  nil,
  "id-2",
})
T.eq("the ID is registered for this player's path only", images[2], {
  "media_player.fixture",
  "/api/media_player_proxy/x",
})
for _, private in ipairs({
  "https://cdn.example/a.png?token=0a1b",
  "https://cdn.example/a.png?X-Amz-Signature=abc",
  "https://cdn.example/a.png?%74oken=abc",
  "https://user:pass@cdn.example/a.png",
  "file:///etc/passwd",
  "//cdn.example/a.png",
  "https://cdn.example/a b.png",
}) do
  T.eq("a picture address that is private or not a web address is not shown: " .. private, shownAs(private), {})
end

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
  {
    "media_player.fixture",
    "play_media",
    { media_content_id = "x", media_content_type = "music", enqueue = "later" },
  },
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
T.section("A device first reported unavailable says so until the connection drops")
local unavailableLock = adapter("ha.lock-adapter", "lock.first_unavailable")
rig.send("snapshot", "unavailable")
local function declined()
  ReceivedFromProxy(5001, "LOCK")
  return rig.results[#rig.results]
end
T.eq("a command before any usable state is declined as unavailable", declined(), "unavailable")
local ready = { entity_id = "lock.first_unavailable", transport = true, subscription = true, snapshot = true }
unavailableLock:message("readiness", ready)
T.eq("the readiness that follows keeps that reason", declined(), "unavailable")
unavailableLock:message("readiness", { entity_id = "lock.first_unavailable", transport = false })
T.eq("losing the connection says disconnected", declined(), "disconnected")
unavailableLock:destroy()
T.section("Lock reads: history comes back newest first, with who changed the lock, including code users")
do
  local reads = require("ha.data-reads")
  local function build(name, parameters, entity)
    return reads.build(entity or "lock.fixture", codec.object({ read = name, parameters = codec.object(parameters) }))
  end
  T.eq("a lock read is only for a lock", build("lock_history", { since = 0 }, "light.fixture"), nil)
  local deferred = require("deferred")
  -- Runs the History read against canned Home Assistant replies by request
  -- type; a missing reply fails that request (`first` as not_found).
  local function fetch(replies, since)
    local asked = {}
    local function answer(request)
      asked[#asked + 1] = request
      local reply, result = replies[request.type], deferred.new()
      if reply ~= nil then
        result:resolve(reply)
      else
        result:reject({ kind = request.type:find("subscribe", 1, true) and "not_found" or "rejected" })
      end
      return result
    end
    local got
    build("lock_history", { since = since or 0 }).fetch({ first = answer, call = answer }):next(function(value)
      got = value
    end, function(failure)
      got = { failed = failure }
    end)
    return got, asked
  end
  local function lockRows(rows)
    return codec.object({ ["lock.fixture"] = codec.array(rows) })
  end
  local got, asked = fetch({
    ["history/history_during_period"] = lockRows({
      codec.object({ s = "locked", a = codec.object({ changed_by = "Keypad 1" }), lu = 100.5 }),
      codec.object({ s = "unlocked", a = codec.object({}), lu = 210, lc = 200 }),
      codec.object({ s = "", lu = 300 }),
    }),
  })
  local request = asked[#asked]
  T.eq("without Lock Code Manager, history asks only for this lock's changes with who made them", {
    request.type,
    request.start_time,
    request.entity_ids,
    request.no_attributes,
    request.include_start_time_state,
  }, { "history/history_during_period", "1970-01-01T00:00:00Z", { "lock.fixture" }, false, false })
  T.eq(
    "history is newest first, uses the change time and keeps who changed it",
    got.changes,
    { { state = "unlocked", at = 200 }, { state = "locked", at = 100, by = "Keypad 1" } }
  )
  T.eq(
    "a reply without the lock has no changes",
    fetch({ ["history/history_during_period"] = codec.object({}) }).changes,
    {}
  )
  T.eq("a failed history read fails the read", fetch({}).failed.kind, "rejected")
  -- Recorded from a Schlage lock: an hourly refresh resets changed_by to
  -- "unknown" without a new change.
  T.eq(
    "a refresh without a change is the same change, keeping its time and source",
    fetch({
      ["history/history_during_period"] = lockRows({
        codec.object({ s = "unlocked", a = codec.object({ changed_by = "thumbturn" }), lu = 1000 }),
        codec.object({ s = "locked", a = codec.object({ changed_by = "thumbturn" }), lu = 1200 }),
        codec.object({ s = "locked", a = codec.object({ changed_by = "unknown" }), lu = 4800, lc = 1200 }),
      }),
    }).changes,
    {
      { state = "locked", at = 1200, by = "Thumbturn" },
      { state = "unlocked", at = 1000, by = "Thumbturn" },
    }
  )

  -- Managed by Lock Code Manager: its users' code uses, as Home Assistant
  -- records them on each slot's event entity (shape recorded on 9.0.0).
  local function used(name, operation, target, at)
    return codec.object({
      s = "2026-12-03T07:34:18.758+00:00",
      a = codec.object({ event_type = "pin", name = name, operation = operation, target = target, source = target }),
      lu = at,
    })
  end
  local recorded = fixtures.lockCodeManager("lock.fixture")
  local entryId = recorded.entry_data.config_entry.entry_id
  local slots = recorded.lock_codes_lcm_front_door
  got, asked = fetch({
    ["lock_code_manager/subscribe_lock_codes"] = slots,
    ["search/related"] = codec.object({
      entity = codec.array({
        "text.doors_alice_pin",
        "event.doors_alice_credential_used",
        "event.doors_bob_credential_used",
      }),
    }),
    ["history/history_during_period"] = codec.object({
      ["lock.fixture"] = codec.array({
        codec.object({ s = "locked", a = codec.object({}), lu = 1000 }),
        codec.object({ s = "unlocked", a = codec.object({ changed_by = "keypad" }), lu = 1105 }),
        codec.object({ s = "locked", a = codec.object({}), lu = 1110 }),
        codec.object({ s = "unlocked", a = codec.object({}), lu = 1199 }),
        codec.object({ s = "locked", a = codec.object({}), lu = 1300 }),
        codec.object({ s = "unlocked", a = codec.object({}), lu = 1500 }),
      }),
      ["event.doors_alice_credential_used"] = codec.array({
        codec.object({ s = "unknown", a = codec.object({ name = "Alice" }), lu = 900 }),
        used("Alice", "unlock", "lock.fixture", 1100),
        used("Alice", "unknown", "lock.fixture", 1200),
        used("Alice", "unlock", "lock.other", 1499),
      }),
      ["event.doors_bob_credential_used"] = codec.array({ used("Bob", "lock", "lock.fixture", 1290) }),
    }),
  })
  T.eq("the read finds the entry's code-use entities from the lock's own slots", {
    asked[1].type,
    asked[1].lock_entity_id,
    asked[2].type,
    asked[2].item_id,
  }, { "lock_code_manager/subscribe_lock_codes", "lock.fixture", "search/related", entryId })
  T.eq(
    "and reads their history with the lock's",
    asked[#asked].entity_ids,
    { "lock.fixture", "event.doors_alice_credential_used", "event.doors_bob_credential_used" }
  )
  T.eq("each change is named by the code use that made it, once, on this lock only", got.changes, {
    { state = "unlocked", at = 1500 },
    { state = "locked", at = 1300, by = "Bob" },
    { state = "unlocked", at = 1199, by = "Alice" },
    { state = "locked", at = 1110 },
    { state = "unlocked", at = 1105, by = "Alice" },
    { state = "locked", at = 1000 },
  })
  got, asked = fetch({
    ["lock_code_manager/subscribe_lock_codes"] = slots,
    ["history/history_during_period"] = lockRows({ codec.object({ s = "locked", a = codec.object({}), lu = 1000 }) }),
  })
  T.eq(
    "if Lock Code Manager's entities cannot be found, History still lists the lock's changes",
    { asked[#asked].entity_ids, got.changes },
    { { "lock.fixture" }, { { state = "locked", at = 1000 } } }
  )
  got, asked = fetch({
    ["lock_code_manager/subscribe_lock_codes"] = codec.object({
      lock_entity_id = "lock.fixture",
      slots = codec.array({}),
    }),
    ["config_entries/get"] = codec.array({ recorded.entry_data.config_entry }),
    ["lock_code_manager/get_config_entry_data"] = recorded.entry_data,
    ["search/related"] = codec.object({ entity = codec.array({ "event.doors_alice_credential_used" }) }),
    ["history/history_during_period"] = lockRows({ codec.object({ s = "locked", a = codec.object({}), lu = 1000 }) }),
  })
  T.eq(
    "a lock with no users left still finds its entry's code-use entities",
    asked[#asked].entity_ids,
    { "lock.fixture", "event.doors_alice_credential_used" }
  )
  T.eq("a code use counts from 2 seconds before a change to 15 after, in its direction", {
    lockSources.codeUseMade("unlock", 100, "unlocked", 98),
    lockSources.codeUseMade("unlock", 100, "unlocked", 97),
    lockSources.codeUseMade("unlock", 100, "unlocked", 115),
    lockSources.codeUseMade("unlock", 100, "unlocked", 116),
    lockSources.codeUseMade("unlock", 100, "locked", 101),
    lockSources.codeUseMade("lock", 100, "locked", 101),
    lockSources.codeUseMade("unknown", 100, "locked", 101),
  }, { true, false, true, false, false, true, true })
  T.eq("a code use is the change it made only once the lock settles", {
    lockSources.codeUseMade("lock", 100, "locking", 101),
    lockSources.codeUseMade("unknown", 100, "unlocking", 101),
    lockSources.codeUseMade("unknown", 100, "jammed", 101),
    lockSources.codeUseMade("unlock", 100, "open", 101),
  }, { false, false, false, true })
  local codeUses = lockSources.tracker()
  local trailed = codeUses.source("unlocked", 100)
  codeUses.used("Alice", "unlock", 101)
  codeUses.used("Bob", "unknown", 104)
  T.eq(
    "a code use that trails its change is spent on it, and the next use names the next change",
    { trailed, codeUses.source("locked", 106) },
    { nil, "Bob" }
  )
  local lockCodes = require("ha.lock-code-manager")
  T.eq("the Coordinator refuses a new user without a PIN, whatever the Lock sends", {
    lockCodes.validChange({ action = "add", name = "Carol" }),
    lockCodes.validChange({ action = "add", name = "Carol", pin = "8642" }),
  }, { false, true })
  T.eq("a refusal naming a link or token is not shown", {
    lockCodes.reason({ message = "See https://example.invalid/help" }),
    lockCodes.reason({ message = "Failed at /api/x?token=abc" }),
    lockCodes.reason({ message = "PIN 2468 is too short" }, "2468"),
  }, { "Home Assistant refused the change.", "Home Assistant refused the change.", "PIN **** is too short" })
  local target, notice = lockCodes.used(codec.object({
    data = codec.object({ name = "Alice", target = "lock.fixture", operation = "open", credential_type = "pin" }),
  }))
  T.eq("a code use names its lock and user, and an operation it does not know as unknown", {
    target,
    notice.user,
    notice.operation,
    notice.credential_type,
  }, { "lock.fixture", "Alice", "unknown" })
  T.eq(
    "a name that is not safe text names no one",
    lockCodes.used(codec.object({ data = codec.object({ name = "Ali\nce", target = "lock.fixture" }) })),
    nil
  )
  T.eq(
    "a code use with no name is not one",
    lockCodes.used(codec.object({ data = codec.object({ target = "lock.fixture" }) })),
    nil
  )
  T.eq("who changed a lock reads as a name, and Schlage's unknown as no one", {
    lockSources.changedBy("thumbturn"),
    lockSources.changedBy("apple nfc device"),
    lockSources.changedBy("unknown"),
    lockSources.changedBy(" "),
    lockSources.changedBy(7),
  }, { "Thumbturn", "Apple nfc device" })
  T.eq("who changed a lock is not shown when it is a link or carries a token", {
    lockSources.changedBy("https://example.invalid/hook"),
    lockSources.changedBy("api?token=abc"),
    lockSources.changedBy("Front\ndoor"),
  }, {})
end

-- Moves os.time to a clock the test sets; returns the clock's setter and the
-- function that restores the real time.
local function fakeClock()
  local realTime, clock = os.time, os.time()
  os.time = function(date)
    return date and realTime(date) or clock
  end
  return function(seconds)
    clock = clock + seconds
  end, function()
    os.time = realTime
  end
end

T.section("Manage Lock lists History from Home Assistant, and answers Users and Settings empty")
lock = adapter("ha.lock-adapter", "lock.fixture")
rig.send("snapshot", "locked")
local function command(name, params)
  return ReceivedFromProxy(5001, name, params)
end
local function askedFor(name)
  for _, request in ipairs(rig.requests) do
    if request.rpc and request.rpc.read == name then
      return true
    end
  end
  return false
end
T.eq("History asks Home Assistant nothing until Manage Lock opens", askedFor("lock_history"), false)
command("REQUEST_USERS")
T.eq("Users ends its wait with no users", rig.lastNote("USERS"), "<lock_users></lock_users>")
local _, restoreTime = fakeClock()
command("REQUEST_HISTORY")
T.eq(
  "History asks the Coordinator for the last week",
  { rig.lastRequest().read, os.time() - rig.lastRequest().parameters.since },
  { "lock_history", 7 * 86400 }
)
restoreTime()
rig.requests[#rig.requests].promise:resolve(codec.object({
  changes = codec.array({
    codec.object({ state = "unlocked", at = 200, by = "Keypad 1" }),
    codec.object({ state = "locked", at = 100 }),
    codec.object({ state = "locking", at = 150 }),
    codec.object({ state = "unavailable", at = 120 }),
    codec.object({ state = "locked", at = 90 }),
    codec.object({ state = "mystery", at = 50 }),
  }),
}))
local listed = rig.lastNote("HISTORY")
T.eq("each settled change is a history item with who made it, once per run", {
  select(2, listed:gsub("<history_item>", "")),
  listed:find("<message>Unlocked</message>", 1, true) ~= nil,
  listed:find("<source>Keypad 1</source>", 1, true) ~= nil,
  listed:find("<source>Home Assistant</source>", 1, true) ~= nil,
  listed:find("<history_id>5</history_id>", 1, true) ~= nil and not listed:find("<history_id>2</history_id>", 1, true),
}, { 2, true, true, true, true })
local many = {}
for i = 1, 120 do
  many[i] = codec.object({ state = i % 2 == 0 and "locked" or "unlocked", at = 10000 - i })
end
many[#many + 1] = codec.object({ state = "unlocked", at = 1 })
command("REQUEST_HISTORY")
rig.requests[#rig.requests].promise:resolve(codec.object({ changes = codec.array(many) }))
listed = rig.lastNote("HISTORY")
T.eq("History lists at most 50 changes", {
  select(2, listed:gsub("<history_item>", "")),
  listed:find("<history_id>51</history_id>", 1, true) ~= nil,
}, { 50, false })
command("REQUEST_SETTINGS")
command("REQUEST_CUSTOM_SETTINGS")
T.eq("Settings ends its wait with no settings", {
  rig.lastNote("SETTINGS"),
  rig.lastNote("CUSTOM_SETTINGS"),
}, { "<lock_settings></lock_settings>", "<lock_custom_settings></lock_custom_settings>" })
command("REQUEST_HISTORY")
rig.requests[#rig.requests].promise:resolve(codec.object({ changes = codec.array({}) }))
T.eq("a week without changes shows an empty History", rig.lastNote("HISTORY"), "<lock_history></lock_history>")
command("REQUEST_HISTORY")
rig.requests[#rig.requests].promise:reject({ kind = "timeout" })
local failed = rig.lastNote("HISTORY") or ""
T.eq("a failed read ends the screen's wait, saying it could not read History", {
  select(2, failed:gsub("<history_item>", "")),
  failed:find("<message>Could not read this lock&apos;s history from Home Assistant.", 1, true) ~= nil,
  failed:find("<source>Control4</source>", 1, true) ~= nil,
}, { 1, true, true })
lock:destroy()

-- Manage Lock › Users through Lock Code Manager: the users and helpers its
-- sections share. Each section starts its own Lock.

-- The newest request for `name`: a refused change may also read History. A
-- missing one fails its check and answers nothing, so later checks still run.
local function pendingRead(name)
  local request = rig.requests[#rig.requests]
  if request and request.rpc.read == "lock_history" and name ~= "lock_history" then
    request = rig.requests[#rig.requests - 1]
  end
  T.eq("the Lock asks for " .. name, request and request.rpc.read, name)
  return request or { rpc = {}, arguments = { parameters = {} }, promise = require("deferred").new() }
end
local function usersReply(list, shared)
  return codec.object({
    managed = true,
    title = "Front Doors",
    shared = codec.array(shared or {}),
    users = codec.array(list),
  })
end
local alice = codec.object({ slot = 1, name = "Alice", enabled = true, active = true, in_sync = true })
local bob = codec.object({ slot = 2, name = "Bob", enabled = true, active = false, in_sync = false })
local carol = codec.object({ slot = 3, name = "Carol", enabled = true, active = true, in_sync = true })
local dana = codec.object({ slot = 4, name = "Dana", enabled = true, active = true, in_sync = true })
-- A user as Lock Code Manager holds them, with their PIN.
local function withPin(user, pin)
  local copy = codec.object({})
  for key, value in pairs(user) do
    copy[key] = value
  end
  copy.pin = pin
  return copy
end
-- Whether a read asked Home Assistant for PINs.
local function asksPins(request)
  local parameters = request.arguments and request.arguments.parameters
  return type(parameters) == "table" and parameters.pins == true
end
-- The reads made after request `from`, by name.
local function readsSince(from)
  local names = {}
  for index = from + 1, #rig.requests do
    names[#names + 1] = rig.requests[index].rpc.read
  end
  return names
end
-- A Lock on a lock Lock Code Manager manages with `list`, its first read answered.
local function managedLock(list)
  Properties["User codes"] = ""
  lock = adapter("ha.lock-adapter", "lock.fixture", { answers = {} })
  rig.send("snapshot", "locked")
  pendingRead("lock_users").promise:resolve(usersReply(list))
end
-- No PIN in `pins` reaches Control4 but in Users and the app's own reply.
local function noPinShown(pins)
  local others = {}
  for _, note in ipairs(rig.notes) do
    if note.command ~= "USER_CHANGED" and note.command ~= "USER_ADDED" and note.command ~= "USERS" then
      others[#others + 1] = note
    end
  end
  local shown = codec.encode(others)
    .. codec.encode(Properties)
    .. tostring(values:getValue("Last Command Result").value)
  local leaked
  for _, pin in ipairs(pins) do
    leaked = leaked or (shown:find(pin, 1, true) and pin)
  end
  T.eq("no PIN reaches Control4 but in Users and the app's own reply", leaked, nil)
end
T.section("Manage Lock › Users finds a lock Lock Code Manager manages and lists its users")
do
  Properties["User codes"] = ""
  lock = adapter("ha.lock-adapter", "lock.fixture", { answers = {} })
  T.eq(
    "until Home Assistant answers, User codes says it is checking",
    Properties["User codes"],
    "Checking with Home Assistant"
  )
  local notesBefore = #rig.notes
  rig.send("snapshot", "locked")
  local probe = pendingRead("lock_users")
  T.eq("the read when the lock is first reported asks for no PINs", asksPins(probe), false)
  probe.promise:resolve(usersReply({ alice, bob }, { "LCM Back Door" }))
  T.eq(
    "a managed lock offers users to Control4, to add, edit and give a PIN",
    lockCapabilities(notesBefore),
    { max_users = "250", can_add_remove_user = "true", can_edit_user = "true", can_edit_user_pin = "true" }
  )
  T.eq(
    "User codes says who manages the users, what waits and what shares them",
    Properties["User codes"],
    "Managed by Lock Code Manager; not yet on the lock: Bob (user 2); changes here also apply to LCM Back Door"
  )
  command("REQUEST_USERS")
  local opened = pendingRead("lock_users")
  T.eq("Users asks for the PINs", asksPins(opened), true)
  opened.promise:resolve(usersReply({ alice, bob }))
  local listed = rig.lastNote("USERS")
  T.eq(
    "Users lists each user by slot and name",
    listed:find("<user_id>1</user_id><user_name>Alice</user_name>", 1, true) ~= nil,
    true
  )
  T.eq(
    "a user whose condition is off is not active",
    listed:find(
      "<user_id>2</user_id><user_name>Bob</user_name><passcode></passcode><is_active>false</is_active>",
      1,
      true
    ) ~= nil,
    true
  )
  T.eq("no code is shown", listed:find("<passcode>%d"), nil)
  lock:destroy()
end

T.section("Manage Lock › Users refuses a bad PIN in Control4, and renames a user without turning them off")
do
  managedLock({ alice, bob })
  local requestsBefore = #rig.requests
  command("ADD_USER", { USER_NAME = "Carol", PASSCODE = "12a4", IS_ACTIVE = "true" })
  T.eq(
    "a PIN that is not digits is refused in Control4",
    values:getValue("Last Command Result").value,
    "A PIN can only contain digits."
  )
  T.eq(
    "and only the users and History are read again, with no change sent",
    readsSince(requestsBefore),
    { "lock_users", "lock_history" }
  )
  pendingRead("lock_history").promise:resolve(codec.object({ changes = codec.array({}) }))
  pendingRead("lock_users").promise:resolve(usersReply({ alice, bob }))
  requestsBefore = #rig.requests
  command("ADD_USER", { USER_NAME = "Carol", PASSCODE = "", IS_ACTIVE = "true" })
  T.eq("a new user with no PIN is refused in Control4", {
    values:getValue("Last Command Result").value,
    readsSince(requestsBefore),
  }, { "A new user needs a PIN of 1 to 16 digits.", { "lock_users" } })
  pendingRead("lock_users").promise:resolve(usersReply({ alice, bob }))

  -- Bob is on, but his schedule is off, so Users shows him as not active.
  local beforeRename = #rig.requests
  command("EDIT_USER", { USER_ID = "2", USER_NAME = "Robert", PASSCODE = "", IS_ACTIVE = "false" })
  local renamed = pendingRead("lock_user_change")
  T.eq("renaming a user whose schedule is off only renames them", renamed.arguments.parameters.action, "rename")
  renamed.promise:resolve(codec.object({ done = true, slot = 2 }))
  T.eq("and does not turn them off", readsSince(beforeRename), { "lock_user_change", "lock_users" })
  pendingRead("lock_users").promise:resolve(usersReply({ alice, bob }))
  lock:destroy()
end

T.section("Manage Lock › Users adds a user, shows current PINs and edits name, PIN and state")
do
  managedLock({ alice, bob })
  command("ADD_USER", { USER_NAME = " Carol ", PASSCODE = "8642", IS_ACTIVE = "true" })
  local add = pendingRead("lock_user_change")
  T.eq("adding goes to Lock Code Manager with the name, PIN and state", {
    add.arguments.parameters.action,
    add.arguments.parameters.name,
    add.arguments.parameters.pin,
    add.arguments.parameters.enabled,
  }, { "add", "Carol", "8642", true })
  add.promise:resolve(codec.object({ done = true }))
  pendingRead("lock_users").promise:resolve(usersReply({ alice, bob, withPin(carol, "8642") }))
  -- As Control4's own lock drivers answer: the app's request back, in the slot.
  T.eq(
    "Control4 hears the new user was added, with the app's own request in the slot Lock Code Manager gave",
    rig.lastNote("USER_ADDED"),
    { USER_ID = 3, USER_NAME = " Carol ", PASSCODE = "8642", IS_ACTIVE = "true" }
  )
  T.eq("and is told it was added", values:getValue("Last Command Result").value, "Added user 3 (Carol)")
  command("REQUEST_USERS")
  pendingRead("lock_users").promise:resolve(usersReply({ withPin(alice, "1357"), bob, withPin(carol, "8642") }))
  local listed = rig.lastNote("USERS")
  T.eq("Users shows each user's PIN as Home Assistant has it", {
    listed:find("<user_name>Carol</user_name><passcode>8642</passcode>", 1, true) ~= nil,
    listed:find("<user_name>Alice</user_name><passcode>1357</passcode>", 1, true) ~= nil,
    listed:find("<user_name>Bob</user_name><passcode></passcode>", 1, true) ~= nil,
  }, { true, true, true })
  command("REQUEST_USERS")
  pendingRead("lock_users").promise:resolve(usersReply({ withPin(alice, "2468"), bob, withPin(carol, "8642") }))
  T.eq(
    "read again each time, so a PIN changed in Home Assistant shows at once",
    rig.lastNote("USERS"):find("<user_name>Alice</user_name><passcode>2468</passcode>", 1, true) ~= nil,
    true
  )
  -- The app sends back the PIN Users shows: it is Carol's already.
  local caroline = codec.object({ slot = 3, name = "Caroline", enabled = true, active = true, in_sync = true })
  command("EDIT_USER", { USER_ID = "3", USER_NAME = "Caroline", PASSCODE = "8642", IS_ACTIVE = "true" })
  local compare = pendingRead("lock_users")
  T.eq("an edit with a PIN reads the user's PIN fresh to compare: none is kept", asksPins(compare), true)
  compare.promise:resolve(usersReply({ alice, bob, withPin(carol, "8642") }))
  local kept = pendingRead("lock_user_change")
  T.eq("an edit that keeps the PIN Users shows does not set it again", kept.arguments.parameters.action, "rename")
  kept.promise:resolve(codec.object({ done = true, slot = 3 }))
  local confirm = pendingRead("lock_users")
  T.eq("and confirms the change without PINs, as none changed", asksPins(confirm), false)
  confirm.promise:resolve(usersReply({ alice, bob, caroline }))
  T.eq("and is saved", values:getValue("Last Command Result").value, "Saved user 3 (Caroline)")

  command("EDIT_USER", { USER_ID = "1", USER_NAME = "Alicia", PASSCODE = "1111", IS_ACTIVE = "false" })
  pendingRead("lock_users").promise:resolve(usersReply({ withPin(alice, "2468"), bob, caroline }))
  local steps = {}
  for _ = 1, 3 do
    local change = pendingRead("lock_user_change")
    steps[#steps + 1] = change.arguments.parameters.action
    change.promise:resolve(codec.object({ done = true, slot = 1 }))
  end
  T.eq("an edit renames, sets the PIN and turns the user off, one after another", steps, { "rename", "pin", "disable" })
  local alicia = codec.object({ slot = 1, name = "Alicia", enabled = false, active = false, in_sync = true })
  confirm = pendingRead("lock_users")
  T.eq("a new PIN is confirmed by reading it", asksPins(confirm), true)
  confirm.promise:resolve(usersReply({ withPin(alicia, "1111"), bob, caroline }))
  T.eq("Control4 hears of the change once it is confirmed", rig.lastNote("USER_CHANGED").USER_NAME, "Alicia")
  noPinShown({ "8642", "1111", "2468", "1357" })
  lock:destroy()
end

T.section("Manage Lock › Users shows Home Assistant's refusal, and reports a delete once a read shows it")
do
  managedLock({ alice, bob, carol })
  -- Manage Lock opened: History has been read once.
  command("REQUEST_HISTORY")
  pendingRead("lock_history").promise:resolve(codec.object({ changes = codec.array({}) }))
  local notesBefore, readsBefore = #rig.notes, #rig.requests
  command("EDIT_USER", { USER_ID = "2", USER_NAME = "Bob", PASSCODE = "8642", IS_ACTIVE = "true" })
  pendingRead("lock_users").promise:resolve(usersReply({ alice, bob, carol }))
  pendingRead("lock_user_change").promise:resolve(codec.object({ refused = "PIN **** is already used by Carol" }))
  T.eq(
    "Home Assistant's reason is shown",
    values:getValue("Last Command Result").value,
    "PIN **** is already used by Carol"
  )
  pendingRead("lock_users").promise:resolve(usersReply({ alice, bob, carol }))
  T.eq(
    "and Users is sent again, as Home Assistant has the users",
    (rig.lastNote("USERS", notesBefore) or ""):find("Carol", 1, true) ~= nil,
    true
  )
  local historyReads = 0
  for _, read in ipairs(readsSince(readsBefore)) do
    historyReads = historyReads + (read == "lock_history" and 1 or 0)
  end
  T.eq("History is sent again at once, from the changes last read: the app reads it only when Manage Lock opens", {
    historyReads,
    (rig.lastNote("HISTORY", notesBefore) or ""):find("Saving Bob failed: PIN **** is already used by Carol", 1, true)
      ~= nil,
  }, { 0, true })

  command("DELETE_USER", { USER_ID = "9" })
  T.eq(
    "a user not on the lock is not deleted",
    values:getValue("Last Command Result").value,
    "User 9 was not found on this lock."
  )
  pendingRead("lock_users").promise:resolve(usersReply({ alice, bob, carol }))
  rig.requests[#rig.requests].promise:reject({ kind = "timeout" })
  T.eq(
    "History says why even when Home Assistant does not answer its read",
    (rig.lastNote("HISTORY") or ""):find("Deleting a user failed: User 9 was not found on this lock.", 1, true) ~= nil,
    true
  )
  command("DELETE_USER", { USER_ID = "2" })
  local delete = pendingRead("lock_user_change")
  T.eq("deleting names the slot", delete.arguments.parameters.action .. delete.arguments.parameters.slot, "delete2")
  delete.promise:resolve(codec.object({ done = true, slot = 2 }))
  pendingRead("lock_users").promise:resolve(usersReply({ alice, carol }))
  T.eq("Control4 hears the user was deleted, with the app's own request", rig.lastNote("USER_DELETED"), { USER_ID = 2 })

  -- A change Home Assistant took is reported done only once a read shows it.
  notesBefore = #rig.notes
  command("DELETE_USER", { USER_ID = "3" })
  pendingRead("lock_user_change").promise:resolve(codec.object({ done = true, slot = 3 }))
  pendingRead("lock_users").promise:reject({ kind = "timeout" })
  T.eq("a delete whose read does not answer is not reported done", rig.lastNote("USER_DELETED", notesBefore), nil)
  pendingRead("lock_users").promise:resolve(usersReply({ alice, carol }))
  T.eq(
    "History says it could not be confirmed",
    (rig.lastNote("HISTORY", notesBefore) or ""):find(
      "Deleting Carol not confirmed: Home Assistant did not confirm it. Open Users to check.",
      1,
      true
    ) ~= nil,
    true
  )
  noPinShown({ "8642" })
  lock:destroy()
end

T.section("Manage Lock › Users counts only the newest of two reads")
do
  managedLock({ alice, carol })
  local notesBefore = #rig.notes
  command("REQUEST_USERS")
  local older = pendingRead("lock_users")
  command("REQUEST_USERS")
  local newer = pendingRead("lock_users")
  newer.promise:resolve(usersReply({ alice, withPin(carol, "8642") }))
  local afterNewer = #rig.notes
  older.promise:resolve(usersReply({ alice, withPin(carol, "1111"), withPin(dana, "9753") }))
  T.eq("an older Users answer arriving late changes nothing", #rig.notes, afterNewer)
  local usersSent = 0
  for index = notesBefore + 1, #rig.notes do
    usersSent = usersSent + (rig.notes[index].command == "USERS" and 1 or 0)
  end
  T.eq("and both requests are answered, with the newer users", usersSent, 2)
  noPinShown({ "8642", "1111", "9753" })
  lock:destroy()
end

T.section("Code used names who used a code and what it did, and only for the change it made")
do
  managedLock({ alice, carol })
  T.eq(
    "Code used's variables exist before any code is used, for Programming",
    { values:getValue("LAST_CODE_USER") ~= nil, values:getValue("LAST_CODE_ACTION") ~= nil },
    { true, true }
  )
  local eventsBefore = #rig.events
  lock:message(
    "notice",
    { entity_id = "lock.fixture", notice = "credential_used", user = "Alice", operation = "unlock" }
  )
  T.eq("Code used fires when Lock Code Manager reports a code", rig.events[#rig.events], 1003)
  T.eq("once", #rig.events, eventsBefore + 1)
  T.eq("naming the user", values:getValue("LAST_CODE_USER").value, "Alice")
  T.eq("and what the code did", values:getValue("LAST_CODE_ACTION").value, "Unlocked")
  rig.send("state", "unlocked")
  T.eq("the unlock that follows is the user's", lockStatus().SOURCE, "Alice")
  T.eq("made at the lock", lockStatus().MANUAL, true)
  rig.send("state", "locked")
  T.eq("a later change is not theirs", lockStatus().SOURCE, "Home Assistant")
  lock:message(
    "notice",
    { entity_id = "lock.fixture", notice = "credential_used", user = "Carol", operation = "unknown" }
  )
  T.eq("a code use that does not say what it did is Used", values:getValue("LAST_CODE_ACTION").value, "Used")
  lock:message(
    "notice",
    { entity_id = "lock.other", notice = "credential_used", user = "Mallory", operation = "unlock" }
  )
  T.eq("another lock's code use is not this lock's", values:getValue("LAST_CODE_USER").value, "Carol")
  rig.send("state", "unlocked")
  T.eq(
    "a code use reported just after the change it made does not name the next change",
    lockStatus().SOURCE,
    "Home Assistant"
  )
  lock:destroy()
end

T.section("Manage Lock › History names who made each change and keeps a refused change's reason for a day")
do
  managedLock({ alice, bob, carol })
  local advance, restoreTime = fakeClock()
  command("ADD_USER", { USER_NAME = "Carol", PASSCODE = "12345678901234567", IS_ACTIVE = "true" })
  pendingRead("lock_history").promise:resolve(codec.object({ changes = codec.array({}) }))
  pendingRead("lock_users").promise:resolve(usersReply({ alice, bob, carol }))
  command("EDIT_USER", { USER_ID = "2", USER_NAME = "Bob", PASSCODE = "8642", IS_ACTIVE = "true" })
  pendingRead("lock_users").promise:resolve(usersReply({ alice, bob, carol }))
  pendingRead("lock_user_change").promise:resolve(codec.object({ refused = "PIN **** is already used by Carol" }))
  pendingRead("lock_users").promise:resolve(usersReply({ alice, bob, carol }))

  command("REQUEST_HISTORY")
  local now = os.time()
  T.eq("History reads the lock's history", rig.lastRequest().read, "lock_history")
  rig.requests[#rig.requests].promise:resolve(codec.object({
    changes = codec.array({
      codec.object({ state = "unlocked", at = now, by = "Carol" }),
      codec.object({ state = "locked", at = now - 3600 }),
    }),
  }))
  local history = rig.lastNote("HISTORY")
  T.eq(
    "History shows the user the Coordinator matched to a change",
    history:find("<message>Unlocked</message><source>Carol</source>", 1, true) ~= nil,
    true
  )
  T.eq(
    "and keeps the lock's own word for others",
    history:find("<message>Locked</message><source>Home Assistant</source>", 1, true) ~= nil,
    true
  )
  -- The app shows only "Failed": History says why.
  T.eq(
    "History says why a change from the app was refused",
    history:find(
      "<message>Saving Bob failed: PIN **** is already used by Carol</message><source>Control4 app</source>",
      1,
      true
    ) ~= nil,
    true
  )
  T.eq(
    "including a change the Lock refused itself",
    history:find("<message>Adding Carol failed: A PIN is up to 16 digits.</message>", 1, true) ~= nil,
    true
  )
  T.eq(
    "by time among the lock's changes, after a change of the same second",
    history:find("<message>Unlocked</message>", 1, true) < history:find("Saving Bob failed", 1, true)
      and history:find("Saving Bob failed", 1, true) < history:find("<message>Locked</message>", 1, true),
    true
  )
  advance(86401)
  command("REQUEST_HISTORY")
  rig.requests[#rig.requests].promise:resolve(codec.object({ changes = codec.array({}) }))
  T.eq("a day on, History no longer shows it", (rig.lastNote("HISTORY") or ""):find("failed", 1, true), nil)
  restoreTime()
  lock:destroy()
end

T.section("Manage Lock › Users reports no change that the next read does not show as asked")
do
  managedLock({ alice, carol })
  local addDana = { USER_NAME = "Dana", PASSCODE = "9753", IS_ACTIVE = "true" }
  for _, case in ipairs({
    {
      "a delete the read still shows is not reported",
      "DELETE_USER",
      { USER_ID = "3" },
      { alice, carol },
      "USER_DELETED",
    },
    { "nor an add the read does not show", "ADD_USER", addDana, { alice, carol }, "USER_ADDED" },
    {
      "nor one whose PIN is not the one sent",
      "ADD_USER",
      addDana,
      { alice, carol, withPin(dana, "1111") },
      "USER_ADDED",
    },
    { "nor one whose PIN the read does not show", "ADD_USER", addDana, { alice, carol, dana }, "USER_ADDED" },
    {
      "nor one added off that reads back on",
      "ADD_USER",
      { USER_NAME = "Dana", PASSCODE = "9753", IS_ACTIVE = "false" },
      { alice, carol, withPin(dana, "9753") },
      "USER_ADDED",
    },
  }) do
    local from = #rig.notes
    command(case[2], case[3])
    pendingRead("lock_user_change").promise:resolve(codec.object({ done = true }))
    pendingRead("lock_users").promise:resolve(usersReply(case[4]))
    T.eq(case[1], rig.lastNote(case[5], from), nil)
    pendingRead("lock_users").promise:resolve(usersReply({ alice, carol }))
  end
  noPinShown({ "9753", "1111" })
  lock:destroy()
end

T.section("Manage Lock › Users offers nothing once Lock Code Manager stops, and reads again after a failure")
do
  managedLock({ alice, carol })
  rig.send("snapshot", "unavailable")
  rig.send("snapshot", "locked")
  local notesBefore = #rig.notes
  pendingRead("lock_users").promise:resolve(codec.object({ managed = false, users = codec.array({}) }))
  T.eq(
    "a lock Lock Code Manager stops managing offers no users",
    lockCapabilities(notesBefore),
    { max_users = "0", can_add_remove_user = "false", can_edit_user = "false", can_edit_user_pin = "false" }
  )
  T.eq("and says how to manage them", Properties["User codes"], contract.LOCK_NOT_MANAGED)
  local asked = #rig.requests
  rig.send("state", "unlocked")
  T.eq("a report after users were read does not read them again", #rig.requests, asked)
  rig.send("snapshot", "unavailable")
  rig.send("snapshot", "locked")
  pendingRead("lock_users").promise:reject({ kind = "timeout" })
  T.eq(
    "a failed users read says when it tries again",
    Properties["User codes"],
    "Could not read users from Home Assistant; trying again when the lock next changes"
  )
  rig.send("state", "unlocked")
  pendingRead("lock_users").promise:resolve(usersReply({ alice }))
  T.eq("and the lock's next report reads them again", Properties["User codes"]:find("Not managed", 1, true), nil)
  rig.send("snapshot", "unavailable")
  local before = #rig.notes
  rig.send("snapshot", "locked")
  pendingRead("lock_users").promise:reject({ kind = "timeout" })
  T.eq("a failed read leaves what the app offers as it was", lockCapabilities(before).max_users, nil)
  command("REQUEST_USERS")
  pendingRead("lock_users").promise:reject({ kind = "timeout" })
  T.eq(
    "and Users, read again and failing, lists none it found earlier",
    rig.lastNote("USERS"),
    "<lock_users></lock_users>"
  )
  rig.send("state", "unlocked")
  pendingRead("lock_users").promise:resolve(usersReply({ alice }))
  rig.send("snapshot", "unavailable")
  before = #rig.notes
  rig.send("snapshot", "locked")
  pendingRead("lock_users").promise:resolve(usersReply({}))
  command("REQUEST_USERS")
  pendingRead("lock_users").promise:resolve(usersReply({}))
  T.eq("a managed lock with no users yet still offers adding them, and lists none", {
    lockCapabilities(before).max_users or "unchanged",
    Properties["User codes"],
    rig.lastNote("USERS"),
  }, { "unchanged", "Managed by Lock Code Manager; all users are on the lock", "<lock_users></lock_users>" })
  lock:destroy()
end

T.section("Manage Lock checks each user change at its limits and keeps every refusal's reason")
Properties["User codes"] = ""
lock = adapter("ha.lock-adapter", "lock.fixture", { answers = {} })
rig.send("snapshot", "locked")
local resting = codec.object({ slot = 1, name = "Alice", active = false, in_sync = true })
-- Answers every read the last command made, and those its answers make:
-- users (with any it added), History and the change.
local function answer(from, change)
  local index, added = from, {}
  while index < #rig.requests do
    index = index + 1
    local request = rig.requests[index]
    local read = request.rpc.read
    if read == "lock_users" then
      local list = { resting }
      for _, user in ipairs(added) do
        list[#list + 1] = user
      end
      request.promise:resolve(usersReply(list))
    elseif read == "lock_history" then
      request.promise:resolve(codec.object({ changes = codec.array({}) }))
    elseif read == "lock_user_change" then
      local p = request.arguments.parameters
      if p.action == "add" and not change then
        added[#added + 1] =
          codec.object({ slot = #added + 2, name = p.name, pin = p.pin, active = true, in_sync = true })
      end
      request.promise:resolve(change or codec.object({ done = true }))
    end
  end
end
local function run(name, params, change)
  local from = #rig.requests
  command(name, params)
  local sent = {}
  for index = from + 1, #rig.requests do
    if rig.requests[index].rpc.read == "lock_user_change" then
      sent[#sent + 1] = rig.requests[index].arguments.parameters
    end
  end
  answer(from, change)
  return sent
end
answer(0)
T.eq(
  "User codes says every user is in step",
  Properties["User codes"],
  "Managed by Lock Code Manager; all users are on the lock"
)
command("REQUEST_HISTORY")
answer(#rig.requests - 1)

local nameRule = "Enter a name of up to 64 characters, without a link or web address."
local limits = {
  { "a 16-digit PIN is sent", "Dana", string.rep("1", 16), "add" },
  { "a 17-digit PIN is refused", "Dana", string.rep("1", 17), "A PIN is up to 16 digits." },
  { "a 64-character name is sent", string.rep("n", 64), "2468", "add" },
  { "a 65-character name is refused", string.rep("n", 65), "2468", nameRule },
  { "a name of spaces is refused", "   ", "2468", nameRule },
  { "a name Users would hide as a link is refused", "https://example.test/Alice", "2468", nameRule },
}
for _, case in ipairs(limits) do
  values:update("Last Command Result", "", "STRING")
  local sent = run("ADD_USER", { USER_NAME = case[2], PASSCODE = case[3], IS_ACTIVE = "true" })
  local got = sent[1] and sent[1].action or values:getValue("Last Command Result").value
  T.eq(case[1], got, case[4])
end

local sent = run("EDIT_USER", { USER_ID = "1", USER_NAME = "Alice", PASSCODE = "", IS_ACTIVE = "true" })
T.eq(
  "turning on a user shown not active (a condition is off) only enables them",
  { #sent, sent[1] and sent[1].action },
  { 1, "enable" }
)

do
  local log = require("lib.logging")
  local level = log:getLogLevel()
  log:setLogLevel("5 - Trace")
  log:setLogMode("Print")
  local debugPrint = DEBUGPRINT
  DEBUGPRINT = true
  local ok, err, output = T.capture(function()
    run("EDIT_USER", { USER_ID = "1", USER_NAME = "Alice", PASSCODE = "97531", IS_ACTIVE = "false" })
    run("ADD_USER", { USER_NAME = "Erin", PASSCODE = "86420", IS_ACTIVE = "true" })
  end)
  DEBUGPRINT = debugPrint
  log:setLogMode("")
  log:setLogLevel(level)
  T.truthy("user changes run with debug and trace on", ok, err)
  T.excludes("and no PIN reaches the debug output", output, "97531")
  T.excludes("not even an added user's", output, "86420")
end

for index = 1, 11 do
  run(
    "ADD_USER",
    { USER_NAME = "Guest " .. index, PASSCODE = "1357", IS_ACTIVE = "true" },
    codec.object({ refused = "Validation error: reason " .. index })
  )
end
local kept = rig.lastNote("HISTORY")
T.eq(
  "an add Home Assistant refuses is in History with its reason, without Home Assistant's prefix",
  kept:find("<message>Adding Guest 11 failed: reason 11</message><source>Control4 app</source>", 1, true) ~= nil,
  true
)
T.eq("History keeps the last 10 refusals", {
  select(2, kept:gsub("Adding Guest %d+ failed", "")),
  kept:find("Adding Guest 1 failed", 1, true),
}, { 10, nil })

local from = #rig.requests
command("ADD_USER", { USER_NAME = "Frank", PASSCODE = "1357", IS_ACTIVE = "true" })
pendingRead("lock_user_change").promise:reject({ kind = "timeout" })
answer(from)
T.eq("a change Home Assistant does not answer says to check Users, not that it was refused", {
  values:getValue("Last Command Result").value,
  (rig.lastNote("HISTORY") or ""):find("Adding Frank not confirmed", 1, true) ~= nil,
}, { "Home Assistant did not answer. Open Users to check.", true })

from = #rig.requests
command("EDIT_USER", { USER_ID = "1", USER_NAME = "Alicia", PASSCODE = "", IS_ACTIVE = "true" })
local renamed = pendingRead("lock_user_change")
T.eq("an edit's first step", renamed.arguments.parameters.action, "rename")
renamed.promise:resolve(codec.object({ done = true, slot = 1 }))
pendingRead("lock_user_change").promise:resolve(codec.object({ refused = "Lock is busy" }))
answer(from)
T.eq(
  "an edit refused after an earlier step was made says some changes were saved, under the name Users showed",
  rig
    .lastNote("HISTORY")
    :find("Saving Alice failed: Lock is busy Some changes were saved; open Users to check.", 1, true) ~= nil,
  true
)
lock:destroy()

T.finish()
