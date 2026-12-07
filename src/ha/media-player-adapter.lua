-- Media Service transport and confirmed Now Playing feedback.
require("drivers-common-public.global.lib")
local bit = require("bit")
local browse = require("ha.media-browse")
local codec = require("ha.codec")
local contract = require("ha.contract")
local Endpoint = require("ha.endpoint-adapter")
local endpointState = require("ha.endpoint-state")
local features = require("ha.media-features")
local launch = require("ha.media-launch")
local log = require("lib.logging")
local mediaQueues = require("ha.media-queue")
local rooms = require("ha.media-rooms")
local values = require("lib.values")

local has = features.has

local PROXY, ROOM_OUTPUT = 5001, 7000
local PLAYER_ICON = "controller://driver/HA.Media.Player/icons/device/experience_512.png"
-- Settings that only act through the player's remote, shown once one is set.
-- Player Type stays visible: it also chooses the app IDs apps open with.
-- The button map needs a remote; Room Off does not, since Turn Off needs none.
local remoteProperties, remoteOnly = {}, {}
for _, name in pairs(launch.buttons) do
  remoteProperties[#remoteProperties + 1], remoteOnly[name] = name, true
end
table.sort(remoteProperties)
-- The settings a migrating legacy player stages under the same names. Each
-- button and Room Off take any action the remote sends, as on Android TV,
-- which has them all.
local function action(value)
  return value == "Do Nothing" or launch.actions.android_tv[value] ~= nil
end
local migrationProperties = {
  ["Player Type"] = { Automatic = true, ["Apple TV"] = true, ["Android TV"] = true },
  ["Remote Entity ID"] = function(value)
    return value == "" or contract.entityDomain(value) == "remote"
  end,
  ["Auto Power Rooms"] = function(value)
    return type(value) == "string" and #value <= 255 and value:match("^[%d,]*$") ~= nil
  end,
  ["Delay For Auto Off"] = function(value)
    return value == "Disabled" or rooms.delays[value] ~= nil
  end,
  ["Room Off"] = function(value)
    return action(value) or launch.services[value] ~= nil
  end,
}
for _, name in pairs(launch.buttons) do
  migrationProperties[name] = action
end
local labels = {
  playing = "Playing",
  paused = "Paused",
  buffering = "Buffering",
  idle = "Idle",
  on = "On",
  off = "Off",
  standby = "Standby",
}
-- The room's transport buttons in order: the command each sends, the action
-- it needs, its Dashboard Id and, for the skip buttons, how far it moves.
local dashboardButtons = {
  { "SKIP_REV", "media_previous_track", "SkipRev" },
  { "SKIP_BACK_15", "media_seek", "SkipBack15", -15 },
  { "PLAY", "media_play", "Play" },
  { "PAUSE", "media_pause", "Pause" },
  { "STOP", "media_stop", "Stop" },
  { "SKIP_FWD_30", "media_seek", "SkipFwd30", 30 },
  { "SKIP_FWD", "media_next_track", "SkipFwd" },
}
local transport, skips = {
  PULSE_VOL_UP = "volume_up",
  PULSE_VOL_DOWN = "volume_down",
}, {}
for _, button in ipairs(dashboardButtons) do
  if button[4] then
    skips[button[1]] = button[4]
  else
    transport[button[1]] = button[2]
  end
end

-- Commands from a selected app's room controls that reach the player. A
-- room switching between an app and the player must not turn the player off,
-- so selection changes stay with the app.
local passthrough = {
  OFF = true,
  PULSE_VOL_UP = true,
  PULSE_VOL_DOWN = true,
  SET_VOLUME_LEVEL = true,
  MUTE_ON = true,
  MUTE_OFF = true,
  MUTE_TOGGLE = true,
}
for _, button in ipairs(dashboardButtons) do
  passthrough[button[1]] = true
end

-- Room volume controls: the action each needs and, for the slider and the
-- mute toggle, the reported value it shows. The proxy has no unknown volume or
-- mute, so those two are offered only while Home Assistant reports the value.
local roomControls = {
  has_discrete_volume_control = { "volume_set", "volume" },
  has_up_down_volume_control = { "volume_up" },
  has_discrete_mute_control = { "volume_mute" },
  has_toggle_mute_control = { "volume_mute", "muted" },
}

local function offers(state, name)
  local rule = roomControls[name]
  return has(state, rule[1]) == true and (not rule[2] or state[rule[2]] ~= nil)
end

local function bounded(value, maximum)
  return type(value) == "number" and value >= 0 and value <= maximum and value or nil
end

local function displayText(value)
  if type(value) == "string" and #value <= 256 and not value:find("%c") and not value:find("://", 1, true) then
    return value
  end
  return ""
end

-- Up to 64 distinct entries of a list Home Assistant reports, in its order.
local function textList(list, keep)
  local found, seen = {}, {}
  if type(list) == "table" then
    for i = 1, math.min(#list, 64) do
      local item = displayText(list[i])
      if item ~= "" and not seen[item] and (not keep or keep(item)) then
        seen[item] = true
        found[#found + 1] = item
      end
    end
  end
  return found, seen
end

local function isPlayer(entity)
  return entity:match("^media_player%.[%w_]+$") ~= nil
end

local function decode(state, attrs)
  local label = labels[state]
  if not label then
    return nil
  end
  local availableFeatures = contract.integer(attrs.supported_features) and attrs.supported_features or 0
  local active = endpointState.playerActive[state] == true
  local selectedVolume = bounded(attrs.volume_level, 1)
  local muted, shuffle
  if type(attrs.is_volume_muted) == "boolean" then
    muted = attrs.is_volume_muted
  end
  if type(attrs.shuffle) == "boolean" then
    shuffle = attrs.shuffle
  end
  local function supported(feature, list)
    return bit.band(availableFeatures, features.bits[feature]) ~= 0 and list or nil
  end
  local sourceList, sources = textList(supported("select_source", attrs.source_list))
  local soundModes = textList(supported("select_sound_mode", attrs.sound_mode_list))
  local group = textList(supported("join", attrs.group_members), isPlayer)
  return {
    label = label,
    state = state,
    features = availableFeatures,
    title = active and displayText(attrs.media_title) or "",
    artist = active and displayText(attrs.media_artist) or "",
    album = active and displayText(attrs.media_album_name) or "",
    app = active and displayText(attrs.app_name) or "",
    -- The Coordinator's controller://driver/... address of its own copy of
    -- the picture, which it read from Home Assistant.
    artwork = active and type(attrs.artwork) == "string" and attrs.artwork or "",
    -- A fingerprint of the item playing, to tell when it changes.
    item = active and type(attrs.media_item) == "string" and attrs.media_item or nil,
    duration = active and bounded(attrs.media_duration, 864000) or nil,
    position = active and bounded(attrs.media_position, 864000) or nil,
    -- When Home Assistant read that position, in seconds since the epoch.
    positionAt = active and type(attrs.media_position_updated_at) == "number" and attrs.media_position_updated_at
      or nil,
    volume = selectedVolume and math.floor(selectedVolume * 100 + 0.5) or nil,
    muted = muted,
    shuffle = shuffle,
    repeatMode = attrs["repeat"] == "all" and "all" or attrs["repeat"] == "one" and "one" or "off",
    source = displayText(attrs.source),
    sources = sources,
    -- The same sources in the order Home Assistant lists them.
    sourceList = sourceList,
    soundMode = supported("select_sound_mode", displayText(attrs.sound_mode)) or "",
    soundModes = soundModes,
    canGroup = supported("join", true) == true,
    -- The Music Assistant queue the player plays from, if it has one.
    queue = type(attrs.active_queue) == "string" and attrs.active_queue ~= "" and attrs.active_queue or nil,
    -- The players grouped with this one, as Home Assistant lists them.
    group = table.concat(group, ", "),
  }
end

-- Lists compare by their entries; the sources set follows sourceList.
local lists = { sourceList = true, soundModes = true }

local function same(current, previous)
  for key, value in pairs(current) do
    if lists[key] then
      if table.concat(value, "\n") ~= table.concat(previous[key], "\n") then
        return false
      end
    elseif key ~= "sources" and previous[key] ~= value then
      return false
    end
  end
  for key in pairs(previous) do
    if current[key] == nil then
      return false
    end
  end
  return true
end

local function sendEvent(name, args, params)
  C4:SendToProxy(PROXY, "SEND_EVENT", {
    NAME = name,
    EVTARGS = args,
    NAVID = params and params.NAVID or nil,
    ROOMS = params and params.ROOMID or nil,
  }, "COMMAND")
end

local function dashboard(state, params)
  local visibleLabels = {}
  for _, button in ipairs(dashboardButtons) do
    local key, buttonAction, label, skip = unpack(button)
    if
      has(state, buttonAction)
      -- Skips move from where the player is, so they need its position.
      and (not skip or ((state.duration or 0) > 0 and state.position ~= nil))
      and (key ~= "PLAY" or state.state ~= "playing")
      and (key ~= "PAUSE" or state.state == "playing" or state.state == "buffering")
    then
      visibleLabels[#visibleLabels + 1] = label
    end
  end
  sendEvent("DashboardChanged", XMLTag("Items", table.concat(visibleLabels, " ")), params)
end

-- The player's queue (ha.media-queue), set when the driver starts.
local mediaQueue

-- The Now Playing screen's queue and its shuffle and repeat buttons. `asked`
-- when a room opens Now Playing.
local function queue(state, params, asked)
  local repeatMode = state and state.repeatMode
  local repeatSupported = has(state, "repeat_set") == true
  local list, index = "<List></List>", nil
  if mediaQueue then
    list, index = mediaQueue.show(state, asked)
  end
  sendEvent("QueueChanged", (index and XMLTag("NowPlayingIndex", index) or "") .. list .. XMLTag("NowPlaying", {
    can_shuffle = has(state, "shuffle_set") == true and state.shuffle ~= nil,
    can_repeat = repeatSupported,
    can_repeat_one = repeatSupported,
    shufflemode = state and state.shuffle == true or false,
    repeatmode = repeatMode == "all",
    repeatonemode = repeatMode == "one",
  }), params)
end

local function timeLabel(seconds)
  seconds = math.floor(seconds)
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

-- Where playback is now: the reported position, moved on by the time since
-- Home Assistant read it while the player plays, within the item's length.
local function livePosition(state)
  local duration = state and state.duration or 0
  local position = state and state.position or 0
  if state and state.state == "playing" and state.positionAt then
    position = position + math.max(0, C4:GetTime() / 1000 - state.positionAt)
  end
  return math.min(position, duration)
end

local PROGRESS_TIMER = "MediaProgress"
-- The player the progress timer follows.
local live

local function progress(state, params)
  local duration = state and state.duration or 0
  local position = livePosition(state)
  sendEvent(
    "ProgressChanged",
    XMLTag({
      length = duration,
      offset = position,
      label = duration > 0 and (timeLabel(position) .. " / -" .. timeLabel(duration - position)) or "",
    }),
    params
  )
end

-- A position kept within the playing item's length.
local function within(state, position)
  position = math.max(0, position)
  return state and state.duration and math.min(position, state.duration) or position
end

-- How long after a play the player's first new item is taken as what was
-- played: the lab's MPD took about 5 s to start a stream.
local PLAY_SETTLE_MS = 15000

-- A station played from Browse shows its logo in Now Playing while that item
-- plays and the player has no picture of its own, as radio streams do not.
local function playedImage(owner, state)
  local played = owner.played
  if not played then
    return ""
  end
  local item = state.item
  if not played.item then
    if C4:GetTime() - played.at > PLAY_SETTLE_MS then
      played.item = played.before
    elseif item and item ~= played.before then
      played.item = item
    end
  end
  -- A player that reports no item, as one that was idle, shows the picture
  -- until it reports one.
  if item == (played.item or played.before) then
    return played.image
  end
  if played.item then
    owner.played = nil
  end
  return ""
end

local function publish(current, previous, _, owner)
  local state = current or {}
  values:update("MEDIA_TITLE", state.title or "", "STRING")
  values:update("MEDIA_ARTIST", state.artist or "", "STRING")
  values:update("MEDIA_ALBUM", state.album or "", "STRING")
  values:update("MEDIA_APP_NAME", state.app or "", "STRING")
  values:update("Media source", state.source or "", "STRING")
  values:update("Sound mode", state.soundMode or "", "STRING")
  -- A player that can group but lists no members plays on its own. Other
  -- players' Join lists look for a group here.
  values:update("Media group", state.canGroup and (state.group ~= "" and state.group or owner.entity) or "", "STRING")
  local title = state.title ~= "" and state.title or state.app or ""
  local image = state.artwork ~= nil and state.artwork ~= "" and state.artwork or playedImage(owner, state)
  -- A device's Now Playing image address must be Base64, or Navigator shows its
  -- icon. Without a picture the player's own icon goes: an empty address
  -- leaves the last item's picture on the touch screen.
  C4:SendToProxy(PROXY, "UPDATE_MEDIA_INFO", {
    STATE = state.state or "offline",
    TITLE = title,
    ARTIST = state.artist or "",
    ALBUM = state.album or "",
    IMAGEURL = C4:Base64Encode(image ~= "" and image or PLAYER_ICON),
  }, "COMMAND", true)
  if log:isEnabled() and log:getLogLevel() >= log.LogLevel.DEBUG then
    -- What was sent, never the title or the picture's address: the title is
    -- entity state, and the address's unguessable name is what protects it.
    pcall(
      log.debug,
      log,
      "Now Playing sent: %s, %s, %s",
      state.state or "offline",
      title ~= "" and "with a title" or "no title",
      image ~= "" and "with artwork" or "no artwork"
    )
  end
  for name in pairs(roomControls) do
    local now = offers(current, name)
    if not previous or now ~= offers(previous, name) then
      C4:SendToProxy(ROOM_OUTPUT, "CAPABILITIES_CHANGED", { NAME = name, VALUE = now }, "NOTIFY")
    end
  end
  if state.volume ~= nil and (not previous or previous.volume ~= state.volume) then
    C4:SendToProxy(PROXY, "VOLUME_LEVEL_CHANGED", { LEVEL = state.volume, OUTPUT = ROOM_OUTPUT }, "NOTIFY")
  end
  if state.muted ~= nil and (not previous or previous.muted ~= state.muted) then
    C4:SendToProxy(PROXY, "MUTE_CHANGED", { MUTE = state.muted, OUTPUT = ROOM_OUTPUT }, "NOTIFY")
  end
  dashboard(current)
  progress(current)
  queue(current)
  -- Most players report their position only when it jumps, so the bar moves
  -- on from the last report once a second while playing, as Navigators allow.
  live = current
  if current and current.state == "playing" and current.position and (current.duration or 0) > 0 then
    SetTimer(PROGRESS_TIMER, 1000, function()
      progress(live)
    end, true)
  else
    CancelTimer(PROGRESS_TIMER)
  end
  rooms.changed(current, previous)
end

local PACKAGE = "HA.Media.Player.c4z"

-- The other HA Media Players whose players can group, by name, with the
-- entity each follows. Only a player that can group fills its Media group.
local function groupablePlayers()
  local found = {}
  local me = tonumber(C4:GetDeviceID())
  for id, name in pairs(C4:GetDevicesByC4iName(PACKAGE) or {}) do
    if tonumber(id) ~= me and type(name) == "string" then
      local group
      for _, variable in pairs(C4:GetDeviceVariables(id) or {}) do
        if type(variable) == "table" and variable.name == "Media group" then
          group = variable.value
        end
      end
      local entity = type(group) == "string" and group ~= "" and GetDeviceProperties(id)["Entity ID"]
      if type(entity) == "string" and isPlayer(entity) then
        found[name] = entity
      end
    end
  end
  return found
end

local function listed(list, item)
  for _, entry in ipairs(list) do
    if entry == item then
      return true
    end
  end
  return false
end

-- Commands that toggle from the player's current state, so they need one.
local TOGGLES = { MUTE = true, MUTE_TOGGLE = true, ToggleShuffle = true, ToggleRepeat = true, ToggleRepeatOne = true }

-- What the player can't do, for a refusal, by the action it does not report.
local cannot = {
  media_play = "play",
  media_pause = "pause",
  media_stop = "stop",
  media_next_track = "skip to the next track",
  media_previous_track = "go back a track",
  media_seek = "seek",
  volume_set = "set its volume",
  volume_up = "change its volume",
  volume_down = "change its volume",
  volume_mute = "mute",
  turn_off = "turn off",
  select_source = "choose a source",
  shuffle_set = "shuffle",
  repeat_set = "repeat",
}

local function install(owner)
  -- The Navigator and room of the room action being handled, which hear why
  -- it failed as well as Last Command Result.
  local room
  local function tellRoom(target)
    if target then
      local result = values:getValue("Last Command Result")
      log:trace("Failure shown on Navigator %s in room %s", target.NAVID, target.ROOMID)
      sendEvent(
        "DriverNotification",
        XMLTag({ Id = "ActionFailed", Title = "Media Player", Message = result and result.value or "" }),
        target
      )
    end
  end
  -- A command the player can't take sends nothing and says why, to the room
  -- that asked as well.
  local function refuse(why)
    local declined = owner:refuse(why)
    tellRoom(room)
    return declined
  end
  local function send(state, commandName, params)
    local target = room
    if not state then
      local declined = owner:unready()
      tellRoom(target)
      return declined
    elseif not has(state, commandName) then
      return refuse("This player cannot " .. (cannot[commandName] or "do that") .. ".")
    end
    return owner:command(commandName, params or {}, function(status, latest)
      if latest and status ~= "accepted" then
        tellRoom(target)
      end
    end)
  end

  -- Leaving the player or turning the room off stops it, or turns it off when it
  -- cannot stop; a player that can do neither is asked nothing, without a notice.
  local function stopPlayer(state)
    if state and not (has(state, "media_stop") or has(state, "turn_off")) then
      return false
    end
    return send(state, has(state, "media_stop") and "media_stop" or "turn_off")
  end

  mediaQueue = mediaQueues.install(owner, function()
    queue(owner:confirmed())
  end)
  local browsing = browse.install(owner, function(image, before)
    owner.played = image and { image = image, before = before, at = C4:GetTime() } or nil
    local state = owner:confirmed()
    publish(state, state, nil, owner)
  end, mediaQueue)
  local function proxy(_, command, params, args)
    local state = owner:confirmed()
    if browsing(command, params, args, state) then
      return true
    elseif command == "GetDashboard" or command == "GetQueue" then
      if command == "GetQueue" then
        queue(state, params, true)
      end
      dashboard(state, params)
      progress(state, params)
    elseif command == "DEVICE_SELECTED" then
      if launch.asleep(state) then
        rooms.commanded()
        launch.wake(owner)
      end
      dashboard(state, params)
      progress(state, params)
    elseif command == "OFF" and (Properties["Room Off"] or "Do Nothing") ~= "Do Nothing" then
      -- The room's Off carries out the installer's Room Off choice, and stops
      -- the player as before when it cannot take it, such as a key without a
      -- remote.
      local choice = Properties["Room Off"]
      local service = launch.services[choice]
      local done
      if service then
        -- Without a state or the action the fallback below reports why, once.
        done = has(state, service) and send(state, service)
      elseif owner:helper("remote") then
        done = launch.action(owner, choice)
      end
      return done or stopPlayer(state)
    elseif command == "DEVICE_DESELECTED" or command == "OFF" then
      return stopPlayer(state)
    elseif command == "ON" then
      rooms.commanded()
      return launch.wake(owner)
    elseif transport[command] then
      return send(state, transport[command])
    elseif skips[command] then
      return send(state, "media_seek", { seek_position = within(state, livePosition(state) + skips[command]) })
    elseif launch.remoteCommand(command) then
      return launch.navigate(owner, command)
    elseif command == "GET_VOLUME_LEVEL" then
      return state and state.volume
    elseif command == "GET_HAS_DISCRETE_VOLUME" then
      return offers(state, "has_discrete_volume_control")
    elseif command == "SET_VOLUME_LEVEL" then
      local level = bounded(tonumber(params.LEVEL), 100)
      return level ~= nil and send(state, "volume_set", { volume_level = level / 100 })
    elseif command == "MUTE_ON" or command == "MUTE_OFF" then
      return send(state, "volume_mute", { is_volume_muted = command == "MUTE_ON" })
    elseif not state and TOGGLES[command] then
      return owner:unready()
    elseif (command == "MUTE" or command == "MUTE_TOGGLE") and state.muted == nil and has(state, "volume_mute") then
      return refuse(
        "This player has not reported whether it is muted yet, so Mute cannot toggle it. Try again in a moment."
      )
    elseif command == "MUTE" or command == "MUTE_TOGGLE" then
      return send(state, "volume_mute", { is_volume_muted = not state.muted })
    elseif command == "ToggleShuffle" and state.shuffle == nil and has(state, "shuffle_set") then
      return refuse("Home Assistant has not reported whether shuffle is on for this player, so it cannot be toggled.")
    elseif command == "ToggleShuffle" then
      return send(state, "shuffle_set", { shuffle = not state.shuffle })
    elseif command == "ToggleRepeat" or command == "ToggleRepeatOne" then
      local mode = command == "ToggleRepeat" and "all" or "one"
      return send(state, "repeat_set", { ["repeat"] = state.repeatMode == mode and "off" or mode })
    end
  end
  owner:handle(RFP, PROXY, function(binding, command, params, args)
    room = params and params.NAVID and params or nil
    -- Only the command: its parameters can hold search text and media IDs.
    log:trace("Room command %s on %s", command, binding)
    local result = proxy(binding, command, params, args)
    room = nil
    return result
  end)
  owner:handle(RFP, ROOM_OUTPUT, function(binding, command, params)
    if
      command == "SET_VOLUME_LEVEL"
      or command == "GET_VOLUME_LEVEL"
      or command == "GET_HAS_DISCRETE_VOLUME"
      or command == "MUTE_ON"
      or command == "MUTE_OFF"
      or command == "MUTE"
      or command == "MUTE_TOGGLE"
      or command == "PULSE_VOL_UP"
      or command == "PULSE_VOL_DOWN"
    then
      return proxy(binding, command, params)
    end
  end)
  -- The room's SELECT_SOURCE only says a room chose this player; the player's
  -- own sources are chosen here and on the room's Sources tab.
  owner:handle(EC, "Select_Source", function(params)
    local state = owner:confirmed()
    if state and not state.sources[params.Source] then
      return refuse(browse.SOURCE_UNAVAILABLE)
    end
    return send(state, "select_source", { source = params.Source })
  end)
  local function programmingAction(state, name, why, params)
    -- A Programming action says why when the player cannot take it.
    if state and not has(state, name) then
      return refuse(why)
    end
    return send(state, name, params)
  end
  owner:handle(EC, "Seek", function(params)
    local seconds = tonumber(params.Seconds)
    local state = owner:confirmed()
    return seconds ~= nil
      and programmingAction(state, "media_seek", "This player cannot seek.", { seek_position = within(state, seconds) })
  end)
  owner:handle(EC, "Sound_Mode", function(params)
    local state = owner:confirmed()
    if state and has(state, "select_sound_mode") and not listed(state.soundModes, params.Mode) then
      return owner:refuse("Choose a sound mode Home Assistant lists for this player.")
    end
    return programmingAction(
      state,
      "select_sound_mode",
      "This player has no sound modes.",
      { sound_mode = params.Mode }
    )
  end)
  owner:handle(GCPL, "Sound_Mode", function(parameter)
    local state = owner:confirmed()
    return parameter == "Mode" and state and state.soundModes or {}
  end)
  owner:handle(EC, "Clear_Playlist", function()
    return programmingAction(owner:confirmed(), "clear_playlist", "This player cannot clear its playlist.")
  end)
  owner:handle(EC, "Join", function(params)
    local state = owner:confirmed()
    if state and not state.canGroup then
      return owner:refuse("This player cannot group.")
    end
    local member = state and groupablePlayers()[params.Player]
    if state and not member then
      return owner:refuse("Choose another HA Media Player whose player can group.")
    end
    return send(state, "join", { group_members = codec.array({ member }) })
  end)
  owner:handle(GCPL, "Join", function(parameter)
    local names = {}
    for name in pairs(parameter == "Player" and groupablePlayers() or {}) do
      names[#names + 1] = name
    end
    table.sort(names)
    return names
  end)
  owner:handle(EC, "Unjoin", function()
    return programmingAction(owner:confirmed(), "unjoin", "This player cannot group.")
  end)
  owner:handle(GCPL, "Select_Source", function(parameter)
    local state = owner:confirmed()
    return parameter == "Source" and state and state.sourceList or {}
  end)
  owner:handle(EC, "Launch_App", function(params)
    rooms.commanded()
    return launch.launch(owner, { name = params.App })
  end)
  owner:handle(GCPL, "Launch_App", function(parameter)
    return parameter == "App" and launch.choices(owner:confirmed()) or {}
  end)
  -- From HA Media Apps when a room selects one of its apps.
  owner:handle(EC, "LAUNCH_APP", function(params)
    rooms.commanded()
    return launch.launch(owner, {
      name = params.APP_NAME,
      apple_tv = params.APPLE_TV_ID ~= "" and params.APPLE_TV_ID or nil,
      android_tv = params.ANDROID_TV_ID ~= "" and params.ANDROID_TV_ID or nil,
    })
  end)
  -- The room controls of a selected app, which HA Media Apps passes on.
  owner:handle(EC, "APP_PASSTHROUGH", function(params)
    local command = params.COMMAND
    if passthrough[command] or launch.remoteCommand(command) then
      return proxy(PROXY, command, params)
    end
    return false
  end)
  owner:handle(OPC, "Delay_For_Auto_Off", rooms.delayChanged)
  owner:handle(OPC, "Remote_Entity_ID", function()
    owner:helpersChanged()
  end)
end

return {
  new = function()
    return Endpoint.new({
      family = "media_player",
      supports = function(entity)
        return contract.endpointDomain(entity) == "media_player"
      end,
      decode = decode,
      same = same,
      auxiliaries = function()
        return { remote = launch.remoteEntity() }
      end,
      publish = publish,
      install = install,
      destroy = function()
        live = nil
        CancelTimer(PROGRESS_TIMER)
      end,
      managedProperties = remoteProperties,
      migrationSettings = { domain = "media_player", properties = migrationProperties },
      offersProperty = function(_, name)
        return remoteOnly[name] == true and launch.remoteEntity() ~= nil
      end,
      -- BP Media Player 102 registered these before ENTITY_ID. Restore them
      -- first so an in-place update keeps their Programming variable IDs.
      restoreVariables = function()
        for _, name in ipairs({ "MEDIA_TITLE", "MEDIA_ARTIST", "MEDIA_ALBUM", "MEDIA_APP_NAME" }) do
          if not values:getValue(name) then
            values:update(name, Variables[name] or "", "STRING", true)
          end
        end
      end,
    })
  end,
}
