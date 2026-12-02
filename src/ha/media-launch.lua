-- Opening apps and remote navigation for Media Player, used by the Launch App
-- command and by the Media Apps a room selects.
require("drivers-common-public.global.lib")
require("drivers-common-public.global.timer")
local bit = require("bit")
local contract = require("ha.contract")
local catalog = require("ha.media-app-catalog")

local M = {}
local PLAY_MEDIA, TURN_ON, TURN_OFF = 512, 128, 256
local WAKE_DELAY_MS = 2000
-- Home Assistant reconnected a real Apple TV about a second after its remote
-- was turned on.
local CONNECT_DELAY_MS = 2000

-- Remote keys per platform, from the Apple TV and Android TV Remote
-- integrations' command lists.
local keys = {
  apple_tv = {
    UP = "up",
    DOWN = "down",
    LEFT = "left",
    RIGHT = "right",
    ENTER = "select",
    CANCEL = "menu",
    PAGE_UP = "skip_backward",
    PAGE_DOWN = "skip_forward",
  },
  android_tv = {
    UP = "DPAD_UP",
    DOWN = "DPAD_DOWN",
    LEFT = "DPAD_LEFT",
    RIGHT = "DPAD_RIGHT",
    ENTER = "DPAD_CENTER",
    CANCEL = "BACK",
    PAGE_UP = "CHANNEL_UP",
    PAGE_DOWN = "CHANNEL_DOWN",
  },
}
M.keys = keys

-- Buttons whose action the installer chooses, under the legacy property names,
-- and what each choice sends on each platform: a key and, for a long press,
-- how long to hold it.
M.buttons = {
  HOME = "Home Button",
  MENU = "Menu Button",
  CUSTOM_1 = "Custom 1 Button",
  CUSTOM_2 = "Custom 2 Button",
  CUSTOM_3 = "Custom 3 Button",
  PROGRAM_A = "Red Button",
  PROGRAM_B = "Green Button",
  PROGRAM_C = "Yellow Button",
  PROGRAM_D = "Blue Button",
  STAR = "Star Button",
  POUND = "Pound Button",
  INFO = "Info Button",
  GUIDE = "Guide Button",
  RECALL = "Prev Button",
}
local actions = {
  apple_tv = {
    Wakeup = { "wakeup" },
    Suspend = { "suspend" },
    Home = { "home" },
    Top_Menu = { "top_menu" },
    Menu = { "menu" },
    Select = { "select" },
    Play = { "play" },
    Pause = { "pause" },
    ["Home (Hold)"] = { "home", 1 },
    ["Select (Hold)"] = { "select", 1 },
  },
  android_tv = {
    Wakeup = { "WAKEUP" },
    Suspend = { "SLEEP" },
    Home = { "HOME" },
    Top_Menu = { "BACK" },
    Menu = { "MENU" },
    Select = { "DPAD_CENTER" },
    Play = { "MEDIA_PLAY" },
    Pause = { "MEDIA_PAUSE" },
    ["Home (Hold)"] = { "HOME", 1 },
    ["Select (Hold)"] = { "DPAD_CENTER", 1 },
  },
}
-- The legacy Android TV player's further choices. Each is named after the
-- Android TV key it sends; Apple TV's remote has a command for some of them.
for _, name in ipairs({
  "Info",
  "Guide",
  "Back",
  "Volume_Up",
  "Volume_Down",
  "Volume_Mute",
  "Mute",
  "Media_Play_Pause",
  "Media_Play",
  "Media_Pause",
  "Media_Stop",
  "Media_Next",
  "Media_Previous",
  "Media_Record",
  "Media_Rewind",
  "Media_Fast_Forward",
  "Prog_Red",
  "Prog_Green",
  "Prog_Yellow",
  "Prog_Blue",
}) do
  actions.android_tv[name] = { name:upper() }
end
for name, command in pairs({
  Back = "menu",
  Volume_Up = "volume_up",
  Volume_Down = "volume_down",
  Media_Play_Pause = "play_pause",
  Media_Play = "play",
  Media_Pause = "pause",
  Media_Stop = "stop",
  Media_Next = "next",
  Media_Previous = "previous",
  Media_Rewind = "skip_backward",
  Media_Fast_Forward = "skip_forward",
}) do
  actions.apple_tv[name] = { command }
end
M.actions = actions
-- Choices that act on the player itself rather than through its remote, and
-- the feature Home Assistant must report for each.
local services = {
  ["Turn Off"] = { "turn_off", TURN_OFF },
}
M.services = services

-- The player's platform: the installer's Player Type, else Android TV when
-- its remote reports a foreground app, which only Android TV Remote does. Nil
-- while a configured remote is unavailable, as the platform is then unknown.
function M.platform(owner)
  local chosen = Properties["Player Type"]
  if chosen == "Apple TV" then
    return "apple_tv"
  elseif chosen == "Android TV" then
    return "android_tv"
  end
  local remote, entity = owner:helper("remote")
  if entity and not remote then
    -- The remote that tells the platform apart is not reporting yet.
    return nil
  end
  local attributes = remote and remote.attributes or {}
  if attributes.current_activity ~= nil or attributes.has_activities ~= nil then
    return "android_tv"
  end
  return "apple_tv"
end

function M.remoteEntity()
  local value = Properties["Remote Entity ID"]
  if contract.entityDomain(value) == "remote" then
    return value
  end
end

