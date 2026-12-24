local T = require("testlib")
local clock = require("c4_fixtures").virtualClock()
local fixtures = require("ha_fixtures")
local codec = require("ha.codec")
local deferred = require("deferred")
local ids = require("ha.identities")
local metrics = require("ha.performance").shared
local operations = require("ha.operations")
local values = require("lib.values")

local target = "switch.lab"
local ready, current = false, true
local feedbackChanges = 0
local rig
local consumer = { readiness = {} }
function consumer.readiness:view(entity)
  return { evidence_ready = ready and entity == target }
end
function consumer:_current()
  if not current then
    rig.owner:lost()
    return false
  end
  return true
end
function consumer:request(operation, entity, arguments)
  local promise = deferred.new()
  if not self:_current() then
    promise:reject({ kind = "retired" })
    return promise
  end
  rig.requests[#rig.requests + 1] = {
    rpc = operation == "read_load" and { entity = entity, operation = operation }
      or assert(operations.build(operation, entity, arguments)),
    promise = promise,
  }
  return promise
end
local bindArgs = {
  false,
  function()
    feedbackChanges = feedbackChanges + 1
  end,
}
rig = fixtures.adapter("ha.switch-adapter", target, { consumer = consumer, bindArgs = bindArgs, bind = false })
local adapter = rig.owner
local function state(kind, value, entity)
  rig.send(kind, value, nil, entity)
end
local function icon(id, label)
  return { binding = ids.proxy, command = "ICON_CHANGED", params = { icon = id, icon_description = label } }
end

