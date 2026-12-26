-- Borrow the button lights of an older Control4 keypad (control4_keypad_kpz-*.c4i),
-- dimmer or switch (light.c4i) and give them back as they were. The device keeps its
-- own wiring. It takes these commands directly, as Composer sends them. A keypad's
-- buttons are numbered as in its driver, from 0: a two-button keypad has 0 and 2.
-- A dimmer or switch has "TOP" and "BOTTOM", and its physical driver takes them.
require("drivers-common-public.global.handlers")
require("drivers-common-public.global.timer")
local persist = require("lib.persist")
local M = {}
local SLOT = "KeypadLights"
local shown, idle, returned = {}, {}, {}
-- A light_ip_control4_ldz-5s1-w.c4i on OS 3.3.0 took 50 to 100 ms to report a new
-- color. Until then, reading its settings would find the borrowed color.
local SETTLE = 5000

local function key(device, button)
  return device .. "/" .. button
end

-- A dimmer or switch reports its colors as variables.
local function readPaddle(device, button)
  local colors = {}
  for _, variable in pairs(C4:GetDeviceVariables(device) or {}) do
    colors[variable.name] = tostring(variable.value):match("^%x%x%x%x%x%x$")
  end
  local on, off = colors[button .. "_BUTTON_ON_COLOR"], colors[button .. "_BUTTON_OFF_COLOR"]
  return on and off and { on = on, off = off } or nil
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
  if type(button) == "string" then
    C4:SendToDevice(device, "SET_" .. button .. "_LED_ON", { RGB = on })
    C4:SendToDevice(device, "SET_" .. button .. "_LED_OFF", { RGB = off })
    return
  end
  C4:SendToDevice(device, "SET_LED_ON", { COLOR = on, BUTTON_ID = button })
  C4:SendToDevice(device, "SET_LED_OFF", { COLOR = off, BUTTON_ID = button })
end

-- Show value.on or value.off, or the button's own color where value has none. The
-- first call for a button saves its own settings.
-- Returns false, changing nothing, if they can't be read.
function M.show(device, button, value)
  local id = key(device, button)
  idle[id], returned[id] = nil, nil
  local saved = persist:get(SLOT, {})
  if not saved[id] then
    local own
    if type(button) == "string" then
      own = readPaddle(device, button)
    else
      own = read(device)[button]
    end
    if not own then
      return false
    end
    own.device, own.button = device, button
    saved[id] = own
    persist:set(SLOT, saved)
  end
  local own = saved[id]
  if not shown[id] and own.follow ~= nil then
    -- Otherwise what the keypad is linked to would replace the colors.
    follow(device, button, false)
  end
  -- Only the keypad's own link, or the dimmer's own load, can switch the light. Setting a
  -- keypad's state variable changes what its driver reports and sends it nothing. So make
  -- both colors the one to show, which holds whatever the link or load does.
  local color = value.off or own.off
  if value.lit then
    color = value.on or own.on
  end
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
  if own.follow ~= nil then
    follow(device, button, own.follow)
  end
end

-- Give one button back. Its saved settings stay until the device reports them again,
-- so showing it again at once can't save the borrowed color.
function M.restore(device, button)
  local id = key(device, button)
  local own = persist:get(SLOT, {})[id]
  if not own or returned[id] then
    return
  end
  giveBack(own)
  returned[id] = true
  SetTimer("Extend.KeypadLights." .. id, SETTLE, function()
    if returned[id] then
      returned[id] = nil
      local saved = persist:get(SLOT, {})
      saved[id] = nil
      persist:set(SLOT, saved)
    end
  end)
end

-- Give back every borrowed button of a device, or of all devices when nil, that is
-- not shown again within ms. The wait keeps a brief disconnection from flashing them.
-- The latest release of a button decides its wait.
function M.release(device, ms)
  local wait, any = {}, false
  for id, own in pairs(persist:get(SLOT, {})) do
    if not device or own.device == device then
      idle[id], any = wait, true
    end
  end
  if not any then
    return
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
