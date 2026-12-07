-- HA Media Apps beside the Media Player that replaces a legacy player which
-- only launches apps. The project's wiring records which one it is: the HA
-- Media Apps the replacement's video output feeds, from the moment it is
-- added. An add that answers too late, or one the installer added in
-- Composer, leaves an idle one in the room, which the next attempt connects
-- instead of adding another.
require("lib.bindings")
require("lib.utils")
local deferred = require("deferred")
local identity = require("ha.legacy-identity")
local packages = require("ha.media-app-packages")
local project = require("ha.commissioning-project")
local topology = require("ha.media-topology")

local M = {}
local READBACKS, READBACK_MS = 10, 500
local UNWIRED = "HA Media Apps could not be set up for the new driver. In Composer,"
  .. " connect the new driver's Video output and Audio output to HA Media Apps'"
  .. " Player Video In and Player Audio In, with no other player on them. The"
  .. " original stays connected."
local FAILED = UNWIRED .. " Then choose Continue migration."
local MISSING = "HA Media Apps for the new driver is no longer in the project. The original stays"
  .. " connected. Choose Continue migration to add it again."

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

local VIDEO = {}
for _, class in ipairs(topology.VIDEO_CLASSES) do
  VIDEO[class] = true
end

local function isVideo(binding)
  for _, class in pairs(Select(binding, "bindingclasses") or {}) do
    if VIDEO[Select(class, "class")] then
      return true
    end
  end
  return false
end

-- The devices on a room's Video End-Point and Additional Video End-Points.
local function videoEndpoints(room)
  local found = {}
  for binding in pairs(GetDeviceBindings(room, nil, nil, nil, "VIDEO_SELECTION")) do
    local device = topology.id(C4:GetBoundProviderDevice(room, binding))
    if device then
      found[device] = true
    end
  end
  return found
end

