-- Classify press/release pairs beside their source, before transport.
require("drivers-common-public.global.timer")
local Button = require("extend.buttons")
local subscription = require("extend.subscription")
local M = {}

function M.subscribe(device, pairsByButton, window, hold, emit, includeEdges)
  local edges, buttons = {}, {}
  for key, ids in pairs(pairsByButton) do
    local timer = "Extend.Button." .. device .. "." .. key
    local button = Button.new(window, hold, function(kind, count)
      emit(key, kind, count)
    end, includeEdges)
    local function advance(pressed)
      local now = C4:GetTickCount()
      if pressed == nil then
        button:advance(now)
      else
        button:edge(now, pressed)
      end
      if button.due then
        SetTimer(timer, button.due - now, function()
          advance()
        end)
      else
        CancelTimer(timer)
      end
    end
    edges[ids.down] = function()
      advance(true)
    end
    edges[ids.up] = function()
      advance(false)
    end
    if window == "native" then
      for count, id in ipairs(ids.taps) do
        edges[id] = function()
          button:classified(count)
        end
      end
    end
    buttons[timer] = button
  end
  local stop = subscription.subscribe(device, edges, function(edge)
    edge()
  end)
  return function()
    stop()
    for timer, button in pairs(buttons) do
      CancelTimer(timer)
      button:reset()
    end
  end
end

return M
