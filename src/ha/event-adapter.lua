-- Programming events for a selected Home Assistant event entity: one per event
-- type it reports, fired once for each new event.
local Adapter = require("ha.endpoint-adapter")
local codec = require("ha.codec")
local contract = require("ha.contract")
local events = require("lib.events")
local values = require("lib.values")

local NAMESPACE = "HA.Event"
local UNAVAILABLE = 1000
local definition = { family = "event" }

function definition.supports(entity)
  return contract.entityDomain(entity) == "event"
end

-- The projected state is the last event's time, or "none" before the first event.
function definition.decode(raw, attributes)
  local types = {}
  for _, kind in ipairs(codec.isArray(attributes.event_types) and attributes.event_types or {}) do
    if type(kind) == "string" and kind ~= "" then
      types[#types + 1] = kind
    end
  end
  if raw == "none" then
    return { types = types, label = "No events yet" }
  end
  local kind = attributes.event_type
  if type(kind) ~= "string" or kind == "" then
    return nil
  end
  return { types = types, time = raw, kind = kind, label = kind .. " at " .. raw }
end

function definition.same(current, previous)
  return current.time == previous.time
    and current.kind == previous.kind
    and table.concat(current.types, "\n") == table.concat(previous.types, "\n")
end

-- A type keeps its event once added, so saved Programming survives the
-- entity no longer reporting it.
local function addEvent(kind)
  events:getOrAddEvent(NAMESPACE, kind, kind, "When NAME reports a " .. kind .. " event")
end

-- A migrating legacy Event's types arrive before the entity is selected.
definition.migrationSettings = {
  domain = "event",
  properties = {},
  events = { namespace = NAMESPACE, add = addEvent },
}

function definition.install(adapter)
  -- Programming can use these before the first report.
  for _, name in ipairs({ "Last Event Type", "Last Event Time" }) do
    if not values:getValue(name) then
      values:update(name, "", "STRING")
    end
  end
  adapter:handle(TC, "IS_AVAILABLE", function()
    return adapter:confirmed() ~= nil
  end)
end

function definition.publish(state, previous, kind)
  if not state then
    if kind == "lost" then
      C4:FireEventByID(UNAVAILABLE)
    end
    return
  end
  for _, eventType in ipairs(state.types) do
    addEvent(eventType)
  end
  values:update("Last Event Type", state.kind or "", "STRING")
  values:update("Last Event Time", state.time or "", "STRING")
  -- A snapshot, including the one after a reconnect, never fires: only a live
  -- event newer than the one already shown does.
  if state.kind and kind == "state" and previous and state.time ~= previous.time then
    addEvent(state.kind)
    events:fire(NAMESPACE, state.kind)
  end
end

return {
  new = function()
    return Adapter.new(definition)
  end,
}
