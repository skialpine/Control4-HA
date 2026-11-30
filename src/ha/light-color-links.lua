-- The Light's White temperature and Hue Button Links, which a legacy HA Light
-- offered and a keypad may use. Their behaviour follows that driver, probed on
-- a controller (2026-11-30):
--
-- * A White link's click goes to the device's warmest (Off), coolest (On) or
--   farther (Toggle) white.
-- * A Hue link's click steps the hue a sixth of the wheel at full saturation:
--   down for Off, up for On and Toggle.
-- * Held, either moves the same way in steps every half second until the
--   release, so a light without transitions moves too.
--
-- A link for an aspect the device doesn't have does nothing, and neither link
-- sends LED feedback. A release or click always ends a hold, and a hold ends
-- when the light goes offline.
local Color = require("lib.light.color")
local Timer = require("lib.light.timer")
local ids = require("ha.identities")
local log = require("lib.logging")

local M = {}

local HUE_STEP, HUE_HOLD_STEP = 60, 30
-- A held White link crosses the device's whole range in this many steps.
local WHITE_HOLD_STEPS = 10
local HOLD_MS = 500
local TIMER = "Light.ColorHold"

local roles = {}
for role, id in pairs(ids.lightColorLinks) do
  local aspect, direction = role:match("^(%a-)(%u%a*)$")
  roles[id] = { aspect = aspect, direction = direction:lower() }
end

local function colorIntent(color, rateMs)
  return { kind = "color", color = color, rateMs = rateMs, source = "proxy" }
end

local function white(kelvin)
  local x, y = Color.kelvinToXY(kelvin)
  return { x = x, y = y, mode = Color.CCT, kelvin = kelvin }
end

local function hued(hue)
  local x, y = C4:ColorHSVtoXY(hue % 360, 100, 100)
  return { x = x, y = y, mode = Color.FULL }
end

local Links = {}
Links.__index = Links

-- light: the adapter's lib.light Light. send(intent): the adapter's route for
-- a color or stopColor intent, to Home Assistant or a linked Control4 light.
function M.new(light, send)
  return setmetatable({ light = light, send = send }, Links)
end

-- Where a press or click on a link starts: the light's white or hue now, and
-- which way the link moves it (+1 cooler or hue up, -1 warmer or hue down).
-- White Toggle moves away from the nearer end of the range.
function Links:_start(aspect, direction, range)
  local color = self.light.motion:now().color
  if aspect == "hue" then
    return color and C4:ColorXYtoHSV(color.x, color.y) or 0, direction == "off" and -1 or 1
  end
  local kelvin = color and (color.kelvin or Color.kelvin(color.x, color.y)) or range.minK
  if direction == "toggle" then
    return kelvin, kelvin >= (range.minK + range.maxK) / 2 and -1 or 1
  end
  return kelvin, direction == "off" and -1 or 1
end

-- Move a held link one step, and end the hold at the end of the white range.
function Links:_holdStep(held)
  held.ticked = true
  if held.range then
    local step = (held.range.maxK - held.range.minK) / WHITE_HOLD_STEPS
    local range = held.range
    held.value = math.max(range.minK, math.min(range.maxK, held.value + held.sign * step))
    self.send(colorIntent(white(math.floor(held.value + 0.5)), HOLD_MS))
    if held.value == range.minK or held.value == range.maxK then
      pcall(CancelTimer, TIMER)
    end
  else
    held.value = (held.value + held.sign * HUE_HOLD_STEP) % 360
    self.send(colorIntent(hued(held.value), HOLD_MS))
  end
end

function Links:_endHold()
  local held = self.held
  self.held = nil
  if held then
    pcall(CancelTimer, TIMER)
  end
  return held
end

-- A click's single move, from where the press (or the click, without one)
-- found the light.
function Links:_tap(aspect, value, sign, range)
  local rate = self.light.settings:clickRate(sign > 0)
  if aspect == "hue" then
    self.send(colorIntent(hued(value + sign * HUE_STEP), rate))
  else
    self.send(colorIntent(white(sign > 0 and range.maxK or range.minK), rate))
  end
end

function Links:_take(command, aspect, direction, range)
  if command == "DO_PUSH" then
    self:_endHold()
    local value, sign = self:_start(aspect, direction, range)
    local held = { value = value, sign = sign, range = range, ticked = false }
    self.held = held
    Timer.arm(TIMER, HOLD_MS, function()
      if self.held ~= held then
        return
      elseif self.light.online then
        self:_holdStep(held)
      else
        self:_endHold()
      end
    end, true)
    return
  end
  local held = self:_endHold()
  if held and held.ticked then
    self.send({ kind = "stopColor", source = "proxy" })
  elseif command == "DO_CLICK" then
    local value, sign = held and held.value, held and held.sign
    if not held then
      value, sign = self:_start(aspect, direction, range)
    end
    self:_tap(aspect, value, sign, range)
  end
end

-- One DO_PUSH, DO_CLICK or DO_RELEASE on a colour link.
function Links:take(binding, command)
  local role = roles[binding]
  if command ~= "DO_PUSH" and command ~= "DO_CLICK" and command ~= "DO_RELEASE" then
    return
  end
  local device = self.light.online and self.light.device
  if role.aspect == "white" and device and type(device.cct) == "table" then
    self:_take(command, "white", role.direction, device.cct)
  elseif role.aspect == "hue" and device and device.color then
    self:_take(command, "hue", role.direction)
  else
    if command ~= "DO_PUSH" then
      self:_endHold()
    end
    log:debug("%s on the %s link dropped: the light can't change it now", command, role.aspect)
  end
end

function Links:destroy()
  self:_endHold()
end

return M
