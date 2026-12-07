-- Actual shared modules, template promises/timers/persistence and wire codec.
-- Only Director calls and the authenticated HA boundary are faked.
local T = require("testlib")
local clock = require("c4_fixtures").virtualClock()
local codec = require("ha.codec")
local directory = arg[0]:match("^(.*[/])") or ""
local ids = require("ha.identities")
local deferred = require("deferred")
local haFixtures = require("ha_fixtures")
local Hub = require("ha.hub")
local Consumer = require("ha.consumer")
local contract = require("ha.contract")
local providers, peers = {}, {}
local inputIds, inputPeers, installed, legacyDeclarations, missingSuite = {}, {}, {}, {}, {}
local bindingReads = {}
local at = haFixtures.devices(10)
function C4:GetBoundProviderDevice(consumer, binding)
  return binding == (inputIds[consumer] or ids.coordinatorBinding) and providers[consumer] or 0
end
function C4:GetDevices(_)
  return installed
end
function C4:GetDeviceData(id, tag)
  return installed[id] and installed[id][tag]
end
function GetDeviceBindings(id, _, role, _, class)
  bindingReads[id] = (bindingReads[id] or 0) + 1
  if
    (class == ids.coordinatorClass and missingSuite[id])
    or (class == ids.legacyCoordinatorClass and not legacyDeclarations[id])
  then
    return {}
  end
  local classes = { { class = ids.coordinatorClass } }
  if legacyDeclarations[id] then
    classes[#classes + 1] = { class = ids.legacyCoordinatorClass }
  end
  if role == true then
    return { [ids.coordinatorBinding] = { boundconsumers = peers[id] or {}, bindingclasses = classes } }
  end
  if inputPeers[id] then
    return {
      [inputIds[id] or ids.coordinatorBinding] = {
        boundprovider = { bound = inputPeers[id] },
        bindingclasses = classes,
      },
    }
  end
  return {}
end
local wire = haFixtures.wire
local function bind(consumer, provider, class, binding)
  providers[consumer] = provider
  peers[provider] = peers[provider] or {}
  peers[provider][consumer] = {
    deviceid = consumer,
    bindingid = binding or inputIds[consumer] or 1,
    boundclasses = { class or ids.coordinatorClass },
  }
  inputPeers[consumer] = { deviceid = provider, bindingid = 1, boundclasses = { class or ids.coordinatorClass } }
end
local function state(entity, value)
  return wire({ entity_id = entity, state = value or "off", attributes = codec.object({}) })
end
local function fixture()
  providers, peers = {}, {}
  inputIds, inputPeers, installed, legacyDeclarations, missingSuite = {}, {}, {}, {}, {}
  local connection = { state = "connected", sent = {}, reads = {} }
  function connection:send(message)
    self.sent[#self.sent + 1] = wire(message)
    return not self.failSend
  end
  function connection:readState(entity)
    local promise = deferred.new()
    self.reads[#self.reads + 1] = { entity = entity, promise = promise }
    return promise
  end
  connection.catalogReads = {}
  function connection:readCatalog()
    local promise = deferred.new()
    self.catalogReads[#self.catalogReads + 1] = promise
    return promise
  end
  function connection:destroy()
    self.destroyed = true
  end
  function connection:recover()
    self.recoveries = (self.recoveries or 0) + 1
    self.onState("retrying")
    return true
  end
  local consumers, deliveries, requests = {}, {}, {}
  local hub = at(10, function()
    return Hub.new(connection, function(id, message)
      deliveries[#deliveries + 1] = { id = id, message = wire(message) }
      at(id, function()
        assert(consumers[id]:receive(wire(message)))
      end)
    end)
  end)
  -- These tests isolate transport/catalog transfer from the separately tested
  -- scoped registry boundary and family policy.
  hub.catalog.supplement = false
  hub.catalog.decorate = function(rows)
    for _, item in ipairs(rows) do
      item.families = codec.array({ "light", "switch" })
    end
    local promise = deferred.new()
    promise:resolve(rows)
    return promise
  end
  function SendSecretToDevice(provider, command, params)
    assert(command == "HA_SUITE_V1")
    requests[#requests + 1] = codec.decode(params.PAYLOAD)
    at(provider, function()
      hub:receive(codec.decode(params.PAYLOAD))
    end)
  end
  local f = { connection = connection, hub = hub, consumers = consumers, deliveries = deliveries, requests = requests }
  function f.consumer(id, options, onMessage)
    bind(id, 10)
    local c = at(id, function()
      return Consumer.new(onMessage, options)
    end)
    consumers[id] = c
    return c
  end
  function f.ack(id, success, result)
    at(10, function()
      connection.onMessage(
        wire({ type = "result", id = id, success = success ~= false, result = result or codec.null })
      )
    end)
  end
  function f.packet(id, event, bytes)
    at(10, function()
      connection.onMessage(wire({ type = "event", id = id, event = event }), bytes)
    end)
  end
  function f.reject(id, code)
    at(10, function()
      connection.onMessage(wire({ type = "result", id = id, success = false, error = { code = code } }))
    end)
  end
  function f.push(id, entity, value)
    f.packet(id, { variables = { trigger = { to_state = state(entity, value) } } })
  end
  function f.close()
    for id, consumer in pairs(consumers) do
      at(id, function()
        consumer:destroy()
      end)
    end
    at(10, function()
      hub:destroy()
    end)
  end
  function f.reload(skipAnnouncement)
    local old, oldReceive = hub, connection.onMessage
    at(10, function()
      old:destroy()
    end)
    connection.destroyed, connection.sent, connection.reads = nil, {}, {}
    local emit = old.emit
    hub = at(10, function()
      return Hub.new(connection, emit)
    end)
    f.hub = hub
    if not skipAnnouncement then
      at(10, function()
        hub:announce()
      end)
    end
    return old, oldReceive
  end
  return f
end

T.section("two consumers share an exact subscription and one initial read")
do
  local f = fixture()
  local a, b = f.consumer(21), f.consumer(22)
  T.truthy(
    "first selects",
    at(21, function()
      return a:select(codec.array({ "light.lab" }))
    end)
  )
  T.truthy(
    "second selects",
    at(22, function()
      return b:select(codec.array({ "light.lab" }))
    end)
  )
  T.eq("one subscription", #f.connection.sent, 1)
  local subscription = f.connection.sent[1]
  T.eq("subscription is scoped to selected entity", subscription.trigger.entity_id, "light.lab")
  T.eq("no read before subscribe acknowledgement", #f.connection.reads, 0)
  f.ack(subscription.id)
  T.eq("one shared exact read", #f.connection.reads, 1)
  T.eq("read target", f.connection.reads[1].entity, "light.lab")
  f.connection.reads[1].promise:resolve(state("light.lab"))
  local snapshots = {}
  for _, delivery in ipairs(f.deliveries) do
    if delivery.message.kind == "snapshot" then
      snapshots[#snapshots + 1] = delivery.id
    end
  end
  table.sort(snapshots)
  T.eq("snapshot reaches both consumers", snapshots, { 21, 22 })
  at(21, function()
    a:release()
  end)
  T.eq("releasing one retains shared subscription", #f.connection.sent, 1)
  local count = #f.deliveries
  f.push(subscription.id, "light.lab", "on")
  T.eq("steady-state push does not resend readiness", #f.deliveries, count + 1)
  T.eq("remaining consumer owns delivery", f.deliveries[count + 1].id, 22)
  clock.run(120000)
  T.eq("healthy connection does not poll", #f.connection.reads, 1)
  at(22, function()
    b:destroy()
  end)
  T.eq("last release unsubscribes", f.connection.sent[2].type, "unsubscribe_events")
  T.eq("unsubscribe references original subscription", f.connection.sent[2].subscription, subscription.id)
  f.ack(f.connection.sent[2].id)
  T.eq("all entities released", f.hub.entities, {})
  f.close()
end

T.section("a climate subscription waits for Home Assistant's temperature unit")
do
  local f = fixture()
  local units = {}
  function f.connection:climateScale()
    local promise = deferred.new()
    units[#units + 1] = promise
    return promise
  end
  local a = f.consumer(21)
  at(21, function()
    return a:select(codec.array({ "climate.hall" }))
  end)
  T.eq("no subscription before the unit is known", #f.connection.sent, 0)
  units[1]:resolve(nil)
  T.eq("a failed unit lookup does not subscribe", #f.connection.sent, 0)
  clock.run(1000)
  T.eq("a failed unit lookup is asked again", #units, 2)
  units[2]:resolve("°F")
  T.eq("the unit lets the subscription start", f.connection.sent[1].trigger.entity_id, "climate.hall")
  f.close()
end
do
  local f = fixture()
  function f.connection:climateScale()
    return deferred.new():resolve(nil)
  end
  local a = f.consumer(21)
  at(21, function()
    return a:select(codec.array({ "climate.hall" }))
  end)
  clock.run(10000)
  T.eq("a unit that never arrives still lets modes and fans subscribe", #f.connection.sent, 1)
  f.close()
end

T.section("selection diffs retain endpoints and reject older registrations")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  local old = wire(f.requests[1])
  f.ack(1)
  at(21, function()
    a:select(codec.array({ "light.lab", "event.paddle" }))
  end)
  T.eq("retained endpoint is not resubscribed", #f.connection.sent, 2)
  T.eq("only the added endpoint subscribes", f.connection.sent[2].trigger.entity_id, "event.paddle")
  T.falsy(
    "old selection rejected",
    at(10, function()
      return f.hub:receive(old)
    end)
  )
  T.eq("new membership survives", f.hub.consumers[21].selection, a.selection)
  local oldSession = a.session
  at(21, function()
    a:destroy()
  end)
  local newer = f.consumer(21)
  at(21, function()
    newer:select(codec.array({ "switch.lab" }))
  end)
  T.truthy("persisted lifetime advances", newer.session > oldSession)
  T.falsy(
    "old lifetime cannot replace new lifetime",
    at(10, function()
      return f.hub:receive(old)
    end)
  )
  T.eq("new lifetime retains its entity", f.hub.consumers[21].entities, { ["switch.lab"] = true })
  local latest = wire(f.requests[#f.requests])
  at(21, function()
    newer:release()
  end)
  T.falsy(
    "released registration cannot resurrect membership",
    at(10, function()
      return f.hub:receive(latest)
    end)
  )
  T.eq("released consumer absent", f.hub.consumers[21], nil)
  f.close()
end

T.section("late subscription acknowledgements and reads cannot recreate released resources")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  at(21, function()
    a:release()
  end)
  T.eq("pending subscription has not been prematurely unsubscribed", #f.connection.sent, 1)
  f.ack(1)
  T.eq("late ack is immediately unsubscribed", f.connection.sent[2].subscription, 1)
  T.eq("late ack does not start a read", #f.connection.reads, 0)
  f.ack(2)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(3)
  local read, count = f.connection.reads[1], #f.deliveries
  at(21, function()
    a:release()
  end)
  read.promise:resolve(state("light.lab", "on"))
  T.eq("released read has no deliveries", #f.deliveries, count)
  T.eq("released read creates no resource", f.hub.entities, {})
  f.close()
end

T.section("pushed feedback wins over an older coalesced read")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  f.push(1, "light.lab", "on")
  local count = #f.deliveries
  f.connection.reads[1].promise:resolve(state("light.lab", "off"))
  T.eq("old snapshot is not published", #f.deliveries, count)
  T.eq("pushed evidence retained", f.hub.entities["light.lab"].state.state, "on")
  f.close()
end

T.section("background snapshots bound HTTP work and reuse queued feedback")
do
  local f = fixture()
  for i = 1, 7 do
    local id, entity = 20 + i, "light.lab_" .. i
    local consumer = f.consumer(id)
    at(id, function()
      consumer:select(codec.array({ entity }))
    end)
    f.ack(f.connection.sent[#f.connection.sent].id)
  end
  T.eq("first four subscription confirmations start HTTP reads", #f.connection.reads, 4)
  local fifth = f.hub.entities["light.lab_5"]
  f.push(fifth.subscription, fifth.entity, "on")
  f.connection.reads[1].promise:resolve(state("light.lab_1"))
  T.eq("first free slot passes the entity that already got feedback", f.connection.reads[5].entity, "light.lab_6")
  T.eq("newer pushed state remains authoritative", fifth.state.state, "on")
  f.connection.reads[2].promise:reject({ kind = "permission_denied" })
  T.eq("failed dispatch frees its slot", f.connection.reads[6].entity, "light.lab_7")
  f.close()
end

T.section("recovery retires old queued reads and accepts a new wave")
do
  local f = fixture()
  for i = 1, 5 do
    local id, entity = 20 + i, "light.lab_" .. i
    local consumer = f.consumer(id)
    at(id, function()
      consumer:select(codec.array({ entity }))
    end)
    f.ack(f.connection.sent[#f.connection.sent].id)
  end
  f.connection.onState("retrying")
  f.connection.reads[1].promise:resolve(state("light.lab_1"))
  T.eq("old callbacks cannot dispatch old queued work", #f.connection.reads, 4)
  local firstNew = #f.connection.sent + 1
  f.connection.onState("connected")
  f.ack(f.connection.sent[firstNew].id)
  T.eq("new transport has an available slot", #f.connection.reads, 5)
  f.close()
end

T.section("a device registered before the Coordinator's first connection gets its state once it connects")
do
  local f = fixture()
  -- A Coordinator that starts without reaching Home Assistant, as after an
  -- update with a wrong address or before a token is entered.
  f.connection.state = "retrying"
  f.reload(true)
  T.eq("its epoch is 0 until the first connection", f.hub.epoch, 0)
  local c = f.consumer(21)
  T.truthy(
    "the device registers with the offline Coordinator",
    at(21, function()
      return c:select(codec.array({ "binary_sensor.wet" }))
    end)
  )
  T.eq("and takes its reply", c.boot, f.hub.boot)
  f.connection.onState("connected")
  f.ack(f.connection.sent[1].id)
  f.connection.reads[1].promise:resolve(state("binary_sensor.wet", "on"))
  T.truthy("and takes the first snapshot", c.readiness:view("binary_sensor.wet").snapshot)
  f.close()
end

T.section("binding ownership and strict wire shapes gate registrations and delivery")
do
  local f = fixture()
  local a = f.consumer(21)
  local good = wire({
    version = 1,
    op = "select",
    consumer = 21,
    session = a.session,
    selection = 1,
    entities = codec.array({ "light.lab" }),
  })
  for _, entities in ipairs({
    codec.object({}),
    codec.null,
    codec.array({ "light.lab", "light.lab" }),
    codec.array({ "camera.private" }),
    codec.array({ "light.lab?token=secret" }),
  }) do
    local bad = wire(good)
    bad.entities = entities
    T.falsy(
      "malformed selection refused",
      at(10, function()
        return f.hub:receive(bad)
      end)
    )
  end
  bind(21, 10, "FOREIGN_CLASS")
  T.falsy(
    "wrong binding class refused",
    at(10, function()
      return f.hub:receive(good)
    end)
  )
  bind(21, 10, ids.coordinatorClass, 99)
  T.falsy(
    "wrong consumer binding refused",
    at(10, function()
      return f.hub:receive(good)
    end)
  )
  bind(21, 11)
  T.falsy(
    "different Coordinator refused",
    at(10, function()
      return f.hub:receive(good)
    end)
  )
  bind(21, 10)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  local delivery = wire({
    version = 1,
    coordinator = 10,
    boot = f.hub.boot,
    epoch = f.hub.epoch,
    session = a.session,
    selection = a.selection,
    kind = "state",
    data = state("light.lab", "on"),
  })
  T.truthy(
    "owned evidence accepted",
    at(21, function()
      return a:receive(delivery)
    end)
  )
  for key, value in pairs({ coordinator = 11, session = a.session + 1, selection = a.selection + 1, version = 99 }) do
    local bad = wire(delivery)
    bad[key] = value
    T.falsy(
      "foreign correlation refused: " .. key,
      at(21, function()
        return a:receive(bad)
      end)
    )
  end
  delivery.data = state("switch.foreign")
  T.falsy(
    "foreign payload entity refused",
    at(21, function()
      return a:receive(delivery)
    end)
  )
  bind(21, 11)
  -- Director reports the binding change to the consumer.
  T.falsy(
    "changed binding immediately refuses old provider",
    at(21, function()
      return a:receive(wire(f.deliveries[1].message))
    end)
  )
  at(10, function()
    f.hub:prune()
  end)
  T.eq("unbound consumer pruned", f.hub.consumers[21], nil)
  T.eq("unbound resources released", f.hub.entities, {})
  f.close()
end

T.section("feedback checks only that the binding is still in place, not the whole binding list")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  f.connection.reads[1].promise:resolve(state("light.lab", "off"))
  local bound, providerReads = C4.GetBoundProviderDevice, 0
  function C4:GetBoundProviderDevice(...)
    providerReads = providerReads + 1
    return bound(self, ...)
  end
  bindingReads = {}
  local before = #f.deliveries
  for i = 1, 20 do
    f.push(1, "light.lab", i % 2 == 0 and "off" or "on")
  end
  T.eq(
    "a burst of 20 states reads no binding lists, only one bound-provider check per message",
    { #f.deliveries - before, bindingReads, providerReads },
    { 20, {}, 20 }
  )
  -- The consumer moves to another Coordinator, and Director tells both ends.
  bind(21, 11)
  at(10, function()
    f.hub:reconcileBindings()
  end)
  before = #f.deliveries
  f.push(1, "light.lab", "on")
  T.eq(
    "a binding change still stops delivery from the old Coordinator",
    { #f.deliveries - before, f.hub.consumers[21] },
    { 0, nil }
  )
  T.falsy(
    "and the consumer refuses the old Coordinator's messages",
    at(21, function()
      return a:receive(wire(f.deliveries[#f.deliveries].message))
    end)
  )
  C4.GetBoundProviderDevice = bound
  f.close()
end

T.section("an unbind Director reports before its own bindings catch up still cuts the device off")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "switch.lab" }))
  end)
  f.ack(1)
  -- Seen on a controller: Director calls the Coordinator's binding callback while
  -- its binding reads still show the device bound.
  local resets = #f.deliveries
  at(10, function()
    f.hub:reconcileBindings(21)
  end)
  T.eq(
    "the device Director reported unbound is released and not invited back",
    { f.hub.consumers[21], #f.deliveries - resets },
    { nil, 0 }
  )
  -- Director's bindings then catch up, and the child hears its own callback.
  providers[21], inputPeers[21] = nil, nil
  peers[10][21] = nil
  local sent, refused = #f.connection.sent, nil
  at(21, function()
    a:request("service", "switch.lab", wire({ action = "turn_on", parameters = codec.object({}) }))
      :next(nil, function(failure)
        refused = failure.kind
      end)
  end)
  T.eq(
    "the unbound child sends no command and lets go of the Coordinator",
    { #f.connection.sent - sent, a.provider, refused ~= nil },
    { 0, nil, true }
  )
  f.close()
end

T.section("a binding removed with no callback in time is caught on the next message, at both ends")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  f.connection.reads[1].promise:resolve(state("light.lab", "off"))
  -- Director's bindings change after its callbacks already ran against the old ones.
  providers[21], inputPeers[21] = nil, nil
  peers[10][21] = nil
  f.push(1, "light.lab", "on")
  T.eq(
    "the next state lets the child drop the Coordinator, which then forgets it",
    { a.provider, f.hub.consumers[21] },
    { nil, nil }
  )
  f.close()
end

T.section("transport loss invalidates read callbacks; synchronous send failure is contained")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  at(10, function()
    f.connection.onState("retrying")
  end)
  local count = #f.deliveries
  f.connection.reads[1].promise:resolve(state("light.lab", "on"))
  T.eq("old transport read ignored", #f.deliveries, count)
  at(10, function()
    f.connection.onState("connected")
  end)
  T.eq("reconnect reacquires only selected endpoint", f.connection.sent[2].trigger.entity_id, "light.lab")
  f.ack(2)
  T.eq("one fresh recovery read", #f.connection.reads, 2)
  f.close()
  local after = #f.deliveries
  f.connection.reads[2].promise:resolve(state("light.lab"))
  f.push(2, "light.lab", "on")
  T.eq("destroyed hub cannot publish", #f.deliveries, after)

  f = fixture()
  a = f.consumer(21)
  f.connection.failSend = true
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  T.eq("send failure settles pending operation", f.hub.pending, {})
  local function countFailures()
    local failures = 0
    for _, delivery in ipairs(f.deliveries) do
      if delivery.message.kind == "failure" then
        failures = failures + 1
      end
    end
    return failures
  end
  T.eq("first send failure settles once", countFailures(), 1)
  clock.run(11000)
  T.eq("bounded recovery reports one failure per attempt", countFailures(), 3)
  T.eq("bounded recovery stopped after three attempts", #f.connection.sent, 3)
  T.eq("failed attempts leave no response timers pending", f.hub.pending, {})
  f.close()
end

local function operation(f, consumer, kind, entity, arguments)
  local result = {}
  at(consumer.device, function()
    consumer:request(kind, entity, wire(arguments)):next(function(value)
      result.value = value
    end, function(failure)
      result.failure = failure
    end)
  end)
  return result
end
T.section("A one-shot load read is scoped, correlated and superseded by newer pushes")
do
  local f = fixture()
  local a, b = f.consumer(21), f.consumer(22)
  for _, c in ipairs({ a, b }) do
    at(c.device, function()
      c:select(codec.array({ "light.lab" }))
    end)
  end
  f.ack(1)
  at(10, function()
    f.connection.reads[1].promise:resolve(state("light.lab", "off"))
  end)
  local foreign = operation(f, a, "read_load", "light.other", {})
  local invalid = operation(f, a, "read_load", "light.lab", { extend = true })
  T.eq("foreign targets and expanded arguments are rejected before reading", {
    foreign.failure.kind,
    invalid.failure.kind,
    #f.connection.reads,
  }, { "unbound", "invalid_request", 1 })

  local own = operation(f, a, "read_load", "light.lab", codec.object({}))
  T.eq("verified subscription permits one authenticated read", {
    #f.connection.reads,
    f.connection.reads[2].entity,
  }, { 2, "light.lab" })
  f.push(1, "light.lab", "on")
  local before = #f.deliveries
  at(10, function()
    f.connection.reads[2].promise:resolve(state("light.lab", "off"))
  end)
  T.eq("only the requester receives the new evidence from the correlated result", {
    own.value.state,
    #f.deliveries - before,
    f.deliveries[#f.deliveries].id,
  }, { "on", 1, 21 })

  local retired = operation(f, a, "read_load", "light.lab", codec.object({}))
  at(21, function()
    a:select(codec.array({}))
  end)
  before = #f.deliveries
  at(10, function()
    f.connection.reads[3].promise:resolve(state("light.lab", "off"))
  end)
  T.eq("selection change retires the old result and leaves the other consumer alone", {
    retired.failure.kind,
    retired.value,
    #f.deliveries,
  }, { "retired", nil, before })
  local stalled = operation(f, b, "read_load", "light.lab", codec.object({}))
  clock.run(12000)
  T.eq("the exact read times out once", { stalled.failure.kind, #f.connection.reads }, { "timeout", 4 })
  before = #f.deliveries
  at(10, function()
    f.connection.reads[4].promise:resolve(state("light.lab", "off"))
  end)
  T.eq("a reply after the one-shot deadline cannot publish", #f.deliveries, before)
  f.close()
end

T.section("the child hears the Coordinator's failure as reported and waits past its deadline")
do
  local protocol = require("ha.protocol-operations")
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  f.connection.reads[1].promise:resolve(state("light.lab", "off"))
  -- Kinds a Home Assistant state read rejects with.
  for _, kind in ipairs({ "invalid_state", "invalid_entity", "read_failed", "not_found" }) do
    local read = operation(f, a, "read_load", "light.lab", codec.object({}))
    f.connection.reads[#f.connection.reads].promise:reject({ kind = kind })
    T.eq("a read refused as " .. kind .. " reaches the child as " .. kind, read.failure, { kind = kind })
  end
  for _, name in ipairs(protocol.names()) do
    local coordinator = protocol.coordinatorTimeout(name)
    T.truthy(
      name .. " waits on the child past the Coordinator's deadline",
      protocol.childTimeout(name) > (coordinator or 0)
    )
  end
  f.close()
end

T.section("concurrent selection deadlines are owned by their requesting device")
do
  local f = fixture()
  local a, b = f.consumer(21), f.consumer(22)
  for _, c in ipairs({ a, b }) do
    at(c.device, function()
      c:select(codec.array({}))
    end)
  end
  f.hub.catalog.refresh = function()
    error("resolving a cached choice must not refresh HA")
  end
  local revision = string.rep("f", 64)
  local device, registry = string.rep("d", 32), string.rep("e", 32)
  local choice = "device:" .. device .. ":" .. registry
  local query = { choice_id = choice, revision = revision, family = "light", prepare = true }
  f.hub.catalog.choice = function(_, key, family, expected)
    assert(key == choice and family == "light" and expected == revision)
    return {
      entity_id = key,
      name = "Wall load",
      attributes = {
        device_choice = {
          device_id = device,
          source_load = { entity_id = "light.lab", registry_id = registry },
        },
      },
    }
  end
  local replies = {}
  f.hub._request = function(_, _, reply)
    replies[#replies + 1] = reply
    return true
  end
  local first = operation(f, a, "resolve", nil, query)
  clock.run(5000)
  local second = operation(f, b, "resolve", nil, query)
  clock.run(35000)
  T.eq("first Coordinator deadline fires at 40 seconds", first.failure, { kind = "timeout" })
  T.eq("other device with the same sequence number retains its deadline", second.failure, nil)
  at(b.device, function()
    b:release()
  end)
  T.eq("only the current request is retired", second.failure, { kind = "retired" })
  at(10, function()
    replies[1](true, codec.object({}))
    replies[2](true, codec.object({}))
  end)
  T.eq("late preparation cannot acquire scope after timeout or release", #f.connection.sent, 0)
  f.close()
end

T.section("confirmed commissioning transfers only to the approving current child")
for _, scenario in ipairs({
  "apply",
  "prepared switch",
  "upgrade direct switch",
  "late registration",
  "decline",
  "changed during resolve",
  "changed at apply",
  "timeout",
}) do
  local f = fixture()
  local revision = string.rep("c", 64)
  local upgrade = scenario == "upgrade direct switch"
  local preparing = scenario == "prepared switch"
  local waiting = scenario == "changed during resolve" or scenario == "timeout"
  local prepareDevice = string.rep("d", 32)
  local registry = string.rep("e", 32)
  local load = { entity_id = "light.lab", registry_id = registry, domain = "light" }
  local query = {
    choice_id = upgrade and "switch.lab"
      or preparing and "device:" .. prepareDevice .. ":" .. registry
      or waiting and "device:" .. prepareDevice .. ":none"
      or "light.lab",
    revision = revision,
    family = (upgrade or preparing) and "switch" or "light",
    prepare = true,
  }
  f.hub.catalog.refresh = function()
    error("a revisioned transfer must resolve its choice from the already-loaded catalog")
  end
  f.hub.catalog.choice = function(_, key, family)
    assert(key == query.choice_id and family == query.family)
    return {
      entity_id = key,
      name = "Test light",
      attributes = {
        device_choice = preparing and { device_id = prepareDevice, source_load = wire(load) } or waiting and {
          device_id = prepareDevice,
        } or nil,
      },
      domain = "light",
    }
  end
  local child, applies, claims = nil, 0, 0
  child = f.consumer(21, {
    mayCommission = function(family, key)
      claims = claims + 1
      return family == query.family
        and key == query.choice_id
        and scenario ~= "decline"
        and (scenario ~= "changed at apply" or claims == 1)
    end,
    applyCommission = function(config)
      applies = applies + 1
      assert(config.controlled_load.entity_id == (preparing and load.entity_id or query.choice_id))
      -- Setup.activate publishes the selected variable and registers the new
      -- subscription before the child sends the final acknowledgement.
      child:select(codec.array({ config.controlled_load.entity_id }))
      return true
    end,
  })
  local function selectEmpty()
    at(21, function()
      child:select(codec.array({}))
    end)
  end
  if scenario ~= "late registration" then
    selectEmpty()
  end
  local outcome
  at(10, function()
    local transfer = upgrade and f.hub.transfer:directSwitch(21, query.choice_id, "Test switch")
      or f.hub.transfer:start(21, query)
    transfer:next(function(ok)
      outcome = ok
    end, function(err)
      outcome = err.kind
    end)
  end)
  if scenario == "late registration" then
    T.eq("no implicit setup before the child registers", claims, 0)
    selectEmpty()
  elseif scenario == "changed during resolve" then
    selectEmpty()
  elseif scenario == "timeout" then
    clock.run(45000)
  end
  if preparing then
    local preparation = f.connection.sent[1]
    T.eq(
      "commissioning scopes preparation to the selected registry entry",
      preparation.service_data.source_registry_id,
      registry
    )
    f.ack(preparation.id, true, {
      response = {
        version = 1,
        device_id = prepareDevice,
        input_ready = true,
        source_load = load,
        controlled_load = load,
        controlled_load_origin = "selected_endpoint",
        gesture_entity_id = "event.wall_paddle",
      },
    })
  elseif waiting then
    local preparation = f.connection.sent[1]
    if scenario == "changed during resolve" then
      f.ack(preparation.id, true, { response = { version = 1, device_id = prepareDevice, input_ready = false } })
    end
  end
  local expected = ({
    ["decline"] = "target_changed",
    ["changed during resolve"] = "retired",
    ["changed at apply"] = "configuration_unconfirmed",
    ["timeout"] = "timeout",
  })[scenario] or true
  T.eq("transfer result for " .. scenario, outcome, expected)
  T.eq("exactly the approved setup count for " .. scenario, applies, expected == true and 1 or 0)
  T.eq("completed transfer releases ownership", f.hub.transfer.job, nil)
  f.close()
end

local function service(f, consumer, action, parameters)
  return operation(
    f,
    consumer,
    "service",
    "light.lab",
    { action = action or "turn_on", parameters = codec.object(parameters or {}) }
  )
end

T.section("service acceptance reaches only its caller and never fabricates state")
do
  local f = fixture()
  local a, b = f.consumer(21), f.consumer(22)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  at(22, function()
    b:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  local result = service(f, a, "turn_on", { brightness = 73 })
  local rpc = f.connection.sent[#f.connection.sent]
  T.eq("service scopes its exact target", rpc.target, { entity_id = "light.lab" })
  T.eq("service fields preserved", { rpc.domain, rpc.service, rpc.service_data.brightness }, { "light", "turn_on", 73 })
  local before = #f.deliveries
  f.ack(rpc.id)
  T.eq("caller sees acceptance only", result.value, { status = "accepted" })
  T.eq("one targeted result", #f.deliveries, before + 1)
  T.eq("result belongs to initiating consumer", f.deliveries[#f.deliveries].id, a.device)
  T.eq("acceptance does not invent confirmed state", f.hub.entities["light.lab"].state, nil)
  local sent = #f.connection.sent
  T.falsy(
    "replayed operation refused",
    at(10, function()
      return f.hub:receive(wire(f.requests[#f.requests]))
    end)
  )
  T.eq("duplicate cannot command load twice", #f.connection.sent, sent)
  f.close()
end

local function switchRequest(f, consumer, entity, action)
  return operation(f, consumer, "service", entity, { action = action, parameters = codec.object({}) })
end

T.section("switch state can arrive before the service reply without overlapping commands")
do
  local f = fixture()
  local a, b, c = f.consumer(21), f.consumer(22), f.consumer(23)
  for _, item in ipairs({ { a, "switch.lab" }, { b, "switch.lab" }, { c, "switch.other" } }) do
    at(item[1].device, function()
      item[1]:select(codec.array({ item[2] }))
    end)
  end
  f.ack(1)
  f.ack(2)
  local on = switchRequest(f, a, "switch.lab", "turn_on")
  local onId = f.connection.sent[3].id
  f.push(1, "switch.lab", "on")
  T.eq("the load has already reported On", f.hub.entities["switch.lab"].state.state, "on")
  local off = switchRequest(f, b, "switch.lab", "turn_off")
  T.eq("the next command waits for the service reply", #f.connection.sent, 3)
  local other = switchRequest(f, c, "switch.other", "turn_on")
  T.eq("a different switch dispatches independently", f.connection.sent[4].target.entity_id, "switch.other")
  f.ack(f.connection.sent[4].id)
  T.eq("other switch remains responsive", other.value, { status = "accepted" })
  f.ack(onId)
  T.eq("first command completes normally", on.value, { status = "accepted" })
  T.eq("second command retains its target and action", {
    f.connection.sent[5].target.entity_id,
    f.connection.sent[5].service,
  }, { "switch.lab", "turn_off" })
  f.ack(f.connection.sent[5].id)
  T.eq("second caller receives its own result", off.value, { status = "accepted" })
  f.close()
end

T.section("switch queue expires unsent commands without replaying a timed-out service")
do
  local f = fixture()
  local a = f.consumer(21)
  at(a.device, function()
    a:select(codec.array({ "switch.lab" }))
  end)
  f.ack(1)
  local off = switchRequest(f, a, "switch.lab", "turn_off")
  local id = f.connection.sent[2].id
  local early = switchRequest(f, a, "switch.lab", "turn_on")
  clock.run(4000)
  T.eq("the queued intent expires", early.failure and early.failure.kind, "timeout")
  clock.run(5000)
  local late = switchRequest(f, a, "switch.lab", "toggle")
  clock.run(1000)
  T.eq("the unanswered service reports timeout", off.failure and off.failure.kind, "timeout")
  T.eq("later queued action is cancelled after the ambiguous outcome", late.failure and late.failure.kind, "timeout")
  f.ack(id)
  T.eq("no expired or ambiguous command is replayed", #f.connection.sent, 2)
  local fresh = switchRequest(f, a, "switch.lab", "turn_on")
  f.ack(f.connection.sent[3].id)
  T.eq("an explicit new command can proceed", fresh.value, { status = "accepted" })
  f.close()
end

T.section("saved switch actions share the lane and unavailable feedback retires waiting commands")
do
  local f = fixture()
  local a = f.consumer(21)
  at(a.device, function()
    a:select(codec.array({ "switch.lab" }))
  end)
  f.ack(1)
  f.push(1, "switch.lab", "off")
  switchRequest(f, a, "switch.lab", "turn_on")
  local saved
  at(10, function()
    f.hub:programmedService({ Service = "switch.turn_off", ["Entity ID"] = "switch.lab" }, function(ok)
      saved = ok
    end)
  end)
  local queued = switchRequest(f, a, "switch.lab", "toggle")
  T.eq("same-target entry points wait for the first result", #f.connection.sent, 2)
  f.push(1, "switch.lab", "unavailable")
  f.push(1, "switch.lab", "on")
  f.ack(f.connection.sent[2].id)
  T.eq("a load loss prevents queued writes even if it becomes available again", #f.connection.sent, 2)
  T.eq("saved action reports failure", saved, false)
  T.eq("child is notified that the load became unavailable", queued.failure and queued.failure.kind, "unavailable")
  at(10, function()
    f.hub:programmedService({ Service = "switch.turn_off", ["Entity ID"] = "switch.lab" }, function(ok)
      saved = ok
    end)
  end)
  f.ack(f.connection.sent[3].id)
  T.eq("a fresh saved command retains its reply", saved, true)
  f.close()
end

T.section("switch queue holds its active slot across selection changes")
do
  local f = fixture()
  local a, b = f.consumer(21), f.consumer(22)
  for _, c in ipairs({ a, b }) do
    at(c.device, function()
      c:select(codec.array({ "switch.lab" }))
    end)
  end
  f.ack(1)
  f.push(1, "switch.lab", "off")
  switchRequest(f, a, "switch.lab", "turn_on")
  switchRequest(f, a, "switch.lab", "toggle")
  local off = switchRequest(f, b, "switch.lab", "turn_off")
  at(a.device, function()
    a:select(codec.array({ "switch.other" }))
  end)
  T.eq("retiring a lease does not start a second command", #f.connection.sent, 3)
  f.ack(f.connection.sent[2].id)
  T.eq("only the current owner's queued operation dispatches", f.connection.sent[4].service, "turn_off")
  f.ack(f.connection.sent[4].id)
  T.eq("the remaining owner receives its result", off.value, { status = "accepted" })
  f.close()
end

T.section("service rejection, timeout and transport failure remain distinct")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  local rejected = service(f, a)
  f.ack(2, false, { error = "private-server-payload" })
  T.eq("rejected result is bounded", rejected.failure, { kind = "rejected" })
  local timedOut = service(f, a)
  clock.run(10000)
  T.eq("Coordinator deadline reports timeout", timedOut.failure, { kind = "timeout" })
  local after = #f.deliveries
  f.ack(3)
  T.eq("late success cannot replace timeout", #f.deliveries, after)
  local disconnected = service(f, a)
  at(10, function()
    f.connection.onState("retrying")
  end)
  T.eq("transport loss is not a timeout", disconnected.failure, { kind = "disconnected" })
  T.eq("failed operations fabricate no state", f.hub.entities["light.lab"].state, nil)
  f.close()
end

T.section("A refused alarm or lock code is told apart from other refusals")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  local function refuse(id, reason)
    at(10, function()
      f.connection.onMessage(wire({
        type = "result",
        id = id,
        success = false,
        error = { code = "service_validation_error", translation_key = reason, message = "private" },
      }))
    end)
  end
  local refused = service(f, a)
  refuse(2, "invalid_code")
  T.eq("Home Assistant's code refusal reaches the driver", refused.failure, { kind = "invalid_code" })
  local other = service(f, a)
  refuse(3, "zone_open")
  T.eq("any other refusal stays a plain rejection", other.failure, { kind = "rejected" })
  f.close()
end

T.section("A Media Player's app install reaches the Coordinator only for Media App packages")
do
  local savedInstall = InstallDrivers
  local installs, answer = {}, nil
  function InstallDrivers(packages)
    installs[#installs + 1] = packages
    answer = deferred.new()
    return answer
  end
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "media_player.lab" }))
  end)
  f.ack(1)
  local files = { "HA.Media.Apps.c4z" }
  local result = operation(f, a, "install_apps", "media_player.lab", { files = files })
  T.eq("the Coordinator installs exactly the requested package", installs, {
    { { name = "HA.Media.Apps.c4z" } },
  })
  answer:resolve({ "HA.Media.Apps.c4z" })
  T.eq("the player hears it is installed", result.value, { status = "installed" })
  local failed = operation(f, a, "install_apps", "media_player.lab", { files = files })
  answer:reject("could not write the driver store")
  T.eq("a failed install is reported as failed", failed.failure, { kind = "request_failed" })
  local foreign = operation(f, a, "install_apps", "media_player.lab", { files = { "HA.Coordinator.c4z" } })
  T.eq("another suite package is refused before the Coordinator", foreign.failure, { kind = "invalid_request" })
  local removed = operation(f, a, "install_apps", "media_player.lab", { files = { "HA.App.Custom.c4z" } })
  T.eq("so is an app driver the suite does not carry", removed.failure, { kind = "invalid_request" })
  local unselected = operation(f, a, "install_apps", "media_player.other", { files = files })
  T.eq("an entity the player did not select is refused", unselected.failure, { kind = "unbound" })
  T.eq("neither refusal reached the Coordinator", #installs, 2)
  local during = haFixtures.whileSuiteUpdatePending(function()
    return operation(f, a, "install_apps", "media_player.lab", { files = files })
  end)
  T.eq("a saved suite update refuses an app install", { during.failure, #installs }, { { kind = "busy" }, 2 })
  local slow = operation(f, a, "install_apps", "media_player.lab", { files = files })
  clock.run(45000)
  T.eq("an install with no answer times out", slow.failure, { kind = "timeout" })
  InstallDrivers = savedInstall
  f.close()
end

T.section("selection and lifetime changes retire outstanding service and preparation replies")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  local result = service(f, a)
  local old = f.connection.sent[#f.connection.sent].id
  at(21, function()
    a:select(codec.array({ "switch.lab" }))
  end)
  T.eq("old selection request retired locally", result.failure, { kind = "retired" })
  local count = #f.deliveries
  f.ack(old)
  T.eq("old selection result cannot publish", #f.deliveries, count)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  local pending = operation(f, a, "prepare", "light.lab", { device_id = string.rep("a", 32) })
  old = f.connection.sent[#f.connection.sent].id
  at(21, function()
    a:destroy()
  end)
  T.eq("old lifetime preparation retired locally", pending.failure, { kind = "retired" })
  local newer = f.consumer(21)
  at(21, function()
    newer:select(codec.array({ "light.lab" }))
  end)
  count = #f.deliveries
  f.ack(old, true, { response = { version = 1, device_id = string.rep("a", 32), input_ready = true } })
  T.eq("old lifetime preparation cannot publish", #f.deliveries, count)
  f.close()
end

T.section("preparation validates response identity and has a separate longer deadline")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  local args = { device_id = string.rep("a", 32), source_registry_id = string.rep("b", 32) }
  local prepared = operation(f, a, "prepare", "light.lab", args)
  T.eq(
    "only the companion preparation service is used",
    { f.connection.sent[2].domain, f.connection.sent[2].service, f.connection.sent[2].return_response },
    { "ha_gesture_bridge", "prepare_device", true }
  )
  clock.run(20000)
  T.eq("preparation is not prematurely timed out", prepared.failure, nil)
  local response = {
    version = 1,
    device_id = args.device_id,
    input_ready = false,
    source_load = { entity_id = "light.lab", registry_id = args.source_registry_id },
    gesture_entity_id = "event.paddle",
  }
  f.ack(2, true, { response = response })
  T.eq("prepared reply delivered", prepared.value.status, "prepared")
  T.eq("input readiness remains honest", prepared.value.prepared.input_ready, false)
  T.eq("preparation is not confirmed load state", f.hub.entities["light.lab"].state, nil)
  for _, change in ipairs({
    { device_id = string.rep("c", 32) },
    { version = 99 },
    { source_load = { entity_id = "light.foreign", registry_id = args.source_registry_id } },
    { gesture_entity_id = "switch.foreign" },
  }) do
    local invalid = operation(f, a, "prepare", "light.lab", args)
    local foreign = wire(response)
    for key, value in pairs(change) do
      foreign[key] = value
    end
    f.ack(f.connection.sent[#f.connection.sent].id, true, { response = foreign })
    T.eq(
      "foreign or malformed preparation rejected",
      invalid.failure,
      { kind = change.version and "unsupported_preparation_version" or "invalid_response" }
    )
  end
  local timeout = operation(f, a, "prepare", "light.lab", args)
  clock.run(30000)
  T.eq("preparation deadline is bounded", timeout.failure, { kind = "timeout" })
  f.close()
end

T.section("invalid or unselected operations stop before HA; missing Coordinator results time out")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  local count = #f.connection.sent
  for _, arguments in ipairs({
    { action = "turn_on", parameters = { entity_id = "light.foreign" } },
    { action = "turn_on", parameters = { brightness = 999 } },
    { action = "turn_off", parameters = { brightness = 1 } },
    { action = "delete", parameters = {} },
  }) do
    local invalid = operation(f, a, "service", "light.lab", arguments)
    T.eq("invalid operation refused locally", invalid.failure, { kind = "invalid_request" })
  end
  local foreign = operation(f, a, "service", "switch.foreign", { action = "toggle", parameters = {} })
  T.eq("unselected entity cannot be commanded", foreign.failure, { kind = "unbound" })
  T.eq("invalid operations send no HA calls", #f.connection.sent, count)
  f.ack(1)
  SendSecretToDevice = function() end
  local timeout = service(f, a)
  clock.run(15000)
  T.eq("C4 delivery/result silence also has a deadline", timeout.failure, { kind = "timeout" })
  f.close()
end

T.section("readiness separates preparation failure from healthy transport and entity evidence")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  local view = a.readiness:view("light.lab")
  T.truthy("bound Coordinator is a separate fact", view.binding)
  T.eq(
    "transport can be healthy before subscription",
    { view.transport, view.subscription, view.snapshot },
    { true, false, false }
  )
  f.ack(1)
  T.eq("subscription may be ready without snapshot", a.readiness:view("light.lab").snapshot, false)
  f.connection.reads[1].promise:resolve(state("light.lab", "on"))
  T.truthy("fresh selected evidence becomes ready", a.readiness:view("light.lab").evidence_ready)
  local result = operation(f, a, "prepare", "light.lab", { device_id = string.rep("a", 32) })
  T.eq("preparation is independently pending", a.readiness:view("light.lab").preparation, "pending")
  at(10, function()
    f.connection.onMessage(wire({
      type = "result",
      id = 2,
      success = false,
      error = { code = "not_allowed", message = "private-denied-details" },
    }))
  end)
  T.eq("permission failure is distinct", result.failure, { kind = "permission_denied" })
  view = a.readiness:view("light.lab")
  T.eq("preparation failure named", { view.preparation, view.preparation_error }, { "failed", "permission_denied" })
  T.truthy("preparation failure does not mark HA disconnected", view.transport)
  T.truthy("ordinary selected state remains available", view.evidence_ready)
  f.close()
end

T.section("scoped subscription rejection retries twice and then requires explicit recovery")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1, false)
  clock.run(999)
  T.eq("failure does not immediately loop", #f.connection.sent, 1)
  clock.run(1)
  f.ack(2, false)
  clock.run(2000)
  f.ack(3, false)
  clock.run(120000)
  T.eq("three attempts bound scoped recovery", #f.connection.sent, 3)
  T.eq("failed subscription never fetches state", #f.connection.reads, 0)
  T.truthy("scoped failure preserves transport readiness", a.readiness:view("light.lab").transport)
  at(10, function()
    f.hub:retry()
  end)
  T.eq("explicit retry can recover scope", #f.connection.sent, 4)
  f.ack(4)
  T.eq("successful retry reads exactly selected state", f.connection.reads[1].entity, "light.lab")
  f.close()
end

T.section("permission refusal is visible without automatic retry or broad fetch")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "event.paddle" }))
  end)
  at(10, function()
    f.connection.onMessage(wire({ type = "result", id = 1, success = false, error = { code = "unauthorized" } }))
  end)
  clock.run(120000)
  T.eq("permission failure is not retried", #f.connection.sent, 1)
  T.eq("permission failure performs no state query", #f.connection.reads, 0)
  T.eq("no broad subscribe fallback", f.connection.sent[1].trigger.entity_id, "event.paddle")
  f.close()
end

T.section("ambiguous subscription timeouts retire the socket with a bounded recovery budget")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  for attempt = 1, 3 do
    clock.run(10000)
    T.eq("timed-out socket retired", f.connection.recoveries, attempt)
    at(10, function()
      f.connection.onState("connected")
    end)
  end
  clock.run(120000)
  T.eq("ambiguous scope cannot cause infinite reconnects", f.connection.recoveries, 3)
  T.eq("no fourth subscription after budget", #f.connection.sent, 3)
  T.eq("unknown old subscriptions cannot publish", f.hub.entities["light.lab"].state, nil)
  f.ack(1)
  T.eq("old transport ack cannot start a read", #f.connection.reads, 0)
  f.close()
end

T.section("selected-state read retries are bounded and valid push stops recovery")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  for attempt = 1, 3 do
    f.connection.reads[attempt].promise:reject({ kind = "timeout" })
    clock.run(attempt * 1000)
  end
  clock.run(120000)
  T.eq("read budget ends after three exact reads", #f.connection.reads, 3)
  for _, read in ipairs(f.connection.reads) do
    T.eq("every retry retains the exact entity", read.entity, "light.lab")
  end
  f.push(1, "light.lab", "on")
  T.truthy("pushed evidence recovers entity without polling", a.readiness:view("light.lab").evidence_ready)
  clock.run(120000)
  T.eq("healthy state never polls", #f.connection.reads, 3)
  f.close()
end

T.section("reconnect and removed entities initialize snapshots without historical occurrences")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "event.paddle" }))
  end)
  f.ack(1)
  f.push(1, "event.paddle", "old-timestamp")
  T.eq("first pushed evidence is baseline snapshot", f.deliveries[#f.deliveries - 1].message.kind, "snapshot")
  f.push(1, "event.paddle", "new-timestamp")
  T.eq("subsequent evidence is live state", f.deliveries[#f.deliveries].message.kind, "state")
  at(10, function()
    f.connection.onState("retrying")
    f.connection.onState("connected")
  end)
  f.ack(2)
  f.push(2, "event.paddle", "last-stored-timestamp")
  T.eq("first reconnect evidence does not replay occurrence", f.deliveries[#f.deliveries - 1].message.kind, "snapshot")
  at(10, function()
    f.connection.onMessage(
      wire({ type = "event", id = 2, event = { variables = { trigger = { to_state = codec.null } } } })
    )
  end)
  T.eq("removed entity invalidates old snapshot", a.readiness:view("event.paddle").snapshot, false)
  T.truthy("removed entity does not mark HA disconnected", a.readiness:view("event.paddle").transport)
  f.connection.reads[2].promise:resolve(state("event.paddle", "stale-read"))
  T.eq("read predating removal cannot restore stale state", f.hub.entities["event.paddle"].state, nil)
  f.push(2, "event.paddle", "reappeared")
  T.eq("reappeared entity starts a new baseline", f.deliveries[#f.deliveries - 1].message.kind, "snapshot")
  f.close()
end

T.section("Coordinator connection retries one lost startup handshake")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  local forward = SendSecretToDevice
  SendSecretToDevice = function() end
  f.reload()
  T.eq("missing startup response leaves no selected lifetime", a.boot, nil)
  SendSecretToDevice = forward
  at(10, function()
    f.hub:announce(true)
  end)
  T.eq("second announcement recovers selection", a.boot, f.hub.boot)
  T.eq("recovers only the requested target", f.connection.sent[1].trigger.entity_id, "light.lab")
  local selection = a.selection
  at(10, function()
    f.hub:announce(true)
  end)
  T.eq("registered consumer stays on its active selection", a.selection, selection)
  f.close()
end

T.section("Binding reconciliation shares reciprocal evidence within a callback")
do
  local f = fixture()
  f.consumer(21)
  f.consumer(22)
  local read, reads = GetDeviceBindings, 0
  local announced = {}
  f.hub.emit = function(id, message)
    if message.kind == "reset" then
      announced[id] = true
    end
  end
  GetDeviceBindings = function(device, kind, provider, name, class)
    if device == 10 and provider == true and class == ids.coordinatorClass then
      reads = reads + 1
    end
    return read(device, kind, provider, name, class)
  end
  at(10, function()
    f.hub:reconcileBindings()
  end)
  T.eq(
    "one provider read proves both announcement recipients",
    { reads, announced },
    { 1, { [21] = true, [22] = true } }
  )
  peers[10][22], announced = nil, {}
  at(10, function()
    f.hub:reconcileBindings()
  end)
  T.eq("a new callback reads the changed binding", { reads, announced }, { 2, { [21] = true } })
  GetDeviceBindings = read
  f.close()
end

T.section("Bounded rejoin recovers without a Coordinator startup announcement")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  f.connection.reads[1].promise:resolve(state("light.lab", "on"))
  local selection = a.selection
  local old = f.reload(true)
  T.eq("old lifetime loses readiness", a.readiness:view("light.lab").transport, false)
  at(21, function()
    clock.run(1999)
  end)
  T.eq("replacement has no subscriptions until rejoin", #f.connection.sent, 0)
  at(21, function()
    clock.run(1)
  end)
  T.eq("rejoin retains the saved selection generation", a.selection, selection)
  T.truthy("rejoin accepts the replacement lifetime", a.boot > old.boot)
  T.eq("rejoin creates one exact subscription", f.connection.sent[1].trigger.entity_id, "light.lab")
  f.ack(f.connection.sent[1].id)
  T.eq("replacement issues one exact state read", #f.connection.reads, 1)
  if f.connection.reads[1] then
    f.connection.reads[1].promise:resolve(state("light.lab", "off"))
  end
  local requests = #f.requests
  at(21, function()
    clock.run(20000)
  end)
  T.eq("healthy rejoin does not poll", #f.requests, requests)
  f.close()
end

T.section("A retry reply does not create new HA traffic or forward to peers")
do
  local f = fixture()
  local a = f.consumer(21)
  local b = f.consumer(22)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  at(22, function()
    b:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  f.connection.reads[1].promise:resolve(state("light.lab", "on"))
  local sent, delivered = #f.connection.sent, #f.deliveries
  at(21, function()
    a:_send("select")
  end)
  T.eq(
    "exact retry requests no new HA reads or subscriptions",
    { #f.connection.sent, #f.connection.reads },
    { sent, 1 }
  )
  local recipients = {}
  for index = delivered + 1, #f.deliveries do
    recipients[#recipients + 1] = f.deliveries[index].id
  end
  T.eq("only original sender receives cached evidence", recipients, { 21, 21, 21 })
  f.close()
end

T.section("Coordinator reload re-registers selections and rejects old lifetime/transport deliveries")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  f.connection.reads[1].promise:resolve(state("light.lab", "on"))
  local oldMessage = wire(f.deliveries[#f.deliveries - 1].message)
  local oldBoot, oldSelection = f.hub.boot, a.selection
  local retired = {}
  f.hub.switchUpgrade = {
    destroy = function()
      retired.upgrade = true
    end,
  }
  f.hub.commissioning = {
    destroy = function()
      retired.commissioning = true
    end,
  }
  local oldHub, oldReceive = f.reload()
  T.eq(
    "the old Coordinator retires its setup and migration lifetimes",
    retired,
    { upgrade = true, commissioning = true }
  )
  T.truthy("replacement has a later persisted lifetime", f.hub.boot > oldBoot)
  T.truthy("announcement advances consumer selection", a.selection > oldSelection)
  T.eq("replacement recovers exact endpoint", f.connection.sent[1].trigger.entity_id, "light.lab")
  T.eq("consumer accepts replacement lifetime", a.boot, f.hub.boot)
  T.falsy(
    "old lifetime state cannot reach adapter",
    at(21, function()
      return a:receive(oldMessage)
    end)
  )
  T.falsy(
    "old reset cannot loop registration",
    at(21, function()
      return a:receive(wire({ version = 1, coordinator = 10, boot = oldBoot, kind = "reset" }))
    end)
  )
  local count = #f.connection.sent
  at(10, function()
    oldReceive(wire({ type = "result", id = 1, success = true, result = codec.null }))
    oldHub:retry()
    oldHub:announce()
  end)
  T.eq("obsolete Coordinator callbacks send nothing", #f.connection.sent, count)
  f.ack(1)
  f.connection.reads[1].promise:resolve(state("light.lab", "off"))
  oldMessage = wire(f.deliveries[#f.deliveries - 1].message)
  at(10, function()
    f.connection.onState("retrying")
    f.connection.onState("connected")
  end)
  T.falsy(
    "prior transport evidence is rejected",
    at(21, function()
      return a:receive(oldMessage)
    end)
  )
  oldMessage.kind, oldMessage.data = "selected", codec.object({})
  T.falsy(
    "old selection acknowledgement cannot roll back transport epoch",
    at(21, function()
      return a:receive(oldMessage)
    end)
  )
  f.close()
end

T.section("pending property and binding changes retire holds before any routing rejection")
do
  local f = fixture()
  local current, held = true, false
  local a = f.consumer(21, {
    isCurrent = function()
      return current
    end,
    cleanup = {
      function()
        held = false
      end,
    },
  })
  at(21, function()
    a:select(codec.array({ "event.paddle" }))
  end)
  held, current = true, false
  T.falsy(
    "unrelated payload cannot preserve old authority",
    at(21, function()
      return a:receive(codec.object({ version = 99 }))
    end)
  )
  T.eq("hold released before routing rejection", held, false)
  T.eq("old Coordinator membership released", f.hub.consumers[21], nil)
  current = true
  at(21, function()
    a:select(codec.array({ "event.other" }))
  end)
  held = true
  bind(21, 11)
  at(21, function()
    a:receive(codec.object({}))
  end)
  T.eq("changed binding releases held output", held, false)
  T.eq("changed binding clears readiness", a.readiness.binding, false)
  f.close()
end

T.section("fault-injected cleanup releases actual template Light work and prevents resurrection")
do
  local P = require("light_proxy_fake")
  local Light = require("lib.light")
  require("light_drivers").seedCapabilities({ supports_default_on = "False" })
  local proxy = P.install(clock)
  local commands = {}
  local light = Light.new({
    send = function(_, command)
      commands[#commands + 1] = command
    end,
    refresh = function() end,
    show = function() end,
  }, { api = 2, links = { top = 300, toggle = 301, bottom = 302 } })
  light:declare({ dims = true, color = false, fade = { kind = "walk", stepMs = 50 }, feedback = { refresh = false } })
  light:start()
  local f = fixture()
  local a
  local resurrected = false
  a = f.consumer(21, {
    cleanup = {
      function()
        error("private-cleanup-detail")
      end,
      function(reason)
        if reason == "destroyed" then
          light:destroy()
        else
          light:lost()
        end
      end,
      function()
        if a then
          resurrected = a:select(codec.array({ "light.foreign" }))
        end
      end,
    },
  })
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  f.ack(1)
  f.connection.reads[1].promise:resolve(state("light.lab", "on"))
  light:report({ kind = "push", on = true, level = 0.2 })
  proxy:send("RAMP_TO_LEVEL", { LEVEL = "80", TIME = "5000" })
  clock.run(100)
  local count = #commands
  local ok, _, output = T.capture(function()
    at(21, function()
      a:release()
    end)
  end)
  T.truthy("cleanup failure remains contained", ok)
  T.excludes("cleanup error body stays private", output, "private-cleanup-detail")
  clock.run(10000)
  T.eq("later cleanup stopped template-owned walked commands", #commands, count)
  T.eq("cleanup callback cannot recreate selection", resurrected, false)
  T.eq("released consumer holds no selection", a.wanted, nil)
  at(21, function()
    a:destroy()
  end)
  T.truthy("destruction retires the actual Light engine", light.destroyed)
  light:command({ kind = "on", source = "proxy" })
  clock.run(10000)
  T.eq("old engine cannot send after destruction", #commands, count)
  f.close()
  proxy:restore()
end

T.section("timer cancellation failure does not retain requests or memberships")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "switch.lab" }))
  end)
  f.ack(1)
  local outcomes = {}
  at(21, function()
    for i = 1, 2 do
      a:request("service", "switch.lab", wire({ action = "turn_on", parameters = codec.object({}) }))
        :next(nil, function(failure)
          outcomes[#outcomes + 1] = failure.kind
        end)
    end
  end)
  local cancel = CancelTimer
  CancelTimer = function()
    error("private-timer-cleanup-error")
  end
  local ok = pcall(function()
    at(21, function()
      a:destroy()
    end)
    f.close()
  end)
  CancelTimer = cancel
  T.truthy("all destruction stages ran despite failed cancellation", ok)
  T.eq("both consumer requests retired", outcomes, { "retired", "retired" })
  T.eq("Coordinator memberships retired", f.hub.consumers, {})
  T.eq("Coordinator entities retired", f.hub.entities, {})
  T.truthy("transport destruction still ran", f.connection.destroyed)
  local sent, delivered = #f.connection.sent, #f.deliveries
  clock.run(40000)
  T.eq("uncancelled obsolete timers cannot send", #f.connection.sent, sent)
  T.eq("uncancelled obsolete timers cannot publish", #f.deliveries, delivered)
end

local function catalogRow(entity, name)
  return wire({
    entity_id = entity,
    domain = entity:match("^([^%.]+)"),
    name = name or entity,
    attributes = codec.object({}),
  })
end
local function catalogReply(rows, rev, page, pages, total)
  return {
    response = {
      version = 1,
      revision = string.rep(rev or "a", 64),
      page = page or 1,
      pages = pages or 1,
      total = total or #rows,
      unchanged = false,
      entities = codec.array(rows),
    },
  }
end
local function browse(c, id, arguments)
  local outcome = {}
  at(id, function()
    c:request("catalog", nil, wire(arguments or codec.object({}))):next(function(data)
      outcome.data = data
    end, function(failure)
      outcome.failure = failure.kind
    end)
  end)
  return outcome
end

T.section("Quick Setup shows device types and rooms before any deployment")
do
  local f = fixture()
  f.hub.commissioning = {
    rooms = function()
      return { { id = 41, name = "Office" } }
    end,
    browseChoices = function()
      return deferred.new():resolve({
        existing = { ["switch.outlet"] = true },
        staged = { ["light.bulb"] = { family = "light", room_id = 41, name = "Side lamp" } },
      })
    end,
    execute = function()
      return deferred.new():reject({ kind = "suite_update_pending" })
    end,
    destroy = function() end,
  }
  local api = require("ha.commission-page")
  local page = require("lib.ui.page")
  local original, answer = page.send, nil
  page.send = function(_, data)
    answer = data
  end
  api.install(function()
    return f.hub
  end)
  local function tab(command, params)
    params.request = "quick"
    answer = nil
    at(10, function()
      UIR[command]({ DATA = C4:Base64Encode(JSON:encode(params)) })
    end)
    return answer
  end
  local status = tab("HA_ADD_GET", {})
  T.eq("room assignment comes from the project", status.rooms[1].name, "Office")
  T.eq(
    "supported setup filters",
    { status.setups[1].id, status.setups[2].id, status.setups[3].id },
    { "lighting", "light", "switch" }
  )
  tab("HA_ADD_BROWSE", { setup = "lighting" })
  f.ack(1, true, catalogReply({ catalogRow("switch.outlet"), catalogRow("light.bulb") }))
  T.eq("single combined list with no duplicate binary devices", answer.total, 2)
  T.eq(
    "defaults reflect the actual endpoint type",
    { answer.choices[1].family, answer.choices[2].family },
    { "light", "switch" }
  )
  T.eq("Quick Setup reports which rows already have a driver", answer.choices[2].existing, true)
  T.eq("Quick Setup supplies the saved fields to finish an earlier add", answer.choices[1].resume, {
    family = "light",
    room_id = 41,
    name = "Side lamp",
  })
  local revision = answer.revision
  for _, family in ipairs({ "light", "switch" }) do
    local filtered = tab("HA_ADD_BROWSE", { setup = family, revision = revision })
    T.eq(
      family .. " filter includes the correct physical type once",
      { filtered.total, filtered.choices[1].family },
      { 1, family }
    )
    T.eq("eligible presentation options survive filtering", filtered.choices[1].families, { "light", "switch" })
  end
  T.eq(
    "unsupported device type is rejected",
    tab("HA_ADD_BROWSE", { setup = "other" }).error,
    "Choose a device, a room and a name, then review your selection again."
  )
  T.eq(
    "an add during a driver update says when to try again",
    tab("HA_ADD_APPLY", { id = "preview" }).error,
    "A driver update is being installed. Add devices once it finishes."
  )
  T.eq("tab switching and room discovery need no other HA operation", #f.connection.sent, 1)
  page.send = original
  f.close()
end

T.section("two unconfigured consumers reuse one Coordinator catalog and revision check")
do
  local f = fixture()
  local a, b = f.consumer(21), f.consumer(22)
  at(21, function()
    a:select(codec.array({}))
  end)
  at(22, function()
    b:select(codec.array({}))
  end)
  T.eq("opening instances does not discover", #f.connection.sent, 0)
  local one, two = browse(a, 21), browse(b, 22)
  T.eq("concurrent picker openings coalesce", #f.connection.sent, 1)
  T.eq("read-only companion service", f.connection.sent[1].service, "get_devices")
  f.ack(1, true, catalogReply({ catalogRow("light.b"), catalogRow("switch.a") }))
  T.eq("first browser gets two rows", #one.data.entities, 2)
  T.eq("second browser reuses same dataset", two.data.revision, one.data.revision)
  T.eq("browsers add no selected state subscription", f.hub.entities, {})
  local firstSnapshot = f.hub.catalog.snapshot
  local check = browse(b, 22)
  T.eq("later opening supplies known revision", f.connection.sent[2].service_data.revision, string.rep("a", 64))
  f.ack(
    2,
    true,
    { response = { version = 1, revision = string.rep("a", 64), page = 1, pages = 1, total = 2, unchanged = true } }
  )
  T.truthy("unchanged revision retains sole dataset", f.hub.catalog.snapshot == firstSnapshot)
  T.eq("unchanged result still serves requested page", #check.data.entities, 2)
  local changed = browse(a, 21)
  f.ack(3, true, catalogReply({ catalogRow("light.new") }, "b"))
  T.eq("changed revision replaces data atomically", changed.data.entities[1].entity_id, "light.new")
  local stale = browse(b, 22, { cursor = 2, revision = string.rep("a", 64) })
  T.eq("old page cannot read a replacement snapshot", stale.failure, "revision_changed")
  T.eq("page rejection makes no HA request", #f.connection.sent, 3)
  f.close()
end

T.section("verified catalog view can omit all unchanged rows")
do
  local f = fixture()
  local a, b = f.consumer(21), f.consumer(22)
  at(21, function()
    a:select(codec.array({}))
  end)
  at(22, function()
    b:select(codec.array({}))
  end)
  local initial = browse(a, 21, { family = "light" })
  local response = catalogReply({ catalogRow("light.lab") })
  response.response.entities[1].is_group = true
  response.response.eligibility_version = 1
  f.ack(1, true, response)
  local view = assert(initial.data.view)
  local unchanged = catalogReply({}, "a", 1, 1, 1)
  unchanged.response.entities, unchanged.response.unchanged = nil, true
  unchanged.response.eligibility_version = 1
  local reused = browse(a, 21, { family = "light", known_view = view })
  f.ack(2, true, unchanged)
  T.eq(
    "matching verified view returns metadata only",
    { reused.data.unchanged, reused.data.view, reused.data.entities },
    { true, view }
  )
  local older = browse(a, 21, { family = "light" })
  f.ack(3, true, unchanged)
  T.eq("requests without hints keep the original page shape", #older.data.entities, 1)
  local other = browse(b, 22, { family = "light", known_view = view })
  f.ack(4, true, unchanged)
  T.truthy(
    "another consumer gets a full page and a different view",
    other.data.view ~= view and #other.data.entities == 1
  )
  T.eq(
    "hints cannot be used with an override that needs a separate names read",
    browse(a, 21, { family = "light", known_view = view, names_sensor = "sensor.names" }).failure,
    "invalid_request"
  )
  local changed = browse(a, 21, { family = "light", known_view = view })
  local newer = catalogReply({ catalogRow("light.new") }, "b")
  newer.response.entities[1].is_group = true
  newer.response.eligibility_version = 1
  f.ack(5, true, newer)
  T.truthy("changed revision returns a different view", changed.data.view ~= view and #changed.data.entities == 1)
  at(10, function()
    f.connection.onState("disconnected")
    f.connection.onState("connected")
  end)
  at(21, function()
    a:select(codec.array({}))
  end)
  local reconnected = browse(a, 21, { family = "light", known_view = changed.data.view })
  local newerUnchanged = catalogReply({}, "b", 1, 1, 1)
  newerUnchanged.response.entities, newerUnchanged.response.unchanged = nil, true
  newerUnchanged.response.eligibility_version = 1
  f.ack(f.connection.sent[#f.connection.sent].id, true, newerUnchanged)
  assert(reconnected.data, reconnected.failure)
  T.truthy(
    "reconnect requires a fresh page even at the same revision",
    reconnected.data.view ~= changed.data.view and #reconnected.data.entities == 1
  )
  f.close()
end

T.section("paged companion transfer publishes only a complete consistent catalog")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({}))
  end)
  local result = browse(a, 21)
  f.ack(1, true, catalogReply({ catalogRow("light.a") }, "a", 1, 2, 2))
  T.eq("partial transfer is not published", f.hub.catalog.snapshot, nil)
  T.eq("next page retains known revision", f.connection.sent[2].service_data.revision, string.rep("a", 64))
  f.ack(2, true, catalogReply({ catalogRow("switch.b") }, "b", 2, 2, 2))
  T.eq("mid-transfer revision changes reject entire transfer", result.failure, "invalid_catalog")
  T.eq("invalid catalog never falls back to native", #f.connection.catalogReads, 0)
  T.eq("invalid transfer did not publish", f.hub.catalog.snapshot, nil)
  f.close()
end

T.section("only confirmed companion absence uses filtered native discovery")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({}))
  end)
  local denied = browse(a, 21)
  at(10, function()
    f.connection.onMessage(wire({ type = "result", id = 1, success = false, error = { code = "unauthorized" } }))
  end)
  T.eq("permission error stays distinct", denied.failure, "permission_denied")
  T.eq("permission denial has no native fallback", #f.connection.catalogReads, 0)
  local result = browse(a, 21)
  at(10, function()
    f.connection.onMessage(wire({ type = "result", id = 2, success = false, error = { code = "not_found" } }))
  end)
  T.eq("absent companion starts one native read", #f.connection.catalogReads, 1)
  f.connection.catalogReads[1]:resolve(codec.array({ catalogRow("switch.native") }))
  T.eq("native endpoint remains selectable", result.data.entities[1].entity_id, "switch.native")
  T.eq("native source reported", result.data.source, "native")
  T.eq("repeat browse reuses native data", browse(a, 21).data.revision, result.data.revision)
  T.eq("no extra HA requests until explicit refresh", { #f.connection.sent, #f.connection.catalogReads }, { 2, 1 })
  local failure = browse(a, 21, { refresh = true })
  at(10, function()
    f.connection.onMessage(wire({ type = "result", id = 3, success = false, error = { code = "not_found" } }))
  end)
  f.connection.catalogReads[2]:reject({ kind = "permission_denied" })
  T.eq("filtered read failure is actionable", failure.failure, "permission_denied")
  T.eq("failure retains last complete dataset", f.hub.catalog.snapshot.rows[1].entity_id, "switch.native")
  T.eq("failed scoped read never broadens its request", #f.connection.catalogReads, 2)
  f.close()
end

T.section("released callers and prior Coordinator transport cannot publish catalog work")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({}))
  end)
  local result = browse(a, 21)
  at(21, function()
    a:release()
  end)
  local before = #f.deliveries
  f.ack(1, true, catalogReply({ catalogRow("light.lab") }))
  T.eq("retired caller gets no catalog result", #f.deliveries, before)
  T.eq("retired caller promise rejected", result.failure, "retired")
  at(21, function()
    a:select(codec.array({}))
  end)
  local stale = browse(a, 21)
  at(10, function()
    f.connection.onState("retrying")
  end)
  f.ack(2, true, catalogReply({ catalogRow("light.foreign") }, "b"))
  T.eq("old catalog result cannot replace saved dataset", f.hub.catalog.snapshot.rows[1].entity_id, "light.lab")
  T.eq("old transport catalog becomes unverified", f.hub.catalog.verified, nil)
  T.eq("request retired on transport change", stale.failure, "disconnected")
  f.close()
end

T.section("catalog cursor pages remain bounded and do not rediscover")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({}))
  end)
  local rows = {}
  for i = 1, 75 do
    rows[i] = catalogRow(string.format("light.endpoint_%03d", i))
  end
  local first = browse(a, 21)
  f.ack(1, true, catalogReply(rows))
  T.eq("first IPC page contains at most fifty choices", #first.data.entities, 50)
  T.eq("next cursor records exact following offset", first.data.next_cursor, 51)
  local nextPage = browse(a, 21, { cursor = 51, revision = first.data.revision })
  T.eq("second page completes the dataset", #nextPage.data.entities, 25)
  T.eq("last page has explicit null cursor", nextPage.data.next_cursor, codec.null)
  T.eq("cursor page requires no new HA request", #f.connection.sent, 1)
  f.close()
end

T.section("catalog invalid/version/timeout errors never widen discovery")
for _, mode in ipairs({ "version", "duplicate", "timeout" }) do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({}))
  end)
  local result = browse(a, 21)
  if mode == "timeout" then
    clock.run(10000)
  else
    local response = catalogReply({ catalogRow("light.a"), catalogRow("light.a") })
    if mode == "version" then
      response.response.version = 2
    end
    f.ack(1, true, response)
  end
  T.eq(
    mode .. " remains a distinct failure",
    result.failure,
    mode == "version" and "unsupported_catalog_version" or mode == "timeout" and "timeout" or "invalid_catalog"
  )
  T.eq(mode .. " has no native fallback", #f.connection.catalogReads, 0)
  T.eq(mode .. " makes no broad request", #f.connection.sent, 1)
  f.close()
end

T.section("passive runtime profiling measures accepted and retired work without changing control")
do
  local metrics = require("ha.performance").shared
  metrics:reset()
  metrics:setEnabled(true)
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "light.lab" }))
  end)
  clock.run(5)
  f.ack(1)
  f.connection.reads[1].promise:resolve(state("light.lab", "off"))
  local accepted
  at(21, function()
    a:request("service", "light.lab", wire({ action = "turn_on", parameters = codec.object({}) })):next(function(value)
      accepted = value.status
    end)
  end)
  clock.run(7)
  f.ack(2)
  T.eq("profiling preserves service result", accepted, "accepted")
  T.eq("acceptance does not fabricate confirmed state", f.hub.entities["light.lab"].state.state, "off")
  local measurement = metrics:report().operations["request.light.on"]
  T.eq("actual correlated request recorded", measurement.count, 1)
  T.eq("request interval uses driver clock", measurement.max_ms, 7)
  at(21, function()
    a:request("service", "light.lab", wire({ action = "turn_off", parameters = codec.object({}) }))
    a:release()
  end)
  T.eq(
    "retired work has its own measured outcome",
    metrics:report().operations["request.light.off"].outcomes.retired,
    1
  )
  T.eq("profiling does not preserve released authority", f.hub.consumers[21], nil)
  f.close()
  metrics:setEnabled(false)
  metrics:reset()
end

T.section("diagnostics never strengthen opaque HA result handling")
for _, enabled in ipairs({ false, true }) do
  local metrics = require("ha.performance").shared
  metrics:reset()
  metrics:setEnabled(enabled)
  for _, result in ipairs({ true, 42 }) do
    local f = fixture()
    local called = false
    at(10, function()
      f.hub:_request(
        { type = "subscribe_trigger", trigger = { platform = "state", entity_id = "light.lab" } },
        function(ok, value)
          called = ok and value == result
        end
      )
    end)
    local ok = pcall(f.ack, 1, true, result)
    T.truthy("opaque result remains safely observable with diagnostics " .. tostring(enabled), ok and called)
    T.eq("diagnostics cannot trigger transport recovery", f.connection.recoveries, nil)
    f.close()
  end
  metrics:setEnabled(false)
  metrics:reset()
end

T.section("gesture acknowledgment is optional and independent of control requests")
do
  local metrics = require("ha.performance").shared
  local f, entity = fixture(), "event.owned"
  local c = f.consumer(21)
  at(21, function()
    c:select(codec.array({ entity, "switch.other" }))
  end)
  f.ack(1)
  f.ack(2)
  local event = state(entity, "2026-11-17T12:00:00Z")
  event.attributes = codec.object({
    bridge_acknowledgment_version = 2,
    bridge_session_id = "event-session",
    gesture_session_id = "event-session",
    gesture_sequence = 5,
  })
  for _, read in ipairs(f.connection.reads) do
    read.promise:resolve(read.entity == entity and event or state(read.entity))
  end
  local argument = {
    entity_id = entity,
    bridge_session_id = "event-session",
    gesture_sequence = 5,
    receiver_received_epoch_ms = 100,
    receiver_processed_epoch_ms = 102,
    receiver_processing_ms = 2,
    receiver = "untrusted-supplied-receiver",
  }
  local function acknowledge(override)
    local data = {}
    for key, value in pairs(argument) do
      data[key] = value
    end
    for key, value in pairs(override or {}) do
      data[key] = value
    end
    return at(21, function()
      return c:acknowledge(data)
    end)
  end
  local before = #f.connection.sent
  metrics:setEnabled(false)
  T.eq("diagnostics disabled locally", acknowledge(), false)
  T.eq("disabled performs no HA operation", #f.connection.sent, before)
  metrics:setEnabled(true)
  T.eq("foreign entity never reaches the Hub", acknowledge({ entity_id = "event.foreign" }), false)
  T.eq("wrong session and future sequence never send", #f.connection.sent, before)
  acknowledge({ bridge_session_id = "stale" })
  acknowledge({ gesture_sequence = 6 })
  T.eq("unmatched evidence does not go to HA", #f.connection.sent, before)
  T.truthy("versioned diagnostic accepted by transport", acknowledge())
  local rpc = f.connection.sent[#f.connection.sent]
  T.eq("diagnostic backend fixed", { rpc.domain, rpc.service, rpc.service_data.receiver }, {
    "ha_gesture_bridge",
    "acknowledge",
    "control4:21",
  })
  T.eq("only supported diagnostic payload travels", rpc.service_data, {
    entity_id = entity,
    bridge_session_id = "event-session",
    gesture_sequence = 5,
    receiver = "control4:21",
    receiver_received_epoch_ms = 100,
    receiver_processed_epoch_ms = 102,
    receiver_processing_ms = 2,
  })
  T.eq("diagnostic shares no control request state", { next(c.pending), next(f.hub.pending) }, {})
  acknowledge()
  T.eq("duplicate acknowledged sequence blocked", #f.connection.sent, before + 1)
  at(21, function()
    c:request("service", "switch.other", codec.object({ action = "turn_on", parameters = codec.object({}) }))
  end)
  T.eq("normal control independently reaches HA", f.connection.sent[#f.connection.sent].service, "turn_on")
  f.ack(f.connection.sent[#f.connection.sent].id)
  f.close()
  metrics:setEnabled(false)
  metrics:reset()
end

T.section("Coordinator validates indicator changes independently against latest selected metadata")
do
  local f, entity = fixture(), "event.selected_indicator"
  local owner = f.consumer(21)
  at(21, function()
    owner:select(codec.array({ entity }))
  end)
  local args =
    { device = "device", control = "control", session = "bridge", id = "top", field = "color", value = "FF0000" }
  local function change(field, value)
    local settings = wire(args)
    if field then
      settings[field] = value
    end
    return operation(f, owner, "indicator", entity, settings)
  end
  T.eq("no service without a confirmed subscription", change().failure.kind, "indicator_unavailable")
  f.ack(1)
  local snapshot = wire({
    entity_id = entity,
    state = "unknown",
    attributes = {
      bridge_contract_version = "1.0",
      bridge_led_command_version = 2,
      bridge_led_version = 1,
      bridge_source_device_id = args.device,
      bridge_control_id = args.control,
      bridge_session_id = args.session,
      bridge_leds = codec.array({
        {
          id = args.id,
          available = true,
          label = "Test indicator",
          color_supported = true,
          colors = codec.array({ "FF0000" }),
          behaviors = codec.array({ "always_on" }),
        },
      }),
    },
  })
  f.connection.reads[1].promise:resolve(snapshot)
  T.eq("foreign source selection rejected", change("device", "other").failure.kind, "indicator_unavailable")
  T.eq("foreign control rejected", change("control", "other").failure.kind, "indicator_unavailable")
  T.eq("stale helper session rejected", change("session", "old").failure.kind, "indicator_unavailable")
  T.eq("stale palette value rejected", change("value", "00FF00").failure.kind, "indicator_unavailable")
  T.eq("all rejected changes produce no HA service", #f.connection.sent, 1)
  local good = change()
  T.eq(
    "only confirmed selected command is forwarded",
    f.connection.sent[2].service_data,
    { entity_id = entity, led_id = "top", color = "FF0000" }
  )
  f.ack(2)
  T.eq("only acceptance returned", good.value, { status = "accepted" })
  f.push(1, entity, "unavailable")
  T.eq("unavailable stops new updates", change().failure.kind, "indicator_unavailable")
  T.eq("no later service after unavailability", #f.connection.sent, 2)
  f.close()
end

T.section("Suite traffic validates mixed input IDs and retained legacy edges")
do
  local f = fixture()
  local light, other = f.consumer(21), f.consumer(22)
  inputIds[21], inputIds[23] = ids.lightCoordinatorBinding, ids.lightCoordinatorBinding
  installed[21] = { driverFileName = "HA.Light.c4z", model = "HA Light" }
  installed[10] = { driverFileName = "HA.Coordinator.c4z", model = "HA Coordinator" }
  legacyDeclarations[21], legacyDeclarations[10] = true, true
  bind(21, 10)
  T.eq("new canonical suite edge at 999 is accepted alongside the 1 edge", {
    contract.provider(21),
    contract.provider(22),
  }, { 10, 10 })
  bind(21, 10, ids.legacyCoordinatorClass)
  bindingReads = {}
  T.eq("canonical upgraded pair can retain the existing legacy wire", contract.provider(21), 10)
  T.eq("retained edge uses one fresh binding read per endpoint", bindingReads, { [21] = 1, [10] = 1 })
  at(21, function()
    light:select(codec.array({ "light.lab" }))
  end)
  at(22, function()
    other:select(codec.array({ "switch.lab" }))
  end)
  T.eq("both mixed consumers establish live suite registrations", {
    f.hub.consumers[21] ~= nil,
    f.hub.consumers[22] ~= nil,
  }, { true, true })
  bind(23, 10, ids.legacyCoordinatorClass)
  installed[23], legacyDeclarations[23], missingSuite[23] = installed[21], true, true
  T.eq("an original Light with the same filename and model cannot enter the suite", contract.provider(23), nil)
  installed[10].model = "Different model"
  T.eq("legacy class edge requires canonical provider proof", contract.provider(21), nil)
  installed[10].model = "HA Coordinator"
  missingSuite[10] = true
  T.eq("unupgraded Coordinator cannot enter the suite", contract.provider(21), nil)
  missingSuite[10] = nil
  legacyDeclarations[21] = nil
  T.eq("retained wire requires the Light to declare its legacy class", contract.provider(21), nil)
  legacyDeclarations[21] = true
  legacyDeclarations[10] = nil
  T.eq("retained wire requires the Coordinator to declare its legacy class", contract.provider(21), nil)
  legacyDeclarations[10] = true
  inputPeers[21].boundclasses = { ids.coordinatorClass }
  T.eq("both ends must agree on a bound class", contract.provider(21), nil)
  inputPeers[21].boundclasses = { ids.legacyCoordinatorClass }
  inputPeers[21].bindingid = 999
  T.eq("wrong provider binding cannot enter the suite", contract.provider(21), nil)
  inputPeers[21].bindingid = 1
  peers[10][21].bindingid = 1
  T.eq("wrong reciprocal consumer binding cannot enter the suite", contract.provider(21), nil)
  peers[10][21].bindingid = 999
  inputPeers[21].deviceid = 11
  T.eq("wrong reciprocal provider device cannot enter the suite", contract.provider(21), nil)
  inputPeers[21].deviceid = 10
  T.eq("the restored retained edge is accepted again", contract.provider(21), 10)
  installed[21] = { driverFileName = "HA.Thermostat.c4z", model = "HA Thermostat" }
  T.eq("every retained-input family may keep its predecessor's wire", contract.provider(21), 10)
  installed[21] = { driverFileName = "HA.Fan.4-speed.c4z", model = "HA Fan" }
  T.eq("a BP Fan speed variant keeps its predecessor's wire", contract.provider(21), 10)
  installed[21] = { driverFileName = "HA.Garage.Door.c4z", model = "HA Garage Door" }
  T.eq("a BP Garage Door keeps its predecessor's wire", contract.provider(21), 10)
  installed[21] = { driverFileName = "Control4.HA.Humidifier.c4z", model = "Control4.HA.Humidifier" }
  T.eq("a family without a retained input cannot use the legacy wire", contract.provider(21), nil)
  f.close()
end

T.section("A read returns its data to the child in pages")
do
  local dataReads = require("ha.data-reads")
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "media_player.lab", "lock.lab" }))
  end)
  clock.run(5)
  f.ack(1)
  f.ack(2)
  f.connection.reads[1].promise:resolve(state("media_player.lab", "playing"))
  f.connection.reads[2].promise:resolve(state("lock.lab", "locked"))
  local function read(entity, arguments)
    local outcome = {}
    at(21, function()
      a:request("data", entity, wire(arguments)):next(function(value)
        outcome.value = value
      end, function(failure)
        outcome.failure = failure.kind
      end)
    end)
    return outcome, f.connection.sent[#f.connection.sent]
  end
  local function pages()
    local count = 0
    for _, delivery in ipairs(f.deliveries) do
      local data = delivery.message.data
      if delivery.message.kind == "result" and data.operation == "data" and data.status == "data" then
        count = count + 1
      end
    end
    return count
  end

  local small, sent = read("media_player.lab", { read = "browse_media", parameters = { media_content_id = "library" } })
  T.eq("browsing asks Home Assistant for that player's library", sent.type, "media_player/browse_media")
  T.eq("for the child's own player", sent.entity_id, "media_player.lab")
  T.eq("at the level the child chose", sent.media_content_id, "library")
  f.ack(sent.id, true, { title = "Library", children = { { title = "Albums" } } })
  T.eq("a small result arrives whole", small.value and small.value.title, "Library")
  T.eq("in one page", pages(), 1)

  local children = {}
  for i = 1, 400 do
    children[i] = { title = "Café album " .. i, media_content_id = string.rep("x", 80) .. i }
  end
  local large, largeSent = read("media_player.lab", { read = "browse_media", parameters = { start = 0, count = 200 } })
  f.ack(largeSent.id, true, { title = "Albums", children = children })
  T.truthy("a larger page comes in several pages", pages() > 2)
  T.eq("and is put back together: the rows asked for, with the folder's length", {
    large.value and #large.value.children,
    large.value and large.value.children_total,
  }, { 200, 400 })
  T.eq("characters split across pages survive", large.value and large.value.children[200].title, "Café album 200")
  local sentBeforePage = #f.connection.sent
  local nextPage = read("media_player.lab", { read = "browse_media", parameters = { start = 200, count = 200 } })
  T.eq("a later page comes from the kept folder, without asking Home Assistant", {
    #f.connection.sent - sentBeforePage,
    nextPage.value and nextPage.value.children[200].title,
  }, { 0, "Café album 400" })
  local reopened = read("media_player.lab", { read = "browse_media", parameters = { start = 0, count = 50 } })
  T.eq("opening the folder again reads it fresh", #f.connection.sent - sentBeforePage, 1)
  local alsoOpening = read("media_player.lab", { read = "browse_media", parameters = { start = 50, count = 50 } })
  T.eq("a page asked for meanwhile shares that read", #f.connection.sent - sentBeforePage, 1)
  f.ack(f.connection.sent[#f.connection.sent].id, true, { title = "Albums", children = children })
  T.eq("and both get their rows", {
    reopened.value and reopened.value.children[1].title,
    alsoOpening.value and alsoOpening.value.children[1].title,
  }, { "Café album 1", "Café album 51" })

  -- A child that restarts while a folder is read leaves that folder readable.
  local abandoned = read("media_player.lab", { read = "browse_media", parameters = { media_content_id = "radio" } })
  local abandonedSent = f.connection.sent[#f.connection.sent]
  f.hub:_retireRequests(f.hub.consumers[21])
  f.ack(abandonedSent.id, true, { title = "Radio", children = { { title = "Station" } } })
  T.eq("a shared folder read still settles when the child that asked restarts", abandoned.value.title, "Radio")
  local sentBeforeRetry = #f.connection.sent
  local retried = read("media_player.lab", { read = "browse_media", parameters = { media_content_id = "radio" } })
  T.eq("and opening that folder again asks Home Assistant", #f.connection.sent - sentBeforeRetry, 1)
  f.ack(f.connection.sent[#f.connection.sent].id, true, { title = "Radio", children = {} })
  T.eq("which answers it", retried.value and retried.value.title, "Radio")

  local huge = {}
  for i = 1, 12000 do
    huge[i] = { title = "Station " .. i, media_content_id = "https://radio.example/" .. i }
  end
  local country, countrySent =
    read("media_player.lab", { read = "browse_media", parameters = { media_content_id = "country/US" } })
  f.ack(countrySent.id, true, { title = "United States", children = huge })
  T.eq("a folder of thousands of stations is served a page at a time", {
    country.value and #country.value.children,
    country.value and country.value.children_total,
  }, { 200, 12000 })

  local long = {}
  for i = 1, 200 do
    long[i] = { title = string.rep("y", 2000) .. i }
  end
  local before = pages()
  local oversized, oversizedSent =
    read("media_player.lab", { read = "browse_media", parameters = { media_content_id = "long" } })
  f.ack(oversizedSent.id, true, { children = long })
  T.eq("a page over the limit is refused", oversized.failure, "too_large")
  T.eq("and sends no pages", pages(), before)

  local missing, missingSent =
    read("media_player.lab", { read = "browse_media", parameters = { media_content_id = "gone" } })
  at(10, function()
    f.connection.onMessage(
      wire({ type = "result", id = missingSent.id, success = false, error = { code = "not_found" } })
    )
  end)
  T.eq("a Home Assistant error reaches the child", missing.failure, "not_found")

  local slow = read("media_player.lab", { read = "browse_media" })
  clock.run(30000)
  T.eq("a read Home Assistant does not answer times out", slow.failure, "timeout")

  -- A Music Assistant queue as Home Assistant 2026.12 returned it in the lab.
  local recorded = codec.decode(assert(io.open(directory .. "fixtures/music-assistant-get-queue.json")):read("*a"))
  local function queueReply(reply)
    local copy = wire(reply)
    copy.response = { ["media_player.lab"] = copy.response["media_player.lab_speaker"] }
    return copy
  end
  local queue, queueSent = read("media_player.lab", { read = "get_queue", parameters = { limit = 51, offset = 0 } })
  T.eq("the queue is a service that returns a response", queueSent.service, "get_queue")
  T.eq("from Music Assistant", queueSent.domain, "music_assistant")
  T.eq("asking for the response", queueSent.return_response, true)
  T.eq(
    "for the items from where the room asks",
    queueSent.service_data.limit .. "/" .. queueSent.service_data.offset,
    "51/0"
  )
  f.ack(queueSent.id, true, queueReply(recorded))
  local got = queue.value or {}
  T.eq("the child gets its own player's queue", got.items and #got.items, 4)
  T.eq("with where it plays and how long it is", got.current_index .. "/" .. got.total, "0/4")
  T.eq("each item with its title", got.items and got.items[2].title, "Open Road")
  T.eq("its artists", got.items and got.items[2].artist, "Lab Quartet")
  T.eq("its length", got.items and got.items[2].duration, 40)
  T.eq("and the ID that plays it", got.items and got.items[2].id, "b779381cd7734c2fa1e63dfdcfe9fba7")
  T.eq(
    "a public picture as it is",
    got.items and got.items[2].image,
    "http://music-assistant.local:8095/imageproxy?path=cover.jpg&size=256"
  )
  T.eq("never Home Assistant's own address", got.items and got.items[3].image, nil)
  T.eq("the playing item", got.current and got.current.title, "Morning")
  T.eq("and the next", got.next and got.next.title, "Open Road")
  T.eq("but not how Music Assistant streams it", got.current and got.current.stream_details, nil)

  local older, olderSent = read("media_player.lab", { read = "get_queue" })
  T.eq("without a limit Home Assistant is asked for no items", olderSent.service_data, nil)
  local before = queueReply(recorded)
  before.response["media_player.lab"].queue_items = nil
  f.ack(olderSent.id, true, before)
  T.eq("a reply without items has none", older.value and older.value.items, nil)
  T.eq("but has the next item", older.value and older.value.next and older.value.next.title, "Open Road")

  local refused, refusedSent = read("media_player.lab", { read = "get_queue", parameters = { limit = 51 } })
  at(10, function()
    f.connection.onMessage(wire({
      type = "result",
      id = refusedSent.id,
      success = false,
      error = { code = "invalid_format", message = "extra keys not allowed @ data['limit']" },
    }))
  end)
  T.eq("a Home Assistant without the limit says so", refused.failure, "unsupported")
  local other, otherSent = read("media_player.lab", { read = "get_queue" })
  at(10, function()
    f.connection.onMessage(wire({
      type = "result",
      id = otherSent.id,
      success = false,
      error = {
        code = "home_assistant_error",
        message = "Service call requested response data but did not match any entities",
      },
    }))
  end)
  T.eq("another player's refusal is a plain one", other.failure, "rejected")

  local chosen, chosenSent = read(
    "media_player.lab",
    { read = "play_queue_item", parameters = { queue_item_id = "b779381cd7734c2fa1e63dfdcfe9fba7" } }
  )
  T.eq("choosing an item plays it from the queue", chosenSent.service, "play_queue_item")
  T.eq("of Music Assistant", chosenSent.domain, "music_assistant")
  T.eq("on the child's own player", chosenSent.target.entity_id, "media_player.lab")
  f.ack(chosenSent.id, true, { context = {} })
  T.eq("and tells the child it played", chosen.value and chosen.value.played, true)

  -- Home Assistant's own picture addresses stay in the Coordinator.
  f.connection.config = { token = "fixture-token", origin = "https://ha.example:8123" }
  local imageReads = {}
  function f.connection:readImage(path)
    local pending = deferred.new()
    imageReads[#imageReads + 1] = { path = path, pending = pending }
    return pending
  end
  local savedName = C4.GetDriverFileName
  C4.GetDriverFileName = function()
    return "HA.Coordinator.c4z"
  end
  local pictured, picturedSent = read("media_player.lab", { read = "browse_media" })
  f.ack(picturedSent.id, true, {
    title = "Radio",
    children = {
      { title = "Logo", thumbnail = "/api/brands/integration/radio_browser/logo.png" },
      { title = "Station", thumbnail = "https://cdn.example/station.png" },
    },
  })
  local logo = pictured.value and pictured.value.children[1]
  T.eq("a browse gives Home Assistant's picture as an ID and a public one as it is", {
    logo and type(logo.image_id),
    logo and logo.image,
    pictured.value and pictured.value.children[2].image,
  }, { "string", nil, "https://cdn.example/station.png" })
  local thumbs = read("media_player.lab", { read = "thumbnails", parameters = { ids = { logo.image_id } } })
  T.eq(
    "asking for it reads that path through the Coordinator",
    imageReads[1] and imageReads[1].path,
    "/api/brands/integration/radio_browser/logo.png"
  )
  imageReads[1].pending:resolve("\137PNG\r\n\26\nlogo")
  local served = thumbs.value and thumbs.value[logo.image_id]
  T.truthy(
    "and the child gets the controller's address for it",
    type(served) == "string" and served:match("^controller://driver/HA%.Coordinator/thumb%-")
  )
  C4.GetDriverFileName = savedName

  local sentBefore = #f.connection.sent
  local lockRead = read("lock.lab", { read = "browse_media" })
  T.eq("a lock cannot browse", lockRead.failure, "invalid_request")
  local unknown = read("media_player.lab", { read = "call_service", parameters = { domain = "lock" } })
  T.eq("a read that is not listed is refused", unknown.failure, "invalid_request")
  local extra = read("media_player.lab", { read = "get_queue", parameters = { entity_id = "media_player.other" } })
  T.eq("a parameter the read does not take is refused", extra.failure, "invalid_request")
  local tooMany = read("media_player.lab", { read = "get_queue", parameters = { limit = 101 } })
  T.eq("a queue page past its most is refused", tooMany.failure, "invalid_request")
  local offsetAlone = read("media_player.lab", { read = "get_queue", parameters = { offset = 5 } })
  T.eq("an offset needs a limit, as Home Assistant says", offsetAlone.failure, "invalid_request")
  local strangeId = read("media_player.lab", { read = "play_queue_item", parameters = { queue_item_id = "a b" } })
  T.eq("a queue item ID that is not one is refused", strangeId.failure, "invalid_request")
  T.eq("and none reaches Home Assistant", #f.connection.sent, sentBefore)
  local notString = read("media_player.lab", { read = 5 })
  T.eq("the child refuses a read that is not named", notString.failure, "invalid_request")
  T.eq(
    "the Coordinator refuses an unlisted read sent to it directly",
    dataReads.build("media_player.lab", wire({ read = "call_service" })),
    nil
  )
  f.close()
end

-- Lock Code Manager 9.0.0's masked replies, as a test instance returned them.

-- Child 21 with lock.lab selected and its state read.
local function lockChild(f)
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "lock.lab" }))
  end)
  clock.run(5)
  f.ack(1)
  f.connection.reads[1].promise:resolve(state("lock.lab", "locked"))
  f.ack(f.connection.sent[#f.connection.sent].id)
  return a
end

T.section("A first-event read ends its subscription even when the child goes first")
do
  local f = fixture()
  local a = lockChild(f)
  at(21, function()
    a:request("data", "lock.lab", wire({ read = "lock_users" }))
  end)
  local subscribe = f.connection.sent[#f.connection.sent]
  at(21, function()
    a:release()
  end)
  f.ack(subscribe.id, true)
  local released = false
  for _, sent in ipairs(f.connection.sent) do
    released = released or (sent.type == "unsubscribe_events" and sent.subscription == subscribe.id)
  end
  T.eq("a subscription Home Assistant accepts after the child went away is ended", released, true)
  f.close()
end

T.section("A lock's users come from Lock Code Manager, and changes stay on the child's own lock")
do
  local recorded = haFixtures.lockCodeManager()
  local function forLab(value)
    local text = codec.encode(value):gsub("lock%.lcm_front_door", "lock.lab")
    return codec.decode(text)
  end
  local f = fixture()
  local a = lockChild(f)
  local lastPins
  local function read(arguments)
    local outcome = {}
    lastPins = arguments.parameters and arguments.parameters.pins
    at(21, function()
      a:request("data", "lock.lab", wire(arguments)):next(function(value)
        outcome.value = value
      end, function(failure)
        outcome.failure = failure.kind
      end)
    end)
    return outcome
  end
  local function last()
    return f.connection.sent[#f.connection.sent]
  end
  -- Answers the lock's slots: the subscription, its first event, and the
  -- release that must follow.
  local function answerSlots(event)
    local subscribe = last()
    T.eq("the lock's slots are asked for this lock only", subscribe.lock_entity_id, "lock.lab")
    T.eq("PINs are asked for only when the read asks for them", subscribe.reveal, lastPins)
    local count = #f.connection.sent
    f.ack(subscribe.id, true)
    f.packet(subscribe.id, event)
    local release
    for index = count + 1, #f.connection.sent do
      local sent = f.connection.sent[index]
      if sent.type == "unsubscribe_events" and sent.subscription == subscribe.id then
        release = sent
      end
    end
    T.eq("the subscription ends after its first event", release ~= nil, true)
    if release then
      f.ack(release.id, true)
    end
  end

  local listed = read({ read = "lock_users", parameters = { pins = true } })
  T.eq("users start with the lock's slots", last().type, "lock_code_manager/subscribe_lock_codes")
  -- The back door's recorded slots, where Bob's condition is off, on lock.lab.
  local revealed = forLab(recorded.lock_codes_lcm_back_door)
  revealed.lock_entity_id = "lock.lab"
  revealed.slots[1].configured_code = "2580"
  revealed.slots[2].configured_code = "not a PIN"
  answerSlots(revealed)
  local entry = last()
  T.eq("then the entry's locks", entry.type, "lock_code_manager/get_config_entry_data")
  T.eq("of the lock's own entry", entry.config_entry_id, recorded.entry_data.config_entry.entry_id)
  f.ack(entry.id, true, forLab(recorded.entry_data))
  local got = listed.value or {}
  T.eq("the lock is managed", got.managed, true)
  T.eq(
    "its users by slot",
    got.users and (got.users[1].slot .. got.users[1].name .. got.users[2].slot .. got.users[2].name),
    "1Alice2Bob"
  )
  T.eq("a user whose condition is off is not active", got.users and got.users[2].active, false)
  T.eq("and only what Users shows reaches the child", got.users and got.users[2].enabled, nil)
  T.eq("and in step with the lock", got.users and got.users[1].in_sync, true)
  T.eq(
    "each user's PIN as Lock Code Manager holds it, and none that is not digits",
    { got.users and got.users[1].pin, got.users and got.users[2].pin },
    { "2580", nil }
  )
  T.eq("the other locks that share the users", got.shared and got.shared[1], "LCM Back Door")
  T.eq("no entry id reaches the child", codec.encode(got):find("config_entry", 1, true), nil)

  local probe = read({ read = "lock_users" })
  answerSlots(revealed)
  f.ack(last().id, true, forLab(recorded.entry_data))
  T.eq("a read that does not ask for PINs gets none, even from a reply that holds them", {
    probe.value and probe.value.managed,
    probe.value and #probe.value.users,
    codec.encode(probe.value or {}):find("2580", 1, true),
  }, { true, 2, nil })

  local malformed = read({ read = "lock_users", parameters = { pins = true } })
  answerSlots({ lock_entity_id = "lock.lab", slots = codec.null })
  T.eq(
    -- An empty list is a lock with no users yet (below).
    "a reply without a list of slots fails the read, rather than reading as a lock without users",
    { malformed.value, malformed.failure ~= nil },
    { nil, true }
  )
  local unmanaged = read({ read = "lock_users" })
  f.reject(last().id, "not_found")
  T.eq("a lock Lock Code Manager does not know is not managed", unmanaged.value and unmanaged.value.managed, false)
  T.eq("and has no users", unmanaged.value and #unmanaged.value.users, 0)

  local broken = read({ read = "lock_users" })
  f.reject(last().id, "unknown_error")
  T.eq("any other failure fails the read", broken.failure ~= nil, true)

  local absent = read({ read = "lock_users" })
  f.reject(last().id, "unknown_command")
  T.eq(
    "a Home Assistant without Lock Code Manager is not managed, not a failed read",
    { absent.value and absent.value.managed, absent.failure },
    { false, nil }
  )
  local absentChange = read({ read = "lock_user_change", parameters = { action = "delete", slot = 1 } })
  f.reject(last().id, "unknown_command")
  T.eq(
    "and a change there says Lock Code Manager does not manage the lock",
    absentChange.value and absentChange.value.refused,
    require("ha.contract").LOCK_NOT_MANAGED
  )

  -- A lock in two entries: each entry's users, each changed in its own entry.
  local twoEntries = forLab(recorded.lock_codes_lcm_front_door)
  twoEntries.slots[#twoEntries.slots + 1] = {
    slot = 7,
    name = "Guest",
    managed = true,
    in_sync = true,
    active = true,
    enabled = true,
    config_entry_id = "guests-entry",
    config_entry_title = "Guests",
    code = codec.null,
  }
  local both = read({ read = "lock_users" })
  answerSlots(twoEntries)
  f.ack(last().id, true, forLab(recorded.entry_data))
  T.eq("each entry's locks are read", last().config_entry_id, "guests-entry")
  f.ack(last().id, true, { locks = { { entity_id = "lock.lab" }, { entity_id = "lock.garage", name = "Garage" } } })
  local listedBoth = both.value or {}
  T.eq("a lock in two entries lists both entries' users and both entries' other locks", {
    listedBoth.users and listedBoth.users[#listedBoth.users].name,
    listedBoth.shared and table.concat(listedBoth.shared, ", "),
  }, { "Guest", "LCM Back Door, Garage" })
  read({ read = "lock_user_change", parameters = { action = "disable", slot = 7 } })
  answerSlots(twoEntries)
  T.eq("a change goes to the user's own entry", last().service_data.config_entry_id, "guests-entry")
  f.ack(last().id, true)

  local sentBefore = #f.connection.sent
  T.eq(
    "a PIN that is not digits is refused",
    read({ read = "lock_user_change", parameters = { action = "pin", slot = 1, pin = "12a4" } }).failure,
    "invalid_request"
  )
  T.eq(
    "a change without a slot is refused",
    read({ read = "lock_user_change", parameters = { action = "delete" } }).failure,
    "invalid_request"
  )
  T.eq(
    "an action that is not one is refused",
    read({ read = "lock_user_change", parameters = { action = "wipe", slot = 1 } }).failure,
    "invalid_request"
  )
  T.eq("nothing reaches Home Assistant", #f.connection.sent, sentBefore)

  local elsewhere = read({ read = "lock_user_change", parameters = { action = "delete", slot = 9 } })
  answerSlots(forLab(recorded.lock_codes_lcm_front_door))
  T.eq(
    "a slot that is not on the lock is refused",
    elsewhere.value and elsewhere.value.refused,
    "User 9 was not found on this lock."
  )
  T.eq("before anything changes", last().type, "unsubscribe_events")
  f.ack(last().id, true)

  local pin = read({ read = "lock_user_change", parameters = { action = "pin", slot = 1, pin = "4321" } })
  answerSlots(forLab(recorded.lock_codes_lcm_front_door))
  local set = last()
  T.eq(
    "a new PIN is Lock Code Manager's set_credential",
    set.domain .. "." .. set.service,
    "lock_code_manager.set_credential"
  )
  T.eq("for the slot's user by name", set.service_data.name, "Alice")
  T.eq("as a PIN", set.service_data.credential_type, "pin")
  T.eq("on the lock's own entry", set.service_data.config_entry_id, recorded.entry_data.config_entry.entry_id)
  at(10, function()
    f.connection.onMessage(wire({
      type = "result",
      id = set.id,
      success = false,
      error = { code = "service_validation_error", message = "PIN 4321 is already used by Bob" },
    }))
  end)
  T.eq(
    "Home Assistant's reason comes back without the PIN",
    pin.value and pin.value.refused,
    "PIN **** is already used by Bob"
  )

  local off = read({ read = "lock_user_change", parameters = { action = "disable", slot = 2 } })
  answerSlots(forLab(recorded.lock_codes_lcm_front_door))
  T.eq("turning a user off is disable_user", last().service, "disable_user")
  T.eq("by name", last().service_data.name, "Bob")
  f.ack(last().id, true)
  T.eq("and is done", off.value and off.value.done, true)

  local gone = read({ read = "lock_user_change", parameters = { action = "delete", slot = 2 } })
  answerSlots(forLab(recorded.lock_codes_lcm_front_door))
  T.eq("deleting a user is delete_user", last().service, "delete_user")
  T.eq("with its credentials", last().service_data.clear_credentials, true)
  f.ack(last().id, true)
  T.eq("and is done", gone.value and gone.value.done, true)

  local renamed = read({ read = "lock_user_change", parameters = { action = "rename", slot = 1, name = "Alicia" } })
  answerSlots(forLab(recorded.lock_codes_lcm_front_door))
  local slot = last()
  T.eq("a new name looks up the slot's entities", slot.type, "lock_code_manager/subscribe_code_slot")
  T.eq("by entry and slot", slot.config_entry_id .. "/" .. slot.slot, recorded.entry_data.config_entry.entry_id .. "/1")
  f.ack(slot.id, true)
  f.packet(slot.id, recorded.code_slot_alice)
  local named = last()
  T.eq("and sets the name entity", named.domain .. "." .. named.service, "text.set_value")
  T.eq("of that user", named.target.entity_id, "text.front_doors_alice_name")
  T.eq("to the new name", named.service_data.value, "Alicia")
  f.ack(named.id, true)
  T.eq("and is done", renamed.value and renamed.value.done, true)

  local added =
    read({ read = "lock_user_change", parameters = { action = "add", name = "Carol", pin = "8642", enabled = true } })
  answerSlots(forLab(recorded.lock_codes_lcm_front_door))
  local add = last()
  T.eq("adding is add_user", add.service, "add_user")
  T.eq("to the lock's own entry", add.service_data.config_entry_id, recorded.entry_data.config_entry.entry_id)
  T.eq(
    "with the user's name, PIN and state",
    add.service_data.users[1].name .. add.service_data.users[1].pin .. tostring(add.service_data.users[1].enabled),
    "Carol8642true"
  )
  f.ack(add.id, true)
  T.eq(
    "an add is done at once; the Lock finds the new user when it reads Users",
    added.value and added.value.done,
    true
  )

  local mixed = forLab(recorded.lock_codes_lcm_front_door)
  mixed.slots[2].managed = false
  local partly = read({ read = "lock_users" })
  answerSlots(mixed)
  f.ack(last().id, true, forLab(recorded.entry_data))
  T.eq("a slot Lock Code Manager does not manage is left out", partly.value and #partly.value.users, 1)

  local firstUser = read({ read = "lock_user_change", parameters = { action = "add", name = "Dana", pin = "9753" } })
  answerSlots(forLab({ lock_entity_id = "lock.lcm_front_door", lock_name = "LCM Front Door", slots = codec.array({}) }))
  T.eq(
    "a lock with no users yet looks through the entries",
    last().type .. "/" .. last().domain,
    "config_entries/get/lock_code_manager"
  )
  f.ack(last().id, true, recorded.entries)
  T.eq("and reads each one's locks", last().type, "lock_code_manager/get_config_entry_data")
  f.ack(last().id, true, forLab(recorded.entry_data))
  T.eq(
    "to add the user to the entry that lists the lock",
    last().service .. "/" .. last().service_data.config_entry_id,
    "add_user/" .. recorded.entry_data.config_entry.entry_id
  )
  f.ack(last().id, true)
  T.eq("and is done once Home Assistant accepts it", firstUser.value and firstUser.value.done, true)

  local noEntry = read({ read = "lock_user_change", parameters = { action = "add", name = "Eve", pin = "1111" } })
  answerSlots(forLab({ lock_entity_id = "lock.lcm_front_door", lock_name = "LCM Front Door", slots = codec.array({}) }))
  f.ack(last().id, true, codec.array({}))
  T.eq(
    "a lock no entry lists is not managed",
    noEntry.value and noEntry.value.refused,
    require("ha.contract").LOCK_NOT_MANAGED
  )

  local fresh = read({ read = "lock_users" })
  answerSlots(forLab({ lock_entity_id = "lock.lcm_front_door", lock_name = "LCM Front Door", slots = codec.array({}) }))
  f.ack(last().id, true, recorded.entries)
  f.ack(last().id, true, forLab(recorded.entry_data))
  T.eq(
    "an entry's lock with no users yet is managed, with its other locks from the entry it read",
    { fresh.value and fresh.value.managed, fresh.value and #fresh.value.users, fresh.value and fresh.value.shared[1] },
    { true, 0, "LCM Back Door" }
  )

  local shown = {}
  for _, delivery in ipairs(f.deliveries) do
    shown[#shown + 1] = codec.encode(delivery.message)
  end
  shown = table.concat(shown)
  T.eq(
    "no PIN sent in a change comes back to a child",
    shown:find("4321", 1, true) or shown:find("8642", 1, true) or shown:find("9753", 1, true),
    nil
  )

  local cut = read({ read = "lock_user_change", parameters = { action = "disable", slot = 1 } })
  answerSlots(forLab(recorded.lock_codes_lcm_front_door))
  T.eq("a change is sent", last().service, "disable_user")
  local first = read({ read = "lock_users" })
  local waiting = last()
  f.ack(waiting.id, true)
  at(10, function()
    f.connection.onState("retrying")
  end)
  T.eq("a read waiting for its first event fails when Home Assistant goes away", first.failure, "disconnected")
  T.eq(
    "and a change cut off before Home Assistant answers fails rather than reading as refused",
    { cut.failure, cut.value },
    { "disconnected", nil }
  )
  f.close()
end

T.section("Lock Code Manager's code uses reach the children of that lock")
do
  local f = fixture()
  local a, b = f.consumer(21), f.consumer(22)
  local messages = {}
  at(21, function()
    a:select(codec.array({ "lock.lab" }))
  end)
  at(22, function()
    b:select(codec.array({ "lock.lab", "lock.other" }))
  end)
  clock.run(5)
  for _, sent in ipairs(f.connection.sent) do
    f.ack(sent.id, true)
  end
  for _, pending in ipairs(f.connection.reads) do
    pending.promise:resolve(state(pending.entity, "locked"))
  end
  local recorded = haFixtures.lockCodeManager()
  for _, device in ipairs({ 21, 22 }) do
    at(device, function()
      (device == 21 and a or b):request("data", "lock.lab", wire({ read = "lock_users" }))
    end)
    local subscribe = f.connection.sent[#f.connection.sent]
    f.ack(subscribe.id, true)
    f.packet(subscribe.id, recorded.lock_codes_lcm_front_door)
  end
  local subscriptions = {}
  for _, sent in ipairs(f.connection.sent) do
    if sent.type == "subscribe_events" and sent.event_type == "lock_code_manager_credential_used" then
      subscriptions[#subscriptions + 1] = sent
    end
  end
  T.eq("a managed lock starts one subscription for every lock", #subscriptions, 1)
  local events = subscriptions[1] or {}
  f.ack(events.id, true)
  local function notices(device)
    local found = {}
    for _, delivery in ipairs(f.deliveries) do
      if delivery.id == device and delivery.message.kind == "notice" then
        found[#found + 1] = delivery.message.data
      end
    end
    return found
  end
  f.packet(events.id, {
    event_type = "lock_code_manager_credential_used",
    data = {
      name = "Alice",
      target = "lock.lab",
      source = "lock.lab",
      operation = "unlock",
      credential_type = "pin",
      config_entry_id = "x",
    },
  })
  local got = notices(21)[1] or {}
  T.eq("the lock's child hears who used a code", got.notice .. "/" .. tostring(got.user), "credential_used/Alice")
  T.eq("and what it did", got.operation, "unlock")
  T.eq("and no entry id", got.config_entry_id, nil)
  T.eq("every child of that lock hears it", #notices(22), 1)
  f.packet(events.id, { data = { name = "Bob", target = "lock.elsewhere", operation = "lock" } })
  T.eq("a lock no child selects is not told", #notices(21) + #notices(22), 2)
  f.close()
end

T.section("A read's pages split between characters and stay within their limits")
do
  local dataReads = require("ha.data-reads")
  local value = { text = string.rep("é", 20000) }
  local parts = dataReads.pages(value)
  T.truthy("a large result needs several pages", #parts > 2)
  for index, chunk in ipairs(parts) do
    T.truthy("each page is valid", contract.dataPage(wire({ index = index, count = #parts, chunk = chunk })))
    T.truthy("and does not start inside a character", chunk:byte(1) < 0x80 or chunk:byte(1) >= 0xC0)
  end
  T.eq("joined, the pages are the result", codec.decode(table.concat(parts)).text, value.text)
  T.eq("a page past its count is invalid", contract.dataPage(wire({ index = 5, count = 4, chunk = "" })), false)
end

T.eq("no swallowed callback failures", clock.errors, {})
clock.restore()
T.section("manual event recovery verifies exact registry rows and pins with one narrow request")
do
  local f = fixture()
  local c = f.consumer(21)
  at(21, function()
    c:select(codec.array({}))
  end)
  local event, load = "event.fixture", "light.fixture"
  local eventId, loadId = string.rep("e", 32), string.rep("a", 32)
  local function verify(args, change)
    local result = operation(f, c, "verify_target", event, args)
    if result.failure then
      return result
    end
    local pending = f.connection.sent[#f.connection.sent]
    T.eq(
      "registry request names exactly the requested rows",
      pending.entity_ids,
      args.load_entity and { event, load } or { event }
    )
    local rows = {
      [event] = {
        entity_id = event,
        unique_id = "paddle",
        id = eventId,
        platform = "ha_gesture_bridge",
        disabled_by = codec.null,
      },
    }
    if args.load_entity then
      rows[load] = { entity_id = load, id = loadId, platform = "mqtt", disabled_by = codec.null }
    end
    if change then
      change(rows)
    end
    f.ack(pending.id, true, rows)
    return result
  end
  T.eq(
    "event-only proof has no synthetic source or load",
    verify({ event_control = "paddle" }).value,
    { status = "verified", event_registry_id = eventId }
  )
  local both = { event_control = "paddle", event_registry_id = eventId, load_entity = load, load_registry_id = loadId }
  T.eq(
    "pinned event and explicit independent load are returned",
    verify(both).value,
    { status = "verified", event_registry_id = eventId, load_registry_id = loadId }
  )
  for _, change in ipairs({
    function(rows)
      rows[event].platform = "mqtt"
    end,
    function(rows)
      rows[event].unique_id = "other"
    end,
    function(rows)
      rows[event].disabled_by = "user"
    end,
    function(rows)
      rows[event].id = string.rep("f", 32)
    end,
    function(rows)
      rows[load].id = eventId
    end,
    function(rows)
      rows[load].entity_id = "light.wrong"
    end,
    function(rows)
      rows[load].platform = "control4"
    end,
    function(rows)
      rows[load] = nil
    end,
  }) do
    T.eq("foreign, missing or recycled identity fails closed", verify(both, change).failure.kind, "unavailable")
  end
  T.eq(
    "a load registry pin needs an exact named load",
    verify({ event_control = "paddle", load_registry_id = loadId }).failure.kind,
    "invalid_request"
  )
  f.close()
end
T.section("Coordinator Trace reports requests and outcomes without their payloads")
do
  local log = require("lib.logging")
  local f = fixture()
  local stdout, output = print, {}
  print = function(line)
    output[#output + 1] = tostring(line)
  end
  log:setLogMode("Print")
  log:setLogLevel("5 - Trace")
  local result
  local id = f.hub:_request({
    type = "call_service",
    service_data = { payload = "private-fixture-payload" },
  }, function(ok)
    result = ok
  end)
  f.hub:_message(wire({ type = "result", id = id, success = true, result = "private-fixture-result" }))
  log:setLogMode("Off")
  log:setLogLevel("3 - Info")
  print = stdout
  T.eq("request completion still reaches its callback", result, true)
  local trace = table.concat(output, "\n")
  T.contains("logs the operation category", trace, "started: service.round_trip")
  T.contains("logs acceptance", trace, "completed: accepted")
  T.excludes("does not log request or response data", trace, "private-fixture-")
  f.close()
end
T.section("Now Playing artwork follows its player's state, removal and the connection")
do
  local f = fixture()
  local a = f.consumer(21)
  at(21, function()
    a:select(codec.array({ "media_player.lab" }))
  end)
  f.ack(1)
  f.connection.reads[1].promise:resolve(state("media_player.lab", "playing"))
  local artwork, calls = f.hub.artwork, {}
  for _, method in ipairs({ "forget", "clear" }) do
    local original = artwork[method]
    artwork[method] = function(self, entity)
      calls[#calls + 1] = { method, entity }
      return original(self, entity)
    end
  end
  local count = #f.deliveries
  artwork.ready("media_player.lab")
  T.eq("a picture that finishes reading resends the player's state", {
    #f.deliveries,
    f.deliveries[#f.deliveries].id,
    f.deliveries[#f.deliveries].message.kind,
  }, { count + 1, 21, "state" })
  artwork.ready("media_player.unknown")
  T.eq("a picture for a player nobody shows sends nothing", #f.deliveries, count + 1)
  calls = {}
  at(10, function()
    f.connection.onMessage(
      wire({ type = "event", id = 1, event = { variables = { trigger = { to_state = codec.null } } } })
    )
  end)
  T.eq("a player removed from Home Assistant has its picture deleted", calls, { { "forget", "media_player.lab" } })
  f.push(1, "media_player.lab", "playing")
  calls = {}
  at(21, function()
    a:release()
  end)
  T.eq("a released player has its picture deleted", calls[1], { "forget", "media_player.lab" })
  calls = {}
  at(10, function()
    f.connection.onState("retrying")
  end)
  T.eq("losing Home Assistant deletes every picture", calls[1], { "clear" })
  f.close()
end

T.section("Printing Home Assistant's services explains why nothing was listed")
do
  local f = fixture()
  local function services()
    local result
    f.hub:services(function(lines, problem)
      result = { lines = lines, problem = problem }
    end)
    return function()
      return result
    end
  end
  local reply = services()
  local request = f.connection.sent[#f.connection.sent]
  T.eq("the list is asked for", request.type, "get_services")
  T.falsy("nothing is reported before the reply", reply())
  f.ack(request.id, false)
  T.eq("a refused list is explained", reply(), {
    problem = "Home Assistant did not list its services. Try again once it is connected.",
  })
  at(10, function()
    f.connection.onState("retrying")
  end)
  local sent = #f.connection.sent
  T.eq("offline, it asks the installer to connect first", services()(), {
    problem = "Connect to Home Assistant, then print its services again.",
  })
  T.eq("and sends nothing", #f.connection.sent, sent)
  f.close()
end

clock = require("c4_fixtures").virtualClock()

local function selectFiltered(f, id, family, targets)
  local consumer = f.consumer(id, { family = family })
  at(id, function()
    assert(consumer:select(codec.array(targets)))
  end)
  return consumer
end

local function compressed(value, attributes)
  return { s = value, a = attributes or codec.object({}), lc = 1700000000.125, c = "initial" }
end

local function lastRequest(f)
  return f.connection.sent[#f.connection.sent]
end

T.section("filtered ownership is limited to explicitly scoped ordinary entities")
do
  local f = fixture()
  local load = selectFiltered(f, 21, "light", { "light.one", "event.gesture" })
  selectFiltered(f, 22, "light", { "light.one", "light.two" })
  selectFiltered(f, 23, "event", { "event.doorbell", "binary_sensor.doorbell" })
  selectFiltered(f, 24, "garage", { "cover.garage", "binary_sensor.garage" })
  selectFiltered(f, 25, "lock", { "lock.entry" })
  selectFiltered(f, 26, "alarm_control_panel", { "alarm_control_panel.main" })
  selectFiltered(f, 27, nil, { "light.unknown_family" })
  selectFiltered(f, 28, "blinds", { "cover.blind" })
  selectFiltered(f, 29, "light", { "light.legacy" })
  selectFiltered(f, 30, "sensor", { "sensor.power" })
  at(10, function()
    f.hub:watchLegacy({ ["light.legacy"] = "legacy" })
    clock.run(1)
  end)
  local grouped, exact = lastRequest(f), {}
  for _, request in ipairs(f.connection.sent) do
    if request.type == "subscribe_trigger" then
      exact[#exact + 1] = request.trigger.entity_id
    else
      T.eq("the only alternative is filtered", request.type, "subscribe_entities")
    end
  end
  table.sort(exact)
  table.sort(grouped.entity_ids)
  T.eq("native light and blind selections deduplicate", grouped.entity_ids, { "cover.blind", "light.one", "light.two" })
  T.eq("event, legacy, uncertain and sensitive ownership stay exact", exact, {
    "alarm_control_panel.main",
    "binary_sensor.doorbell",
    "binary_sensor.garage",
    "cover.garage",
    "event.doorbell",
    "event.gesture",
    "light.legacy",
    "light.unknown_family",
    "lock.entry",
    "sensor.power",
  })
  f.packet(grouped.id, {
    a = {
      ["cover.blind"] = compressed("closed"),
      ["light.one"] = compressed("off"),
      ["light.two"] = compressed("on"),
      ["light.outside"] = compressed("on"),
    },
  })
  T.falsy("snapshot before acknowledgment is not published", f.hub.entities["light.one"].state)
  f.ack(grouped.id)
  T.eq("confirmed first state", f.hub.entities["light.one"].state.state, "off")
  T.falsy("unselected state does not create an entry", f.hub.entities["light.outside"])
  T.eq("healthy filtered snapshot never uses HTTP", #f.connection.reads, 0)
  at(21, function()
    load:release()
  end)
  T.eq("shared selection keeps its group", f.hub.entities["light.one"].filtered.id, grouped.id)
  f.close()
end

T.section("filtered snapshots and patches preserve ordinary state through handoff")
do
  local f = fixture()
  local a = selectFiltered(f, 21, "switch", { "switch.one" })
  selectFiltered(f, 22, "media_player", { "media_player.two" })
  at(10, function()
    clock.run(1)
  end)
  local old = lastRequest(f).id
  f.ack(old)
  f.packet(old, {
    a = {
      ["switch.one"] = compressed("off"),
      ["media_player.two"] = compressed("paused", { media_title = "First", media_artist = "Artist" }),
    },
  })
  at(21, function()
    a:release()
  end)
  at(10, function()
    clock.run(1)
  end)
  local replacement = lastRequest(f)
  T.eq("replacement scopes only surviving entities", replacement.entity_ids, { "media_player.two" })
  f.packet(old, {
    c = {
      ["media_player.two"] = {
        ["+"] = { s = "playing", lu = 1700000001.25, c = { id = "second", user_id = codec.null } },
        ["-"] = { a = codec.array({ "media_artist" }) },
      },
    },
  })
  local entry = f.hub.entities["media_player.two"]
  T.eq("old subscription continues ordered publication until handoff", entry.state.state, "playing")
  T.eq("removed attribute disappears", entry.state.attributes.media_artist, nil)
  T.eq("retained media title", entry.state.attributes.media_title, "First")
  T.eq("timestamp format matches exact API", entry.state.last_updated, "2023-11-14T22:13:21.250000Z")
  T.eq("context is retained", entry.state.context.id, "second")
  f.ack(replacement.id)
  f.packet(replacement.id, { a = { ["media_player.two"] = compressed("playing", { media_title = "First" }) } })
  T.eq("old subscription is released after handoff", lastRequest(f).subscription, old)
  f.ack(lastRequest(f).id)
  local revision = entry.revision
  f.packet(old, { c = { ["media_player.two"] = { ["+"] = { s = "paused" } } } })
  T.eq("old source cannot publish after handoff", entry.revision, revision)
  f.packet(replacement.id, { r = codec.array({ "media_player.two" }) })
  T.falsy("removed entity no longer has state", entry.state)
  f.packet(replacement.id, { a = { ["media_player.two"] = compressed("idle") } })
  T.eq("re-added entity is fresh snapshot", entry.state.state, "idle")
  for index = #f.deliveries, 1, -1 do
    local delivery = f.deliveries[index].message
    if delivery.kind == "state" or delivery.kind == "snapshot" then
      T.eq("re-add does not emit a live transition", delivery.kind, "snapshot")
      break
    end
  end
  f.close()
end

T.section("a device missing from a replacement group drops the previous group's state")
do
  local f = fixture()
  local a = selectFiltered(f, 21, "switch", { "switch.one" })
  selectFiltered(f, 22, "media_player", { "media_player.two" })
  at(10, function()
    clock.run(1)
  end)
  local old = lastRequest(f).id
  f.ack(old)
  f.packet(old, { a = { ["switch.one"] = compressed("off"), ["media_player.two"] = compressed("paused") } })
  at(21, function()
    a:release()
  end)
  at(10, function()
    clock.run(1)
  end)
  local replacement = lastRequest(f)
  local reads = #f.connection.reads
  f.ack(replacement.id)
  f.packet(replacement.id, { a = codec.object({}) })
  local entry = f.hub.entities["media_player.two"]
  T.falsy("the state the previous group kept is dropped", entry.state)
  T.eq("and the device is read again", #f.connection.reads, reads + 1)
  f.close()
end

T.section("filtered failures affect the right IDs and permissions stay distinct")
do
  local f = fixture()
  selectFiltered(f, 21, "switch", { "switch.one", "switch.bad", "switch.absent" })
  at(10, function()
    clock.run(1)
  end)
  local group = lastRequest(f).id
  f.ack(group)
  f.packet(group, { a = { ["switch.one"] = compressed("off"), ["switch.bad"] = compressed(12) } })
  local exact = {}
  for _, request in ipairs(f.connection.sent) do
    if request.type == "subscribe_trigger" then
      exact[#exact + 1] = request.trigger.entity_id
    end
  end
  table.sort(exact)
  T.eq("only a malformed ID falls back", exact, { "switch.bad" })
  T.eq("healthy state continues on filtered path", f.hub.entities["switch.one"].filtered.id, group)
  local absent = f.hub.entities["switch.absent"]
  T.eq("an ID Home Assistant has not loaded stays in its group", absent.filtered.id, group)
  T.eq("and is read once, as an exact subscription's entity is", #f.connection.reads, 1)
  f.connection.reads[1].promise:reject({ kind = "not_found" })
  T.falsy("one that is not there has no state", absent.state)
  f.packet(group, { a = { ["switch.absent"] = compressed("on") } })
  T.eq("its state arrives once Home Assistant adds it", absent.state.state, "on")
  at(10, function()
    clock.run(1)
  end)
  local replacement = lastRequest(f)
  table.sort(replacement.entity_ids)
  T.eq("replacement prunes failed IDs", replacement.entity_ids, { "switch.absent", "switch.one" })
  f.ack(replacement.id)
  f.packet(replacement.id, { a = { ["switch.absent"] = compressed("on"), ["switch.one"] = compressed("off") } })
  f.ack(lastRequest(f).id)
  local sentBefore = #f.connection.sent
  at(10, function()
    local raw = '{"id":' .. replacement.id .. ',"type":"event","event":"' .. string.rep("x", 65536) .. '"}'
    T.truthy("oversize packet is scoped before decode", f.connection.discardMessage(raw))
  end)
  local oversize = {}
  for index = sentBefore + 1, #f.connection.sent do
    local request = f.connection.sent[index]
    if request.type == "subscribe_trigger" then
      oversize[#oversize + 1] = request.trigger.entity_id
    end
  end
  table.sort(oversize)
  T.eq("oversize falls back exactly", oversize, { "switch.absent", "switch.one" })
  f.packet(replacement.id, { c = { ["switch.one"] = { ["+"] = { s = "on" } } } })
  T.falsy("stale filtered traffic cannot restore discarded state", f.hub.entities["switch.one"].state)
  local readsBefore = #f.connection.reads
  local denied = selectFiltered(f, 22, "switch", { "switch.denied" })
  at(10, function()
    clock.run(1)
  end)
  local permission = lastRequest(f).id
  f.reject(permission, "unauthorized")
  at(22, function()
    denied:refreshSelected()
  end)
  T.eq("permission rejection sends no fallback reads or subscriptions", lastRequest(f).id, permission)
  T.eq("permission rejection sends no HTTP reads", #f.connection.reads, readsBefore)
  at(10, function()
    f.hub:retry()
    clock.run(1)
  end)
  local retry = lastRequest(f)
  T.eq("explicit retry probes the denied selection again", retry.entity_ids, { "switch.denied" })
  f.reject(retry.id, "unauthorized")
  local _ = selectFiltered(f, 23, "switch", { "switch.unsupported" })
  at(10, function()
    clock.run(1)
  end)
  f.reject(lastRequest(f).id, "unknown_command")
  T.eq("unsupported API falls back exactly", lastRequest(f).trigger.entity_id, "switch.unsupported")
  selectFiltered(f, 24, "switch", { "switch.future" })
  T.eq("unsupported API stays exact for this connection", lastRequest(f).trigger.entity_id, "switch.future")
  f.close()
end

T.section("a live diff error invalidates the publishing group during a handoff")
do
  local f = fixture()
  local released = selectFiltered(f, 21, "switch", { "switch.retired" })
  selectFiltered(f, 22, "switch", { "switch.survivor" })
  at(10, function()
    clock.run(1)
  end)
  local old = lastRequest(f).id
  f.ack(old)
  f.packet(old, { a = { ["switch.retired"] = compressed("off"), ["switch.survivor"] = compressed("off") } })
  at(21, function()
    released:release()
  end)
  at(10, function()
    clock.run(1)
  end)
  local replacement = lastRequest(f).id
  f.reject(old, "unknown_error")
  local survivor = f.hub.entities["switch.survivor"]
  T.falsy("a failed live diff invalidates the old evidence", survivor.state)
  T.falsy("readiness is withdrawn until the replacement produces evidence", survivor.ready)
  T.eq("only the failed group is unsubscribed", lastRequest(f).subscription, old)
  f.ack(lastRequest(f).id)
  f.ack(replacement)
  f.packet(replacement, { a = { ["switch.survivor"] = compressed("on") } })
  T.eq("the pending replacement restores fresh state", survivor.state.state, "on")
  T.truthy("the healthy replacement restores readiness", survivor.ready)
  T.eq("no redundant exact read", #f.connection.reads, 0)
  f.reject(replacement, "unknown_error")
  T.eq("a failed live diff without a replacement recovers exactly", lastRequest(f).trigger.entity_id, "switch.survivor")
  f.close()
end

T.section("filtered subscriptions cap size and concurrency across controller reconnect")
do
  local f = fixture()
  local targets = {}
  for i = 1, 65 do
    targets[i] = "switch.item_" .. i
    selectFiltered(f, 100 + i, "switch", { targets[i] })
  end
  at(10, function()
    clock.run(1)
  end)
  T.eq("only two initial packets in flight", #f.connection.sent, 2)
  for index = 1, 2 do
    T.eq("groups stop at 32 IDs", #f.connection.sent[index].entity_ids, 32)
  end
  local group = f.connection.sent[1]
  local entries = {}
  for _, id in ipairs(group.entity_ids) do
    entries[id] = compressed("off")
  end
  f.ack(group.id)
  f.packet(group.id, { a = entries })
  at(10, function()
    clock.run(1)
  end)
  T.eq("last group is sent when one completes", #lastRequest(f).entity_ids, 1)
  local prior = lastRequest(f).id
  at(10, function()
    f.connection.onState("retrying")
    f.connection.onState("connected")
    clock.run(1)
  end)
  f.ack(prior)
  T.eq("no HTTP after stale acknowledgment", #f.connection.reads, 0)
  T.eq("reconnect requests fresh bounded groups", #lastRequest(f).entity_ids, 32)
  f.close()
end

T.section("retirement and timed-out acknowledgments release wire subscriptions")
do
  local f = fixture()
  local a = selectFiltered(f, 21, "switch", { "switch.retired" })
  at(10, function()
    clock.run(1)
  end)
  local retired = lastRequest(f).id
  at(21, function()
    a:release()
  end)
  T.eq("pending release waits for acknowledgment", lastRequest(f).id, retired)
  f.ack(retired)
  T.eq("late acknowledgment is followed by unsubscribe", lastRequest(f).subscription, retired)
  f.ack(lastRequest(f).id)
  selectFiltered(f, 22, "switch", { "switch.timeout" })
  at(10, function()
    clock.run(1)
  end)
  local pending = lastRequest(f).id
  at(10, function()
    clock.run(5000)
  end)
  T.eq("timed out subscription is cleaned up", f.connection.sent[#f.connection.sent - 1].subscription, pending)
  T.eq("timeout restores exact subscription path", lastRequest(f).trigger.entity_id, "switch.timeout")
  f.ack(pending)
  T.eq("late result does not restore filtered ownership", f.hub.entities["switch.timeout"].filtered, nil)
  f.close()
end

T.section("filtered recovery preserves climate projection and exact fallback without a unit")
for _, unitAvailable in ipairs({ true, false }) do
  local f = fixture()
  local unitRequests = 0
  function f.connection:climateScale()
    unitRequests = unitRequests + 1
    return deferred.new():resolve(unitAvailable and "°F" or nil)
  end
  function f.connection:addClimateScale(value)
    value.attributes.temperature_unit = unitAvailable and "°F" or nil
    return value
  end
  selectFiltered(f, 21, "climate", { "climate.one" })
  at(10, function()
    clock.run(3100)
  end)
  if unitAvailable then
    local group = lastRequest(f)
    T.eq("filtered climate starts after unit lookup", unitRequests, 1)
    T.eq("verified unit allows grouped climate", group.entity_ids, { "climate.one" })
    f.ack(group.id)
    f.packet(group.id, { a = { ["climate.one"] = compressed("heat", { current_temperature = 69 }) } })
    local snapshot
    for _, delivery in ipairs(f.deliveries) do
      if delivery.message.kind == "snapshot" then
        snapshot = delivery.message.data
      end
    end
    T.eq(
      "climate reports the existing unit and value",
      { snapshot.attributes.temperature_unit, snapshot.attributes.current_temperature },
      { "°F", 69 }
    )
    T.eq("verified filtered climate uses no exact read", #f.connection.reads, 0)
  else
    T.eq("the established unit retry budget is preserved", unitRequests, 3)
    T.eq("missing unit keeps climate on exact recovery", lastRequest(f).trigger.entity_id, "climate.one")
  end
  f.close()
end

T.section("filtered feedback and passive timings preserve command order after reconnect")
for _, enabled in ipairs({ false, true }) do
  local metrics = require("ha.performance").shared
  metrics:reset()
  metrics:setEnabled(enabled)
  local f = fixture()
  local a = selectFiltered(f, 21, "switch", { "switch.one" })
  at(10, function()
    clock.run(1)
  end)
  local first = lastRequest(f)
  f.ack(first.id)
  f.packet(first.id, { a = { ["switch.one"] = compressed("off") } })
  at(10, function()
    f.connection.onState("retrying")
    f.connection.onState("connected")
    clock.run(1)
  end)
  local current = lastRequest(f)
  clock.run(2)
  f.ack(current.id)
  clock.run(3)
  f.packet(current.id, { a = { ["switch.one"] = compressed("on") } })
  local accepted
  at(21, function()
    a:request("service", "switch.one", wire({ action = "turn_off", parameters = codec.object({}) }))
      :next(function(value)
        accepted = value.status
      end)
  end)
  local command = lastRequest(f)
  T.eq("exact command follows the reconnect snapshot", command.target.entity_id, "switch.one")
  f.ack(command.id)
  T.eq("the service response is correlated", accepted, "accepted")
  T.eq("acceptance retains the observed value", f.hub.entities["switch.one"].state.state, "on")
  f.packet(current.id, { c = { ["switch.one"] = { ["+"] = { s = "off" } } } })
  local live, snapshots = {}, {}
  for _, delivery in ipairs(f.deliveries) do
    local message = delivery.message
    if message.kind == "state" then
      live[#live + 1] = message.data.state
    elseif message.kind == "snapshot" then
      snapshots[#snapshots + 1] = message.data.state
    end
  end
  T.eq("outage-time state appears as a snapshot", snapshots, { "off", "on" })
  T.eq("the next transition is delivered exactly once", live, { "off" })
  T.eq("diagnostics do not add network requests", #f.connection.sent, 3)
  local operations = metrics:report().operations
  if enabled then
    T.eq("request timing stops at acknowledgment", operations["filtered.subscribe"].max_ms, 2)
    T.eq("first and last readiness include snapshot receipt", operations["filtered.first_ready"].max_ms, 5)
    T.eq("the recovery interval includes local scheduling", operations["filtered.recovery"].max_ms, 6)
  else
    T.falsy("disabled diagnostics do not record recovery", operations["filtered.recovery"])
  end
  f.close()
  metrics:setEnabled(false)
  metrics:reset()
end

T.section("a rebind or reload retires pending state without losing the new scope")
do
  local f = fixture()
  local a = selectFiltered(f, 21, "switch", { "switch.old" })
  at(10, function()
    clock.run(1)
  end)
  local old = lastRequest(f).id
  at(21, function()
    assert(a:select(codec.array({ "switch.new" })))
  end)
  at(10, function()
    clock.run(1)
  end)
  local current = lastRequest(f)
  f.packet(old, { a = { ["switch.old"] = compressed("on") } })
  f.ack(old)
  T.eq("the previous rebind scope is unsubscribed", lastRequest(f).subscription, old)
  T.falsy("the old entity cannot reappear", f.hub.entities["switch.old"])
  T.falsy("the previous packet cannot satisfy the new readiness", f.hub.entities["switch.new"].state)
  f.ack(lastRequest(f).id)
  f.ack(current.id)
  f.packet(current.id, { a = { ["switch.new"] = compressed("off") } })
  local retired, oldReceive = f.reload()
  at(10, function()
    oldReceive(wire({ type = "event", id = current.id, event = { a = { ["switch.new"] = compressed("on") } } }))
    clock.run(1)
  end)
  T.eq("the old Hub has no subscriptions after reload", retired.filtered.groups, {})
  T.eq("saved selection registers fresh scope", lastRequest(f).entity_ids, { "switch.new" })
  T.falsy("old Hub cannot publish into the new session", f.hub.entities["switch.new"].state)
  f.close()
end

T.eq("virtual Director observed no timer errors", clock.errors, {})
T.finish()
