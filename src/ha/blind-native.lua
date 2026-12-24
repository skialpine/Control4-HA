-- HA Blinds' Control4 blind proxy, as an adapter over the template's blind
-- library. The library follows each travel and tells the proxy; this module gives
-- it what Home Assistant reports and sends the commands it asks for.
local BlindProxy = require("lib.blind")
local cover = require("ha.cover-controls")
local M = {}

local proxy = 5001
-- Home Assistant may still have moved the cover after one of these results.
local unanswered = { timeout = true, disconnected = true }

-- Home Assistant sends each new state, so the one held answers a read. A cover
-- that never says opening or closing gives no sign of a travel other than ours,
-- so its reports count as answers too: each shows the blind at rest there.
local function report(adapter, state, answer)
  local axis, moves = adapter.coverAxis, adapter.coverMoves
  adapter.blind:report({
    level = cover.level(state, axis),
    moving = cover.movement(state, axis) or moves and "stopped" or nil,
    answer = answer or not moves,
  })
end

local function transport(adapter)
  return {
    send = function(command)
      local action = adapter.coverAxis[command.op == "go" and "set" or command.op]
      local request, parameters = cover.request(adapter:confirmed(), action, command.level)
      adapter.coverSent = adapter:command(request, parameters, function(result)
        if result ~= "accepted" and not unanswered[result] then
          adapter.blind:refused(command.id)
        end
      end)
    end,
    refresh = function()
      -- The library starts its wait for the answer after this returns.
      SetTimer("BlindRead", 1, function()
        local state = adapter:confirmed()
        if state then
          report(adapter, state, true)
        end
      end)
    end,
  }
end

-- definition.move: a command for the axis the proxy shows goes through the
-- library, so it knows the target. The other axis moves without it.
function M.move(adapter, action, parameters)
  local axis, blind = adapter.coverAxis, adapter.blind
  adapter.coverSent = false
  if action == axis.stop then
    blind:stop()
  elseif action == axis.open or action == axis.close then
    blind:go(action == axis.open and 100 or 0)
  elseif action == axis.set then
    blind:go(parameters[axis.parameter])
  else
    return adapter:command(action, parameters)
  end
  return adapter.coverSent
end

function M.publish(adapter, state, kind)
  local blind = adapter.blind
  if kind == "initial" then
    return blind:load()
  elseif not state then
    adapter.coverDirection = nil
    return blind:offline()
  end
  local axis = cover.axis(state, true)
  local canStop = cover.has(state, axis.stop)
  if adapter.coverEntity ~= adapter.entity or adapter.coverAxis ~= axis then
    adapter.coverEntity, adapter.coverAxis = adapter.entity, axis
    adapter.coverDirection, adapter.coverMoves = nil, false
    blind:bound()
    if canStop then
      -- The library tells only a blind without a stop, and earlier revisions
      -- left the proxy without one when the driver was updated.
      SendToProxy(proxy, "SET_CAN_STOP", { CAN_STOP = true }, "NOTIFY")
    end
  end
  local direction = cover.movement(state, axis)
  if direction then
    adapter.coverDirection, adapter.coverMoves = direction, true
  end
  blind:declare({
    aspect = axis == cover.slats and "tilt" or "lift",
    position = cover.positional(state, axis) and state[axis.level] ~= nil,
    go = cover.canSetPosition(state, axis),
    stop = canStop,
    ends = cover.has(state, axis.open) and cover.has(state, axis.close),
    motion = adapter.coverMoves,
  })
  report(adapter, state)
end

function M.install(adapter)
  adapter.blind = BlindProxy.new(proxy, transport(adapter))
  adapter:handle(RFP, proxy, function(_, command, parameters)
    local axis = cover.axis(adapter:confirmed(), true)
    if command == "SET_LEVEL_TARGET" then
      return cover.setLevel(adapter, axis, parameters.LEVEL_TARGET)
    elseif command == "LEVEL_TOGGLE" or command == "TOGGLE" then
      return cover.toggle(adapter, axis)
    end
    local actions = { OPEN = axis.open, UP = axis.open, CLOSE = axis.close, DOWN = axis.close, STOP = axis.stop }
    return cover.command(adapter, actions[command])
  end)
  local function settingChanged()
    local state = adapter:confirmed()
    if state then
      M.publish(adapter, state)
    end
  end
  adapter:handle(OPC, "Position_control", settingChanged)
  adapter:handle(OPC, "Control_method", settingChanged)
  cover.keypad(adapter, { [203] = "step" }, {}, true)
end

return M