T.section("Navigator and relay have no authority before selected feedback")
T.eq("starting icon", rig.notes, { icon("unavailable", "Unavailable") })
rig.bind(target)
T.eq("On before snapshot", EC.TurnOn(), false)
T.eq("relay before snapshot", ReceivedFromProxy(ids.relay, "CLOSE"), false)
T.eq("Navigator before snapshot", ReceivedFromProxy(ids.proxy, "SELECT"), false)
T.eq("no commands before snapshot", #rig.requests, 0)
T.eq(
  "each declined command asks to check the connection",
  rig.results,
  { "disconnected", "disconnected", "disconnected" }
)
while #rig.results > 0 do
  table.remove(rig.results)
end
T.eq("no On or Off assertion", { TestCondition("IS_ON"), TestCondition("IS_OFF") }, { false, false })

T.section("Only exact selected state publishes a native icon and confirmed relay")
ready = true
state("snapshot", "on", "switch.foreign")
T.eq("foreign state ignored", #rig.notes, 1)
state("snapshot", "off")
T.eq("initial snapshot icon", rig.notes[2], icon("off", "Off"))
T.eq(
  "initial relay evidence",
  rig.notes[3],
  { binding = ids.relay, command = "STATE_OPENED", params = {}, direction = "NOTIFY" }
)
T.eq("snapshot does not replay events", #rig.events, 0)
T.eq("confirmed availability and state", { TestCondition("IS_AVAILABLE"), TestCondition("IS_OFF") }, { true, true })
T.eq("shared State variable", values:getValue("State").value, "Off")

T.section("Native command surfaces request exact services without optimistic feedback")
metrics:setEnabled(true)
ReceivedFromProxy(ids.proxy, "SELECT")
ReceivedFromProxy(ids.relay, "CLOSE")
ReceivedFromProxy(ids.links.bottom, "DO_CLICK")
EC.Toggle()
T.eq("button Push/Release does not double trigger a click", ReceivedFromProxy(ids.links.bottom, "DO_PUSH"), false)
T.eq("brightness not accepted", ReceivedFromProxy(ids.proxy, "SET_LEVEL", { LEVEL = "50" }), false)
T.eq("other bindings cannot issue relay commands", ReceivedFromProxy(42, "CLOSE"), nil)
T.eq("only supported native commands sent", #rig.requests, 4)
for i, action in ipairs({ "toggle", "turn_on", "turn_off", "toggle" }) do
  T.eq("exact load " .. i, rig.requests[i].rpc.target, { entity_id = target })
  T.eq("exact action " .. i, rig.requests[i].rpc.service, action)
  T.eq("no guessed action parameters " .. i, rig.requests[i].rpc.service_data, {})
end
rig.requests[1].promise:resolve({})
rig.requests[2].promise:reject({ kind = "timeout" })
T.eq("earlier completions do not replace the latest result", rig.results, {})
T.eq("no icon or relay from acceptance and failure", #rig.notes, 3)
state("state", "on")
T.eq("confirmed new icon", rig.notes[4], icon("on", "On"))
T.eq(
  "confirmed relay notification",
  rig.notes[5],
  { binding = ids.relay, command = "CLOSED", params = {}, direction = "NOTIFY" }
)
T.eq("one real state transition fires one event", rig.events, { ids.events.stateOn })
state("state", "on")
state("snapshot", "off")
T.eq("duplicates and new snapshots do not replay a transition", rig.events, { ids.events.stateOn })
T.eq(
  "a changed refresh is state-only relay feedback",
  rig.notes[#rig.notes],
  { binding = ids.relay, command = "STATE_OPENED", params = {}, direction = "NOTIFY" }
)
T.eq("local command timing counts", metrics:report().operations["switch.toggle"].count, 2)
T.eq(
  "local feedback timing captures distinct published states",
  metrics:report().operations["switch.feedback"].count,
  2
)
metrics:setEnabled(false)

T.section("Unavailable is not Open, and pending edits retire old relay authority")
state("state", "unavailable")
T.eq("unavailable icon", rig.notes[#rig.notes], icon("unavailable", "Unavailable"))
T.eq("native unavailable event", rig.events[#rig.events], ids.events.unavailable)
T.eq("no guessed Off on loss", TestCondition("IS_OFF"), false)
T.eq("no command on lost link", EC.TurnOff(), false)
T.eq("a declined command says the switch is unavailable", rig.results, { "unavailable" })
rig.requests[3].promise:resolve({})
T.eq("loss retired unresolved request result", rig.results, { "unavailable" })

state("snapshot", "off")
current = false
T.eq("pending edit prevents native command", EC.TurnOn(), false)
T.eq("pending edit clears icon", rig.notes[#rig.notes], icon("unavailable", "Unavailable"))
T.eq("pending edit sends no service", #rig.requests, 4)
current = true
rig.bind(nil)
state("snapshot", "on")
T.eq("buttons-only/unbound selection has no load state", TestCondition("IS_ON"), false)
T.eq("buttons-only/unbound selection cannot control a load", EC.Toggle(), false)

T.section("Legacy click packets use the current relay and Button Link bindings")
rig.bind(target)
local topClick = { ACTION = "2", BUTTON_ID = "0" }
T.eq("legacy click waits for selected feedback", ReceivedFromProxy(ids.links.top, "BUTTON_ACTION", topClick), false)
state("snapshot", "off")
local beforeCommands, beforeNotes = #rig.requests, #rig.notes
local packets = {
  { ids.links.top, topClick, "turn_on" },
  { ids.links.bottom, { ACTION = 2, BUTTON_ID = 1 }, "turn_off" },
  { ids.links.toggle, { ACTION = "2", BUTTON_ID = "2" }, "toggle" },
  { ids.links.toggle, { ACTION = "2", BUTTON_ID = "" }, "toggle" },
  { ids.relay, { ACTION = "2", BUTTON_ID = "3" }, "toggle" },
  { ids.links.top, { ACTION = 2, BUTTON_ID = 9 }, "toggle" },
  { ids.relay, topClick, "turn_on" },
}
for _, packet in ipairs(packets) do
  local count = #rig.requests
  T.eq("binding permits the legacy click", ReceivedFromProxy(packet[1], "BUTTON_ACTION", packet[2]), true)
  T.eq("click sends one service for its reported button", { #rig.requests, rig.requests[#rig.requests].rpc.service }, {
    count + 1,
    packet[3],
  })
end
for _, params in ipairs({
  { ACTION = "0", BUTTON_ID = "0" },
  { ACTION = "1", BUTTON_ID = "0" },
  { ACTION = "3", BUTTON_ID = "0" },
  { ACTION = "0x2", BUTTON_ID = "0" },
  { ACTION = "2" },
  { BUTTON_ID = "1" },
  { ACTION = "2", BUTTON_ID = "not a button" },
  { ACTION = "2", BUTTON_ID = false },
  { ACTION = true, BUTTON_ID = "0" },
  {},
}) do
  T.eq("non-click or malformed packet is ignored", ReceivedFromProxy(ids.relay, "BUTTON_ACTION", params), false)
end
for _, binding in ipairs({ ids.coordinatorBinding, ids.proxy, 200, 42 }) do
  T.falsy("unrelated binding cannot control the load", ReceivedFromProxy(binding, "BUTTON_ACTION", topClick))
end
T.eq("invalid and unrelated packets send no service", #rig.requests, beforeCommands + #packets)
T.eq("legacy commands do not publish speculative feedback", #rig.notes, beforeNotes)

T.section("Composer power actions and saved command IDs dispatch the same way")
local savedActions = {
  { "Turn On", "turn_on" },
  { "Turn Off", "turn_off" },
  { "Toggle", "toggle" },
  { "TurnOn", "turn_on" },
  { "TurnOff", "turn_off" },
}
for _, action in ipairs(savedActions) do
  local count = #rig.requests
  T.eq("Composer dispatch accepts " .. action[1], ExecuteCommand(action[1], {}), true)
  T.eq("Composer dispatch targets the selected load", { #rig.requests, rig.requests[#rig.requests].rpc.service }, {
    count + 1,
    action[2],
  })
end

T.section("An older success cannot replace the latest timeout")
rig.bind(target)
state("snapshot", "off")
EC.TurnOn()
local older = rig.requests[#rig.requests].promise
EC.TurnOff()
rig.requests[#rig.requests].promise:reject({ kind = "timeout" })
older:resolve({})
T.eq("latest failure is the visible result", rig.results[#rig.results], "timeout")

T.section("An accepted service with missing feedback gets one exact recovery read")
rig.bind(target)
state("snapshot", "off")
local start = #rig.requests
local eventCount = #rig.events
EC.TurnOn()
rig.requests[#rig.requests].promise:resolve({})
T.eq("service acceptance leaves confirmed power alone", TestCondition("IS_OFF"), true)
clock.run(2999)
T.eq("wait for normal push first", #rig.requests, start + 1)
clock.run(1)
T.eq(
  "read only the currently selected load",
  rig.requests[#rig.requests].rpc,
  { entity = target, operation = "read_load" }
)
if #rig.requests > start + 1 then
  rig.requests[#rig.requests].promise:resolve(
    codec.object({ entity_id = target, state = "on", attributes = codec.object({}) })
  )
end
T.eq("an exact read restores relay feedback", TestCondition("IS_ON"), true)
T.eq("an exact read does not replay a programming event", #rig.events, eventCount)
clock.run(10000)
T.eq("no follow-up polling", #rig.requests, start + 2)

T.section("Matching pushes retire confirmation without a read")
rig.bind(target)
state("snapshot", "off")
local healthyStart = #rig.requests
EC.TurnOn()
state("state", "on")
rig.requests[#rig.requests].promise:resolve({})
EC.TurnOff()
rig.requests[#rig.requests].promise:resolve({})
state("state", "off")
EC.TurnOff()
rig.requests[#rig.requests].promise:resolve({})
clock.run(10000)
T.eq("early, late and idempotent confirmation stay on the usual path", #rig.requests, healthyStart + 3)

T.section("Overlapping toggles wait for both results before one exact confirmation")
EC.Toggle()
local earlier = rig.requests[#rig.requests].promise
EC.Toggle()
local count = #rig.requests
rig.requests[count].promise:resolve({})
state("state", "on")
clock.run(3000)
T.eq("an earlier push does not finish the overlapping batch", #rig.requests, count)
earlier:resolve({})
clock.run(3000)
T.eq("overlap uses only one exact read", #rig.requests, count + 1)
local read = rig.requests[#rig.requests].promise
state("state", "off")
read:resolve(codec.object({ entity_id = target, state = "on", attributes = codec.object({}) }))
T.eq("a newer push wins over the outstanding read", TestCondition("IS_OFF"), true)

T.section("Failed feedback read retires control and clears on a fresh report")
EC.TurnOn()
rig.requests[#rig.requests].promise:reject({ kind = "timeout" })
T.eq("uncertain command result starts an exact read", rig.requests[#rig.requests].rpc.operation, "read_load")
rig.requests[#rig.requests].promise:reject({ kind = "timeout" })
T.eq("feedback loss is unavailable, not Off", { TestCondition("IS_AVAILABLE"), TestCondition("IS_OFF") }, {
  false,
  false,
})
T.eq("existing setup status is refreshed once", feedbackChanges, 1)
T.truthy("setup can distinguish a feedback failure", adapter.feedbackUnavailable)
state("snapshot", "on")
T.eq("fresh selected feedback restores control", TestCondition("IS_ON"), true)
T.falsy("fresh selected feedback clears the status", adapter.feedbackUnavailable)
EC.TurnOff()
rig.requests[#rig.requests].promise:reject({ kind = "permission_denied" })
clock.run(10000)
T.eq("definite rejection sends no read", rig.requests[#rig.requests].rpc.service, "turn_off")
T.eq("definite rejection retains confirmed state", TestCondition("IS_ON"), true)

T.section("A replacement selection ignores a late recovery read")
EC.TurnOff()
rig.requests[#rig.requests].promise:resolve({})
clock.run(3000)
local retiredRead = rig.requests[#rig.requests].promise
rig.bind(target)
state("snapshot", "on")
retiredRead:resolve(codec.object({ entity_id = target, state = "off", attributes = codec.object({}) }))
T.eq("late read cannot alter the replacement lifetime", TestCondition("IS_ON"), true)
T.eq("no swallowed timer or deferred errors", clock.errors, {})

T.section("Shared relay snapshot and transition contract")
require("extend.contracts").relay(state, function()
  for i = #rig.notes, 1, -1 do
    if rig.notes[i].binding == ids.relay then
      return rig.notes[i].command
    end
  end
end)

T.section("Permanent destruction retires old callbacks and preserves replacement handlers")
local old = RFP[ids.proxy]
local replacement = function() end
local beforeDestroy = #rig.requests
RFP[ids.proxy] = replacement
adapter:destroy()
adapter:start()
old(ids.proxy, "SELECT")
T.eq("stale handler cannot send", #rig.requests, beforeDestroy)
T.eq("replacement survives old cleanup", RFP[ids.proxy], replacement)
T.eq("owned relay and conditionals removed", { RFP[ids.relay], TC.IS_ON }, {})

T.section("A Relay controls and reports through its relay alone")
RFP[ids.proxy], RFP[ids.links.top] = nil, nil
local relay = require("ha.switch-adapter").relay()
local relayNotes = #rig.notes
relay:start()
relay:bind(consumer, target, function() end)
T.eq("no app button or Button Link", { RFP[ids.proxy], RFP[ids.links.top] }, {})
T.eq("nothing is reported before feedback", #rig.notes, relayNotes)
relay:message("snapshot", codec.object({ entity_id = target, state = "off", attributes = codec.object({}) }))
T.eq("the first state is a relay state and nothing else", { rig.notes[relayNotes + 1], rig.notes[relayNotes + 2] }, {
  { binding = ids.relay, command = "STATE_OPENED", params = {}, direction = "NOTIFY" },
})
ReceivedFromProxy(ids.relay, "CLOSE")
T.eq("closing it turns the switch on", rig.requests[#rig.requests].rpc.service, "turn_on")
relay:message("state", codec.object({ entity_id = target, state = "on", attributes = codec.object({}) }))
T.eq("Home Assistant's state closes it", rig.notes[#rig.notes].command, "CLOSED")
relayNotes = #rig.notes
OnBindingChanged(ids.relay, "RELAY", false)
T.eq("disconnecting reports nothing", #rig.notes, relayNotes)
OnBindingChanged(ids.relay, "RELAY", true)
T.eq("a device connected later gets the current state", { #rig.notes, rig.notes[#rig.notes].command }, {
  relayNotes + 1,
  "STATE_CLOSED",
})
relay:destroy()
T.finish()
