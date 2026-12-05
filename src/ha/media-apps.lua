-- HA Media Apps: the App inputs that Media Apps connect to, for one Media
-- Player. The player's output passes through this switcher to the display, so
-- a room selecting an app routes the app's input here; this asks the player
-- to open the app and passes the app's room controls on to the player. Follows
-- the universal mini-app switcher pattern, so Control4's Universal Minidrivers
-- connect, and one an installer adds to its room is connected automatically.
require("drivers-common-public.global.lib")
require("drivers-common-public.global.handlers")
require("drivers-common-public.global.timer")
require("lib.utils")

local bindings = require("lib.bindings")
local legacy = require("ha.legacy-identity")
local log = require("lib.logging")
local persist = require("lib.persist")
local topology = require("ha.media-topology")

local M = {}
local PROXY, PLAYER_IN = topology.PROXY, topology.VIDEO_IN
local FIRST, LAST = topology.FIRST_INPUT, topology.LAST_INPUT
local number, proxyOf = topology.id, topology.proxyOf

-- The Media Player whose output comes in on Player Video In: its driver and
-- proxy.
function M.player()
  local proxy = proxyOf()
  local playerProxy = proxy and number(C4:GetBoundProviderDevice(proxy, PLAYER_IN))
  return playerProxy and number(C4:GetBoundProviderDevice(playerProxy, PROXY)), playerProxy
end

-- The app connected to an input: its name and app IDs (see
-- topology.miniApp).
function M.app(input)
  local proxy = proxyOf()
  local device = proxy and number(C4:GetBoundProviderDevice(proxy, input))
  return device and topology.miniApp(device)
end

-- The mini-app added to this room that was last left unconnected: { proxy,
-- name }. Kept across restarts, so the status says so once it is connected,
-- by Device Setup or in Composer.
local LEFT_OUT = "HA.MediaApps.LeftOut"
local leftOut

local function leave(app)
  leftOut = app
  persist:set(LEFT_OUT, app)
end

local function report(text, ...)
  local line = string.format(text, ...)
  UpdateProperty("Added App", line)
  log:info("Media apps: %s", line)
end

-- The App input a mini-app is connected to on this switcher, by its name.
local function inputName(proxy, own)
  for input = FIRST, LAST do
    if number(C4:GetBoundProviderDevice(own, input)) == proxy then
      return topology.inputLabel(input)
    end
  end
end

local function status()
  local _, playerProxy = M.player()
  UpdateProperty("Media Player", playerProxy and C4:GetDeviceDisplayName(playerProxy) or "Not connected")
  local own = proxyOf()
  local on = leftOut and topology.appConsumer(leftOut.proxy)
  if on then
    local where = on == own and inputName(leftOut.proxy, own) or C4:GetDeviceDisplayName(on) or tostring(on)
    report("%s is connected to %s.", leftOut.name, where)
    leave(nil)
  end
end

-- A parameter of a system event, such as OnItemAdded's iditem and idroom.
local function param(event, name)
  return number(event:match('<param name="' .. name .. '"[^>]*>(%d+)</param>'))
end

-- Another device in the room with App inputs, such as a TV with its own apps.
local function otherSwitcher(room, own)
  local mine = number(C4:GetDeviceID())
  for id in pairs(C4:GetDevices({}, tostring(room)) or {}) do
    id = number(id)
    if id and id ~= own and id ~= mine and topology.hasAppInput(id) then
      return id
    end
  end
end

-- Why a mini-app just added to the room was left unconnected: another device
-- in the room has App inputs too. A legacy suite player's Virtual Switcher
-- goes when its player is migrated or removed; the migration connects the
-- app that replaces each of its mini-apps.
local function blockedBy(name, other)
  local otherName = C4:GetDeviceDisplayName(other) or tostring(other)
  if legacy.owns(topology.appFile(other)) then
    return (
      "%s is not connected: the old %s in this room also has App inputs."
      .. " Remove the old %s in Composer, then connect %s, or migrate it in Quick Setup."
    ):format(name, otherName, otherName, name)
  end
  return ("%s is not connected: %s in this room also has App inputs. Connect it in Composer."):format(name, otherName)
