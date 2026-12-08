-- A legacy Apple TV or Android TV player that only launches apps is assessed for
-- migration to a Media Player, with HA Media Apps taking its Virtual Switcher's
-- apps and room output.
local T = require("testlib")
local fixtures = require("ha_fixtures")
local assessment = require("ha.migration-assessment")
local legacyProfile = require("ha.legacy-driver-profile")
local identity = require("ha.legacy-identity")

local file = identity.file("media_player_appletv")
local PLAYER, OSD, APPS, SWITCHER = 343, 344, 345, 346
local metadata = {
  manufacturer = identity.vendor,
  model = "Home Assistant Media Player - AppleTV",
  version = "20261008",
}
local properties = {
  ["Device Address Selection"] = "Automatic",
  ["Entity ID Selected"] = "[media_player.living_room] Living Room",
  ["Remote Entity ID"] = "remote.living_room",
  -- An empty property reads back as an empty table.
  ["Auto Power Rooms"] = {},
  ["Delay For Auto Off"] = "2 minutes",
  ["Room Off"] = "Select (Hold)",
  ["Home Button"] = "Home",
  ["Menu Button"] = "Top_Menu",
  ["Guide Button"] = "Home",
  ["Prev Button"] = "Menu",
  ["Passthrough Mode"] = "Off",
  ["Auto Rename Driver"] = "True",
}
fixtures.project({
  [PLAYER] = {
    row = {
      roomId = 3,
      roomName = "Bedroom",
      deviceName = "Bedroom Apple TV",
      driverFileName = file,
      proxies = {
        [OSD] = { driverFileName = "media_player.c4i" },
        [APPS] = { driverFileName = "media_service.c4i" },
        [SWITCHER] = { driverFileName = "avswitch.c4i" },
      },
    },
    metadata = metadata,
    properties = properties,
    -- Its Home Assistant input and its links to its own three proxies.
    bindings = {
      [5] = { "HOMEASSISTANT_DEVICES", false },
      [5001] = { "MEDIA_PLAYER", true },
      [5002] = { "MediaService", true },
      [5003] = { "AVSWITCH", true },
    },
  },
})

T.section("A legacy Apple TV player is assessed for a Media Player and HA Media Apps")
local player = assessment.assess(PLAYER, { skipPrograms = true })
T.truthy("its three proxies are recognized in declaration order", player and player.interfaces)
T.eq("it keeps its family and saved target", { player.family, player.entity }, {
  "media_player",
  "media_player.living_room",
})
T.eq("its settings carry under the same names, with Player Type from the file", player.settings, {
  ["Player Type"] = "Apple TV",
  ["Remote Entity ID"] = "remote.living_room",
  ["Delay For Auto Off"] = "2 minutes",
  ["Room Off"] = "Select (Hold)",
  ["Home Button"] = "Home",
  ["Menu Button"] = "Top_Menu",
  ["Guide Button"] = "Home",
  ["Prev Button"] = "Menu",
})
T.truthy("HA Media Apps is its companion", legacyProfile.forSource(player).companion)

T.section("The Virtual Switcher's apps and room output move to HA Media Apps")
local first, last = assessment.destination(3201, player, SWITCHER), assessment.destination(3225, player, SWITCHER)
T.eq(
  "Mini App 1 is a legacy mini-app on the first App input",
  { first.miniApp, first.provider, first.class },
  { 1, false, "RF_HOMEASSISTANT_APP" }
)
T.eq("Mini App 25 is on the last", last.miniApp, 25)
local room = assessment.destination(7000, player, SWITCHER)
local onAdditional = legacyProfile.resolve(room, { port = 1001, class = "VIDEO_SELECTION" })
local onOwn = legacyProfile.resolve(room, { port = 1, class = "VIDEO_SELECTION" })
T.eq(
  "a video selection lands on HA Media Apps' room output, from an Additional or the room's own Video End-Point",
  { onAdditional.new, onAdditional.companion, onAdditional.class, onOwn.new, onOwn.companion },
  { 7000, true, "VIDEO_SELECTION", 7000, true }
)
local audio = legacyProfile.resolve(room, { port = 3, class = "AUDIO_SELECTION" })
local volume = legacyProfile.resolve(room, { port = 4, class = "AUDIO_VOLUME" })
T.eq(
  "the room's audio and volume selections land on the Media Player's Room Audio",
  { audio.new, audio.onProxy, audio.companion == nil, volume.new, volume.class, volume.onProxy },
  { 7000, true, true, 7000, "AUDIO_VOLUME", true }
)
T.eq(
  "a room selection of any other class stays",
  legacyProfile.resolve(room, { port = 6, class = "ONSCREEN_SELECTION" }),
  nil
)
local videoOut = legacyProfile.resolve(assessment.destination(2000, player, SWITCHER), { class = "HDMI" })
local audioOut = legacyProfile.resolve(assessment.destination(4000, player, SWITCHER), { class = "STEREO" })
T.eq(
  "the Virtual Switcher's display outputs move to HA Media Apps' outputs with the class they use",
  { videoOut.new, videoOut.class, videoOut.companion, audioOut.new, audioOut.class, audioOut.companion },
  { 2110, "HDMI", true, 4110, "STEREO", true }
)
T.eq(
  "a display output whose class Director does not name stays",
  legacyProfile.resolve(assessment.destination(2000, player, SWITCHER), {}),
  nil
)
T.eq("the media player proxy's outputs stay with the original", assessment.destination(2001, player, OSD), nil)

