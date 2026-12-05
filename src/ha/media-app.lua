-- The Custom App: a Media App for a service with no Control4 Universal
-- Minidriver, named and identified by its properties. Selecting it routes its
-- App output on HA Media Apps, which opens the app on the Media Player. Its
-- room controls pass through to the player the same way.
require("drivers-common-public.global.lib")
require("drivers-common-public.global.handlers")
require("lib.utils")
local catalog = require("ha.media-app-catalog")
local topology = require("ha.media-topology")

local log = require("lib.logging")
local persist = require("lib.persist")

local M = {}
local PROXY, OUTPUT = topology.PROXY, topology.APP_OUTPUT
-- The name this driver last gave its proxy.
local NAME_KEY = "HA.MediaApp.Name"

local function text(value, limit)
  return type(value) == "string" and #value <= (limit or 255) and not value:find("%c") and value or ""
end

-- The name and app IDs HA Media Apps reads from this driver's variables.
function M.identity()
  local name = text(Properties["App Name"])
  return {
    APP_NAME = name ~= "" and name or catalog.custom.name,
    HA_APPLE_TV_ID = text(Properties["Apple TV App ID"]),
    HA_ANDROID_TV_ID = text(Properties["Android TV App ID"]),
  }
end

-- The App output is on this driver's proxy.
local function switchers()
  local list = {}
  local proxy = topology.proxyOf()
  for id in pairs(proxy and C4:GetBoundConsumerDevices(proxy, OUTPUT) or {}) do
    list[#list + 1] = tonumber(id)
  end
  table.sort(list)
  return list
end

-- Whether a switcher's output feeds one of the room's video endpoints
-- directly, as a rack's player wired to its room's display does.
local function feedsRoom(switcher, room)
  local consumers = C4:GetBoundConsumerDevices(switcher, topology.SWITCH_VIDEO) or {}
  for _, endpoint in ipairs(topology.ROOM_VIDEO_ENDPOINTS) do
    local display = topology.id(C4:GetBoundProviderDevice(room, endpoint))
    if display and (consumers[display] or consumers[tostring(display)]) then
      return true
    end
  end
  return false
end

-- The switchers a room's command is for, so an app shared by players in
-- several rooms controls just that room's: the one whose output feeds the
-- room's display, or else the one placed in the room. A command from
-- elsewhere, such as Programming, or a room whose display is fed through a
-- receiver or matrix, goes to all of them, as before.
local function roomSwitchers(room)
  local list = switchers()
  if not room or #list < 2 then
    return list
  end
  for _, matches in ipairs({
    function(id)
      return feedsRoom(id, room)
    end,
    function(id)
      local row = (C4:GetDevices({ DeviceIds = tostring(id) }) or {})[id]
      return row ~= nil and tonumber(row.roomId) == room
    end,
  }) do
    local found = {}
    for _, id in ipairs(list) do
      if matches(id) then
        found[#found + 1] = id
      end
    end
    if #found > 0 then
      return found
    end
  end
  log:info("Media App: no player feeds room %s's display; the command goes to every player", tostring(room))
  return list
end

local function connected()
  local names = {}
  for _, id in ipairs(switchers()) do
    names[#names + 1] = C4:GetDeviceDisplayName(id) or tostring(id)
  end
  UpdateProperty("Connected Players", #names > 0 and table.concat(names, ", ") or "Not connected")
end

function M.install()
  local function publish()
    local identity = M.identity()
    for _, name in ipairs({ "APP_NAME", "HA_APPLE_TV_ID", "HA_ANDROID_TV_ID" }) do
      AddVariable(name, identity[name], "STRING", true, false)
    end
  end
  RFP[PROXY] = function(_, command, params)
    local forwarded = { PASSTHROUGH_COMMAND = command }
    for key, value in pairs(params or {}) do
      forwarded[key] = value
    end
    for _, id in ipairs(roomSwitchers(tonumber(forwarded.ROOMID))) do
      C4:SendToDevice(id, "PASSTHROUGH", forwarded)
    end
  end
  OBC[OUTPUT] = connected
  -- Apps setup asks after connecting the App output, which is on the proxy.
  EC.HA_MEDIA_APP_STATUS = connected
  OPC.Apple_TV_App_ID, OPC.Android_TV_App_ID = publish, publish
  -- The room shows the app by its proxy's name. A name changed in Composer
  -- since the last App Name is the installer's choice and is kept.
  OPC.App_Name = function()
    local proxy = topology.proxyOf()
    local shown = proxy and C4:GetDeviceDisplayName(proxy)
    local name = M.identity().APP_NAME
    if shown and shown == (persist:get(NAME_KEY) or catalog.custom.name) then
      RenameDevice(proxy, name)
      persist:set(NAME_KEY, name)
    end
    publish()
  end
  -- A migration that replaces a legacy mini-app names the app it opens.
  EC.HA_MEDIA_APP_CONFIGURE = function(params)
    local name = text(params and params.APP_NAME)
    if name ~= "" then
      UpdateProperty("App Name", name, true)
    end
  end
  local started = false
  require("ha.running-version").install(function()
    return started
  end)
  function OnDriverLateInit()
    publish()
    connected()
    started = true
  end
end

return M