-- Whether a player's video reaches one of the room's video endpoints, through
-- any receivers or switches on the way: a room can only switch to a player it
-- can show. A second driver for the same box, such as one that only adds
-- control, has nothing on its video output, and a receiver's own source, such
-- as its Bluetooth, feeds only that receiver.
local function reachesRoom(proxy, endpoints)
  local own = driverOf(proxy)
  local queue, seen, head = { proxy }, { [proxy] = true }, 1
  while queue[head] do
    local device = queue[head]
    head = head + 1
    for _, binding in pairs(GetDeviceBindings(device, nil, true)) do
      if isVideo(binding) then
        for _, peer in pairs(binding.boundconsumers or {}) do
          local consumer = topology.id(peer.deviceid)
          if consumer and not seen[consumer] and (device ~= proxy or driverOf(consumer) ~= own) then
            if endpoints[consumer] then
              return true
            end
            seen[consumer] = true
            queue[#queue + 1] = consumer
          end
        end
      end
    end
  end
  return false
end

-- Whether the original is the room's own player: its Virtual Switcher is on the
-- room's Video End-Point rather than an Additional Video End-Point. Its
-- replacement is then the room's player too, and HA Media Apps gets no Room
-- Player.
function M.ownsRoom(source)
  for _, proxy in ipairs(source.proxies or {}) do
    if proxy.file == "avswitch.c4i" then
      for _, edge in ipairs(source.edges or {}) do
        if
          edge.owner == proxy.id
          and edge.binding == topology.ROOM_SELECTION
          and edge.port == topology.ROOM_VIDEO_ENDPOINTS[1]
        then
          return true
        end
      end
    end
  end
  return false
end

-- The players rooms could switch to from the original's apps: each media
-- player in the room whose video reaches one of the room's video endpoints,
-- as { id, name } rows: a room can only switch to a player it can show. Never
-- the original's own proxy, nor another legacy suite driver, which migration
-- replaces too. A Media App has no video output, and a suite Media Player's
-- proxy is a media service, not a media player, so neither is ever counted.
function M.roomPlayers(source)
  if M.ownsRoom(source) then
    return {}
  end
  local room = selectedRoom(source)
  local found, endpoints = {}, videoEndpoints(room)
  for id in pairs(C4:GetDevicesByC4iName("media_player.c4i") or {}) do
    id = topology.id(id)
    local row = deviceRow(id)
    if row and topology.id(row.roomId) == room then
      local driver = driverOf(id)
      if driver ~= source.id and not identity.owns(topology.fileOf(driver)) and reachesRoom(id, endpoints) then
        found[#found + 1] = { id = id, name = C4:GetDeviceDisplayName(id) or row.deviceName }
      end
    end
  end
  table.sort(found, function(a, b)
    return a.id < b.id
  end)
  return found
end

-- The Room Player for the original: the installer's choice from chosen
-- (original's ID to player ID) when the room has several, else the only one,
-- else nil. False when the room has several and none of them was chosen, or
-- the installer chose one the room no longer offers, as when its players
-- changed after the review.
function M.choose(source, chosen)
  local players = M.roomPlayers(source)
  local pick = type(chosen) == "table" and tonumber(chosen[tostring(source.id)]) or nil
  if #players <= 1 then
    local only = players[1] and players[1].id or nil
    if pick and pick ~= only then
      return false
    end
    return only
  end
  for _, player in ipairs(players) do
    if player.id == pick then
      return pick
    end
  end
  return false
end

local function settingsOf(switcher)
  local driver = driverOf(switcher)
  local ok, properties = pcall(GetDeviceProperties, driver)
  if driver and ok and type(properties) == "table" then
    return driver, properties
  end
end

-- The Room Player ID in HA Media Apps' properties, or nil when it is empty.
local function roomPlayerOf(properties)
  -- An empty property reads back as an empty table.
  local chosen = properties and properties["Room Player"]
  return type(chosen) == "string" and tonumber(chosen:match("%d+")) or nil
end

local function configured(switcher, player, mode)
  local _, properties = settingsOf(switcher)
  return properties ~= nil and properties["Passthrough Mode"] == mode and roomPlayerOf(properties) == player
end

-- What the migration result says about the Room Player HA Media Apps has,
-- read from its properties; nil when the replacement feeds no HA Media Apps.
-- ownsRoom says the replacement is the room's own player.
function M.roomPlayerResult(playerProxy, ownsRoom)
  local switcher = M.find(playerProxy)
  if not switcher then
    return nil
  end
  local name = C4:GetDeviceDisplayName(switcher) or "HA Media Apps"
  local _, properties = settingsOf(switcher)
  local player = roomPlayerOf(properties)
  local playerName = player and C4:GetDeviceDisplayName(player)
  if playerName then
    return ("Room Player on %s is %s."):format(name, playerName)
  elseif properties and not player and ownsRoom then
    return ("%s has no Room Player: the new Media Player is the room's player."):format(name)
  elseif properties and not player then
    return (
      "%s has no Room Player, so the apps use the new Media Player."
      .. " To use another player, set it as Room Player in the Properties of %s."
    ):format(name, name)
  end
  return ("Could not read Room Player on %s. Check it in the Properties of %s in Composer."):format(name, name)
end

-- Resolves once check() holds, reading it back up to READBACKS times
-- READBACK_MS apart after a command to another driver; rejects with problem.
function M.readBack(check, problem)
  local done = deferred.new()
  local function attempt(count)
    if check() then
      return done:resolve()
    elseif
      count >= READBACKS or not pcall(C4.SetTimer, C4, READBACK_MS, function()
        attempt(count + 1)
      end)
    then
      done:reject(problem)
    end
  end
  attempt(1)
  return done
end

-- Sets Room Player to the player chosen in review, or empty for none, and the
-- original's Passthrough Mode, then reads them back.
local function configure(source, switcher, player)
  local ok, original = pcall(GetDeviceProperties, source.id)
  local mode = ok and type(original) == "table" and original["Passthrough Mode"]
  local driver = settingsOf(switcher)
  if (mode ~= "On" and mode ~= "Off") or not driver then
    local failed = deferred.new()
    failed:reject(FAILED)
    return failed
  end
  if not configured(switcher, player, mode) then
    C4:SendToDevice(
      driver,
      "HA_MEDIA_APPS_CONFIGURE",
      { ROOM_PLAYER = player and tostring(player) or "", PASSTHROUGH_MODE = mode }
    )
  end
  return M.readBack(function()
    return configured(switcher, player, mode)
  end, FAILED):next(function()
    return switcher
  end)
end

-- The original's HA Media Apps: the one the replacement feeds, else an idle
-- one in its room, left by an add that answered too late or added by the
-- installer in Composer. One with apps on it belongs to another player.
local function existing(source, playerProxy)
  return M.find(playerProxy) or topology.idleSwitcher(packages.switcher, source.room_id)
end

-- Resolves the original's HA Media Apps proxy, fed by the replacement: the
-- existing one, else one added in its room after installing the copy the
-- Coordinator carries. Fed at once, it is this player's from then on, so
-- another player's migration in the same room never takes it, and a retry
-- finds it again. Nothing reaches the room yet: the original keeps the room
-- until it migrates. Rejects with what the run tells the installer (see
-- project.addStaged).
function M.ensure(source, playerProxy)
  local found = existing(source, playerProxy)
  local switcher = found and resolve(found)
    or project
      .addStaged({ file = packages.switcher, room = source.room_id, name = source.name .. " Apps" })
      :next(function(added)
        return topology.proxyOf(added.id) or error({ driverLoad = packages.switcher }, 0)
      end)
  return switcher:next(function(proxy)
    if not wired(playerProxy, proxy) and not wire(playerProxy, proxy) then
      error({ attention = UNWIRED .. " Then choose Retry driver setup." }, 0)
    end
    return proxy
  end)
end

-- Resolves HA Media Apps' proxy once it is connected to the replacement and
-- set up as the original was; rejects with what the installer should check.
-- One the replacement already feeds, from an earlier attempt or the installer,
-- gets whichever of its two inputs is missing. player is the Room Player
-- chosen in review, or nil when the room has no other player.
function M.prepare(source, playerProxy, player)
  local switcher = existing(source, playerProxy)
  if not switcher or (not wired(playerProxy, switcher) and not wire(playerProxy, switcher)) then
    local failed = deferred.new()
    failed:reject(switcher and FAILED or MISSING)
    return failed
  end
  return configure(source, switcher, player)
end

return M
