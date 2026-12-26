-- The HA Lock's adapter over the template's lock library: what it decodes from Home Assistant, what it sends,
-- and what Manage Lock reads and changes through Lock Code Manager. The library's own behavior is the
-- template's, proved there and by the conformance run (test_lock_conformance.lua over test/lock_rigs.lua).
local T = require("testlib")
local fixtures = require("ha_fixtures")
local codec = require("ha.codec")
local lockRules = require("ha.lock-rules")
local values = require("lib.values")
require("drivers-common-public.global.handlers")

local rig

-- Which properties the driver hid or showed, by name.
local attribs = {}
function C4:SetPropertyAttribs(name, value)
  attribs[name] = value
end

-- Properties keep what the driver shows, as Director's do, and the lock's are declared, as driver.xml does.
function C4:UpdateProperty(name, value)
  Properties[name] = value
end
for _, name in ipairs({ "User Codes", "Last Command Result", "Lock State", "Command Outcome" }) do
  Properties[name] = ""
end

-- Starts and binds the lock on lock.fixture. Unless `answers` says otherwise, Lock Code Manager does not manage it.
local function lock(answers)
  rig = fixtures.adapter("ha.lock-adapter", "lock.fixture", {
    project = true,
    answers = answers or { lock_users = { managed = false, users = {} } },
  })
  return rig.owner
end

-- Ends the library's hold on a change nothing names (it waits briefly for a code use reported just after).
local function held()
  ShimFireTimers(rig.owner.lock.holdTimer)
end

-- The Lock proxy's last status notice.
local function status()
  for i = #rig.notes, 1, -1 do
    local note = rig.notes[i]
    if note.command == "LOCK_STATUS_CHANGED" or note.command == "LOCK_STATUS_INITIALIZE" then
      return note.params, note.command
    end
  end
  return {}
end

local function var(name)
  local value = values:getValue(name)
  return value and value.value
end

-- The newest request the adapter left for the Coordinator that the test has not taken: of read `name` when
-- given, else any. Taking it marks it, so the next take finds the request after it.
local function pending(name)
  for i = #rig.requests, 1, -1 do
    local request = rig.requests[i]
    local read = request.operation == "data" and request.arguments.read
    if not request.taken and (not name or read == name) then
      request.taken = true
      return request
    end
  end
end

-- Opens Users, answering its read with `users`, as an edit or delete names a user Users listed.
local function openUsers(users)
  ReceivedFromProxy(5001, "REQUEST_USERS")
  pending("lock_users").promise:resolve(users)
end

-- What a data read asked for.
local function asked(request)
  return request.arguments.parameters
end

-------------------------------------------------------------------------------------------------------------------
T.section("Home Assistant's states, battery and changed-by reach the lock")
local owner = lock()
rig.send("snapshot", "locked", { battery_level = 80, lock_battery = 64 })
T.eq("the first state initializes the proxy", { status().LOCK_STATUS, select(2, status()) }, {
  "locked",
  "LOCK_STATUS_INITIALIZE",
})
T.eq("the lock's own battery attribute is preferred", var("BATTERY_PERCENT"), 64)
rig.send("state", "unlocked", {}, "lock.foreign")
T.eq("another entity's state is not this lock's", status().LOCK_STATUS, "locked")
rig.send("state", "locking")
T.eq("a lock locking says so in Lock State", Properties["Lock State"], "Locking…")
T.eq("and the app keeps where it settled", status().LOCK_STATUS, "locked")
rig.send("state", "locked")
rig.send("state", "opening", { changed_by = "thumbturn" })
T.eq("a lock opening keeps where it settled", status().LOCK_STATUS, "locked")
rig.send("state", "open", { changed_by = "thumbturn" })
T.eq("open is unlocked, made at the lock by who Home Assistant names", {
  status().LOCK_STATUS,
  status().MANUAL,
  status().SOURCE,
}, { "unlocked", "true", "Thumbturn" })
rig.send("state", "locked", { changed_by = "https://example.invalid/hook" })
held()
T.eq("a changed-by that is a link names no one", status().SOURCE, "Home Assistant")
rig.send("state", "jammed")
T.eq("a jam shows as the proxy's fault", status().LOCK_STATUS, "fault")
rig.send("state", "unknown")
T.eq("an unknown lock is offline", var("ONLINE"), false)
owner:destroy()