T.section("Each room connection carries the class Director reports it bound with")
-- On a controller a peer's boundclasses is a list of class names.
local restoreSwitcher = fixtures.deviceBindings(function(id)
  if id == SWITCHER then
    return {
      [7000] = {
        class = { "VIDEO_SELECTION", "AUDIO_SELECTION", "AUDIO_VOLUME" },
        provider = true,
        isbound = true,
        boundconsumers = {
          { deviceid = 3, bindingid = 1, boundclasses = { "VIDEO_SELECTION" } },
          { deviceid = 3, bindingid = 2, boundclasses = { "AUDIO_SELECTION" } },
        },
      },
    }
  end
end)
local wired = assessment.assess(PLAYER, { skipPrograms = true })
restoreSwitcher()
local roomClasses = {}
for _, edge in ipairs(wired and wired.edges or {}) do
  if edge.owner == SWITCHER and edge.binding == 7000 then
    roomClasses[edge.port] = edge.class
  end
end
T.eq(
  "the video and audio selections keep their classes",
  roomClasses,
  { [1] = "VIDEO_SELECTION", [2] = "AUDIO_SELECTION" }
)
T.eq(
  "so a player on the room's Video End-Point is the room's own player",
  require("ha.migration-companion").ownsRoom(wired),
  true
)

T.section("The Android TV player migrates the same way")
local android = legacyProfile.identify(
  identity.file("media_player_androidtv"),
  "Home Assistant Media Player - AndroidTV",
  identity.vendor,
  "20261008"
)
T.eq("it becomes a Media Player of type Android TV", {
  android and android.family,
  android and android.settings({})["Player Type"],
}, { "media_player", "Android TV" })

T.section("The Media Player stages the legacy settings")
function C4:UpdateProperty(name, value)
  Properties[name] = value
end
for name, value in pairs({
  ["Player Type"] = "Automatic",
  ["Remote Entity ID"] = "",
  ["Delay For Auto Off"] = "Disabled",
  ["Room Off"] = "Home",
  ["Home Button"] = "Home",
  ["Menu Button"] = "Top_Menu",
  ["Guide Button"] = "Home",
  ["Prev Button"] = "Menu",
}) do
  Properties[name] = value
end
local adapter = require("ha.media-player-adapter").new()
local staged
adapter.stageMigrationSettings("media_player.living_room", player.settings, function(applied)
  staged = applied
end)
T.truthy("staging succeeds", staged)
T.truthy(
  "the readback verifies the staged settings",
  adapter.verifyMigrationSettings("media_player.living_room", player.settings)
)
local refused
adapter.stageMigrationSettings("media_player.living_room", { ["Home Button"] = "Self Destruct" }, function(applied)
  refused = applied
end)
T.eq("a button action the remote cannot send is refused", refused, false)
adapter:destroy()

T.section("The room's other player becomes Room Player only when there is exactly one")
local companion = require("ha.migration-companion")
local NATIVE, OTHER_ROOM, PLEX, PLEX_APP = 400, 410, 342, 341
local devices = {
  [OSD] = { roomId = 3, driverFileName = "media_player.c4i" },
  [NATIVE] = { roomId = 3, driverFileName = "media_player.c4i" },
  [NATIVE + 1] = { roomId = 3, driverFileName = "apple_tv.c4z" },
  [OTHER_ROOM] = { roomId = 4, driverFileName = "media_player.c4i" },
  [OTHER_ROOM + 1] = { roomId = 4, driverFileName = "apple_tv.c4z" },
  [PLEX] = { roomId = 3, driverFileName = "media_player.c4i" },
  [PLEX_APP] = { roomId = 3, driverFileName = "um_plex.c4z" },
}
local protocolOf = { [OSD] = PLAYER, [NATIVE] = NATIVE + 1, [OTHER_ROOM] = OTHER_ROOM + 1, [PLEX] = PLEX_APP }
function C4:GetDevicesByC4iName(name)
  local found = {}
  for id, row in pairs(devices) do
    if row.driverFileName == name then
      found[id] = true
    end
  end
  return found
end
function C4:GetDevices(filter)
  local id = tonumber(filter.DeviceIds)
  return { [id] = devices[id] }
end
local links = {}
function C4:GetBoundProviderDevice(device, port)
  if port == 5001 and protocolOf[device] then
    return protocolOf[device]
  end
  local link = links[device .. "." .. port]
  return link and link[1] or 0
end
local source = { id = PLAYER, room_id = 3, name = "Bedroom Apple TV", proxies = player.proxies }
-- As in a project with Control4's Apple TV driver, its HDMI to the receiver.
-- The original's own proxy shows video too, and is never offered. A Media App
-- has only its App output, so it never reaches a display.
-- The receiver is on each room's Video End-Point. A second receiver's video
-- goes nowhere, and a switch feeds the first.
local RECEIVER, IDLE_RECEIVER, SWITCH = 430, 431, 432
local outputs = {
  [NATIVE] = {},
  [OSD] = { video = 1011 },
  [PLEX] = {},
  [OTHER_ROOM] = { video = 1015 },
  [SWITCH] = { video = 1016 },
}
local function output(class, input, to)
  return {
    class = class,
    provider = true,
    boundconsumers = input and { { deviceid = to or RECEIVER, bindingid = input } },
  }
