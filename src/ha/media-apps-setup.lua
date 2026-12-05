-- Apps in Media Player's Device Setup. Offers the mini-apps already in the
-- project that the player can open, such as Control4's Universal Minidrivers,
-- and the suite's Custom App. Connects the chosen ones in the player's room:
-- HA Media Apps first when the player has none, then each app on a free App
-- input, as a copy when the room has no free one of its own.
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

-- Whether the player can open a mini-app: Home Assistant lists it, or it has
-- an app ID for the player's platform, or for either while that is unknown.
local function opens(adapter, state, app)
  if launch.listed(state, app.name, app.known) then
    return true
  end
  local platform = launch.platform(adapter)
  if platform then
    return app[platform] ~= ""
  end
  return app.apple_tv ~= "" or app.android_tv ~= ""
end

-- What Device Setup offers: the project's mini-apps this player can open,
-- those Home Assistant lists first, then the Custom App. Each is { key, file,
-- name, slug, listed, custom }; key is what the page sends back, and slug the
-- catalog app whose tile it shows. rows is as for topology.appFile.
function M.offer(adapter, state, rows)
  local list = {}
  for _, app in ipairs(M.projectApps(rows)) do
    if opens(adapter, state, app) then
      list[#list + 1] = {
        key = app.file,
        file = app.file,
        name = app.name,
        slug = app.known and app.known.slug,
        listed = launch.listed(state, app.name, app.known) ~= nil,
      }
    end
  end
  table.sort(list, function(a, b)
    if a.listed ~= b.listed then
      return a.listed
    end
    return a.name:lower() < b.name:lower()
  end)
  local custom = catalog.custom
  list[#list + 1] = { key = custom.slug, file = custom.file, name = custom.name, slug = custom.slug, custom = true }
  return list
end

-- What the page shows: custom is the Custom App's key, which Select all
-- leaves out.
function M.view(adapter)
  local state = adapter and adapter:confirmed()
  local rows = M.devices()
  local files = M.connected(M.switcher(), rows)
  local apps = {}
  for _, app in ipairs(state and M.offer(adapter, state, rows) or {}) do
    apps[#apps + 1] = { key = app.key, slug = app.slug, name = app.name, added = files[app.file] ~= nil }
  end
  return {
    ready = state ~= nil,
    busy = running,
    room = roomName(),
    custom = catalog.custom.slug,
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

-- Connects an app's proxy to the switcher's first free App input, unless it
-- is on the switcher already: HA Media Apps connects an app added to its room
-- itself, and may have done so first. Returns whether it is connected.
local function attach(proxy, switcher)
  if M.appOn(proxy, switcher) then
    return true
  end
  -- Read the free inputs now: an app that arrived late may have taken one.
  local input = select(2, M.apps(switcher))[1]
  return input ~= nil and M.bindApp(proxy, switcher, input)
end

-- A Media App that arrived after its add was reported as failed takes a free
-- App input, so it is not left in the room connected to nothing.
local function adoptApp(proxy)
  local switcher = M.switcher()
  if switcher and attach(proxy, switcher) then
    pcall(RefreshNavs)
  else
    log:warn("Media apps: %s arrived late and has no free App input", tostring(proxy))
  end
end

local function idleSwitcher()
  return M.idleSwitcher(packages.switcher, tointeger(C4:RoomGetId()))
end

-- A Media App whose App output is connected to nothing.
local function idleApp(file)
  return M.idleInRoom(file, tointeger(C4:RoomGetId()), function(proxy)
    return not M.appConsumer(proxy)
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
-- offered apps to connect), files (the suite drivers to install), connected
-- and added (the names of apps connected as they were, and of apps added to
-- the room), failed (offered apps not connected), full (offered apps left out
-- because every App input is in use) and done (the page's callback).

-- Checks the chosen apps, by their offer keys. Returns a run table, or nil
-- and a reply for the page.
local function planAdd(adapter, keys)
  local state = adapter and adapter:confirmed()
  if running then
    return nil, { error = "Apps are already being added." }
  elseif not state then
    return nil, { error = "Connect the media player before adding apps." }
  end
  if type(keys) ~= "table" or #keys == 0 then
    return nil, { error = "Choose the apps to add." }
  end
  local rows = M.devices()
  local offered = {}
  for _, app in ipairs(M.offer(adapter, state, rows)) do
    offered[app.key] = app
  end
  local switcher = M.switcher()
  local present = M.connected(switcher, rows)
  local wanted, files, seen = {}, {}, {}
  if not switcher then
    files[1] = packages.switcher
  end
  for _, key in ipairs(keys) do
    local app = type(key) == "string" and offered[key]
    if not app or seen[key] then
      return nil, { error = "Choose the apps to add." }
    end
    seen[key] = true
    if not present[app.file] then
      wanted[#wanted + 1] = app
      if app.custom then
        files[#files + 1] = app.file
      end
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
    connected = {},
    added = {},
    failed = {},
    full = {},
  }
end

-- Names as "A", "A and B" or "A, B and C".
local function listOf(names)
  local copy = { unpack(names) }
  local last = table.remove(copy)
  return #copy > 0 and table.concat(copy, ", ") .. " and " .. last or last
end

-- The apps' names, as listOf lists them.
local function namesOf(apps)
  local names = {}
  for _, app in ipairs(apps) do
    names[#names + 1] = app.name
  end
  return listOf(names)
end

-- What was connected, or why not, for the page.
local function summary(run)
  local room = roomName() or "the room"
  local done = {}
  if #run.added > 0 then
    done[#done + 1] = string.format("added %s to %s", listOf(run.added), room)
  end
  if #run.connected > 0 then
    done[#done + 1] =
      string.format("connected %s, already in %s", listOf(run.connected), #run.added > 0 and "it" or room)
  end
  local count = #run.added + #run.connected
  local said = #done > 0 and (table.concat(done, " and "):gsub("^%l", string.upper)) .. "." or nil
  if said then
    said = said .. (count > 1 and " They appear" or " It appears") .. " in its Watch menu."
    -- The Custom App opens nothing until it has an app name.
    if run.custom then
      said = said .. " Set App Name in the Custom App's Properties in Composer."
    end
  end
  if #run.failed + #run.full == 0 then
    return { message = said }
  end
  local problems = { said }
  if #run.failed > 0 then
    local miniApps = {}
    for _, app in ipairs(run.failed) do
      if not app.custom then
        miniApps[#miniApps + 1] = app.name
      end
    end
    -- A copy that arrives after its add timed out is still connected, so trying
    -- again here comes before adding a driver in Composer, which could leave two.
    local text = string.format("Not added: %s. Select Add apps to try again.", namesOf(run.failed))
    if #miniApps > 0 then
      text = text
        .. string.format(
          " If it still fails, add the Universal Minidriver%s for %s to %s in Composer.",
          #miniApps > 1 and "s" or "",
          listOf(miniApps),
          room
        )
    end
    problems[#problems + 1] = text
  end
  if #run.full > 0 then
    problems[#problems + 1] = string.format(
      "Not added: %s. All %d App inputs on HA Media Apps are in use."
        .. " Disconnect an app you don't need from one in Composer, then select Add apps again.",
      namesOf(run.full),
      M.LAST_INPUT - M.FIRST_INPUT + 1
    )
  end
  return { error = table.concat(problems, " ") }
end

local function finishAdd(run, err)
  running = false
  run.done(err and { error = err } or summary(run))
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

-- Connects an app's proxy to a free App input; into names the app when it
-- connects.
local function connectApp(run, app, proxy, into)
  if proxy and attach(proxy, run.switcher) then
    into[#into + 1] = app.name
    run.custom = run.custom or app.custom
  else
    log:warn("Media apps: %s was not added and connected", app.file)
    run.failed[#run.failed + 1] = app
  end
end

-- Connects the wanted apps from index on, one at a time: an idle one in the
-- room as it is, else a new copy of its driver.
local function addApp(run, index)
  local app = run.wanted[index]
  if playerChanged(run) then
    return
  elseif not app then
    return finishAdd(run)
  end
  if not select(2, M.apps(run.switcher))[1] then
    for i = index, #run.wanted do
      run.full[#run.full + 1] = run.wanted[i]
    end
    return finishAdd(run)
  end
  local idle = idleApp(app.file)
  if idle then
    connectApp(run, app, idle, run.connected)
    return addApp(run, index + 1)
  end
  addDevice(app.file, app.name, function(proxy)
    -- An app added for the previous player stays unbound for a later add to reuse.
    if playerChanged(run) then
      return
    end
    connectApp(run, app, proxy, run.added)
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
      M.askStatus(proxy, "HA_MEDIA_APPS_STATUS")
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

-- Connects the chosen apps. keys names offered apps by their offer keys;
-- ones already connected are skipped. done receives a message or an error for
-- the page.
function M.add(adapter, keys, done)
  local run, reply = planAdd(adapter, keys)
  if not run then
    return done(reply)
  end
  run.done = done
  running = true
  done({ message = "Adding apps…", pending = true })
  local function start()
    if playerChanged(run) then
      return
    elseif run.switcher then
      return addApp(run, 1)
    end
    installSwitcher(run)
  end
  -- Universal Minidrivers are already on the controller; only HA Media Apps
  -- and the Custom App come from the Coordinator.
  if #run.files == 0 then
    return start()
  end
  adapter.consumer:request("install_apps", run.entity, { files = run.files }):next(start, function(err)
    log:warn(
      "Media apps: installing %s failed: %s",
      table.concat(run.files, ", "),
      type(err) == "table" and tostring(err.kind) or tostring(err)
    )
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
  -- APPS lists the apps' driver files, or custom for the Custom App, such as
  -- um_netflix.c4z,custom.
  EC.ADD_MEDIA_APPS = function(params)
    local owner, keys = current(), {}
    for key in tostring(params.APPS or ""):gmatch("[^,%s]+") do
      keys[#keys + 1] = key
    end
    M.add(owner and owner.adapter, keys, function(reply)
      log:info("Media apps: %s", reply.error or reply.message)
    end)
  end
end

return M
