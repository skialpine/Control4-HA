-- How a Media Player, its HA Media Apps switcher and its Media Apps connect,
-- shared by the three drivers and Media Player's Apps setup.
require("lib.utils")
local catalog = require("ha.media-app-catalog")
local legacy = require("ha.legacy-identity")
local packages = require("ha.media-app-packages")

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

-- A device's driver file, such as um_netflix.c4z.
function M.fileOf(device)
  local row = deviceRow(device)
  return row and row.driverFileName
end

-- Every device's row by its ID, from one call, for a pass over many devices.
function M.devices()
  local rows = {}
  for id, row in pairs(C4:GetDevices() or {}) do
    id = M.id(id)
    if id then
      rows[id] = row
    end
  end
  return rows
end

-- The driver file behind a mini-app's proxy, such as um_netflix.c4z: the
-- driver bound to the proxy, else the proxy's own. rows, from M.devices(),
-- saves a call per device. Also returns that driver.
function M.appFile(proxy, rows)
  local protocol = M.id(C4:GetBoundProviderDevice(proxy, M.PROXY))
  local id = protocol or proxy
  local row
  if rows then
    row = rows[id]
  else
    row = deviceRow(id)
  end
  return row and row.driverFileName, protocol
end

-- Whether a proxy has the App output HA Media Apps connects: a mini-app.
function M.hasAppOutput(proxy)
  return GetDeviceBindings(proxy, nil, true, nil, "RF_MINI_APP")[M.APP_OUTPUT] ~= nil
end

-- Whether a device has an App input, as HA Media Apps and a TV with apps do,
-- and a legacy suite player's Virtual Switcher, whose App inputs take only the
-- legacy mini-apps' class.
function M.hasAppInput(device)
  return next(GetDeviceBindings(device, nil, false, nil, "RF_MINI_APP")) ~= nil
    or next(GetDeviceBindings(device, nil, false, nil, "RF_HOMEASSISTANT_APP")) ~= nil
end

-- A switcher a mini-app's App output is connected to, or nil when the output
-- is free. An app shared by players in several rooms feeds several.
function M.appConsumer(proxy)
  return M.id(next(C4:GetBoundConsumerDevices(proxy, M.APP_OUTPUT) or {}))
end

-- Whether a mini-app's App output is connected to a switcher's App input.
function M.appOn(proxy, switcher)
  for id in pairs(C4:GetBoundConsumerDevices(proxy, M.APP_OUTPUT) or {}) do
    if M.id(id) == switcher then
      return true
    end
  end
  return false
end

-- An App input as Composer names it, such as App 3.
function M.inputLabel(input)
  return "App " .. (input - M.FIRST_INPUT + 1)
end

-- Control4 doesn't report proxy connections to the driver behind the proxy,
-- so a connected driver is asked to refresh its status.
function M.askStatus(proxy, command)
  local driver = M.id(C4:GetBoundProviderDevice(proxy, M.PROXY))
  if driver then
    C4:SendToDevice(driver, command, {})
  end
end

-- Connects a mini-app's App output to one of a switcher's App inputs, reads
-- the connection back and asks the app to refresh its status. Returns whether
-- it connected. lib.bindings is loaded here, not by every driver that reads
-- the topology: a driver that loads it restores its bindings in OnDriverInit.
function M.bindApp(proxy, switcher, input)
  require("lib.bindings")
  Bind(proxy, M.APP_OUTPUT, switcher, input, "RF_MINI_APP")
  if M.id(C4:GetBoundProviderDevice(switcher, input)) ~= proxy then
    return false
  end
  M.askStatus(proxy, "HA_MEDIA_APP_STATUS")
  return true
end

local function variables(device)
  local found = {}
  for _, variable in pairs(device and C4:GetDeviceVariables(device) or {}) do
    if type(variable) == "table" and variable.name then
      found[variable.name] = variable.value
    end
  end
  return found
end

local function text(value)
  return type(value) == "string" and value ~= "" and #value <= 255 and value or nil
end

-- What a mini-app's proxy opens: { device, protocol, file, name, known,
-- apple_tv, android_tv }, from the variables of the driver behind the proxy.
-- known is the catalog app it opens, found by its file or name. A Control4
-- Universal Minidriver has no Apple TV ID, and its UM_NV_SHIELD variable is
-- its Android TV package; IDs it lacks come from known. An ID is "" when
-- neither has one. rows is as for M.appFile.
function M.miniApp(proxy, rows)
  local file, protocol = M.appFile(proxy, rows)
  local values = variables(proxy)
  if not text(values.APP_NAME) and protocol then
    values = variables(protocol)
  end
  local name = text(values.APP_NAME) or C4:GetDeviceDisplayName(proxy)
  local known = catalog.forMiniApp(file, name)
  local ids = known or {}
  return {
    device = proxy,
    protocol = protocol,
    file = file,
    name = name,
    known = known,
    apple_tv = text(values.HA_APPLE_TV_ID) or ids.apple_tv or "",
    android_tv = text(values.HA_ANDROID_TV_ID) or text(values.UM_NV_SHIELD) or ids.android_tv or "",
  }
end

-- The mini-apps in the project, one per driver file, as M.miniApp reads them
-- from the first device of that file, such as Control4's Universal
-- Minidrivers. Leaves out the legacy suite's, which the migration replaces,
-- and the Custom App, which Device Setup offers as its own entry. rows is as
-- for M.appFile.
function M.projectApps(rows)
  rows = rows or M.devices()
  local proxies = {}
  for id in pairs(C4:GetDevicesByC4iName("media_player.c4i") or {}) do
    proxies[#proxies + 1] = M.id(id)
  end
  table.sort(proxies)
  local list, seen = {}, {}
  for _, proxy in ipairs(proxies) do
    local file = M.appFile(proxy, rows)
    if
      type(file) == "string"
      and file:lower():match("%.c4z$")
      and not seen[file:lower()]
      and not legacy.owns(file)
      and file ~= packages.custom
      and M.hasAppOutput(proxy)
    then
      seen[file:lower()] = true
      list[#list + 1] = M.miniApp(proxy, rows)
    end
  end
  return list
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

-- The Media Apps on a switcher, by driver file (see M.appFile), and its free
-- App inputs. rows is as for M.appFile.
function M.connected(switcher, rows)
  local files = {}
  local apps, free = M.apps(switcher)
  for _, id in ipairs(apps) do
    local file = M.appFile(id, rows)
    if file then
      files[file] = id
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

-- An HA Media Apps that no player feeds, by video or audio, and that has no
-- apps.
local function isIdleSwitcher(proxy)
  return not M.id(C4:GetBoundProviderDevice(proxy, M.VIDEO_IN))
    and not M.id(C4:GetBoundProviderDevice(proxy, M.AUDIO_IN))
    and #(M.apps(proxy)) == 0
end

-- An idle HA Media Apps (see isIdleSwitcher) of one file in a room.
function M.idleSwitcher(file, room)
  return M.idleInRoom(file, room, isIdleSwitcher)
end

return M
