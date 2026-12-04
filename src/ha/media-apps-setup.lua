-- Apps in Media Player's Device Setup. Lists the Media Apps that match the
-- player's apps, and adds the chosen ones to the player's room: HA Media Apps
-- first when the player has none, then each Media App on a free App input.
require("drivers-common-public.global.timer")
require("lib.bindings")
require("lib.utils")
local companions = require("lib.companions")
local catalog = require("ha.media-app-catalog")
local launch = require("ha.media-launch")
local log = require("lib.logging")
local packages = require("ha.media-app-packages")

local topology = require("ha.media-topology")

local M = setmetatable({}, { __index = topology })

local running = false
local proxyOf = topology.proxyOf

-- This player's room, by name.
local function roomName()
  return C4:GetDeviceDisplayName(tointeger(C4:RoomGetId()) or 0)
end

function M.view(adapter)
  local state = adapter and adapter:confirmed()
  local switcher = M.switcher()
  local files = M.connected(switcher)
  local list, listed = launch.available(state)
  local apps = {}
  for _, app in ipairs(list) do
    apps[#apps + 1] = { slug = app.slug, name = app.name, added = files[app.file] ~= nil }
  end
  return {
    ready = state ~= nil,
    listed = listed,
    busy = running,
    room = roomName(),
    apps = apps,
  }
end

-- Adds one driver to this player's room and calls back with its proxy, or nil
-- when Director does not add it in time. late receives the proxy of a driver
-- that arrives after its timeout, so it can still be connected.
local function addDevice(file, name, callback, late)
  companions
    :addSelected({ file = file, name = name }, function(added)
      if added then
        late(proxyOf(added.id) or added.id)
      end
    end)
    :next(function(added)
      callback(added and (proxyOf(added.id) or added.id))
    end, function(reason)
      log:warn("Media apps: %s was not added: %s", file, tostring(reason))
      callback(nil)
    end)
end

-- What one of the player's outputs is connected to now, as { device,
-- binding, class }: the class it is connected with, such as DIGITAL_OPTICAL.
local function consumersOf(player, output)
  local info = GetDeviceBindings(player)[output]
  local list = {}
  for _, peer in pairs(type(info) == "table" and info.boundconsumers or {}) do
    if type(peer) == "table" and tointeger(peer.deviceid) and tointeger(peer.bindingid) then
      local _, class = next(type(peer.boundclasses) == "table" and peer.boundclasses or {})
      list[#list + 1] = {
        device = tointeger(peer.deviceid),
        binding = tointeger(peer.bindingid),
        class = type(class) == "string" and class or nil,
      }
    end
  end
  return list
end

