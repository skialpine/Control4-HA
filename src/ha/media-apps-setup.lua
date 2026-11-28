-- Apps in Media Player's Device Setup. Lists the Media Apps that match the
-- player's apps, and adds the chosen ones to the player's room: HA Media Apps
-- first when the player has none, then each Media App on a free App input.
require("drivers-common-public.global.timer")
require("lib.bindings")
require("lib.utils")
local catalog = require("ha.media-app-catalog")
local launch = require("ha.media-launch")
local log = require("lib.logging")
local packages = require("ha.media-app-packages")

local M = {}
-- Media Player's outputs, which pass through HA Media Apps to the display.
M.PLAYER_VIDEO, M.PLAYER_AUDIO = 2001, 4001
-- HA Media Apps' player inputs, its outputs and its App inputs.
M.VIDEO_IN, M.AUDIO_IN, M.SWITCH_VIDEO, M.SWITCH_AUDIO = 2100, 4100, 2110, 4110
M.FIRST_INPUT, M.LAST_INPUT = 3101, 3125
-- HA Media Apps' room selection output, and a room's video endpoints: its
-- Video End-Point, then the Additional Video End-Point newer rooms have.
M.ROOM_SELECTION, M.ROOM_VIDEO_ENDPOINTS = 7000, { 1, 1000 }
-- A Media App's output, on its proxy.
M.APP_OUTPUT = 3101
local ADD_TIMEOUT_MS, ADD_SPACING_MS = 30000, 3000

local running = false

local function proxyOf(deviceId)
  return tointeger((C4:GetProxyDevicesById(deviceId)))
end

local function deviceRow(id)
  return id and (C4:GetDevices({ DeviceIds = tostring(id) }) or {})[id]
end

-- HA Media Apps' proxy, when this player's video output passes through one.
function M.switcher()
  local player = proxyOf(C4:GetDeviceID())
  for id in pairs(player and C4:GetBoundConsumerDevices(player, M.PLAYER_VIDEO) or {}) do
    id = tointeger(id)
    if id and tointeger(C4:GetBoundProviderDevice(id, M.VIDEO_IN)) == player then
      return id
    end
  end
end

-- The Media Apps on a switcher, by driver file, and its free App inputs. An
-- App input is bound to an app's proxy; its file is the driver's behind it.
function M.connected(switcher)
  local files, free = {}, {}
  for input = M.FIRST_INPUT, M.LAST_INPUT do
    local id = switcher and tointeger(C4:GetBoundProviderDevice(switcher, input))
    if id and id ~= 0 then
      local row = deviceRow(id)
      if not (row and tostring(row.driverFileName):match("%.c4z$")) then
        local protocol = tointeger(C4:GetBoundProviderDevice(id, 5001))
        row = protocol and protocol ~= 0 and deviceRow(protocol) or row
      end
      if row and row.driverFileName then
        files[row.driverFileName] = id
      end
    else
      free[#free + 1] = input
    end
  end
  return files, free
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
    switcher = switcher and C4:GetDeviceDisplayName(switcher) or nil,
    apps = apps,
  }
end

-- Adds one driver to this player's room and calls back with its device and
-- proxy IDs, or nil when Director does not answer in time.
local function addDevice(file, name, callback)
  local settled = false
  local timer = "HA.MediaApps.Add"
  SetTimer(timer, ADD_TIMEOUT_MS, function()
    if not settled then
      settled = true
      callback(nil)
    end
  end)
  C4:AddDevice(file, tointeger(C4:RoomGetId()), name, function(deviceId, info)
    if settled then
      -- Counted as not added, it is in the room but connected to nothing.
      log:warn("Media apps: %s was added as %s after its timeout", file, tostring(deviceId))
      return
    end
    settled = true
    CancelTimer(timer)
    deviceId = tointeger(deviceId)
    if not deviceId or deviceId == 0 then
      callback(nil)
      return
    end
    local proxy
    for _, node in pairs(type(info) == "table" and info.ChildNodes or {}) do
      if node.Name == "proxy" then
        proxy = tointeger(node.Value)
      end
    end
    callback(deviceId, proxy or proxyOf(deviceId))
  end)
end