end
local endpoint = { [1] = { class = "VIDEO_SELECTION", provider = false } }
links["3.1"], links["4.1"] = { RECEIVER, 7000 }, { RECEIVER, 7000 }
local restoreBindings = fixtures.deviceBindings(function(id)
  if id == 3 or id == 4 then
    return endpoint
  end
  local feeds = outputs[id]
  return feeds and { [2001] = output("HDMI", feeds.video, feeds.to), [4001] = output("STEREO", feeds.audio) }
end)
local function ids(players)
  local found = {}
  for _, player in ipairs(players) do
    found[#found + 1] = player.id
  end
  return found
end
T.eq("a player whose video reaches no display is not offered", ids(companion.roomPlayers(source)), {})
T.eq("so Room Player stays empty", companion.choose(source, {}), nil)
outputs[NATIVE].video, outputs[NATIVE].to = 1013, IDLE_RECEIVER
T.eq("nor one whose video goes to a receiver that shows nothing in the room", companion.choose(source, {}), nil)
outputs[NATIVE].to = SWITCH
T.eq("one whose video reaches the room through a switch is chosen", companion.choose(source, {}), NATIVE)
outputs[NATIVE].to = nil
T.eq(
  "Control4's own player in the room is chosen, not the original or a Media App",
  companion.choose(source, {}),
  NATIVE
)
-- Beside it, a second Apple TV driver that only adds control.
devices[420] = { roomId = 3, driverFileName = "media_player.c4i" }
devices[421] = { roomId = 3, driverFileName = "roku.c4z" }
protocolOf[420], outputs[420] = 421, {}
T.eq("a second player with nothing connected is not offered", companion.choose(source, {}), NATIVE)
outputs[420].audio = 4013
T.eq("nor one with only its audio connected", companion.choose(source, {}), NATIVE)
outputs[420].video = 1014
T.eq("with two other players both showing video, the installer chooses", companion.choose(source, {}), false)
T.eq("both are offered", ids(companion.roomPlayers(source)), { NATIVE, 420 })
T.eq("a player that is not offered is refused", (companion.choose(source, { [tostring(PLAYER)] = PLEX })), false)
T.eq("the installer's choice is taken", companion.choose(source, { [tostring(PLAYER)] = 420 }), 420)
outputs[420].video = nil
T.eq("with only one showing video, it is chosen without asking", companion.choose(source, {}), NATIVE)
T.eq("and the installer's choice of it still holds", companion.choose(source, { [tostring(PLAYER)] = NATIVE }), NATIVE)
T.eq(
  "but a choice of a player the room no longer offers asks for another review",
  companion.choose(source, { [tostring(PLAYER)] = 420 }),
  false
)
-- A receiver's Bluetooth is a player in the room whose video feeds only the
-- receiver it belongs to.
local BLUETOOTH, RECEIVER_DRIVER = 440, 441
devices[BLUETOOTH] = { roomId = 3, driverFileName = "media_player.c4i" }
devices[RECEIVER_DRIVER] = { roomId = 3, driverFileName = "receiver_ip.c4i" }
protocolOf[BLUETOOTH], protocolOf[RECEIVER] = RECEIVER_DRIVER, RECEIVER_DRIVER
outputs[BLUETOOTH] = { video = 1090 }
T.eq("a receiver's own source is not offered beside the player the room watches", companion.choose(source, {}), NATIVE)
devices[BLUETOOTH], devices[RECEIVER_DRIVER], outputs[BLUETOOTH] = nil, nil, nil
protocolOf[BLUETOOTH], protocolOf[RECEIVER] = nil, nil
devices[420], devices[421], protocolOf[420], outputs[420] = nil, nil, nil, nil
local racked = {
  id = PLAYER,
  room_id = 3,
  name = "Bedroom Apple TV",
  proxies = player.proxies,
  edges = { { owner = SWITCHER, binding = 7000, device = 4, port = 1001 } },
}
T.eq(
  "an original in an equipment room takes the player of the room it selects in",
  companion.choose(racked, {}),
  OTHER_ROOM
)
T.eq("an original on an Additional Video End-Point only launches apps", companion.ownsRoom(racked), false)
local ownRoom = {
  id = PLAYER,
  room_id = 3,
  name = "Bedroom Apple TV",
  proxies = player.proxies,
  edges = { { owner = SWITCHER, binding = 7000, device = 3, port = 1, class = "VIDEO_SELECTION" } },
}
T.eq("an original on the room's own Video End-Point is the room's player", companion.ownsRoom(ownRoom), true)
T.eq("so no other player is offered, even with Control4's player in the room", ids(companion.roomPlayers(ownRoom)), {})
T.eq("and Room Player stays empty", companion.choose(ownRoom, {}), nil)
-- Control4's player stays connected to the receiver for the tests below.

T.section("HA Media Apps already fed by the replacement is set up as the original was")
local REPLACEMENT_PROXY, COMPANION, COMPANION_DRIVER = 501, 600, 601
protocolOf[COMPANION] = COMPANION_DRIVER
-- An earlier attempt, or the installer, connected its video input only.
links[COMPANION .. ".2100"] = { REPLACEMENT_PROXY, 2001 }
function Bind(provider, port, device, input)
  links[device .. "." .. input] = { provider, port }
end
function C4:GetBoundConsumerDevices(device, port)
  local found = {}
  for key, link in pairs(links) do
    if link[1] == device and link[2] == port then
      found[tonumber(key:match("^(%d+)%."))] = true
    end
  end
  return found
end
local companionSettings = { ["Room Player"] = "", ["Passthrough Mode"] = "On" }
local sent = {}
local shimSendToDevice = C4.SendToDevice
function C4:SendToDevice(...)
  local device, command, params = ...
  shimSendToDevice(self, ...)
  sent[#sent + 1] = { device, command }
  if device == COMPANION_DRIVER and command == "HA_MEDIA_APPS_CONFIGURE" then
    companionSettings["Room Player"], companionSettings["Passthrough Mode"] =
      params.ROOM_PLAYER, params.PASSTHROUGH_MODE
  end
end
local savedProperties = GetDeviceProperties
function GetDeviceProperties(id)
  if id == COMPANION_DRIVER then
    return companionSettings
  end
  return savedProperties(id)
end
local prepared
companion.prepare(source, REPLACEMENT_PROXY, NATIVE):next(function(proxy)
  prepared = proxy
end)
T.eq("the companion is found from the replacement's wiring", prepared, COMPANION)
T.eq("its missing audio input is connected", links[COMPANION .. ".4100"], { REPLACEMENT_PROXY, 4001 })
T.truthy("the replacement check sees both inputs connected", companion.connected(REPLACEMENT_PROXY))
links[COMPANION .. ".4100"] = nil
T.falsy("without its audio input it is not connected", companion.connected(REPLACEMENT_PROXY))
links[COMPANION .. ".4100"] = { 999, 4001 }
local refused
companion.prepare(source, REPLACEMENT_PROXY):next(nil, function(problem)
  refused = problem
end)
T.truthy("one whose audio another player feeds is refused, not taken over", refused)
T.eq("that player keeps its audio", links[COMPANION .. ".4100"], { 999, 4001 })
links[COMPANION .. ".4100"] = { REPLACEMENT_PROXY, 4001 }
T.eq("it takes the original's Passthrough Mode and the room's other player", companionSettings, {
  ["Room Player"] = tostring(NATIVE),
  ["Passthrough Mode"] = "Off",
})
sent = {}
companion.prepare(source, REPLACEMENT_PROXY, NATIVE)
T.eq("a companion already set up is left as it is", sent, {})
companion.refresh(REPLACEMENT_PROXY)
T.eq(
  "after naming it is asked to show the Media Player's new name",
  sent,
  { { COMPANION_DRIVER, "HA_MEDIA_APPS_STATUS" } }
)

T.section("The installer's Room Player choice is the one set, and the result names it")
local displayNames = { [COMPANION] = "Bedroom Apple TV Apps", [777] = "Den Player" }
local savedDisplayName = C4.GetDeviceDisplayName
function C4:GetDeviceDisplayName(id)
  return displayNames[id]
end
companion.prepare(source, REPLACEMENT_PROXY, 777)
T.eq("the chosen player is set as Room Player", companionSettings["Room Player"], "777")
T.eq(
  "the result names it",
  companion.roomPlayerResult(REPLACEMENT_PROXY),
  "Room Player on Bedroom Apple TV Apps is Den Player."
)
companion.prepare(source, REPLACEMENT_PROXY)
T.eq("with none chosen, Room Player is cleared", companionSettings["Room Player"], "")
T.eq(
  "the result says there is none and how to set one",
  companion.roomPlayerResult(REPLACEMENT_PROXY),
  "Bedroom Apple TV Apps has no Room Player, so the apps use the new Media Player."
    .. " To use another player, set it as Room Player in the Properties of Bedroom Apple TV Apps."
)
T.eq(
  "when the new Media Player is the room's own player, the result says so",
  companion.roomPlayerResult(REPLACEMENT_PROXY, true),
  "Bedroom Apple TV Apps has no Room Player: the new Media Player is the room's player."
)
companionSettings["Room Player"] = "778"
T.eq(
  "a Room Player Control4 cannot name is not shown as an ID",
  companion.roomPlayerResult(REPLACEMENT_PROXY),
  "Could not read Room Player on Bedroom Apple TV Apps. Check it in the Properties of Bedroom Apple TV Apps in Composer."
)
local readable = companionSettings
companionSettings = nil
T.eq(
  "nor are properties that cannot be read shown as no Room Player",
  companion.roomPlayerResult(REPLACEMENT_PROXY),
  "Could not read Room Player on Bedroom Apple TV Apps. Check it in the Properties of Bedroom Apple TV Apps in Composer."
)
companionSettings = readable
C4.GetDeviceDisplayName = savedDisplayName
companion.prepare(source, REPLACEMENT_PROXY, NATIVE)

T.section("An empty Room Player reads back as empty")
devices[NATIVE], devices[NATIVE + 1] = nil, nil
companionSettings["Room Player"] = {}
sent = {}
prepared = nil
companion.prepare(source, REPLACEMENT_PROXY):next(function(proxy)
  prepared = proxy
end)
T.eq("with no other player, the empty Room Player already matches", { prepared, sent }, { COMPANION, {} })

T.section("An idle HA Media Apps in the room is connected instead of adding another")
links[COMPANION .. ".2100"], links[COMPANION .. ".4100"] = nil, nil
devices[COMPANION_DRIVER] = { roomId = 3, driverFileName = "HA.Media.Apps.c4z" }
function C4:GetProxyDevicesById(id)
  return id == COMPANION_DRIVER and COMPANION or nil
end
local topology = require("ha.media-topology")
links[COMPANION .. ".4100"] = { 999, 4001 }
T.eq("one whose audio input another player still feeds is not idle", topology.idleSwitcher("HA.Media.Apps.c4z", 3), nil)
links[COMPANION .. ".4100"] = nil
links[COMPANION .. ".3101"] = { 999, 3101 }
T.eq(
  "nor is one with apps on it, which another player's migration set up",
  topology.idleSwitcher("HA.Media.Apps.c4z", 3),
  nil
)
links[COMPANION .. ".3101"] = nil
local ensured
companion.ensure(source, REPLACEMENT_PROXY):next(function(proxy)
  ensured = proxy
end)
T.eq("one left by a late add, or added in Composer, counts as the original's, so none is added", ensured, COMPANION)
T.eq("the replacement feeds its video and audio inputs at once, so it is this player's from then on", {
  links[COMPANION .. ".2100"],
  links[COMPANION .. ".4100"],
}, { { REPLACEMENT_PROXY, 2001 }, { REPLACEMENT_PROXY, 4001 } })
T.eq("so the replacement's wiring finds it", companion.find(REPLACEMENT_PROXY), COMPANION)
prepared = nil
companion.prepare(source, REPLACEMENT_PROXY):next(function(proxy)
  prepared = proxy
end)
T.eq("the migration sets up the one it fed", prepared, COMPANION)

T.section("An HA Media Apps removed before the player migrates is named, not added again")
links[COMPANION .. ".2100"], links[COMPANION .. ".4100"] = nil, nil
devices[COMPANION_DRIVER] = nil
local removed
companion.prepare(source, REPLACEMENT_PROXY):next(nil, function(problem)
  removed = problem
end)
T.eq(
  "the message says the run adds it again",
  removed,
  "HA Media Apps for the new driver is no longer in the project. The original stays connected."
    .. " Choose Continue migration to add it again."
)

-- The mini-app sections below share one project: the original's legacy
-- mini-apps in the Bedroom (room 3), Control4's Universal Minidrivers the
-- project uses, and HA Media Apps fed by the replacement. Each section
-- restores what it overrides.
local miniApps = require("ha.migration-mini-apps")
local catalog = require("ha.media-app-catalog")
local project = require("ha.commissioning-project")
local companions = require("ha.selected-companions")
local BEDROOM, DEN = 3, 4
local appProperties, appVariables, umProxies = {}, {}, {}
local legacyCustom = identity.file("media_player_miniapp_custom")
-- The original's mini-apps on its Virtual Switcher, by App input, as { driver,
-- name, driver file, Home Assistant source }: a catalog app, one the catalog
-- doesn't know, one whose Universal Minidriver has another name, one with none
-- in the project, a per-app legacy mini-app, which names its app in APP_NAME,
-- and a custom one whose source property is empty. Each driver's proxy is the
-- next ID.
local legacyApps = {
  [3201] = { 700, "Netflix", legacyCustom, "Netflix" },
  [3202] = { 702, "YouTube TV", legacyCustom, "YouTube TV" },
  [3203] = { 704, "Paramount+", legacyCustom, "Paramount+" },
  [3204] = { 706, "Stremio", legacyCustom, "Stremio" },
  [3205] = { 708, "Kids Netflix", identity.file("media_player_miniapp_netflix") },
  [3206] = { 710, "Paramount Plus", legacyCustom, "" },
}
local launcher = {}
for key, value in pairs(player) do
  launcher[key] = value
end
launcher.edges = {}
for input, app in pairs(legacyApps) do
  local driver = app[1]
  devices[driver] = { roomId = BEDROOM, roomName = "Bedroom", deviceName = app[2], driverFileName = app[3] }
  devices[driver + 1] =
    { roomId = BEDROOM, roomName = "Bedroom", deviceName = app[2], driverFileName = "media_player.c4i" }
  protocolOf[driver + 1] = driver
  appProperties[driver] = app[4] and { ["Home Assistant Media Player App"] = app[4] } or {}
  launcher.edges[#launcher.edges + 1] =
    { owner = SWITCHER, binding = input, device = driver + 1, port = 3101, direction = "input" }
end
appVariables[708] = { { name = "APP_NAME", value = "Netflix" } }
-- A Control4 Universal Minidriver, as { driver, file, APP_NAME }, in room, by
-- default another room the project uses it in.
local function addUm(driver, file, name, room)
  local roomName = (room or DEN) == BEDROOM and "Bedroom" or "Den"
  devices[driver] = { roomId = room or DEN, roomName = roomName, deviceName = name, driverFileName = file }
  devices[driver + 1] =
    { roomId = room or DEN, roomName = roomName, deviceName = name, driverFileName = "media_player.c4i" }
  protocolOf[driver + 1], umProxies[driver + 1] = driver, true
  appVariables[driver] = { { name = "APP_NAME", value = name } }
end
addUm(720, "um_netflix.c4z", "Netflix")
addUm(722, "um_youtube_TV.c4z", "YouTube TV")
addUm(724, "um_CBS_All_Access.c4z", "CBS All Access")
devices[COMPANION_DRIVER] = { roomId = BEDROOM, driverFileName = "HA.Media.Apps.c4z" }
devices[COMPANION] = { roomId = BEDROOM, deviceName = "Bedroom Apple TV Apps", driverFileName = "avswitch.c4i" }
links[COMPANION .. ".2100"], links[COMPANION .. ".4100"] = { REPLACEMENT_PROXY, 2001 }, { REPLACEMENT_PROXY, 4001 }
local requested, nextDriver = {}, 800
-- Adds as Director does, named as asked, counting each add.
local function addCopy(need)
  requested[#requested + 1] = { need.file, need.room, need.name }
  nextDriver = nextDriver + 2
  devices[nextDriver] = { roomId = need.room, deviceName = need.name, driverFileName = need.file }
  devices[nextDriver + 1] = { roomId = need.room, deviceName = need.name, driverFileName = "media_player.c4i" }
  protocolOf[nextDriver + 1], umProxies[nextDriver + 1] = nextDriver, true
  return resolve({ id = nextDriver })
end
local saved = {
  getDevices = C4.GetDevices,
  variables = C4.GetDeviceVariables,
  displayName = C4.GetDeviceDisplayName,
  proxies = C4.GetProxyDevicesById,
  send = C4.SendToDevice,
  properties = GetDeviceProperties,
  rename = RenameDevice,
  bind = Bind,
  addStaged = project.addStaged,
  afterAdd = companions.afterAdd,
  readProgramming = assessment.deviceProgramming,
}
function C4:GetDevices(filter)
  if not filter then
    return devices
  end
  return saved.getDevices(self, filter)
end
function C4:GetDeviceVariables(id)
  return appVariables[id] or {}
end
function C4:GetDeviceDisplayName(id)
  return devices[id] and devices[id].deviceName
end
function RenameDevice(id, name)
  devices[id].deviceName = name
end
function C4:GetProxyDevicesById(id)
  if id == COMPANION_DRIVER then
    return COMPANION
  end
  return devices[id + 1] and protocolOf[id + 1] == id and id + 1 or nil
end
function GetDeviceProperties(id)
  return appProperties[id] or saved.properties(id)
end
function C4:SendToDevice(...)
  local device, command = ...
  sent[#sent + 1] = { device, command }
  return shimSendToDevice(self, ...)
end
project.addStaged = addCopy
companions.afterAdd = function()
  return resolve()
end
local restoreAppBindings = fixtures.deviceBindings(function(id)
  if umProxies[id] then
    return { [3101] = { class = "RF_MINI_APP", provider = true } }
  end
  if id == SWITCHER then
    return { [3201] = { class = "RF_HOMEASSISTANT_APP", provider = false } }
  end
end)
-- The driver file and name on each of HA Media Apps' App inputs, from 3101.
local function onInputs(count)
  local found = {}
  for input = 3101, 3100 + count do
    local proxy = topology.id(C4:GetBoundProviderDevice(COMPANION, input))
    found[#found + 1] = proxy and { topology.appFile(proxy), C4:GetDeviceDisplayName(proxy) } or false
  end
  return found
end
local function attempt(plan)
  local outcome
  miniApps.add(plan, COMPANION):next(function()
    outcome = true
  end, function(problem)
    outcome = problem
  end)
  return outcome
end

T.section("Each legacy mini-app is replaced by the Universal Minidriver for its app")
do
  local function files(plan)
    local found = {}
    for _, entry in ipairs(plan) do
      found[#found + 1] = { entry.input, entry.name, entry.appName, entry.file or false, miniApps.label(entry) }
    end
    return found
  end
  T.eq(
    "each mini-app has the replacement the project has for its app, by name or catalog alias",
    files(miniApps.plan(launcher)),
    {
      { 3201, "Netflix", "Netflix", "um_netflix.c4z", "Control4's Netflix Universal Minidriver" },
      { 3202, "YouTube TV", "YouTube TV", "um_youtube_TV.c4z", "Control4's YouTube TV Universal Minidriver" },
      { 3203, "Paramount+", "Paramount+", "um_CBS_All_Access.c4z", "Control4's Paramount+ Universal Minidriver" },
      {
        3204,
        "Stremio",
        "Stremio",
        false,
        "Control4's Stremio Universal Minidriver",
      },
      { 3205, "Kids Netflix", "Netflix", "um_netflix.c4z", "Control4's Netflix Universal Minidriver" },
      {
        3206,
        "Paramount Plus",
        "Paramount Plus",
        "um_CBS_All_Access.c4z",
        "Control4's Paramount+ Universal Minidriver",
      },
    }
  )
  T.eq(
    "an app with none in the project names what to add in Composer, and nothing else",
    miniApps.composerSteps(miniApps.plan(launcher)),
    "Add Control4's Stremio Universal Minidriver to any room in Composer, then choose Check Composer changes."
  )
  T.truthy("the legacy Virtual Switcher counts as a device with App inputs", topology.hasAppInput(SWITCHER))
end

T.section("Each replacement takes its mini-app's name and room and the same-numbered App input")
do
  -- The installer adds Stremio's Universal Minidriver to the Bedroom, which
  -- also has a free YouTube TV copy; the others are added.
  addUm(730, "um_Stremio.c4z", "Stremio", BEDROOM)
  addUm(740, "um_youtube_TV.c4z", "YouTube TV", BEDROOM)
  local plan = miniApps.plan(launcher)
  T.eq("once the installer adds its Universal Minidriver, the migration uses it", plan[4].file, "um_Stremio.c4z")
  T.eq(
    "before anything is added, the first mini-app is reported unconnected",
    miniApps.unconnected(launcher, COMPANION).input,
    3201
  )
  T.eq("every replacement is in place", attempt(plan), true)
  T.eq("only those not already free in the room are added, there, with the mini-apps' names", requested, {
    { "um_netflix.c4z", BEDROOM, "Netflix" },
    { "um_CBS_All_Access.c4z", BEDROOM, "Paramount+" },
    { "um_netflix.c4z", BEDROOM, "Kids Netflix" },
    { "um_CBS_All_Access.c4z", BEDROOM, "Paramount Plus" },
  })
  T.eq("each is on the mini-app's App input number, named as the mini-app", onInputs(6), {
    { "um_netflix.c4z", "Netflix" },
    { "um_youtube_TV.c4z", "YouTube TV" },
    { "um_CBS_All_Access.c4z", "Paramount+" },
    { "um_Stremio.c4z", "Stremio" },
    { "um_netflix.c4z", "Kids Netflix" },
    { "um_CBS_All_Access.c4z", "Paramount Plus" },
  })
  T.eq("the installer's own copies are the ones connected", {
    C4:GetBoundProviderDevice(COMPANION, 3102),
    C4:GetBoundProviderDevice(COMPANION, 3104),
  }, { 741, 731 })
  T.eq("now no mini-app lacks its replacement", miniApps.unconnected(launcher, COMPANION), nil)
  requested = {}
  T.eq("a second attempt changes nothing", { attempt(plan), requested }, { true, {} })
  local first = C4:GetBoundProviderDevice(COMPANION, 3101)
  links[COMPANION .. ".3101"] = nil
  T.eq(
    "a copy left free in the room is connected again, not added",
    { attempt(plan), requested, C4:GetBoundProviderDevice(COMPANION, 3101) },
    { true, {}, first }
  )
end

T.section("A free copy the installer added takes the mini-app's name")
do
  addUm(750, "um_netflix.c4z", "Netflix", BEDROOM)
  links[COMPANION .. ".3107"] = nil
  local entry = {
    input = 3207,
    app = 3107,
    name = "Den Kids Netflix",
    room = BEDROOM,
    roomName = "Bedroom",
    appName = "Netflix",
    file = "um_netflix.c4z",
  }
  requested = {}
  T.eq("it is connected without another add", { attempt({ entry }), requested }, { true, {} })
  T.eq("and renamed after the mini-app", onInputs(7)[7], { "um_netflix.c4z", "Den Kids Netflix" })
end

T.section("Each way a replacement can fail names what to do, and adds nothing more")
do
  local function entry(fields)
    local made = {
      input = 3208,
      app = 3108,
      name = "Hulu",
      room = BEDROOM,
      roomName = "Bedroom",
      appName = "Hulu",
      file = "um_hulu.c4z",
    }
    for key, value in pairs(fields or {}) do
      made[key] = value
    end
    return made
  end
  local function refuse(problem)
    return function()
      return reject(problem)
    end
  end
  local cases = {
    {
      "an App input another app already has",
      entry(),
      function()
        links[COMPANION .. ".3108"] = { 723, 3101 }
      end,
      {
        attention = "App 8 on Bedroom Apple TV Apps already has YouTube TV. Disconnect it in Composer,"
          .. " then choose Retry driver setup.",
      },
    },
    {
      "a Universal Minidriver Control4 cannot add",
      entry(),
      function()
        project.addStaged = refuse({ missingDrivers = { "um_hulu.c4z" } })
      end,
      {
        attention = "Control4 could not add a copy of um_hulu.c4z to Bedroom, so nothing changed and the old driver"
          .. " remains in place. Add Control4's Hulu Universal Minidriver to Bedroom in Composer, then choose Retry"
          .. " driver setup.",
      },
    },
    {
      "an add that answered too late, whose copy the next attempt connects",
      entry(),
      function()
        project.addStaged = refuse({ lateAdd = "Hulu" })
      end,
      {
        attention = "Control4 did not confirm adding Hulu to Bedroom in time, so nothing changed and the old driver"
          .. " remains in place. Choose Retry driver setup.",
      },
    },
    {
      "a Universal Minidriver that does not load, named by its catalog name",
      entry({
        name = "Prime Video",
        appName = "Amazon Prime Video",
        known = catalog.find("Amazon Prime Video"),
        file = "um_amazon.c4z",
      }),
      function()
        project.addStaged = refuse({ driverLoad = "um_amazon.c4z" })
      end,
      {
        attention = "Control4 could not add a copy of um_amazon.c4z to Bedroom, so nothing changed and the old driver"
          .. " remains in place. Add Control4's Prime Video Universal Minidriver to Bedroom in Composer, then choose"
          .. " Retry driver setup.",
      },
    },
    {
      "a copy that keeps its own name",
      entry(),
      function()
        addUm(760, "um_hulu.c4z", "Hulu Kids", BEDROOM)
        RenameDevice = function() end
      end,
      { attention = "Rename Hulu Kids in Bedroom to Hulu in Composer, then choose Retry driver setup." },
    },
    {
      "a connection Director refuses",
      entry(),
      function()
        Bind = function() end
      end,
      {
        attention = "Connect the App output of Hulu to App 8 on Bedroom Apple TV Apps in Composer,"
          .. " then choose Retry driver setup.",
      },
    },
  }
  local bind, rename = Bind, RenameDevice
  for _, case in ipairs(cases) do
    case[3]()
    T.eq(case[1], attempt({ case[2] }), case[4])
    links[COMPANION .. ".3108"] = nil
    project.addStaged, Bind, RenameDevice = addCopy, bind, rename
  end
end

T.section("The legacy mini-apps are listed for removal once each replacement is connected")
do
  assessment.deviceProgramming = function()
    return { readable = true, attached = {}, incoming = {} }
  end
  local function states(rows)
    local found = {}
    for _, row in ipairs(rows) do
      found[#found + 1] = { row.id, row.state, row.message }
    end
    return found
  end
  local first = links[COMPANION .. ".3101"]
  links[COMPANION .. ".3101"] = nil
  local rows = states(miniApps.removalRows(launcher, COMPANION))
  T.eq("one without its replacement waits, saying where to connect it", rows[1], {
    700,
    "blocked",
    "In Composer Connections, connect the app that replaces this one to App 1 on Bedroom Apple TV Apps,"
      .. " then choose Check removal.",
  })
  for index = 2, 6 do
    T.eq("one whose replacement is connected is ready: " .. index, rows[index][2], "ready")
  end
  -- HA Media Apps' App inputs also take the legacy class: a legacy mini-app
  -- connected there by hand is no replacement, and stops working once the
  -- legacy player goes.
  links[COMPANION .. ".3101"] = { 701, 3101 }
  T.eq(
    "a legacy mini-app on the App input is not its own replacement",
    states(miniApps.removalRows(launcher, COMPANION))[1],
    rows[1]
  )
  T.eq("so it still lacks one", miniApps.unconnected(launcher, COMPANION).name, "Netflix")
  T.eq(
    "and the result says the old mini-app is there",
    miniApps.connected(launcher, COMPANION)[1].replacement,
    "Netflix is on App 1 on Bedroom Apple TV Apps, but it's the old mini-app, not its replacement"
  )
  local refusedWith
  miniApps.add({ miniApps.plan(launcher)[1] }, COMPANION):next(nil, function(problem)
    refusedWith = problem
  end)
  T.eq("the run names the legacy mini-app holding the input, and adds nothing", refusedWith, {
    attention = "App 1 on Bedroom Apple TV Apps already has Netflix. Disconnect it in Composer, then choose Retry"
      .. " driver setup.",
  })
  -- Another app connected there after the migration opens something else.
  links[COMPANION .. ".3101"] = links[COMPANION .. ".3102"]
  T.eq("another app on the App input is no replacement", states(miniApps.removalRows(launcher, COMPANION))[1], rows[1])
  T.eq("so Netflix still lacks one", miniApps.unconnected(launcher, COMPANION).name, "Netflix")
  T.truthy(
    "and the result says the app there doesn't open it",
    miniApps.connected(launcher, COMPANION)[1].replacement:find("but it doesn't open Netflix", 1, true)
  )
  links[COMPANION .. ".3101"] = first
  assessment.deviceProgramming = function(id)
    return { readable = true, attached = {}, incoming = id == 702 and { { device = 720, event = 1 } } or {} }
  end
  T.eq("one still used in Programming waits for it to move", states(miniApps.removalRows(launcher, COMPANION))[2], {
    702,
    "blocked",
    "Move the programming that uses this driver to YouTube TV, then choose Check removal.",
  })
  T.eq(
    "the review lists that Programming to move to the replacement",
    miniApps.programmingSteps(launcher)[1].instruction,
    "Change the actions that use the legacy YouTube TV mini-app to use the app that replaces it."
  )
  assessment.deviceProgramming = saved.readProgramming
  local kept = devices[700]
  devices[700] = nil
  T.eq("one the installer deleted reads as removed", states(miniApps.removalRows(launcher, COMPANION))[1][2], "removed")
  devices[700] = kept
end

T.section("The result names the app on each App input")
do
  local lines = miniApps.connected(launcher, COMPANION)
  T.eq("each mini-app's replacement and where it is connected", { lines[1].replacement, lines[4].replacement }, {
    "Netflix, connected to App 1 on Bedroom Apple TV Apps",
    "Stremio, connected to App 4 on Bedroom Apple TV Apps",
  })
  T.eq("the apps to test are the replacements, by the names rooms show", { lines[1].test, lines[4].test }, {
    "Netflix",
    "Stremio",
  })
  local stremio = links[COMPANION .. ".3104"]
  links[COMPANION .. ".3104"] = nil
  T.eq(
    "an App input left empty says so",
    { miniApps.connected(launcher, COMPANION)[4].replacement, miniApps.connected(launcher, COMPANION)[4].unconnected },
    { "Not connected to App 4 on Bedroom Apple TV Apps", true }
  )
  T.eq(
    "it names its app as the installer knows it, and there is nothing to test",
    { miniApps.connected(launcher, COMPANION)[4].app, miniApps.connected(launcher, COMPANION)[4].test },
    { "Stremio", nil }
  )
  links[COMPANION .. ".3104"] = stremio
end

T.section("Each legacy mini-app takes an old driver's name beside its replacement")
do
  local retired = {}
  T.truthy("the names read back", miniApps.retire(launcher, retired))
  T.eq(
    "each is named as an old driver",
    { devices[701].deviceName, devices[707].deviceName },
    { "Netflix (old driver 700)", "Stremio (old driver 706)" }
  )
  T.eq(
    "and recorded with its driver",
    retired["701"],
    { driver = 700, name = "Netflix (old driver 700)", app = "Netflix" }
  )
  T.truthy("naming again changes nothing", miniApps.retire(launcher, retired))
  T.eq("so each keeps one suffix", devices[701].deviceName, "Netflix (old driver 700)")
  assessment.deviceProgramming = function()
    return { readable = true, attached = {}, incoming = {} }
  end
  local driver, proxy = devices[700], devices[701]
  devices[700], devices[701] = nil, nil
  local row = miniApps.removalRows(launcher, COMPANION, retired)[1]
  T.eq(
    "once the installer removes it, Check removal still names it as Composer did",
    { row.id, row.name, row.state },
    { 700, "Netflix (old driver 700)", "removed" }
  )
  T.eq("and so does the result", miniApps.connected(launcher, COMPANION, retired)[1].name, "Netflix (old driver 700)")
  devices[700], devices[701] = driver, proxy
  assessment.deviceProgramming = saved.readProgramming
end

T.section("An Apple TV player's TV mini-app is replaced by Control4's Apple TV Universal Minidriver")
do
  -- An Apple TV lists the Apple TV app as TV, so the legacy Apple TV+ mini-app
  -- opens the source TV. On an Android TV player, TV is another source.
  devices[780] = { roomId = BEDROOM, roomName = "Bedroom", deviceName = "Apple TV+", driverFileName = legacyCustom }
  devices[781] =
    { roomId = BEDROOM, roomName = "Bedroom", deviceName = "Apple TV+", driverFileName = "media_player.c4i" }
  protocolOf[781], appProperties[780] = 780, { ["Home Assistant Media Player App"] = "TV" }
  local appleTv, androidTv = {}, {}
  for key, value in pairs(launcher) do
    appleTv[key], androidTv[key] = value, value
  end
  appleTv.edges = { { owner = SWITCHER, binding = 3209, device = 781, port = 3101, direction = "input" } }
  androidTv.edges, androidTv.file = appleTv.edges, identity.file("media_player_androidtv")
  local plan = miniApps.plan(appleTv)
  T.eq(
    "the review names Control4's Apple TV Universal Minidriver",
    miniApps.label(plan[1]),
    "Control4's Apple TV Universal Minidriver"
  )
  T.eq(
    "and the Composer step does too",
    miniApps.composerSteps(plan),
    "Add Control4's Apple TV Universal Minidriver to any room in Composer, then choose Check Composer changes."
  )
  T.eq("on an Android TV player, TV is not the Apple TV app", {
    miniApps.plan(androidTv)[1].known,
    miniApps.label(miniApps.plan(androidTv)[1]),
  }, { nil, "Control4's TV Universal Minidriver" })
  addUm(790, "um_Apple_TV.c4z", "Apple TV", BEDROOM)
  plan = miniApps.plan(appleTv)
  T.eq(
    "once the installer adds it, the migration uses it",
    { plan[1].file, miniApps.label(plan[1]) },
    { "um_Apple_TV.c4z", "Control4's Apple TV Universal Minidriver" }
  )
  requested = {}
  T.eq("it is connected without another add", { attempt(plan), requested }, { true, {} })
  T.eq(
    "and counts as the mini-app's replacement",
    { miniApps.unconnected(appleTv, COMPANION), miniApps.connected(appleTv, COMPANION)[1].replacement },
    { nil, "Apple TV+, connected to App 9 on Bedroom Apple TV Apps" }
  )
  links[COMPANION .. ".3109"] = nil
  for _, id in ipairs({ 780, 781, 790, 791 }) do
    devices[id] = nil
  end
end

C4.GetDevices, C4.GetDeviceVariables, C4.GetDeviceDisplayName = saved.getDevices, saved.variables, saved.displayName
C4.GetProxyDevicesById, C4.SendToDevice, GetDeviceProperties = saved.proxies, saved.send, saved.properties
RenameDevice, Bind, project.addStaged, companions.afterAdd = saved.rename, saved.bind, saved.addStaged, saved.afterAdd
restoreAppBindings()

restoreBindings()
T.finish()