-- Puts HA Media Apps between the player and the display: whatever the
-- player's output fed now takes HA Media Apps' output, and the player feeds
-- HA Media Apps. Each connection is read back; one that does not take any
-- class gets the player's output back. Returns false when one could not move,
-- or a function that puts this output back as it was.
local function moveOutput(player, switcher, output, input, out, classes)
  -- Binds a consumer to provider:binding with the class it was connected
  -- with, or else the first class it takes.
  local function connect(provider, binding, peer)
    for _, class in ipairs(peer.class and { peer.class, unpack(classes) } or classes) do
      Bind(provider, binding, peer.device, peer.binding, class)
      if tointeger(C4:GetBoundProviderDevice(peer.device, peer.binding)) == provider then
        return true
      end
    end
    return false
  end
  local moved = {}
  -- Every connection moved so far gets the player's output back.
  local function restore()
    for _, back in ipairs(moved) do
      C4:Unbind(back.device, back.binding)
      connect(player, output, back)
    end
    return false
  end
  for _, peer in ipairs(consumersOf(player, output)) do
    if peer.device ~= switcher then
      C4:Unbind(peer.device, peer.binding)
      moved[#moved + 1] = peer
      if not connect(switcher, out, peer) then
        log:warn("Media apps: %s:%s kept the player's output", peer.device, peer.binding)
        return restore()
      end
    end
  end
  Bind(player, output, switcher, input, classes[1])
  if tointeger(C4:GetBoundProviderDevice(switcher, input)) ~= player then
    log:warn("Media apps: HA Media Apps did not take the player's output")
    return restore()
  end
  return function()
    C4:Unbind(switcher, input)
    restore()
  end
end

-- A player with no video connection is watched on HA Media Apps itself, as
-- the room's video endpoint, when the room has none yet. Returns a function
-- that removes it again.
local function roomEndpoint(switcher)
  local room = tointeger(C4:RoomGetId())
  for _, endpoint in ipairs(room and M.ROOM_VIDEO_ENDPOINTS or {}) do
    if (tointeger(C4:GetBoundProviderDevice(room, endpoint)) or 0) == 0 then
      Bind(switcher, M.ROOM_SELECTION, room, endpoint, "VIDEO_SELECTION")
      if tointeger(C4:GetBoundProviderDevice(room, endpoint)) == switcher then
        return function()
          C4:Unbind(room, endpoint)
        end
      end
    end
  end
end

local SWITCHER_FAILED = "HA Media Apps could not be added. Check the project in Composer and try again."

-- Wires HA Media Apps in as one change: when any part fails, every part
-- already made is undone, so the room is left as it was. Returns true, or
-- false and the installer's next step.
local function bindSwitcher(switcher)
  local player = proxyOf(C4:GetDeviceID())
  local undo = {}
  if #consumersOf(player, M.PLAYER_VIDEO) == 0 then
    local endpoint = roomEndpoint(switcher)
    if not endpoint then
      return false,
        "Connect the media player's video output to the room's display in Composer, then add the apps again."
    end
    undo[#undo + 1] = endpoint
  end
  for _, wiring in ipairs({
    { M.PLAYER_VIDEO, M.VIDEO_IN, M.SWITCH_VIDEO, M.VIDEO_CLASSES },
    { M.PLAYER_AUDIO, M.AUDIO_IN, M.SWITCH_AUDIO, M.AUDIO_CLASSES },
  }) do
    local back = moveOutput(player, switcher, unpack(wiring))
    if not back then
      for index = #undo, 1, -1 do
        undo[index]()
      end
      return false, SWITCHER_FAILED
    end
    undo[#undo + 1] = back
  end
  return true
end

-- Control4 doesn't report proxy connections to the driver behind the proxy,
-- so a connected driver is asked to refresh its status.
local function askStatus(proxy, command)
  local driver = topology.id(C4:GetBoundProviderDevice(proxy, topology.PROXY))
  if driver then
    C4:SendToDevice(driver, command, {})
  end
end

local function bindApp(app, switcher, input)
  Bind(app, M.APP_OUTPUT, switcher, input, "RF_MINI_APP")
  if tointeger(C4:GetBoundProviderDevice(switcher, input)) ~= app then
    return false
  end
  askStatus(app, "HA_MEDIA_APP_STATUS")
  return true
end

-- A Media App that arrived after its add was reported as failed takes a free
-- App input, so it is not left in the room connected to nothing.
local function adoptApp(proxy)
  local switcher = M.switcher()
  local _, free = M.connected(switcher)
  if switcher and free[1] and bindApp(proxy, switcher, free[1]) then
    pcall(RefreshNavs)
  else
    log:warn("Media apps: %s arrived late and has no free App input", tostring(proxy))
  end
end

-- A driver cannot remove a device, so an add whose wiring failed leaves its
-- driver in the room. The next add reuses one that isIdle accepts.
local function idleInRoom(file, isIdle)
  local room = tointeger(C4:RoomGetId())
  for id in pairs(C4:GetDevicesByC4iName(file) or {}) do
    id = tointeger(id)
    local row = id and (C4:GetDevices({ DeviceIds = tostring(id) }) or {})[id]
    local proxy = id and proxyOf(id)
    if proxy and row and tointeger(row.roomId) == room and isIdle(proxy) then
      return proxy
    end
  end
end

-- An HA Media Apps that no player feeds and that has no apps.
local function idleSwitcher()
  return idleInRoom(packages.switcher, function(proxy)
    return (tointeger(C4:GetBoundProviderDevice(proxy, M.VIDEO_IN)) or 0) == 0 and next((M.connected(proxy))) == nil
  end)
end

-- A Media App whose App output is connected to nothing.
local function idleApp(file)
  return idleInRoom(file, function(proxy)
    return next(C4:GetBoundConsumerDevices(proxy, M.APP_OUTPUT) or {}) == nil
  end)
end

-- HA Media Apps arriving late is connected when the player still has none.
local function adoptSwitcher(proxy)
  if not M.switcher() and bindSwitcher(proxy) then
    pcall(RefreshNavs)
  else
    log:warn("Media apps: HA Media Apps %s arrived late and was left unconnected", tostring(proxy))
  end
end

local PLAYER_CHANGED = "The media player was changed while its apps were being added. Add the apps again."

-- An add keeps its state in one run table: adapter, entity (the player the add
-- started for), switcher (HA Media Apps, once there is one), wanted (the
-- catalog apps to add), files (the drivers to install), added (a count),
-- failed (app names) and done (the page's callback).

-- Checks the chosen apps. Returns a run table, or nil and a reply for the page.
local function planAdd(adapter, slugs)
  local state = adapter and adapter:confirmed()
  if running then
    return nil, { error = "Apps are already being added." }
  elseif not state then
    return nil, { error = "Connect the media player before adding apps." }
  elseif type(slugs) ~= "table" or #slugs == 0 or #slugs > #catalog.apps then
    return nil, { error = "Choose the apps to add." }
  end
  local switcher = M.switcher()
  local present = M.connected(switcher)
  local wanted, files, seen = {}, {}, {}
  if not switcher then
    files[1] = packages.switcher
  end
  for _, slug in ipairs(slugs) do
    local app = catalog.bySlug[slug]
    if not app or seen[slug] then
      return nil, { error = "Choose the apps to add." }
    end
    seen[slug] = true
    if not present[app.file] then
      wanted[#wanted + 1], files[#files + 1] = app, app.file
    end
  end
  if #wanted == 0 then
    return nil, { message = "The chosen apps are already added." }
  end
  -- The installer may choose another player while the apps are added.
  return {
    adapter = adapter,
    entity = adapter.entity,
    switcher = switcher,
    wanted = wanted,
    files = files,
    added = 0,
    failed = {},
  }
end

local function finishAdd(run, err)
  running = false
  local wanted, failed = run.wanted, run.failed
  if err then
    run.done({ error = err })
  elseif #failed > 0 then
    run.done({
      error = string.format("Added %d of %d apps. Not added: %s.", run.added, #wanted, table.concat(failed, ", ")),
    })
  else
    local names = {}
    for _, app in ipairs(wanted) do
      names[#names + 1] = app.name
    end
    local last = table.remove(names)
    run.done({
      message = string.format(
        "Added %s to %s. %s in its Watch menu.",
        #names > 0 and table.concat(names, ", ") .. " and " .. last or last,
        roomName() or "the room",
        #names > 0 and "They appear" or "It appears"
      ),
    })
  end
  -- Navigators show the new apps after a refresh; a refresh that fails changes nothing.
  pcall(RefreshNavs)
end

-- True, after ending the add, when the installer chose another player.
local function playerChanged(run)
  if run.adapter.entity ~= run.entity then
    finishAdd(run, PLAYER_CHANGED)
    return true
  end
  return false
end

local function connectApp(run, app, proxy)
  -- Read the free inputs now: an app that arrived late may have taken one.
  local free = select(2, M.connected(run.switcher))
  if proxy and free[1] and bindApp(proxy, run.switcher, free[1]) then
    run.added = run.added + 1
  else
    log:warn("Media apps: %s was not added and connected", app.file)
    run.failed[#run.failed + 1] = app.name
  end
end

-- Adds the wanted apps from index on, one at a time.
local function addApp(run, index)
  local app = run.wanted[index]
  if playerChanged(run) then
    return
  elseif not app then
    return finishAdd(run)
  end
  if #select(2, M.connected(run.switcher)) == 0 then
    for i = index, #run.wanted do
      run.failed[#run.failed + 1] = run.wanted[i].name
    end
    return finishAdd(run)
  end
  local idle = idleApp(app.file)
  if idle then
    connectApp(run, app, idle)
    return addApp(run, index + 1)
  end
  addDevice(app.file, app.name, function(proxy)
    -- An app added for the previous player stays unbound for a later add to reuse.
    if playerChanged(run) then
      return
    end
    connectApp(run, app, proxy)
    companions:afterAdd():next(function()
      addApp(run, index + 1)
    end)
  end, adoptApp)
end

-- Adds HA Media Apps, or reuses an idle one, and wires it in before the apps.
local function installSwitcher(run)
  local function wire(proxy)
    if playerChanged(run) then
      return
    end
    local wired, problem = false, SWITCHER_FAILED
    if proxy then
      wired, problem = bindSwitcher(proxy)
    end
    if not wired then
      return finishAdd(run, problem)
    end
    run.switcher = proxy
    companions:afterAdd():next(function()
      askStatus(proxy, "HA_MEDIA_APPS_STATUS")
      addApp(run, 1)
    end)
  end
  local idle = idleSwitcher()
  if idle then
    return wire(idle)
  end
  local name = (C4:GetDeviceDisplayName(proxyOf(C4:GetDeviceID())) or "Media Player") .. " Apps"
  addDevice(packages.switcher, name, wire, adoptSwitcher)
end

-- Adds the chosen apps. slugs names catalog apps; ones already connected are
-- skipped. done receives a message or an error for the page.
function M.add(adapter, slugs, done)
  local run, reply = planAdd(adapter, slugs)
  if not run then
    return done(reply)
  end
  run.done = done
  running = true
  done({ message = "Adding apps…", pending = true })
  adapter.consumer:request("install_apps", run.entity, { files = run.files }):next(function()
    if playerChanged(run) then
      return
    elseif run.switcher then
      return addApp(run, 1)
    end
    installSwitcher(run)
  end, function(err)
    if type(err) == "table" and err.kind == "busy" then
      return finishAdd(run, "A driver update is being installed. Try adding apps again once it finishes.")
    end
    finishAdd(run, "The Home Assistant Connection could not install the app drivers. Update the suite and try again.")
  end)
end

function M.install(register, current)
  register("HA_MEDIA_APPS_GET", "HA_MEDIA_APPS", function(owner, _, done)
    done(M.view(owner.adapter))
  end)
  register("HA_MEDIA_APPS_ADD", "HA_MEDIA_APPS_RESULT", function(owner, params, done)
    M.add(owner.adapter, params.apps, done)
  end)
  -- The same as Add apps on the page, for a command sent through Director.
  -- APPS lists the apps' catalog slugs, such as netflix,hbomax.
  EC.ADD_MEDIA_APPS = function(params)
    local owner, slugs = current(), {}
    for slug in tostring(params.APPS or ""):gmatch("[^,%s]+") do
      slugs[#slugs + 1] = slug
    end
    M.add(owner and owner.adapter, slugs, function(reply)
      log:info("Media apps: %s", reply.error or reply.message)
    end)
  end
end

return M