-- Carries out one of the button map's or Room Off's actions: on the player,
-- or through its remote. Do Nothing, an action the player or its platform
-- does not have, or no remote sends nothing and returns false.
function M.action(owner, name)
  local service = services[name]
  if service then
    local state = owner:confirmed()
    return state ~= nil and bit.band(state.features or 0, service[2]) ~= 0 and owner:command(service[1], {}) or false
  end
  local platform = M.platform(owner)
  local action = platform and actions[platform][name]
  if not action then
    return false
  end
  local key, hold = unpack(action)
  return owner:helperCommand("remote", "send_command", { command = key, hold_secs = hold })
end

-- Sends a navigation or mapped button through the player's remote. Returns
-- false when there is no remote or the button has no action.
function M.navigate(owner, command)
  if M.buttons[command] then
    return M.action(owner, Properties[M.buttons[command]])
  end
  local platform = M.platform(owner)
  local key = platform and keys[platform][command]
  return key ~= nil and owner:helperCommand("remote", "send_command", { command = key }) or false
end

-- Whether a room control is a remote key or a mapped button.
function M.remoteCommand(command)
  return keys.apple_tv[command] ~= nil or M.buttons[command] ~= nil
end

-- The source in the player's list that names the app, if any.
local function listed(state, name, app)
  local wanted = catalog.key(name)
  for source in pairs(state.sources or {}) do
    if catalog.key(source) == wanted or (app and catalog.find(source) == app) then
      return source
    end
  end
end

-- How the app opens on this player now: a source to select, or an app ID for
-- the platform. Returns nil when the player offers neither.
function M.plan(owner, state, request)
  local app = catalog.find(request.name)
  local source = listed(state, request.name, app)
  if source then
    return { action = "select_source", parameters = { source = source } }
  end
  local platform = M.platform(owner)
  if not platform then
    return nil
  end
  local id = request[platform] or (app and app[platform])
  if type(id) ~= "string" or id == "" then
    return nil
  end
  if platform == "android_tv" and owner:helper("remote") then
    return { helper = "remote", action = "turn_on", parameters = { activity = id } }
  end
  if state.features and bit.band(state.features, PLAY_MEDIA) ~= 0 then
    return { action = "play_media", parameters = { media_content_type = "app", media_content_id = id } }
  end
end

-- Whether the player is off or in standby, so it needs waking.
function M.asleep(state)
  return state ~= nil and (state.state == "off" or state.state == "standby")
end
local asleep = M.asleep

local function powerOn(owner, ready)
  local state = owner:confirmed()
  if asleep(state) and bit.band(state.features or 0, TURN_ON) ~= 0 then
    owner:command("turn_on", {})
    if ready then
      SetTimer("HA.MediaLaunch", WAKE_DELAY_MS, ready)
    end
    return true
  end
  if ready then
    return ready()
  end
  return false
end

-- Wakes a sleeping player, then calls ready, if given, once it can take a
-- command. Turning an Apple TV's remote off disconnects Home Assistant, which
-- then ignores the player's turn_on, so a remote that is off is turned on
-- first to reconnect. Returns false when nothing was sent.
local waiting
function M.wake(owner, ready)
  local remote = owner:helper("remote")
  if remote and remote.state == "off" and asleep(owner:confirmed()) and M.platform(owner) == "apple_tv" then
    -- A wake without an app, as when the room selects the player, keeps an
    -- app launch already waiting for the reconnect.
    waiting = ready or waiting
    owner:helperCommand("remote", "turn_on", {})
    local entity = owner.entity
    SetTimer("HA.MediaWake", CONNECT_DELAY_MS, function()
      local run = waiting
      waiting = nil
      -- The installer may choose another player during the delay.
      if owner.entity == entity then
        powerOn(owner, run)
      end
    end)
    return true
  end
  return powerOn(owner, ready)
end

-- Opens an app, waking the player first. request is { name, apple_tv,
-- android_tv }; the IDs fill in for an app the catalog does not know.
function M.launch(owner, request)
  local state = owner:confirmed()
  if not state or type(request.name) ~= "string" or request.name == "" then
    return false
  end
  if not M.plan(owner, state, request) then
    return false
  end
  local entity = owner.entity
  return M.wake(owner, function()
    local current = owner.entity == entity and owner:confirmed()
    local plan = current and M.plan(owner, current, request)
    if not plan then
      return false
    end
    if plan.helper then
      return owner:helperCommand(plan.helper, plan.action, plan.parameters)
    end
    return owner:command(plan.action, plan.parameters)
  end)
end

-- Launch App choices: the catalog's apps, then the player's other sources.
function M.choices(state)
  local list, seen = {}, {}
  for _, app in ipairs(catalog.apps) do
    if not app.custom then
      list[#list + 1], seen[catalog.key(app.name)] = app.name, true
    end
  end
  local extra = {}
  for source in pairs(state and state.sources or {}) do
    if not seen[catalog.key(source)] and not catalog.find(source) then
      extra[#extra + 1] = source
    end
  end
  table.sort(extra)
  for _, source in ipairs(extra) do
    list[#list + 1] = source
  end
  return list
end

-- The catalog apps this player has: those in its source list, or every app
-- when Home Assistant lists no sources for it.
function M.available(state)
  local found, any = {}, false
  for source in pairs(state and state.sources or {}) do
    any = true
    local app = catalog.find(source)
    if app then
      found[app.slug] = true
    end
  end
  local list = {}
  for _, app in ipairs(catalog.apps) do
    if app.custom or not any or found[app.slug] then
      list[#list + 1] = app
    end
  end
  return list, any
end

return M