T.section("A lock first seen moving shows unknown until it settles")
owner = lock()
rig.send("snapshot", "unlocking")
T.eq("unknown while it moves", status().LOCK_STATUS, "unknown")
rig.send("state", "unlocked")
held()
T.eq("then where it settled", status().LOCK_STATUS, "unlocked")
owner:destroy()

T.section("Another entity bound shows nothing of the last one")
owner = lock()
rig.send("snapshot", "locked", { lock_battery = 64 })
T.eq("the first lock's battery", var("BATTERY_PERCENT"), 64)
rig.bind("lock.other")
rig.send("snapshot", "unlocked", nil, "lock.other")
T.eq("the new lock's status", status().LOCK_STATUS, "unlocked")
T.eq("not the last lock's battery", var("BATTERY_PERCENT"), -1)
owner:destroy()

T.section("Programming from before the library keeps working")
require("lib.persist"):set("Values", nil)
owner = lock()
local function jams()
  local count = 0
  for _, id in ipairs(rig.events) do
    count = count + (id == 1000 and 1 or 0)
  end
  return count
end
rig.send("snapshot", "locked")
T.eq("no Battery Level until a battery is reported", var("Battery Level"), nil)
T.eq("Lock is jammed, on a lock that is not", TC.IS_JAMMED(), false)
rig.send("state", "locked", { lock_battery = 64 })
T.eq("Battery Level", var("Battery Level"), 64)
rig.send("state", "jammed", { lock_battery = 64 })
T.eq("Lock jammed fires", jams(), 1)
T.eq("Lock is jammed", TC.IS_JAMMED(), true)
rig.send("state", "jammed", { lock_battery = 63 })
T.eq("once a jam", jams(), 1)
rig.send("state", "locked")
T.eq("a battery no longer reported", var("Battery Level"), -1)
owner:destroy()
owner = lock()
rig.send("snapshot", "jammed")
T.eq("a jam already there when the driver connects fires nothing", jams(), 0)
owner:destroy()

T.section("Property rows from before the library are hidden")
Properties["Battery level"] = "50%"
owner = lock()
T.eq("a row Director kept from the update is hidden", attribs["Battery level"], 1)
T.eq("one it did not keep is left alone", attribs["User codes"], nil)
Properties["Battery level"] = nil
owner:destroy()

T.section("The library's Code used is the event driver.xml declares, so its Programming stays")
-- As Director does: it refuses another event of a declared one's name, and deleting an event deletes its Programming.
local added, deleted = {}, {}
local addEvent, deleteEvent = C4.AddEvent, C4.DeleteEvent
function C4:AddEvent(id, name, description)
  assert(description ~= "", "event description should not be empty")
  if name == "Code used" then
    return false
  end
  added[name] = id
  return true
end
function C4:DeleteEvent(id)
  deleted[id] = true
