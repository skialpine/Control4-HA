-- HA Media Apps: the App inputs that Media Apps connect to, for one Media
-- Player. The player's output passes through this switcher to the display, so
-- a room selecting an app routes the app's input here; this asks the player
-- to open the app and passes the app's room controls on to the player. Follows
-- the universal mini-app switcher pattern, so Control4 universal mini-apps and
-- older Home Assistant app drivers connect too.
require("drivers-common-public.global.lib")
require("drivers-common-public.global.handlers")
require("drivers-common-public.global.timer")
require("lib.utils")

local topology = require("ha.media-topology")

local M = {}
local PROXY, PLAYER_IN = topology.PROXY, topology.VIDEO_IN
local FIRST, LAST = topology.FIRST_INPUT, topology.LAST_INPUT
local number, switcher = topology.id, topology.proxyOf

-- The Media Player whose output comes in on Player Video In: its driver and
-- proxy.
function M.player()
  local proxy = switcher()
  local playerProxy = proxy and number(C4:GetBoundProviderDevice(proxy, PLAYER_IN))
  return playerProxy and number(C4:GetBoundProviderDevice(playerProxy, PROXY)), playerProxy
end

local function variables(device)
  local found = {}
  for _, variable in pairs(C4:GetDeviceVariables(device) or {}) do
    if type(variable) == "table" and variable.name then
      found[variable.name] = variable.value
    end
  end
  return found
end

local function text(value)
  return type(value) == "string" and value ~= "" and #value <= 255 and value or nil
end

-- The app connected to an input: its name and app IDs, from the variables of
-- the driver behind the app's proxy, or else by the app's name in the room.
function M.app(input)
  local proxy = switcher()
  local device = proxy and number(C4:GetBoundProviderDevice(proxy, input))
  if not device then
    return nil
  end
  local values = variables(device)
  if not text(values.APP_NAME) then
    local protocol = number(C4:GetBoundProviderDevice(device, PROXY))
    if protocol then
      values = variables(protocol)
    end
  end
  local name = text(values.APP_NAME) or C4:GetDeviceDisplayName(device)
  return {
    device = device,
    name = name,
    apple_tv = text(values.HA_APPLE_TV_ID) or "",
    android_tv = text(values.HA_ANDROID_TV_ID) or "",
  }
end

local function status()
  local _, playerProxy = M.player()
  UpdateProperty("Media Player", playerProxy and C4:GetDeviceDisplayName(playerProxy) or "Not connected")
end

local function hideInRooms()
  local proxy = switcher()
  if not proxy then
    return
  end
  for room in pairs(C4:GetDevicesByC4iName("roomdevice.c4i") or {}) do
    C4:SendToDevice(room, "SET_DEVICE_HIDDEN_STATE", { PROXY_GROUP = "ALL", DEVICE_ID = proxy, IS_HIDDEN = true })
  end
end

-- With Passthrough Mode off, rooms showing the app switch to the player.
local function selectPlayer(app)
  local _, playerProxy = M.player()
  if (Properties["Passthrough Mode"] or "On") == "On" or not playerProxy then
    return
  end
  SetTimer("HA.MediaApps.Select", 500, function()
    for room in pairs(C4:GetDevicesByC4iName("roomdevice.c4i") or {}) do
      if number(C4:GetDeviceVariable(room, topology.ROOM_VIDEO_DEVICE)) == app.device then
        C4:SendToDevice(room, "SELECT_VIDEO_DEVICE", { deviceid = playerProxy })
      end
    end
  end)
end

function M.launch(input)
  local app = M.app(input)
  local player = M.player()
  if not app or not player then
    return false
  end
  UpdateProperty("Last App", app.name)
  C4:SendToDevice(player, "LAUNCH_APP", {
    APP_NAME = app.name,
    APPLE_TV_ID = app.apple_tv,
    ANDROID_TV_ID = app.android_tv,
  })
  selectPlayer(app)
  return true
end

function M.passthrough(command, params)
  local player = M.player()
  if not player or type(command) ~= "string" or command == "" then
    return false
  end
  local forwarded = { COMMAND = command }
  for key, value in pairs(params or {}) do
    if key ~= "PASSTHROUGH_COMMAND" then
      forwarded[key] = value
    end
  end
  C4:SendToDevice(player, "APP_PASSTHROUGH", forwarded)
  return true
end

function M.install()
  RFP[PROXY] = function(_, command, params)
    params = params or {}
    if command == "PASSTHROUGH" then
      return M.passthrough(params.PASSTHROUGH_COMMAND, params)
    elseif command == "SET_INPUT" then
      local input = tonumber(params.INPUT)
      if input and input >= FIRST and input <= LAST then
        return M.launch(input)
      end
    end
  end
  OBC[PLAYER_IN] = status
  local started = false
  require("ha.running-version").install(function()
    return started
  end)
  function OnDriverLateInit()
    hideInRooms()
    status()
    started = true
  end
end

return M
