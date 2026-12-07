local T = require("testlib")
local fixtures = require("ha_fixtures")
local root = require("c4_fixtures").repoRoot()
local codec = require("ha.codec")
local events = require("lib.events")
local values = require("lib.values")
local projection = require("ha.endpoint-state")
require("drivers-common-public.global.handlers")

local function eventId(namespace, key)
  local record = (events:getEvents()[namespace] or {})[key]
  return record and record.eventId
end
local function value(name)
  local entry = values:getValue(name)
  return entry and entry.value
end

T.section("The event projection keeps types and the last event, and Gesture Bridge events cross whole")
do
  local raw = codec.object({
    entity_id = "event.doorbell",
    state = "unknown",
    attributes = codec.object({ event_types = codec.array({ "pressed" }), event_type = codec.null, extra = "x" }),
  })
  local projected = projection.project(raw, "event")
  T.eq("no event yet reads as none", projected.state, "none")
  T.eq("event types cross", projected.attributes.event_types, { "pressed" })
  T.eq("other attributes do not cross", projected.attributes.extra, nil)
  local bridge = codec.object({
    entity_id = "event.keypad",
    state = "2026-11-29T10:00:00.000+00:00",
    attributes = codec.object({ bridge_contract_version = "1.1", bridge_control_id = "abc" }),
  })
  T.eq("a Gesture Bridge event crosses whole", projection.project(bridge, "event"), bridge)
end

