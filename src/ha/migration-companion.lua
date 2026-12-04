-- HA Media Apps beside the Media Player that replaces a legacy player which
-- only launches apps. The project's wiring records which one it is: the HA
-- Media Apps the replacement's video output feeds. An add that arrives too
-- late leaves an idle one in the room, which the next attempt connects
-- instead of adding another.
require("lib.bindings")
require("lib.utils")
local companions = require("lib.companions")
local deferred = require("deferred")
local identity = require("ha.legacy-identity")
local packages = require("ha.media-app-packages")
local project = require("ha.commissioning-project")
local topology = require("ha.media-topology")

local M = {}
local READBACKS, READBACK_MS = 10, 500
local FAILED = "HA Media Apps could not be set up for the new driver. In Composer,"
  .. " connect the new driver's Video output and Audio output to HA Media Apps'"
  .. " Player Video In and Player Audio In, with no other player on them. The"
  .. " original stays connected. Then choose Continue migration."

local function deviceRow(id)
  return id and (C4:GetDevices({ DeviceIds = tostring(id) }) or {})[id]
end

local function driverOf(proxy)
  return topology.id(C4:GetBoundProviderDevice(proxy, topology.PROXY))
end

-- The companion's proxy, once the replacement's video output feeds it.
function M.find(playerProxy)
  return playerProxy and topology.switcher(playerProxy)
end

-- Asks HA Media Apps to show the Media Player it is connected to, by its
-- current name.
local function refresh(switcher)
  local driver = switcher and driverOf(switcher)
  if driver then
    C4:SendToDevice(driver, "HA_MEDIA_APPS_STATUS", {})
  end
end

function M.refresh(playerProxy)
  refresh(M.find(playerProxy))
end

local function wired(playerProxy, switcher)
  return M.find(playerProxy) == switcher
    and topology.id(C4:GetBoundProviderDevice(switcher, topology.AUDIO_IN)) == playerProxy
end

-- Whether the replacement feeds HA Media Apps' video and audio inputs.
function M.connected(playerProxy)
  local switcher = M.find(playerProxy)
  return switcher ~= nil and wired(playerProxy, switcher)
end

-- Feeds HA Media Apps from the replacement's video and audio outputs, unless
-- another player already feeds its audio input.
local function wire(playerProxy, switcher)
  local audio = topology.id(C4:GetBoundProviderDevice(switcher, topology.AUDIO_IN))
  if audio and audio ~= playerProxy then
    return false
  end
  Bind(playerProxy, topology.PLAYER_VIDEO, switcher, topology.VIDEO_IN, topology.VIDEO_CLASSES[1])
  Bind(playerProxy, topology.PLAYER_AUDIO, switcher, topology.AUDIO_IN, topology.AUDIO_CLASSES[1])
  refresh(switcher)
  return wired(playerProxy, switcher)
end

-- The room the original's Virtual Switcher selects in, which may differ from
-- the equipment room the original is in; else the original's own room.
local function selectedRoom(source)
  for _, proxy in ipairs(source.proxies or {}) do
    if proxy.file == "avswitch.c4i" then
      for _, edge in ipairs(source.edges or {}) do
        if edge.owner == proxy.id and edge.binding == topology.ROOM_SELECTION then
          return topology.id(edge.device) or source.room_id
        end
      end
    end
  end
  return source.room_id
end

-- The room's other player: the one media player in the room that is not the
-- original's own proxy nor a Media App of either suite. Nil unless exactly one.
-- The replacement is never counted: a suite Media Player's proxy is a media
-- service, not a media player.
function M.roomPlayer(source)
  local room = selectedRoom(source)
  local appFiles = {}
  for _, file in ipairs(packages.all) do
    appFiles[file] = true
  end
  local found
  for id in pairs(C4:GetDevicesByC4iName("media_player.c4i") or {}) do
    id = topology.id(id)
    local row, driver = deviceRow(id), id and driverOf(id)
    local file = driver and (deviceRow(driver) or {}).driverFileName
    if
      row
      and topology.id(row.roomId) == room
      and driver ~= source.id
      and not appFiles[file]
      and not identity.owns(file)
    then
      if found then
        return nil
      end
      found = id
    end
  end
  return found
end

local function settingsOf(switcher)
  local driver = driverOf(switcher)
  local ok, properties = pcall(GetDeviceProperties, driver)
  if driver and ok and type(properties) == "table" then
    return driver, properties
  end
end

local function configured(switcher, player, mode)
  local _, properties = settingsOf(switcher)
  -- An empty property reads back as an empty table.
  local chosen = properties and properties["Room Player"]
  chosen = type(chosen) == "string" and tonumber(chosen:match("%d+")) or nil
  return properties ~= nil and properties["Passthrough Mode"] == mode and chosen == player
end

-- Sets Room Player and the original's Passthrough Mode, then reads them back.
local function configure(source, switcher)
  local done = deferred.new()
  local ok, original = pcall(GetDeviceProperties, source.id)
  local mode = ok and type(original) == "table" and original["Passthrough Mode"]
  local driver = settingsOf(switcher)
  if (mode ~= "On" and mode ~= "Off") or not driver then
    done:reject(FAILED)
    return done
  end
  local player = M.roomPlayer(source)
  if configured(switcher, player, mode) then
    done:resolve(switcher)
    return done
  end
  C4:SendToDevice(
    driver,
    "HA_MEDIA_APPS_CONFIGURE",
    { ROOM_PLAYER = player and tostring(player) or "", PASSTHROUGH_MODE = mode }
  )
  local function check(attempt)
    if configured(switcher, player, mode) then
      return done:resolve(switcher)
    elseif
      attempt >= READBACKS or not pcall(C4.SetTimer, C4, READBACK_MS, function()
        check(attempt + 1)
      end)
    then
      done:reject(FAILED)
    end
  end
  check(1)
  return done
end

-- Resolves HA Media Apps' proxy once it is connected to the replacement and
-- set up as the original was; rejects with what the installer should check.
-- One the replacement already feeds, from an earlier attempt or the installer,
-- gets whichever of its two inputs is missing.
function M.prepare(source, playerProxy)
  local switcher = M.find(playerProxy) or topology.idleSwitcher(packages.switcher, source.room_id)
  if switcher then
    if not wired(playerProxy, switcher) and not wire(playerProxy, switcher) then
      local failed = deferred.new()
      failed:reject(FAILED)
      return failed
    end
    return configure(source, switcher)
  end
  return packages
    .install({ packages.switcher })
    :next(function()
      return project.addNamed(
        { file = packages.switcher, room = source.room_id, name = source.name .. " Apps" },
        function() end
      )
    end)
    :next(function(added)
      local proxy = added and topology.proxyOf(added.id)
      if not proxy or not wire(playerProxy, proxy) then
        error(FAILED, 0)
      end
      return companions:afterAdd():next(function()
        return configure(source, proxy)
      end)
    end, function()
      error(FAILED, 0)
    end)
end

return M
