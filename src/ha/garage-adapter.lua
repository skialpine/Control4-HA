-- Native Garage Door relay, limit contacts and Programming feedback.
local endpoint = require("ha.endpoint-adapter")
local cover = require("ha.cover-controls")
local values = require("lib.values")

local relay = 4
local directionalRelays = { [5] = "open_cover", [6] = "close_cover", [7] = "stop_cover" }
local contacts = { [2] = "closed", [3] = "open" }
local events = { open = 1000, closed = 1001, opening = 1002, closing = 1003 }

local function install(adapter)
  cover.installNative(adapter)
  local function command(action)
    return function()
      return cover.command(adapter, action)
    end
  end
  adapter:handle(EC, "Open", command("open_cover"))
  adapter:handle(EC, "Close", command("close_cover"))
  adapter:handle(EC, "Stop", command("stop_cover"))
  adapter:handle(EC, "Toggle", command("toggle"))
  adapter:handle(EC, "Set_Position", function(parameters)
    return cover.command(adapter, "set_cover_position", parameters.Percent)
  end)
  cover.installRelay(adapter, relay, contacts)
  for id in pairs(directionalRelays) do
    adapter:handle(RFP, id, function(binding, action)
      -- Relay closure or a pulse activates this input; reopening releases it.
      return (action == "CLOSE" or action == "PULSE") and cover.command(adapter, directionalRelays[binding])
    end)
  end
  adapter:handle(TC, "IS_OPEN", function()
    local state = adapter:confirmed()
    return state ~= nil and state.limit == "open"
  end)
  adapter:handle(TC, "IS_CLOSED", function()
    local state = adapter:confirmed()
    return state ~= nil and state.limit == "closed"
  end)
  adapter:handle(TC, "IS_AVAILABLE", function()
    return adapter:confirmed() ~= nil
  end)
end

local function publish(state, previous, kind, adapter)
  values:update("Position", cover.publishNative(adapter, state, previous), "NUMBER")
  local limit, oldLimit = state and state.limit, previous and previous.limit
  local transition = kind == "state" and previous ~= nil
  UpdateProperty("Door status", state and state.label or "Unavailable")
  cover.publishContacts(contacts, state, previous, transition)
  values:update("Open limit", limit == "open", "BOOL")
  values:update("Closed limit", limit == "closed", "BOOL")
  if transition and limit and limit ~= oldLimit then
    C4:FireEventByID(events[limit])
  elseif
    transition
    and state.status ~= previous.status
    and (state.status == "opening" or state.status == "closing")
  then
    C4:FireEventByID(events[state.status])
  elseif kind == "lost" then
    C4:FireEventByID(1004)
  end
end

local definition = {
  family = "garage",
  supports = cover.supports,
  decode = function(state, attributes)
    if attributes.device_class ~= "garage" then
      return nil
    end
    local result = cover.decode(state, attributes)
    if not result then
      return nil
    end
    result.limit = cover.limit(state, result)
    if not result.limit and state == "open" and result.position ~= nil then
      result.label = "Partly open"
    end
    return result
  end,
  install = install,
  managedProperties = { "Position control" },
  offersProperty = cover.offersProperty,
  publish = publish,
  same = function(state, previous)
    return state.status == previous.status
      and state.flags == previous.flags
      and state.limit == previous.limit
      and state.label == previous.label
      and state.position == previous.position
  end,
}

return {
  new = function()
    return endpoint.new(definition)
  end,
}
