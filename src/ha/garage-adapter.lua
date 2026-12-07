-- Garage Door relay, contacts, keypad links and Programming, for a Control4
-- relay garage door controller. It keeps the BP Garage Door's connections, so
-- an original updates in place, and reads and drives the door the way the
-- Finite Labs ESPHome cover does for the same controller.
local endpoint = require("ha.endpoint-adapter")
local cover = require("ha.cover-controls")
local values = require("lib.values")

-- Each relay acts when the controller energizes it and ignores the release, as
-- the Finite Labs ESPHome cover's relays do. A relay garage door controller
-- pulses its single Open-Close relay, so Relay acts like Toggle.
local relays = { [1] = "toggle", [5] = "open_cover", [6] = "close_cover", [7] = "stop_cover" }
local contacts = { [2] = "closed", [3] = "open" }
-- The BP Garage Door's Top link closes the door and its Bottom link opens it,
-- by link or by button number.
local links = { [200] = "close_cover", [201] = "open_cover", [202] = "toggle", [203] = "step" }
local buttons = { [0] = "close_cover", [1] = "open_cover", [2] = "toggle" }
local events = { open = 1000, closed = 1001, opening = 1002, closing = 1003 }
local triggers = { ON = true, CLOSE = true, TOGGLE = true, TRIGGER = true, PULSE = true }

-- How the controller reads its contacts: closed alone at the closed limit,
-- opened alone when the door stops anywhere else, neither while it moves, and
-- both when the door's state is unknown.
local function asserted(state, role)
  if not state then
    return true
  elseif state.status == "opening" or state.status == "closing" then
    return false
  elseif role == "closed" then
    return state.status == "closed"
  end
  return state.status ~= "closed"
end

-- The relays only trigger the door, so they always read open.
local function idleRelay(id)
  C4:SendToProxy(id, "STATE_OPENED", {}, "NOTIFY")
end

local function install(adapter)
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
  cover.installRelay(adapter, nil, contacts, asserted)
  cover.keypad(adapter, links, buttons)
  for id, action in pairs(relays) do
    adapter:handle(RFP, id, function(_, request)
      return triggers[request] == true and cover.command(adapter, action)
    end)
    adapter:handle(OBC, id, function(_, _, connected)
      if connected then
        idleRelay(id)
      end
    end)
    -- Director connects relays before the driver starts, so a connected one
    -- is told here too.
    local bound = C4:GetBoundConsumerDevices(C4:GetDeviceID(), id)
    if type(bound) == "table" and next(bound) then
      idleRelay(id)
    end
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

local function publish(state, previous, kind)
  local limit, oldLimit = state and state.limit, previous and previous.limit
  local transition = kind == "state" and previous ~= nil
  local position = state and (state.position or (limit == "closed" and 0) or (limit == "open" and 100)) or -1
  values:update("Position", position, "NUMBER")
  UpdateProperty("Door status", state and state.label or "Unavailable")
  cover.publishContacts(contacts, state, previous, transition, asserted)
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
  -- What a refusal calls it.
  noun = "door",
  supports = cover.supports,
  decode = function(state, attributes)
    if attributes.device_class ~= "garage" then
      return nil
    end
    local result = cover.decode(state, attributes)
    if not result then
      return nil
    end
    -- A door stopped anywhere but closed is open, as the controller reads it.
    result.limit = (state == "closed" and "closed") or (state == "open" and "open") or nil
    if state == "open" and result.position ~= nil and result.position < 100 then
      result.label = "Partly open"
    end
    return result
  end,
  install = install,
  -- Toggle reverses a moving door, as the BP Garage Door and door openers do.
  toggleReverses = true,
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
