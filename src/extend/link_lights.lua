-- What the devices linked to a keypad's buttons say each button's light should be.
-- A linked device answers REQUEST_BUTTON_COLORS with its colors, and with whether
-- it is on when it reports that. Later changes arrive unasked.
require("drivers-common-public.global.handlers")
local Lights = {}
Lights.__index = Lights

local function color(value)
  value = type(value) == "string" and value:gsub("^#", ""):lower()
  return value and value:match("^%x%x%x%x%x%x$")
end

local states = { ["true"] = true, ["1"] = true, ["false"] = false, ["0"] = false }

-- A COLOR_SELECTOR property holds "red,green,blue".
function Lights.color(property)
  local red, green, blue = tostring(property):match("^(%d+),(%d+),(%d+)$")
  return red and color(string.format("%02x%02x%02x", red, green, blue))
end

-- changed(id, light) runs when a link's light changes. light is nil when the link
-- has no say: nothing is connected, or what is connected has not reported a state.
function Lights.new(changed)
  return setmetatable({ changed = changed, links = {} }, Lights)
end

-- Settings are follow, on and off. With follow, the linked device's colors replace
-- on and off. Either way the light follows the device on and off. Leave all three out
-- for a button that shows its own colors.
function Lights:add(id, settings)
  local link = self.links[id]
  if link then
    return
  end
  link = { follow = settings.follow, on = settings.on, off = settings.off }
  self.links[id] = link
  RFP[id] = function(_, command, params)
    self:receive(id, command, params or {})
  end
  OBC[id] = function(_, _, bound)
    self:bind(id, bound)
  end
end

-- Call this once from OnDriverLateInit. Director does not announce the
-- connections it restores.
function Lights:start()
  for id in pairs(self.links) do
    local provider = C4:GetBoundProviderDevice(C4:GetDeviceID(), id)
    if (tonumber(provider) or 0) ~= 0 then
      self:bind(id, true)
    end
  end
end

function Lights:ask(id)
  C4:SendToProxy(id, "REQUEST_BUTTON_COLORS", {}, "COMMAND")
end

function Lights:bind(id, bound)
  local link = self.links[id]
  link.bound, link.lit, link.theirs = bound == true, nil, nil
  self:tell(id)
  if link.bound then
    self:ask(id)
  end
end

function Lights:set(id, field, value)
  local link = self.links[id]
  if link and value ~= nil and link[field] ~= value then
    link[field] = value
    if field == "follow" and value and link.bound then
      self:ask(id)
    end
    self:tell(id)
  end
end

function Lights:receive(id, command, params)
  local link = self.links[id]
  if command == "BUTTON_COLORS" then
    local on, off = color(params.ON_COLOR), color(params.OFF_COLOR)
    local held = link.theirs or {}
    link.theirs = { on = on or held.on, off = off or held.off }
  elseif command == "MATCH_LED_STATE" then
    local lit = states[tostring(params.STATE):lower()]
    if lit == nil then
      return
    end
    link.lit = lit
  else
    return
  end
  self:tell(id)
end

function Lights:value(id)
  local link = self.links[id]
  if not link.bound or link.lit == nil then
    return nil
  end
  local theirs = link.follow and link.theirs or {}
  return { on = theirs.on or link.on, off = theirs.off or link.off, lit = link.lit }
end

function Lights:tell(id)
  local link, light = self.links[id], self:value(id)
  local told = light and table.concat({ tostring(light.on), tostring(light.off), tostring(light.lit) }, " ")
  if told ~= link.told then
    link.told = told
    self.changed(id, light)
  end
end

return Lights