-- What one of the player's outputs is connected to now, as { device, binding }.
local function consumersOf(player, output)
  local info = GetDeviceBindings(player)[output]
  local list = {}
  for _, peer in pairs(type(info) == "table" and info.boundconsumers or {}) do
    if type(peer) == "table" and tointeger(peer.deviceid) and tointeger(peer.bindingid) then
      list[#list + 1] = { device = tointeger(peer.deviceid), binding = tointeger(peer.bindingid) }
    end
  end
  return list
end

-- Puts HA Media Apps between the player and the display: whatever the
-- player's output fed now takes HA Media Apps' output, and the player feeds
-- HA Media Apps. Each connection is read back; one that does not take any
-- class gets the player's output back. Returns false when one could not move.
local function moveOutput(player, switcher, output, input, out, classes)
  local moved = true
  for _, peer in ipairs(consumersOf(player, output)) do
    if peer.device ~= switcher then
      C4:Unbind(peer.device, peer.binding)
      local took = false
      for _, class in ipairs(classes) do
        Bind(switcher, out, peer.device, peer.binding, class)
        if tointeger(C4:GetBoundProviderDevice(peer.device, peer.binding)) == switcher then
          took = true
          break
        end
      end
      if not took then
        log:warn("Media apps: %s:%s kept the player's output", peer.device, peer.binding)
        for _, class in ipairs(classes) do
          Bind(player, output, peer.device, peer.binding, class)
          if tointeger(C4:GetBoundProviderDevice(peer.device, peer.binding)) == player then
            break
          end
        end
        moved = false
      end
    end
  end
  if moved then
    Bind(player, output, switcher, input, classes[1])
  end
  return moved and tointeger(C4:GetBoundProviderDevice(switcher, input)) == player
end

-- A player with no video connection is watched on HA Media Apps itself, as
-- the room's video endpoint, when the room has none yet.
local function roomEndpoint(switcher)
  local room = tointeger(C4:RoomGetId())
  for _, endpoint in ipairs(room and M.ROOM_VIDEO_ENDPOINTS or {}) do
    if (tointeger(C4:GetBoundProviderDevice(room, endpoint)) or 0) == 0 then
      Bind(switcher, M.ROOM_SELECTION, room, endpoint, "VIDEO_SELECTION")
      if tointeger(C4:GetBoundProviderDevice(room, endpoint)) == switcher then
        return
      end
    end
  end
end

local function bindSwitcher(switcher)
  local player = proxyOf(C4:GetDeviceID())
  if #consumersOf(player, M.PLAYER_VIDEO) == 0 then
    roomEndpoint(switcher)
  end
  local video = moveOutput(player, switcher, M.PLAYER_VIDEO, M.VIDEO_IN, M.SWITCH_VIDEO, { "HDMI" })
  local audio = moveOutput(
    player,
    switcher,
    M.PLAYER_AUDIO,
    M.AUDIO_IN,
    M.SWITCH_AUDIO,
    { "STEREO", "DIGITAL_COAX", "DIGITAL_OPTICAL" }
  )
  return video and audio
end

local function bindApp(app, switcher, input)
  Bind(app, M.APP_OUTPUT, switcher, input, "RF_MINI_APP")
  return tointeger(C4:GetBoundProviderDevice(switcher, input)) == app
end

-- Adds the chosen apps. slugs names catalog apps; ones already connected are
-- skipped. done receives a message or an error for the page.
function M.add(adapter, slugs, done)
  local state = adapter and adapter:confirmed()
  if running then
    return done({ error = "Apps are already being added." })
  elseif not state then
    return done({ error = "Connect the media player before adding apps." })
  elseif type(slugs) ~= "table" or #slugs == 0 or #slugs > #catalog.apps then
    return done({ error = "Choose the apps to add." })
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
      return done({ error = "Choose the apps to add." })
    end
    seen[slug] = true
    if not present[app.file] then
      wanted[#wanted + 1], files[#files + 1] = app, app.file
    end
  end
  if #wanted == 0 then
    return done({ message = "The chosen apps are already added." })
  end
  running = true
  local added, failed = 0, {}
  local function finish(err)
    running = false
    if err then
      done({ error = err })
    elseif #failed > 0 then
      done({
        error = string.format("Added %d of %d apps. Not added: %s.", added, #wanted, table.concat(failed, ", ")),
      })
    else
      done({ message = string.format("Added %d app%s to the room.", added, added == 1 and "" or "s") })
    end
    -- Navigators show the new apps after a refresh; a refresh that fails changes nothing.
    pcall(RefreshNavs)
  end
  local function nextApp(index)
    local app = wanted[index]
    if not app then
      return finish()
    end
    local _, free = M.connected(switcher)
    if #free == 0 then
      for i = index, #wanted do
        failed[#failed + 1] = wanted[i].name
      end
      return finish()
    end
    addDevice(app.file, app.name, function(device, proxy)
      if device and proxy and bindApp(proxy, switcher, free[1]) then
        added = added + 1
      else
        log:warn("Media apps: %s was not added and connected", app.file)
        failed[#failed + 1] = app.name
      end
      SetTimer("HA.MediaApps.Next", ADD_SPACING_MS, function()
        nextApp(index + 1)
      end)
    end)
  end
  done({ message = "Adding apps…", pending = true })
  adapter.consumer:request("install_apps", adapter.entity, { files = files }):next(function()
    if switcher then
      return nextApp(1)
    end
    local name = (C4:GetDeviceDisplayName(proxyOf(C4:GetDeviceID())) or "Media Player") .. " Apps"
    addDevice(packages.switcher, name, function(device, proxy)
      if not device or not proxy or not bindSwitcher(proxy) then
        return finish("HA Media Apps could not be added. Check the project in Composer and try again.")
      end
      switcher = proxy
      SetTimer("HA.MediaApps.Next", ADD_SPACING_MS, function()
        nextApp(1)
      end)
    end)
  end, function()
    finish("The Home Assistant Connection could not install the app drivers. Update the suite and try again.")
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
  -- APPS lists the apps' catalog names, separated by commas.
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