T.section("An Event driver fires each new event once and keeps vanished types")
local rig = fixtures.adapter("ha.event-adapter", "event.doorbell", { project = true })
T.eq(
  "Programming has the last-event variables before any report",
  { value("Last Event Type"), value("Last Event Time") },
  { "", "" }
)
local types = { "pressed", "double_press" }
rig.send("snapshot", "unknown", { event_types = codec.array(types) })
T.truthy(
  "each reported type has a Programming event",
  eventId("HA.Event", "pressed") and eventId("HA.Event", "double_press")
)
T.eq("nothing fires before an event", rig.events, {})
T.eq("Programming sees no last event yet", value("Last Event Type"), "")
rig.send("state", "2026-11-29T10:00:00.000+00:00", { event_types = codec.array(types), event_type = "pressed" })
T.eq("a new event fires its type once", rig.events, { eventId("HA.Event", "pressed") })
T.eq("the last event type is published", value("Last Event Type"), "pressed")
T.eq("the last event time is published", value("Last Event Time"), "2026-11-29T10:00:00.000+00:00")
rig.send("state", "2026-11-29T10:00:00.000+00:00", { event_types = codec.array(types), event_type = "pressed" })
T.eq("a replay of the same event does not fire again", #rig.events, 1)
rig.owner:lost("event.doorbell")
T.eq("losing the entity fires the unavailable event", rig.events[#rig.events], 1000)
rig.send("snapshot", "2026-11-29T10:05:00.000+00:00", { event_types = codec.array(types), event_type = "double_press" })
T.eq("the snapshot after a reconnect does not fire a missed event", #rig.events, 2)
T.eq("but it shows the latest event", value("Last Event Type"), "double_press")
rig.send("state", "2026-11-29T10:06:00.000+00:00", { event_types = codec.array({ "pressed" }), event_type = "pressed" })
T.eq("a later event of a type fires again", rig.events[#rig.events], eventId("HA.Event", "pressed"))
T.truthy("a type the entity stopped reporting keeps its event", eventId("HA.Event", "double_press"))
T.eq("Event entity is available while reporting", TestCondition("IS_AVAILABLE", {}), true)
rig.owner:destroy()

T.section("A Select driver fires the confirmed option and refuses options it no longer offers")
local select = fixtures.adapter("ha.select-adapter", "select.mode", { project = true })
T.eq(
  "Programming has the select variables before any report",
  { value("Selected Option"), value("Options") },
  { "", "" }
)
local options = codec.array({ "Eco", "Comfort" })
select.send("snapshot", "Eco", { options = options })
T.truthy("each option has a Programming event", eventId("HA.Select", "Eco") and eventId("HA.Select", "Comfort"))
T.eq("the snapshot does not fire", select.events, {})
T.eq("the selection is published", value("Selected Option"), "Eco")
T.eq("the current options are published", value("Options"), "Eco, Comfort")
T.eq("Set Option lists the current options", GetCommandParamList("Set_Option", "Option"), { "Eco", "Comfort" })
ExecuteCommand("Set Option", { Option = "Comfort" })
T.eq("Set Option sends the select action", select.lastRequest().service, "select_option")
T.eq("for the chosen option", select.lastRequest().service_data, { option = "Comfort" })
select.send("state", "Comfort", { options = options })
T.eq("the confirmed option fires its event", select.events, { eventId("HA.Select", "Comfort") })
local sent = #select.requests
ExecuteCommand("Set Option", { Option = "Away" })
T.eq("an option the entity does not offer sends nothing", #select.requests, sent)
T.eq(
  "and reports the current options",
  value("Last Command Result"),
  "Away is not a current option. Current options: Eco, Comfort."
)
select.send("state", "Comfort", { options = codec.array({ "Comfort" }) })
T.eq("a renamed option list updates the published options", value("Options"), "Comfort")
T.truthy("an option no longer offered keeps its event", eventId("HA.Select", "Eco"))
select.send("state", "Gone", { options = codec.array({ "Comfort" }) })
T.eq("a selection outside the options reads as unavailable", value("State"), "Unavailable")
select.send("state", "unavailable", { options = codec.array({ "Comfort" }) })
select.results = {}
require("lib.values"):update("Last Command Result", "", "STRING")
T.falsy("Set Option on an unavailable select sends nothing", ExecuteCommand("Set Option", { Option = "Comfort" }))
T.eq("and says the select is unavailable", select.results, { "unavailable" })
T.eq("rather than calling the option missing", value("Last Command Result"), "")
select.owner:destroy()

T.section("A migrating legacy Event or Select declares its events before any report")
for _, case in ipairs({
  { "ha.event-adapter", "HA.Event", "event.paddle", "KeyPressed1x, KeyReleased", "select.speed" },
  { "ha.select-adapter", "HA.Select", "select.speed", "light_speed, ludicrous_speed", "event.paddle" },
}) do
  local module, namespace, entity, names, other = unpack(case)
  local adapter = require(module).new()
  local settings = { ["Programming events"] = names }
  T.falsy(namespace .. ": not yet declared", adapter.verifyMigrationSettings(entity, settings))
  local applied
  adapter.stageMigrationSettings(entity, settings, function(result)
    applied = result
  end)
  local first, second = names:match("^(.-), (.+)$")
  T.truthy(namespace .. ": each name has a Programming event", eventId(namespace, first) and eventId(namespace, second))
  T.truthy(namespace .. ": the staged events verify", applied)
  T.eq(namespace .. ": it reports their IDs by name", {
    adapter.programmingEvents()[first],
    adapter.programmingEvents()[second],
  }, { eventId(namespace, first), eventId(namespace, second) })
  T.falsy(namespace .. ": another family's entity is refused", adapter.verifyMigrationSettings(other, settings))
  for _, bad in ipairs({ "", "a,b", "a, , b", "line\nbreak", string.rep("x", 161) }) do
    applied = nil
    adapter.stageMigrationSettings(entity, { ["Programming events"] = bad }, function(result)
      applied = result
    end)
    T.falsy(namespace .. ": a malformed list is refused: " .. bad:sub(1, 12), applied)
  end
  T.falsy(
    namespace .. ": an undeclared property is refused",
    adapter.verifyMigrationSettings(entity, { ["Entity ID"] = entity })
  )
end

T.section("The Event index leaves out the Gesture Bridge's entities")
local catalog = require("ha.native-catalog")
local scope = "{% for item in states.event %}{% set entry = config_entry_id(item.entity_id) %}"
  .. "{% if not (entry and config_entry_attr(entry, 'domain') == 'ha_gesture_bridge') %}"
T.contains("the event index skips ha_gesture_bridge entities", catalog.template(nil, 0, "event"), scope)
T.falsy("other indexes do not filter by integration", catalog.template(nil, 0, "binary_sensor"):find(scope, 1, true))
T.truthy(
  "an event that has not fired yet is offered as available",
  catalog.template(nil, 0, "event"):find("item.state != 'unavailable' if item.domain == 'event'", 1, true)
)

T.section("An Event driver selects, verifies and restores its own event entity")
do
  local Selection = require("ha.selection")
  local operations = require("ha.operations")
  local row = codec.object({
    entity_id = "event.doorbell",
    domain = "event",
    name = "Doorbell",
    available = true,
    attributes = codec.object({}),
    families = codec.array({ "event" }),
  })
  local catalog = {
    choice = function()
      return row
    end,
  }
  local arguments =
    codec.object({ family = "event", choice_id = "event.doorbell", revision = ("a"):rep(64), prepare = false })
  local resolved
  Selection.resolve(
    catalog,
    function()
      error("unexpected request")
    end,
    arguments,
    function()
      return true
    end
  ):next(function(value)
    resolved = value
  end)
  T.eq("the Event driver controls its event entity", resolved and resolved.controlled_load.entity_id, "event.doorbell")
  T.eq("it is not a Light or Switch's buttons", resolved and resolved.gesture_entity_id, nil)
  T.truthy("the selection is valid for the Event family", resolved and Selection.valid(resolved, arguments))
  T.truthy(
    "manual entry verifies an event entity",
    operations.verifyTarget("event.doorbell", codec.object({ family = "event" }))
  )
  T.truthy(
    "a restore verifies its registry entry",
    operations.verifyTarget("event.doorbell", codec.object({ registry_id = ("b"):rep(32) }))
  )
  T.truthy(
    "a Gesture Bridge target still verifies by device and control",
    operations.verifyTarget("event.keypad", codec.object({ device = ("c"):rep(32), control = "top" }))
  )
  local fresh = codec.object({ entity_id = "event.doorbell", state = "unknown", attributes = codec.object({}) })
  T.truthy(
    "an event entity with no events yet is available",
    operations.targetAvailable("event.doorbell", fresh, codec.object({ family = "event" }))
  )
end

T.section("The hub reports an event entity with no events yet as available")
do
  local Hub = require("ha.hub")
  local sent
  local hub = {
    online = true,
    _emit = function(_, _, kind, data)
      sent = { kind = kind, data = data }
    end,
  }
  local function readiness(state)
    Hub._readiness(hub, { entity = state.entity_id, ready = true, state = state }, {})
    return sent.data.available
  end
  T.truthy(
    "a new event entity is available",
    readiness(codec.object({
      entity_id = "event.doorbell",
      state = "unknown",
      attributes = codec.object({ event_types = codec.array({ "pressed" }) }),
    }))
  )
  T.falsy(
    "a Gesture Bridge event keeps its readiness",
    readiness(codec.object({
      entity_id = "event.keypad",
      state = "unknown",
      attributes = codec.object({ bridge_contract_version = "1.1" }),
    }))
  )
end

T.section("Each endpoint driver offers the Coordinator input its family uses")
do
  local ids = require("ha.identities")
  local folders = {
    binary_sensor = "binary-sensor",
    sensor = "sensor",
    fan = "fan",
    blinds = "blinds",
    garage = "garage",
    climate = "climate",
    lock = "lock",
    alarm_control_panel = "alarm",
    media_player = "media-player",
    event = "event",
    select = "select",
    humidifier = "humidifier",
  }
  for _, family in ipairs(require("ha.endpoint-families").order) do
    local folder = assert(folders[family], family .. " has no driver folder")
    local file = assert(io.open(root .. "/drivers/" .. folder .. "/driver.xml"))
    local xml = file:read("*a")
    file:close()
    local wanted = ids.coordinatorInput(family)
    T.truthy(family .. " declares Coordinator input " .. wanted, xml:find("<id>" .. wanted .. "</id>", 1, true))
  end
end

T.finish()
