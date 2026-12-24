-- Button links from a paddle to the lights it controls. A dimmer or switch with no load of its
-- own works like a keypad: a linked light follows each press, and Programming runs the taps.
require("drivers-common-public.global.timer")
local Buttons = require("extend.button_links")
local PaddleLinks = {}
PaddleLinks.__index = PaddleLinks

local sides = { Top = "top", Bottom = "bottom" }

-- `ids` names the link of each side, top and bottom. A press longer than `hold` ms is a hold.
function PaddleLinks.new(ids, hold)
  return setmetatable({ ids = ids, hold = hold, links = Buttons.new() }, PaddleLinks)
end

local function timer(id)
  return "PaddleLink" .. id
end

-- Accepts the keys extend.paddles names. Taps are left to Programming.
function PaddleLinks:event(key)
  local side, gesture = key:match("^(%a+)/([%w_]+)$")
  local id = self.ids[sides[side]]
  if not id then
    return
  end
  if gesture == "down" then
    SetTimer(timer(id), self.hold, function()
      self.links:event(id, "hold_start")
    end)
  elseif gesture == "up" then
    CancelTimer(timer(id))
  end
  self.links:event(id, gesture)
end

-- Call this when the source is lost, so a linked light does not keep ramping.
function PaddleLinks:release()
  for _, id in pairs(self.ids) do
    CancelTimer(timer(id))
  end
  self.links:release()
end

return PaddleLinks
