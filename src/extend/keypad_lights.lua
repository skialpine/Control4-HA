-- Borrow the button lights of an older Control4 keypad (control4_keypad_kpz-*.c4i)
-- and give them back as they were. The keypad keeps its own wiring. It takes these
-- commands directly, as Composer sends them. Buttons are numbered as in its driver,
-- from 0: a two-button keypad has 0 and 2.
require("drivers-common-public.global.handlers")
require("drivers-common-public.global.timer")
local persist = require("lib.persist")
local M = {}
local SLOT = "KeypadLights"
local shown, idle = {}, {}

local function key(device, button)
  return device .. "/" .. button
end

-- The keypad's saved settings. Nothing else reports them to a driver.
local function read(device)
  local items = C4:GetProjectItems("PROXIES", "NO_ROOT_TAGS") or ""
  local _, at = items:find("<id>" .. device .. "</id>", 1, true)
  if not at then
    return {}
  end
  local item = items:sub(at + 1, (items:find("<item>", at, true) or 0) - 1)
  local result = {}
  for info in XMLDecode(item:match("<state>(.-)</state>") or ""):gmatch("<ButtonInfo>(.-)</ButtonInfo>") do
    local function field(name)
      return info:match("<" .. name .. ">([^<]*)</" .. name .. ">")
    end
    local button, on, off = tonumber(field("ButtonNum")), field("LedOnColor"), field("LedOffColor")
    local follow = field("FollowBoundColor")
    if button and on and off and #on == 6 and #off == 6 and follow then
      result[button] = { on = on, off = off, follow = follow == "True" }
    end
  end
  return result
end

local function follow(device, button, value)
  C4:SendToDevice(device, "SET_FOLLOW_BOUND_COLOR", { FOLLOW = value and "True" or "False", BUTTON_ID = button })
end

local function paint(device, button, on, off)
  C4:SendToDevice(device, "SET_LED_ON", { COLOR = on, BUTTON_ID = button })
  C4:SendToDevice(device, "SET_LED_OFF", { COLOR = off, BUTTON_ID = button })
end

-- Show value.on or value.off. The first call for a button saves its own settings.
-- Returns false, changing nothing, if they can't be read.
function M.show(device, button, value)
  local id = key(device, button)
  idle[id] = nil
  local saved = persist:get(SLOT, {})
  if not saved[id] then
    local own = read(device)[button]
    if not own then
      return false
    end
    own.device, own.button = device, button
    saved[id] = own
    persist:set(SLOT, saved)
  end
  if not shown[id] then
    -- Otherwise what the keypad is linked to would replace the colors.
    follow(device, button, false)
  end
  -- Only the keypad's own link can switch the light. Setting its state variable changes
  -- what its driver reports and sends the keypad nothing. So make both colors the one to
  -- show, which holds whatever that link does.
  local color = value.lit and value.on or value.off
  if shown[id] ~= color then
    shown[id] = color
    paint(device, button, color, color)
  end
  return true
end

local function giveBack(own)
  local device, button = own.device, own.button
  local id = key(device, button)
  shown[id], idle[id] = nil, nil
  paint(device, button, own.on, own.off)
  -- Last, since this makes the keypad ask its own link for colors.
  follow(device, button, own.follow)
end

-- Give one button back.
function M.restore(device, button)
  local saved = persist:get(SLOT, {})
  local own = saved[key(device, button)]
  if own then
    giveBack(own)
    saved[key(device, button)] = nil
    persist:set(SLOT, saved)
  end
end

-- Give back every borrowed button of a device, or of all devices when nil, that is
-- not shown again within ms. The wait keeps a brief disconnection from flashing them.
-- The latest release of a button decides its wait.
function M.release(device, ms)
  local wait = {}
  for id, own in pairs(persist:get(SLOT, {})) do
    if not device or own.device == device then
      idle[id] = wait
    end
  end
  SetTimer("Extend.KeypadLights." .. tostring(device), ms, function()
    for id, own in pairs(persist:get(SLOT, {})) do
      if idle[id] == wait then
        M.restore(own.device, own.button)
      end
    end
  end)
end

-- Call from OnDriverDestroyed. It runs before a deletion, but also before an update
-- or a reboot, when a command may be lost. So the saved settings stay for the next
-- start, which calls release(nil, ms) to give back what nothing shows again.
function M.stop()
  for _, own in pairs(persist:get(SLOT, {})) do
    giveBack(own)
  end
end

return M
