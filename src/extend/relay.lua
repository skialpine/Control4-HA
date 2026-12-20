-- Native relay bindings. The adapter selects supported actions, owns
-- permissions, and supplies confirmed feedback independently of requests.
local Relay = {}

-- A trigger is not inherently a toggle. Only accept the legacy PULSE alias
-- when the adapter explicitly maps triggers. Forward TIME to timed outputs.
function Relay.handler(actions, send)
  return function(_, command, params)
    local trigger = command == "TRIGGER" or command == "PULSE"
    local action = actions[trigger and "TRIGGER" or command]
    if not action then
      return false
    end
    return send(action, trigger and params and params.TIME or nil)
  end
end

-- Relay and contact bindings use the same notifications. Unknown state
-- cannot initialize a consumer. Only an observed transition fires events.
function Relay.notify(binding, closed, transition)
  if type(closed) ~= "boolean" then
    return false
  end
  local command = closed and "CLOSED" or "OPENED"
  C4:SendToProxy(binding, transition and command or "STATE_" .. command, {}, "NOTIFY")
  return true
end

-- A momentary output triggers on energize and ignores release. Report
-- idle for both restored bindings and bindings made after startup.
function Relay.momentary(adapter, binding, action, send)
  local actions = { ON = action, CLOSE = action, TOGGLE = action, TRIGGER = action }
  adapter:handle(RFP, binding, Relay.handler(actions, send))
  local function initialize(_, _, connected)
    if connected then
      Relay.notify(binding, false, false)
    end
  end
  adapter:handle(OBC, binding, initialize)
  local bound = C4:GetBoundConsumerDevices(C4:GetDeviceID(), binding)
  if type(bound) == "table" and next(bound) then
    Relay.notify(binding, false, false)
  end
end

return Relay