end
require("lib.persist"):set("Events", nil)
for _, start in ipairs({ "the first start", "a later one" }) do
  added = {}
  owner = lock()
  rig.send("snapshot", "locked")
  owner.lock:used("Alice", "Unlocked")
  T.eq(start .. ": the declared event fires", rig.events[#rig.events], 1003)
  T.eq("and is not deleted", deleted[1003], nil)
  T.eq("with the library's own events", added["Command failed"] ~= nil, true)
  owner:destroy()
end
C4.AddEvent, C4.DeleteEvent = addEvent, deleteEvent

T.section("The suite's Last Command Result variable leaves Manage Lock's property alone")
owner = lock()
Properties["Last Command Result"] = "Saved user 1 (Alice)"
require("ha.command-result").set("Accepted by Home Assistant")
T.eq("the variable", var("Last Command Result"), "Accepted by Home Assistant")
T.eq("the property", Properties["Last Command Result"], "Saved user 1 (Alice)")
owner:destroy()

T.section("Lock and unlock go to this lock with the Lock Code, and Home Assistant's answer decides")
owner = lock()
rig.send("snapshot", "locked")
Properties["Lock Code"] = "4821"
ReceivedFromProxy(5001, "UNLOCK")
local request = pending()
T.eq("Unlock, to this lock only, with the Lock Code", {
  request.rpc.service,
  request.rpc.target,
  request.rpc.service_data,
}, { "unlock", { entity_id = "lock.fixture" }, { code = "4821" } })
request.promise:resolve(codec.object({}))
rig.send("state", "unlocked")
T.eq("the change is Control4's", { status().MANUAL, status().SOURCE }, { "false", "Control4" })
T.eq("confirmed", var("COMMAND_OUTCOME"), "confirmed")

ReceivedFromProxy(5001, "LOCK")
pending().promise:reject({ kind = "invalid_code" })
T.eq(
  "a refused Lock Code says to check it",
  var("COMMAND_OUTCOME"),
  "failed: Home Assistant rejected the Lock Code. Check Lock Code in Properties."
)
Properties["Lock Code"] = ""
ReceivedFromProxy(5001, "LOCK")
request = pending()
T.eq("without a Lock Code, Home Assistant's default code applies", request.rpc.service_data, {})
request.promise:reject({ kind = "invalid_code" })
T.eq(
  "and a refusal says where to set one",
  var("COMMAND_OUTCOME"),
  "failed: Enter the Lock Code in Properties, or set a default code for this lock in Home Assistant."
)
ReceivedFromProxy(5001, "LOCK")
pending().promise:reject({ kind = "timeout" })
T.eq("a timeout leaves it to the lock: still pending", var("COMMAND_OUTCOME"), "pending")
rig.send("state", "locked")
T.eq("and the lock locking confirms it", var("COMMAND_OUTCOME"), "confirmed")
ReceivedFromProxy(5001, "UNLOCK")
pending().promise:reject({ kind = "rejected" })
T.eq(
  "Home Assistant's refusal ends it, in words",
  var("COMMAND_OUTCOME"),
  "failed: Home Assistant rejected the command. Check the device in Home Assistant."
)
rig.send("state", "unlocked")
held()
T.eq("so an unlock after it is someone else's", status().MANUAL, "true")
owner:destroy()

T.section("Losing the lock fires the suite's unavailable event, and commands wait for it")
owner = lock()
rig.send("snapshot", "locked")
owner:message("readiness", { entity_id = "lock.fixture", transport = false })
T.eq("offline", var("ONLINE"), false)
local fired = {}
for _, id in ipairs(rig.events) do
  fired[id] = true
end
T.truthy("the unavailable event", fired[1002])
local sent = #rig.requests
ReceivedFromProxy(5001, "UNLOCK")
T.eq("no command while it is gone", #rig.requests, sent)
T.eq("and the outcome says why", var("COMMAND_OUTCOME"), "failed: the lock is offline")
owner:destroy()

T.section("A driver going away tells the Lock nothing, so an update adds no History entry")
owner = lock()
rig.send("snapshot", "locked")
local told = #rig.notes
owner.definition.stopping(owner)
owner:unbind()
owner:destroy()
local after = {}
for i = told + 1, #rig.notes do
  after[#after + 1] = rig.notes[i].command
end
T.eq("nothing told while the transport is torn down", after, {})

T.section("A code use names its user, and the change it made")
owner = lock()
rig.send("snapshot", "locked")
owner:message(
  "notice",
  { entity_id = "lock.fixture", notice = "credential_used", user = "Alice", operation = "unlock" }
)
T.eq("Programming hears who and what", { var("LAST_CODE_USER"), var("LAST_CODE_ACTION") }, { "Alice", "Unlocked" })
rig.send("state", "unlocked")
T.eq("the change is Alice's", status().SOURCE, "Alice")
owner:destroy()

-------------------------------------------------------------------------------------------------------------------
-- Lock Code Manager's users on the lock.
local function managed(users, shared)
  return codec.object({ managed = true, shared = codec.array(shared or {}), users = codec.array(users) })
end
local function user(slot, name, pin, active, inSync)
  return codec.object({ slot = slot, name = name, pin = pin, active = active ~= false, in_sync = inSync ~= false })
end

T.section("Users come from Lock Code Manager, and User Codes says who manages them")
owner = lock({})
rig.send("snapshot", "locked")
local read = pending("lock_users")
T.eq("the first state reads the users, without PINs", asked(read), {})
read.promise:resolve(managed({ user(1, "Alice", nil), user(2, "Bob", nil, true, false) }, { "Back Door" }))
T.eq(
  "User Codes: the count, Lock Code Manager, who waits for the lock and the locks that share them",
  Properties["User Codes"],
  "2 users; managed by Lock Code Manager; changes here also apply to Back Door; not yet on the lock: Bob (user 2)"
)
ReceivedFromProxy(5001, "REQUEST_USERS")
read = pending("lock_users")
T.eq("Users reads them with their PINs", asked(read), { pins = true })
read.promise:resolve(managed({ user(1, "Alice", "1357") }))
local users = rig.lastNote("USERS") or ""
T.truthy("Users lists each by their slot with their PIN", users:find("<user_id>1</user_id>", 1, true))
T.truthy("and the PIN", users:find("<passcode>1357</passcode>", 1, true))
owner:destroy()

owner = lock({})
rig.send("snapshot", "locked")
pending("lock_users").promise:resolve(managed({ user(1, "Alice", nil) }))
T.eq(
  "with every user on the lock, User Codes says so",
  Properties["User Codes"],
  "1 user; managed by Lock Code Manager; all users are on the lock"
)
owner:destroy()

owner = lock({})
rig.send("snapshot", "locked")
local crowd = {}
for slot = 1, 12 do
  crowd[slot] = user(slot, "Someone " .. slot, nil, true, false)
end
pending("lock_users").promise:resolve(managed(crowd, { "Back Door", "Garage" }))
T.eq(
  "when the waiting users would not fit, User Codes counts them",
  Properties["User Codes"],
  "12 users; managed by Lock Code Manager; changes here also apply to Back Door, Garage; 12 users are not yet on the lock"
)
owner:destroy()

owner = lock({ lock_users = { managed = false, users = {} } })
rig.send("snapshot", "locked")
T.eq(
  "a lock it does not manage says so",
  Properties["User Codes"],
  "Not available for this lock; " .. lockRules.NOT_MANAGED
)
owner:destroy()

T.section("An edit runs as Lock Code Manager's steps, and a read confirms it")
owner = lock({})
rig.send("snapshot", "locked")
pending("lock_users").promise:resolve(managed({ user(1, "Alice", nil) }))
openUsers(managed({ user(1, "Alice", "1357") }))
ReceivedFromProxy(5001, "EDIT_USER", { USER_ID = "1", USER_NAME = "Alicia", PASSCODE = "2468", IS_ACTIVE = "false" })
pending("lock_users").promise:resolve(managed({ user(1, "Alice", "1357") }))
local steps = {}
for _ = 1, 3 do
  local step = pending("lock_user_change")
  steps[#steps + 1] = asked(step).action
  step.promise:resolve(codec.object({ done = true }))
end
T.eq("rename, PIN, then off", steps, { "rename", "pin", "disable" })
pending("lock_users").promise:resolve(managed({ user(1, "Alicia", "2468", false) }))
T.eq("confirmed by the read", Properties["Last Command Result"], "Saved user 1 (Alicia)")

openUsers(managed({ user(1, "Alicia", "2468", false) }))
ReceivedFromProxy(5001, "EDIT_USER", { USER_ID = "1", USER_NAME = "Al", PASSCODE = "1111", IS_ACTIVE = "false" })
pending("lock_users").promise:resolve(managed({ user(1, "Alicia", "2468", false) }))
local renamed = pending("lock_user_change")
renamed.promise:resolve(codec.object({ done = true }))
pending("lock_user_change").promise:resolve(codec.object({ refused = "Lock is busy." }))
T.eq(
  "a refusal after an earlier step says some were saved",
  Properties["Last Command Result"],
  "Saving Alicia failed: Lock is busy. Some changes were saved; open Users to check."
)
owner:destroy()

T.section("Turning a user on is one step; a refusal at the first step names only the reason; limits are the suite's")
owner = lock({})
rig.send("snapshot", "locked")
pending("lock_users").promise:resolve(managed({ user(1, "Alice", nil, false) }))
openUsers(managed({ user(1, "Alice", "1357", false) }))
ReceivedFromProxy(5001, "EDIT_USER", { USER_ID = "1", USER_NAME = "Alice", PASSCODE = "1357", IS_ACTIVE = "true" })
pending("lock_users").promise:resolve(managed({ user(1, "Alice", "1357", false) }))
local enabled = pending("lock_user_change")
T.eq("only enable", asked(enabled), { action = "enable", slot = 1 })
T.eq("and nothing else", pending("lock_user_change"), nil)
enabled.promise:resolve(codec.object({ refused = "Lock is busy." }))
T.eq("the reason alone", Properties["Last Command Result"], "Saving Alice failed: Lock is busy.")
openUsers(managed({ user(1, "Alice", "1357", false) }))
ReceivedFromProxy(
  5001,
  "ADD_USER",
  { USER_NAME = "Dan", PASSCODE = string.rep("1", lockRules.PIN_MAX + 1), IS_ACTIVE = "true" }
)
T.eq("a PIN past the suite's limit is not sent", pending("lock_user_change"), nil)
T.truthy(
  "and the result says the limit",
  tostring(Properties["Last Command Result"]):find(tostring(lockRules.PIN_MAX), 1, true)
)
owner:destroy()

T.section("A user turned on but kept off by a schedule shows on, and a name Home Assistant would refuse is not sent")
owner = lock({})
rig.send("snapshot", "locked")
local function bob(pin)
  return managed({ codec.object({ slot = 2, name = "Bob", pin = pin, active = false, enabled = true, in_sync = true }) })
end
pending("lock_users").promise:resolve(bob())
ReceivedFromProxy(5001, "REQUEST_USERS")
pending("lock_users").promise:resolve(bob("2468"))
T.truthy("Users shows Bob on", (rig.lastNote("USERS") or ""):find("<is_active>true</is_active>", 1, true))
ReceivedFromProxy(5001, "EDIT_USER", { USER_ID = "2", USER_NAME = "/Bob", PASSCODE = "2468", IS_ACTIVE = "true" })
pending("lock_users").promise:resolve(bob("2468"))
T.eq("a name Home Assistant would refuse is not sent", pending("lock_user_change"), nil)
T.eq(
  "and the result says why",
  Properties["Last Command Result"],
  "Saving Bob failed: Home Assistant cannot show that name: leave out web addresses and links."
)
openUsers(bob("2468"))
ReceivedFromProxy(5001, "EDIT_USER", { USER_ID = "2", USER_NAME = "Bobby", PASSCODE = "2468", IS_ACTIVE = "true" })
pending("lock_users").promise:resolve(bob("2468"))
pending("lock_user_change").promise:reject({ kind = "invalid_request" })
T.eq(
  "a change the Coordinator refuses as invalid says so, not that it is unconfirmed",
  Properties["Last Command Result"],
  "Saving Bob failed: " .. require("ha.setup-page").explainCommand("invalid_request")
)
owner:destroy()

T.section("An add and a delete are one step each, and a step not answered is left to the read")
owner = lock({})
rig.send("snapshot", "locked")
pending("lock_users").promise:resolve(managed({ user(1, "Alice", nil) }))
ReceivedFromProxy(5001, "ADD_USER", { USER_NAME = "Carol", PASSCODE = "8642", IS_ACTIVE = "true" })
local added = pending("lock_user_change")
T.eq("add with name, PIN and on", asked(added), { action = "add", name = "Carol", pin = "8642", enabled = true })
added.promise:reject({ kind = "timeout" })
pending("lock_users").promise:resolve(managed({ user(1, "Alice", "1357"), user(2, "Carol", "8642") }))
T.eq("the read shows Carol, so the add counts", Properties["Last Command Result"], "Added user 2 (Carol)")
openUsers(managed({ user(1, "Alice", "1357"), user(2, "Carol", "8642") }))
ReceivedFromProxy(5001, "DELETE_USER", { USER_ID = "2" })
-- A delete reads the user afresh first, so one changed or gone elsewhere is refused.
pending("lock_users").promise:resolve(managed({ user(1, "Alice", "1357"), user(2, "Carol", "8642") }))
local deleted = pending("lock_user_change")
T.eq("delete by slot", asked(deleted), { action = "delete", slot = 2 })
owner:destroy()

T.section("A user changed in Home Assistant since Users was opened is left alone")
owner = lock({})
rig.send("snapshot", "locked")
pending("lock_users").promise:resolve(managed({ user(1, "Alice", nil) }))
local STALE = "that user changed elsewhere since Users was opened. Open Users again"
openUsers(managed({ user(1, "Alice", "1357") }))
ReceivedFromProxy(5001, "DELETE_USER", { USER_ID = "1" })
pending("lock_users").promise:resolve(managed({ user(1, "Dana", nil) }))
T.eq("someone else in Alice's slot is not deleted", pending("lock_user_change"), nil)
T.eq("and the result says why", Properties["Last Command Result"], "Deleting Alice failed: " .. STALE)
openUsers(managed({ user(1, "Alice", "1357") }))
ReceivedFromProxy(5001, "EDIT_USER", { USER_ID = "1", USER_NAME = "Alice", PASSCODE = "1357", IS_ACTIVE = "true" })
pending("lock_users").promise:resolve(managed({ user(1, "Alice", "1357", false) }))
T.eq("a user turned off is not turned on again", pending("lock_user_change"), nil)
T.eq("and the result says why", Properties["Last Command Result"], "Saving Alice failed: " .. STALE)
local function scheduled(pin, active)
  return managed({
    codec.object({ slot = 1, name = "Alice", pin = pin, active = active, enabled = true, in_sync = true }),
  })
end
openUsers(scheduled("1357", true))
ReceivedFromProxy(5001, "DELETE_USER", { USER_ID = "1" })
pending("lock_users").promise:resolve(scheduled(nil, false))
T.eq("a schedule that ended is no change", asked(pending("lock_user_change")), { action = "delete", slot = 1 })
owner:destroy()

T.section("Users still open on the last lock change nothing on the next one")
for _, command in ipairs({ "ADD_USER", "EDIT_USER", "DELETE_USER" }) do
  owner = lock({})
  rig.send("snapshot", "locked")
  pending("lock_users").promise:resolve(managed({ user(1, "Alice", nil) }))
  openUsers(managed({ user(1, "Alice", "1357") }))
  rig.bind("lock.other")
  ReceivedFromProxy(5001, command, { USER_ID = "1", USER_NAME = "Carol", PASSCODE = "8642", IS_ACTIVE = "true" })
  T.eq(command .. " is not sent", pending("lock_user_change"), nil)
  owner:destroy()
end

T.section("The same lock bound again keeps what it showed")
owner = lock()
rig.send("snapshot", "locked", { lock_battery = 64 })
rig.bind("lock.fixture")
T.eq("its battery", var("BATTERY_PERCENT"), 64)
owner:destroy()

-------------------------------------------------------------------------------------------------------------------
T.section("History: the last week's settled changes, newest first, once per run")
owner = lock()
rig.send("snapshot", "locked")
ReceivedFromProxy(5001, "REQUEST_HISTORY")
local history = pending("lock_history")
T.truthy("since a week ago", math.abs(os.time() - asked(history).since - 7 * 86400) <= 5)
history.promise:resolve(codec.object({
  changes = codec.array({
    codec.object({ state = "unlocked", at = 200, by = "Keypad 1" }),
    codec.object({ state = "locking", at = 150 }),
    codec.object({ state = "locked", at = 100 }),
    codec.object({ state = "locked", at = 90 }),
    codec.object({ state = "mystery", at = 50 }),
  }),
}))
local listed = rig.lastNote("HISTORY") or ""
T.eq("two changes, the moves and unknown states left out", select(2, listed:gsub("<history_item>", "")), 2)
T.truthy("who made one", listed:find("<source>Keypad 1</source>", 1, true))
T.truthy("Home Assistant otherwise", listed:find("<source>Home Assistant</source>", 1, true))
T.truthy(
  "a run is listed from when the lock got there",
  listed:find("<time>" .. os.date("%I:%M:%S %p", 90) .. "</time>", 1, true)
)
T.falsy("not when it last said so", listed:find("<time>" .. os.date("%I:%M:%S %p", 100) .. "</time>", 1, true))
local many = {}
for i = 1, 120 do
  many[i] = codec.object({ state = i % 2 == 0 and "locked" or "unlocked", at = 10000 - i })
end
ReceivedFromProxy(5001, "REQUEST_HISTORY")
pending("lock_history").promise:resolve(codec.object({ changes = codec.array(many) }))
listed = rig.lastNote("HISTORY") or ""
T.eq("at most the suite's limit", select(2, listed:gsub("<history_item>", "")), lockRules.HISTORY_ITEMS)
ReceivedFromProxy(5001, "REQUEST_HISTORY")
pending("lock_history").promise:reject({ kind = "timeout" })
T.truthy(
  "a failed read says so",
  (rig.lastNote("HISTORY") or ""):find(
    "Could not read this lock&apos;s history: Home Assistant took too long to respond.",
    1,
    true
  )
)
owner:destroy()

T.finish()