end

-- Connects a mini-app just added to this room to the first free App input,
-- unless another device in the room also has App inputs: then the installer
-- chooses. One left unconnected is remembered, so the status says where it
-- goes once it is connected.
local function connectAdded(proxy)
  local own, room = proxyOf(), number(C4:RoomGetId())
  if not (own and room) then
    return log:debug("Media apps: %s was not connected: this driver has no room or proxy", tostring(proxy))
  elseif not topology.hasAppOutput(proxy) then
    return log:debug("Media apps: %s has no App output", tostring(proxy))
  end
  if topology.appConsumer(proxy) then
    return
  end
  -- Named as Composer shows the driver the installer added.
  local driver = number(C4:GetBoundProviderDevice(proxy, PROXY)) or proxy
  local name = C4:GetDeviceDisplayName(driver) or tostring(driver)
  local function leftUnconnected(text, ...)
    leave({ proxy = proxy, name = name })
    report(text, ...)
  end
  local other = otherSwitcher(room, own)
  if other then
    return leftUnconnected("%s", blockedBy(name, other))
  end
  local input = select(2, topology.apps(own))[1]
  if not input then
    return leftUnconnected("%s is not connected: all %d App inputs are in use.", name, LAST - FIRST + 1)
  end
  if not topology.bindApp(proxy, own, input) then
    return leftUnconnected("%s is not connected: Director did not connect it. Connect it in Composer.", name)
  end
  report("%s is connected to %s.", name, topology.inputLabel(input))
  pcall(RefreshNavs)
end

-- Media player proxies added to this room since the driver started whose App
-- output may not exist yet. Director reports a new driver, then its proxy; a
-- Universal Minidriver then adds its App output as it starts, and its
-- APP_NAME variable right after (tested on a Control4 controller). Only these
-- are connected, so mini-apps already in the project, and the installer's
-- choices about them, are left alone.
local added = {}

local function itemAdded(event)
  event = tostring(event)
  local item = param(event, "iditem")
  if not item or param(event, "idroom") ~= number(C4:RoomGetId()) then
    return
  end
  local proxy = proxyOf(item)
  if not proxy or added[proxy] or topology.fileOf(proxy) ~= "media_player.c4i" then
    return
  end
  if topology.hasAppOutput(proxy) then
    return connectAdded(proxy)
  end
  added[proxy] = true
end

-- A connection to the App output of the mini-app last left unconnected, made
-- by Device Setup or in Composer.
local function bindingAdded(event)
  event = tostring(event)
  if
    leftOut
    and param(event, "iddeviceprovider") == leftOut.proxy
    and param(event, "idbindingprovider") == topology.APP_OUTPUT
  then
    status()
  end
end

local function variableAdded(event)
  event = tostring(event)
  if not event:find('<param name="name"[^>]*>APP_NAME</param>') then
    return
  end
  local device = param(event, "iddevice")
  local proxy = device and proxyOf(device)
  if proxy and added[proxy] then
    added[proxy] = nil
    connectAdded(proxy)
  end
end

local function hideInRooms()
  local proxy = proxyOf()
  if not proxy then
    return
  end
  for room in pairs(C4:GetDevicesByC4iName("roomdevice.c4i") or {}) do
    C4:SendToDevice(room, "SET_DEVICE_HIDDEN_STATE", { PROXY_GROUP = "ALL", DEVICE_ID = proxy, IS_HIDDEN = true })
  end
end

-- Room Player's device, when set: such as Control4's own Apple TV or Android
-- TV driver beside a hidden Media Player that only opens apps.
local function chosenPlayer()
  return number(tostring(Properties["Room Player"] or ""):match("%d+"))
end

-- The player rooms hand the app to: Room Player when set, otherwise the Media
-- Player.
function M.roomPlayer()
  local chosen = chosenPlayer()
  if chosen then
    return chosen
  end
  local _, playerProxy = M.player()
  return playerProxy
end

local function passthroughOn()
  return (Properties["Passthrough Mode"] or "On") == "On"
