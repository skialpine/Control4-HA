-- How a Media Player, its HA Media Apps switcher and its Media Apps connect,
-- shared by the three drivers and Media Player's Apps setup.
local M = {}

-- The proxy binding of each driver.
M.PROXY = 5001
-- Media Player's outputs, which pass through HA Media Apps to the display.
M.PLAYER_VIDEO, M.PLAYER_AUDIO = 2001, 4001
-- HA Media Apps' player inputs, its outputs and its App inputs.
M.VIDEO_IN, M.AUDIO_IN, M.SWITCH_VIDEO, M.SWITCH_AUDIO = 2100, 4100, 2110, 4110
-- The classes the player's outputs offer, and so HA Media Apps' inputs and
-- outputs too: whatever the player fed can be fed from HA Media Apps instead.
-- Both driver.xml files declare the same lists (a test checks them).
M.VIDEO_CLASSES = { "HDMI", "COMPONENT", "COMPOSITE", "SVIDEO", "VGA" }
M.AUDIO_CLASSES = { "STEREO", "DIGITAL_COAX", "DIGITAL_OPTICAL", "MULTI_STEREO" }
M.FIRST_INPUT, M.LAST_INPUT = 3101, 3125
-- HA Media Apps' room selection output, and a room's video endpoints: its
-- Video End-Point, then the Additional Video End-Point newer rooms have.
M.ROOM_SELECTION, M.ROOM_VIDEO_ENDPOINTS = 7000, { 1, 1000 }
-- A room's Additional Video End-Points number from here up.
M.FIRST_ADDITIONAL_VIDEO_ENDPOINT = 1000
-- A Media App's output, on its proxy.
M.APP_OUTPUT = 3101
-- A room's variable naming the video device it is watching.
M.ROOM_VIDEO_DEVICE = 1000

-- A device ID from Director, or nil for none.
function M.id(value)
  value = tonumber(value)
  return value and value > 0 and value == math.floor(value) and value or nil
end

-- A driver's proxy: this driver's when no device is given.
function M.proxyOf(device)
  return M.id((C4:GetProxyDevicesById(device or C4:GetDeviceID())))
end

local function deviceRow(id)
  return id and (C4:GetDevices({ DeviceIds = tostring(id) }) or {})[id]
end

-- HA Media Apps' proxy that a Media Player's video output passes through:
-- this driver's player when no player proxy is given.
function M.switcher(player)
  player = player or M.proxyOf()
  for id in pairs(player and C4:GetBoundConsumerDevices(player, M.PLAYER_VIDEO) or {}) do
    id = M.id(id)
    if id and M.id(C4:GetBoundProviderDevice(id, M.VIDEO_IN)) == player then
      return id
    end
  end
end

-- Every app proxy on the switcher's App inputs, and the free inputs.
function M.apps(switcher)
  local apps, free = {}, {}
  for input = M.FIRST_INPUT, M.LAST_INPUT do
    local id = switcher and M.id(C4:GetBoundProviderDevice(switcher, input))
    if id then
      apps[#apps + 1] = id
    else
      free[#free + 1] = input
    end
  end
  return apps, free
end

-- The Media Apps on a switcher, by driver file, and its free App inputs. An
-- App input is bound to an app's proxy; its file is the driver's behind it.
function M.connected(switcher)
  local files = {}
  local apps, free = M.apps(switcher)
  for _, id in ipairs(apps) do
    local row = deviceRow(id)
    if not (row and tostring(row.driverFileName):match("%.c4z$")) then
      local protocol = M.id(C4:GetBoundProviderDevice(id, M.PROXY))
      row = protocol and deviceRow(protocol) or row
    end
    if row and row.driverFileName then
      files[row.driverFileName] = id
    end
  end
  return files, free
end

-- A driver of one file in a room whose proxy isIdle accepts. A driver cannot
-- remove a device, so an add whose wiring failed, or that arrived after its
-- timeout, leaves its driver in the room for the next add to reuse.
function M.idleInRoom(file, room, isIdle)
  for id in pairs(C4:GetDevicesByC4iName(file) or {}) do
    id = M.id(id)
    local row = deviceRow(id)
    local proxy = id and M.proxyOf(id)
    if proxy and row and M.id(row.roomId) == room and isIdle(proxy) then
      return proxy
    end
  end
end

-- An HA Media Apps in a room that no player feeds, by video or audio, and that
-- has no apps.
function M.idleSwitcher(file, room)
  return M.idleInRoom(file, room, function(proxy)
    return not M.id(C4:GetBoundProviderDevice(proxy, M.VIDEO_IN))
      and not M.id(C4:GetBoundProviderDevice(proxy, M.AUDIO_IN))
      and #(M.apps(proxy)) == 0
  end)
end

return M
