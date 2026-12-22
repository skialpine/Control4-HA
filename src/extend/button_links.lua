-- Button links from a keypad to the devices it controls. A linked device expects
-- a push, then a click, or a release after a hold.
local Links = {}
Links.__index = Links

function Links.new()
  return setmetatable({ added = {}, held = {} }, Links)
end

-- Call this from OnDriverInit for saved links. The keypad is the consumer, and
-- Director drops the saved connection of a link missing by OnDriverLateInit.
-- If lib.bindings is loaded, restore it first. It removes links it did not create.
-- A repeated ID is left alone.
function Links:add(id, name)
  if not self.added[id] then
    self.added[id] = true
    C4:AddDynamicBinding(id, "CONTROL", false, name, "BUTTON_LINK", false, false)
  end
end

-- Accepts the edges and hold from extend.button_events. Other events are ignored.
function Links:event(id, kind)
  if kind == "down" then
    self.held[id] = "DO_CLICK"
    C4:SendToProxy(id, "DO_PUSH", {}, "COMMAND")
  elseif kind == "hold_start" and self.held[id] then
    self.held[id] = "DO_RELEASE"
  elseif kind == "up" and self.held[id] then
    local command = self.held[id]
    self.held[id] = nil
    C4:SendToProxy(id, command, {}, "COMMAND")
  end
end

-- Call this when the source is lost, so a linked light does not keep ramping.
function Links:release()
  local held = self.held
  self.held = {}
  for id in pairs(held) do
    C4:SendToProxy(id, "DO_RELEASE", {}, "COMMAND")
  end
end

return Links