end

-- The player rooms were last switched to from the apps. The room's Off
-- carries no room ID, and Director clears the room's selection before the Off
-- arrives, so this is per switcher, not per room. It stands until Passthrough
-- Mode changes; a different room player (Room Player, or a rewired Player
-- Video In) no longer matches it.
local handedOffTo

-- With Passthrough Mode off, rooms showing the app switch to the room player.
local function selectPlayer(app)
  local target = M.roomPlayer()
  if passthroughOn() or not target then
    return
  end
  SetTimer("HA.MediaApps.Select", 500, function()
    for room in pairs(C4:GetDevicesByC4iName("roomdevice.c4i") or {}) do
      if number(C4:GetDeviceVariable(room, topology.ROOM_VIDEO_DEVICE)) == app.device then
        C4:SendToDevice(room, "SELECT_VIDEO_DEVICE", { deviceid = target })
        handedOffTo = target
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
    -- The catalog app's own name, so the player finds the app Device Setup
    -- matched by the mini-app's file.
    APP_NAME = app.known and app.known.name or app.name,
    APPLE_TV_ID = app.apple_tv,
    ANDROID_TV_ID = app.android_tv,
  })
  selectPlayer(app)
  return true
end

-- The app's room controls go to Room Player as its own commands when set,
-- otherwise to the Media Player, which maps them to the device.
function M.passthrough(command, params)
  if type(command) ~= "string" or command == "" then
    return false
  end
  -- Once rooms switch to the player, the room's Off already reaches it;
  -- passing the app's Off on too would carry out the player's Room Off twice.
  -- Before any room has switched, such as after Passthrough Mode was turned
  -- off with an app showing, this Off is the only one the player gets.
  if command == "OFF" and not passthroughOn() and handedOffTo and handedOffTo == M.roomPlayer() then
    return true
  end
  local forwarded = {}
  for key, value in pairs(params or {}) do
    if key ~= "PASSTHROUGH_COMMAND" then
      forwarded[key] = value
    end
  end
  local chosen = chosenPlayer()
  if chosen then
    C4:SendToDevice(chosen, command, forwarded)
    return true
  end
  local player = M.player()
  if not player then
    return false
  end
  forwarded.COMMAND = command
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
  OPC.Passthrough_Mode = function()
    handedOffTo = nil
  end
  -- Control4 doesn't report proxy video connections to the driver, so the
  -- Media Player asks for a status refresh after Device Setup wires this in.
  EC.HA_MEDIA_APPS_STATUS = status
  -- A migration from a legacy player's Virtual Switcher sets these as the
  -- original had them: Room Player a device ID or empty, Passthrough Mode On
  -- or Off.
  EC.HA_MEDIA_APPS_CONFIGURE = function(params)
    params = params or {}
    local player, mode = tostring(params.ROOM_PLAYER or ""), params.PASSTHROUGH_MODE
    if (player == "" or number(player)) and (mode == "On" or mode == "Off") then
      UpdateProperty("Room Player", player)
      UpdateProperty("Passthrough Mode", mode)
      handedOffTo = nil
    end
  end
  local started = false
  require("ha.running-version").install(function()
    return started
  end)
  OSE.OnItemAdded = itemAdded
  OSE.OnVariableAdded = variableAdded
  OSE.OnBindingAdded = bindingAdded
  -- Loading lib.bindings (through topology.bindApp) obliges a driver to
  -- restore its saved bindings in OnDriverInit (Bindings.RESTORE).
  function OnDriverInit()
    bindings:restoreBindings()
  end
  function OnDriverLateInit()
    local kept = persist:get(LEFT_OUT)
    leftOut = type(kept) == "table" and number(kept.proxy) and kept or nil
    hideInRooms()
    status()
    C4:RegisterSystemEvent(C4SystemEvents.OnItemAdded, 0)
    C4:RegisterSystemEvent(C4SystemEvents.OnVariableAdded, 0)
    C4:RegisterSystemEvent(C4SystemEvents.OnBindingAdded, 0)
    started = true
  end
end

return M
