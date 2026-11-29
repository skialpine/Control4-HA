-- Automatic room on and off for Media Player, under the legacy settings. When
-- the player turns on by itself, not because Control4 woke it, the Auto Power
-- Rooms that are off watch it. When it turns off, after Delay For Auto Off,
-- those rooms still watching it or one of its apps turn off.
require("drivers-common-public.global.timer")
local topology = require("ha.media-topology")

local M = {}
local TIMER = "HA.MediaRooms.Off"
-- How long after Control4 wakes the player its turning on is Control4's, not
-- the player's own.
local COMMANDED_SECONDS = 30
local commandedUntil = 0
M.delays = {
  ["10 seconds"] = 10,
  ["15 seconds"] = 15,
  ["30 seconds"] = 30,
  ["45 seconds"] = 45,
  ["1 minute"] = 60,
  ["2 minutes"] = 120,
  ["5 minutes"] = 300,
  ["10 minutes"] = 600,
  ["15 minutes"] = 900,
  ["30 minutes"] = 1800,
}

function M.rooms()
  local list = {}
  for id in tostring(Properties["Auto Power Rooms"] or ""):gmatch("%d+") do
    list[#list + 1] = tonumber(id)
  end
  return list
end

local function active(state)
  return state ~= nil and state.state ~= "off" and state.state ~= "standby"
end

local playerProxy = topology.proxyOf

local function showing(room)
  return tonumber(C4:GetDeviceVariable(room, topology.ROOM_VIDEO_DEVICE)) or 0
end

-- The player's proxy and its connected apps' proxies.
local function watched()
  local set = {}
  local proxy = playerProxy()
  if proxy then
    set[proxy] = true
  end
  local switcher = topology.switcher()
  if switcher then
    for _, id in pairs((topology.connected(switcher))) do
      set[id] = true
    end
  end
  return set
end

-- Control4 is turning the player on, so Auto Power Rooms stay as they are.
function M.commanded()
  commandedUntil = os.time() + COMMANDED_SECONDS
end

-- Follows a change in the player's confirmed state.
function M.changed(current, previous)
  if not previous then
    -- A first or recovered state that is active cancels a pending room-off,
    -- without turning rooms on for a player Control4 did not see turn on.
    if active(current) then
      CancelTimer(TIMER)
    end
    return
  end
  if active(current) and not active(previous) then
    CancelTimer(TIMER)
    if os.time() < commandedUntil then
      return
    end
    local proxy = playerProxy()
    for _, room in ipairs(proxy and M.rooms() or {}) do
      if showing(room) == 0 then
        C4:SendToDevice(room, "SELECT_VIDEO_DEVICE", { deviceid = proxy })
      end
    end
  elseif current and not active(current) and active(previous) then
    local delay = M.delays[Properties["Delay For Auto Off"]]
    if delay then
      SetTimer(TIMER, delay * 1000, function()
        local shown = watched()
        for _, room in ipairs(M.rooms()) do
          if shown[showing(room)] then
            C4:SendToDevice(room, "ROOM_OFF", {})
          end
        end
      end)
    end
  end
end

-- Turning Delay For Auto Off to Disabled cancels a room-off already waiting.
function M.delayChanged()
  if not M.delays[Properties["Delay For Auto Off"]] then
    CancelTimer(TIMER)
  end
end

return M
