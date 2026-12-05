local T = require("testlib")
local fixtures = require("ha_fixtures")
local codec = require("ha.codec")
local deferred = require("deferred")
local operations = require("ha.operations")
local projection = require("ha.endpoint-state")
local services = require("ha.endpoint-services")
local catalog = require("ha.media-app-catalog")
local launch = require("ha.media-launch")
local packages = require("ha.media-app-packages")
local persist = require("lib.persist")
require("drivers-common-public.global.handlers")

function C4:SendToProxy() end

-- A mini-app as Director lists it, into devices: its driver at id, with
-- variables (name to value) when given, and its proxy at id + 1, both named
-- name. Returns devices.
local function umDevice(devices, id, file, name, room, variables)
  local list
  if variables then
    local names = {}
    for key in pairs(variables) do
      names[#names + 1] = key
    end
    table.sort(names)
    list = {}
    for index, key in ipairs(names) do
      list[tostring(index)] = { name = key, value = variables[key] }
    end
  end
  devices[id] =
    { deviceName = name, driverFileName = file, roomId = room, proxies = { [id + 1] = true }, variables = list }
  devices[id + 1] = { deviceName = name, driverFileName = "media_player.c4i", roomId = room }
  return devices
end

T.section("The app catalog finds an app by its name or another name")
T.eq("HBO Max by name", catalog.find("HBO Max").slug, "hbomax")
T.eq("HBO Max by its former name", catalog.find("Max").slug, "hbomax")
T.eq("Apple TV by its former name", catalog.find("Apple TV+").slug, "appletv")
T.eq("a player's TV input is not the Apple TV app", catalog.find("TV"), nil)
T.eq("names ignore case and spacing", catalog.find("prime  video").slug, "primevideo")
T.eq("Disney+ keeps the plus", catalog.find("disney+").slug, "disneyplus")
T.eq("an unknown name finds nothing", catalog.find("Settings"), nil)
T.eq("the custom app never matches a name", catalog.find("Custom App"), nil)

T.section("The app catalog finds the app a Universal Minidriver opens")
for _, app in ipairs(catalog.apps) do
  T.truthy(app.name .. " has a Universal Minidriver file or is the Custom App", app.custom or app.um)
end
T.eq("by its file", catalog.forMiniApp("um_CBS_All_Access.c4z", "Anything").slug, "paramountplus")
T.eq("the file ignores case", catalog.forMiniApp("UM_HBO_MAX.C4Z", "").slug, "hbomax")
T.eq("a file the catalog doesn't know falls back to the name", catalog.forMiniApp("um_other.c4z", "Max").slug, "hbomax")
T.eq("the Universal Minidriver names resolve", {
  catalog.forMiniApp(nil, "Amazon Prime Video").slug,
  catalog.forMiniApp(nil, "Disney Plus").slug,
}, { "primevideo", "disneyplus" })
T.eq("an app the catalog doesn't know", catalog.forMiniApp("um_tunein.c4z", "TuneIn"), nil)
T.eq("the Custom App is the suite's own driver", catalog.custom.file, "HA.App.Custom.c4z")

T.section("A Universal Minidriver's app IDs come from the catalog by its file")
do
  local UM = 880
  for _, case in ipairs({
    {
      "a name the catalog doesn't know still opens Paramount+",
      "um_CBS_All_Access.c4z",
      "CBS All Access",
      { "com.cbsvideo.app", "com.cbs.ott" },
    },
    { "an app the catalog doesn't know has no IDs of its own", "um_tunein.c4z", "TuneIn", { "", "" } },
  }) do
    local label, file, name, ids = unpack(case)
    ShimSetDevices(umDevice({}, UM, file, name, nil, { APP_NAME = name }))
    C4:Bind(UM, 5001, UM + 1, 5001, "PROXY")
    local app = require("ha.media-topology").miniApp(UM + 1)
    T.eq(label, { app.name, app.file, app.apple_tv, app.android_tv }, { name, file, ids[1], ids[2] })
    ShimResetDynamicBindings()
  end
  ShimResetDevices()
end

T.section("Only HA Media Apps and the Custom App can be installed for a player")
T.eq("a valid list", packages.files({ "HA.Media.Apps.c4z", "HA.App.Custom.c4z" }), {
  "HA.Media.Apps.c4z",
  "HA.App.Custom.c4z",
})
T.eq("another suite package is refused", packages.files({ "HA.Coordinator.c4z" }), nil)
T.eq("a retired app driver is refused", packages.files({ "HA.App.HBOMax.c4z" }), nil)
T.eq("a repeated file is refused", packages.files({ "HA.App.Custom.c4z", "HA.App.Custom.c4z" }), nil)
T.eq("a keyed table is refused", packages.files({ file = "HA.App.Custom.c4z" }), nil)
T.eq("an empty list is refused", packages.files({}), nil)
T.eq("every package has an installer label", #packages.packages, 2)

T.section("The allowlist accepts app launching and remote keys only in their exact form")
T.truthy(
  "play_media with a type and ID",
  services.allowed("media_player", "play_media", {
    media_content_type = "app",
    media_content_id = "com.plexapp.plex",
  })
)
T.falsy("play_media without a type", services.allowed("media_player", "play_media", { media_content_id = "x" }))
T.truthy("a remote key", services.allowed("remote", "send_command", { command = "DPAD_UP" }))
T.truthy("a long press", services.allowed("remote", "send_command", { command = "home", hold_secs = 1 }))
T.falsy("a press held too long", services.allowed("remote", "send_command", { command = "home", hold_secs = 30 }))
T.truthy("opening an app through the remote", services.allowed("remote", "turn_on", { activity = "com.netflix.ninja" }))
T.falsy("a key with a line break", services.allowed("remote", "send_command", { command = "up\nhome" }))
T.truthy("reconnecting through the remote", services.allowed("remote", "turn_on", {}))
T.falsy("a remote is not turned off", services.allowed("remote", "turn_off", {}))

T.section("A remote crosses with its power state and foreground app only")
local remote = projection.project(
  codec.object({
    entity_id = "remote.fixture",
    state = "on",
    attributes = codec.object({
      friendly_name = "Fixture Remote",
      current_activity = "com.netflix.ninja",
      activity_list = codec.array({ "Netflix" }),
      secret = "synthetic",
    }),
  }),
  "remote"
)
T.eq("remote projection", remote.attributes, {
  friendly_name = "Fixture Remote",
  current_activity = "com.netflix.ninja",
  has_activities = true,
})
T.eq("remote state", remote.state, "on")

-- Media Player ---------------------------------------------------------------
local requests = {}
local function bind(owner, entities)
  local consumer = fixtures.consumer(requests, entities)
  owner:bind(consumer, "media_player.fixture", function() end)
end
local function state(owner, entity, label, attributes)
  owner:message(
    "snapshot",
    projection.project(
      codec.object({ entity_id = entity, state = label, attributes = codec.object(attributes or {}) }),
      entity:match("^[^.]+")
    )
  )
end
local function last()
  local request = requests[#requests]
  return request and { request.rpc.service, request.rpc.target.entity_id, request.rpc.service_data }
end
-- select_source, play_media, turn_on, play, stop, pause
local features = 2048 + 512 + 128 + 16384 + 4096 + 1

T.section("Media Player opens a listed app by selecting it as the source")
Properties["Remote Entity ID"], Properties["Player Type"] = "", "Automatic"
local media = require("ha.media-player-adapter").new()
media:start()
bind(media, { ["media_player.fixture"] = true })
state(media, "media_player.fixture", "playing", {
  supported_features = features,
  source_list = codec.array({ "Netflix", "HBO Max", "Settings" }),
})
T.eq("Launch App selects the listed app", ExecuteCommand("Launch App", { App = "HBO Max" }), true)
T.eq("select_source with the listed name", last(), {
  "select_source",
  "media_player.fixture",
  { source = "HBO Max" },
})
T.eq("an app's former name opens the listed app", ExecuteCommand("LAUNCH_APP", { APP_NAME = "Max" }), true)
T.eq("the listed name is sent", last()[3], { source = "HBO Max" })
local offered = {}
for _, app in ipairs(catalog.apps) do
  if not app.custom then
    offered[#offered + 1] = app.name
  end
end
offered[#offered + 1] = "Settings"
T.eq(
  "Launch App offers the catalog, then the player's other sources",
  GetCommandParamList("Launch App", "App"),
  offered
)

T.section("An unlisted app opens by its Apple TV app ID")
local before = #requests
T.eq("Plex is not listed but has an app ID", ExecuteCommand("LAUNCH_APP", { APP_NAME = "Plex" }), true)
T.eq("play_media with the Apple TV ID", last(), {
  "play_media",
  "media_player.fixture",
  { media_content_type = "app", media_content_id = "com.plexapp.plex" },
})
T.eq(
  "a custom app's ID fills in",
  ExecuteCommand("LAUNCH_APP", { APP_NAME = "Fixture", APPLE_TV_ID = "fixture.app" }),
  true
)
T.eq("the custom ID is sent", last()[3].media_content_id, "fixture.app")
T.eq("an app with no name or ID is refused", ExecuteCommand("LAUNCH_APP", { APP_NAME = "Unknown" }), false)
T.eq(
  "a mini-app with only an Android TV package is refused on an Apple TV",
  ExecuteCommand("LAUNCH_APP", { APP_NAME = "TuneIn", APPLE_TV_ID = "", ANDROID_TV_ID = "tunein.player" }),
  false
)
T.eq("only the launches were sent", #requests, before + 2)

T.section("A sleeping player is woken before the app opens")
state(media, "media_player.fixture", "standby", { supported_features = features })
before = #requests
T.eq("the launch is accepted", ExecuteCommand("LAUNCH_APP", { APP_NAME = "Netflix" }), true)
T.eq("turn_on is sent first", last()[1], "turn_on")
T.eq("nothing else yet", #requests, before + 1)
state(media, "media_player.fixture", "on", { supported_features = features })
ShimFireTimers()
T.eq("then the app opens", last(), {
  "play_media",
  "media_player.fixture",
  { media_content_type = "app", media_content_id = "com.netflix.Netflix" },
})

T.section("A launch waiting for a wake is dropped when the player changes")
state(media, "media_player.fixture", "standby", { supported_features = features })
T.eq("the launch is accepted", ExecuteCommand("LAUNCH_APP", { APP_NAME = "Netflix" }), true)
before = #requests
local other = fixtures.consumer(requests, { ["media_player.other"] = true })
media:bind(other, "media_player.other", function() end)
state(media, "media_player.other", "on", { supported_features = features })
ShimFireTimers()
T.eq("the app is not opened on the newly chosen player", #requests, before)
media:bind(fixtures.consumer(requests, { ["media_player.fixture"] = true }), "media_player.fixture", function() end)

T.section("A player that cannot be turned on opens the app without trying")
state(media, "media_player.fixture", "standby", { supported_features = features - 128 })
before = #requests
T.eq("the launch is accepted", ExecuteCommand("LAUNCH_APP", { APP_NAME = "Netflix" }), true)
T.eq("only the app opens", { #requests - before, last()[1] }, { 1, "play_media" })

media:destroy()

T.section("An Apple TV whose remote is off is reconnected before it wakes")
-- Turning the remote off disconnects Home Assistant from an Apple TV: the
-- player reports off with no app list and ignores turn_on until the remote is
-- turned on again.
Properties["Remote Entity ID"] = "remote.fixture"
media = require("ha.media-player-adapter").new()
media:start()
bind(media, { ["media_player.fixture"] = true, ["remote.fixture"] = true })
state(media, "media_player.fixture", "off", { supported_features = features - 2048 })
state(media, "remote.fixture", "off")
before = #requests
T.eq("the launch is accepted", ExecuteCommand("LAUNCH_APP", { APP_NAME = "HBO Max" }), true)
T.eq("the remote is turned on first", last(), { "turn_on", "remote.fixture", {} })
T.eq("nothing else yet", #requests, before + 1)
state(media, "remote.fixture", "on")
state(media, "media_player.fixture", "off", {
  supported_features = features,
  source_list = codec.array({ "HBO Max" }),
})
ShimFireTimers()
T.eq("once connected, the player is turned on", last(), { "turn_on", "media_player.fixture", {} })
state(media, "media_player.fixture", "idle", {
  supported_features = features,
  source_list = codec.array({ "HBO Max" }),
})
ShimFireTimers()
T.eq("then the app opens from the app list", last(), {
  "select_source",
  "media_player.fixture",
  { source = "HBO Max" },
})
T.eq("three requests in all", #requests, before + 3)
state(media, "media_player.fixture", "off", { supported_features = features - 2048 })
state(media, "remote.fixture", "off")
T.eq("a launch during a disconnect", ExecuteCommand("LAUNCH_APP", { APP_NAME = "Netflix" }), true)
ReceivedFromProxy(5001, "DEVICE_SELECTED")
state(media, "remote.fixture", "on")
ShimFireTimers()
state(media, "media_player.fixture", "idle", { supported_features = features })
ShimFireTimers()
T.eq("the room selecting the player meanwhile does not drop the app", last(), {
  "play_media",
  "media_player.fixture",
  { media_content_type = "app", media_content_id = "com.netflix.Netflix" },
})
state(media, "media_player.fixture", "off", { supported_features = features - 2048 })
state(media, "remote.fixture", "off")
T.eq("the room's On reconnects too", ReceivedFromProxy(5001, "ON"), true)
T.eq("through the remote", last(), { "turn_on", "remote.fixture", {} })
ShimFireTimers()
T.eq("then turns the player on", last(), { "turn_on", "media_player.fixture", {} })
state(media, "media_player.fixture", "off", { supported_features = features - 2048 })
state(media, "remote.fixture", "off")
ReceivedFromProxy(5001, "ON")
before = #requests
media:bind(
  fixtures.consumer(requests, { ["media_player.other"] = true, ["remote.fixture"] = true }),
  "media_player.other",
  function() end
)
state(media, "media_player.other", "off", { supported_features = features })
ShimFireTimers()
T.eq("a reconnect wake is dropped when another player is chosen meanwhile", #requests, before)
media:destroy()
Properties["Remote Entity ID"] = ""
media = require("ha.media-player-adapter").new()
media:start()
bind(media, { ["media_player.fixture"] = true })

T.section("An app's room controls reach the player, but not its selection changes")
state(media, "media_player.fixture", "playing", { supported_features = features })
before = #requests
T.eq("Pause passes through", ExecuteCommand("APP_PASSTHROUGH", { COMMAND = "PAUSE" }), true)
T.eq("media_pause is sent", last()[1], "media_pause")
T.eq(
  "deselecting the app does not stop the player",
  ExecuteCommand("APP_PASSTHROUGH", { COMMAND = "DEVICE_DESELECTED" }),
  false
)
T.eq(
  "selecting the app does not reach the player",
  ExecuteCommand("APP_PASSTHROUGH", { COMMAND = "DEVICE_SELECTED" }),
  false
)
T.eq("only Pause was sent", #requests, before + 1)
T.eq("navigation without a remote is refused", ReceivedFromProxy(5001, "UP"), false)
state(media, "media_player.fixture", "playing", { supported_features = features + 256 })
Properties["Room Off"] = "Turn Off"
T.eq("Room Off can turn off a player without a remote", ReceivedFromProxy(5001, "OFF"), true)
T.eq("turn_off is sent", last(), { "turn_off", "media_player.fixture", {} })
Properties["Room Off"] = "Home"
T.eq("a key with no remote set stops the player as before", ReceivedFromProxy(5001, "OFF"), true)
T.eq("media_stop instead", last()[1], "media_stop")
Properties["Room Off"] = nil
media:destroy()

T.section("Remote settings show only once a remote is set")
local definition = require("ha.media-player-adapter").new().definition
local expected = {}
for _, name in pairs(launch.buttons) do
  expected[#expected + 1] = name
end
table.sort(expected)
T.eq("the button map is the remote's settings; Room Off is always shown", definition.managedProperties, expected)
Properties["Remote Entity ID"] = ""
T.falsy("a button setting is hidden without a remote", definition.offersProperty(nil, "Home Button"))
Properties["Remote Entity ID"] = "remote.fixture"
T.truthy("and shown with one", definition.offersProperty(nil, "Home Button"))
T.falsy("other settings are not offered through the remote rule", definition.offersProperty(nil, "Entity ID"))
T.falsy("Player Type is not one of them", definition.offersProperty(nil, "Player Type"))
Properties["Remote Entity ID"] = ""

T.section("Android TV opens apps and navigates through its remote")
Properties["Remote Entity ID"] = "remote.fixture"
media = require("ha.media-player-adapter").new()
media:start()
bind(media, { ["media_player.fixture"] = true, ["remote.fixture"] = true })
state(media, "media_player.fixture", "on", { supported_features = features })
state(media, "remote.fixture", "on", { current_activity = "com.google.android.tvlauncher" })
T.eq("the remote identifies Android TV", launch.platform(media), "android_tv")
state(media, "media_player.fixture", "off", { supported_features = features })
state(media, "remote.fixture", "off", { current_activity = "com.google.android.tvlauncher" })
T.eq("a sleeping Android TV is woken as before", ReceivedFromProxy(5001, "ON"), true)
T.eq("through the player, as its remote stays connected", last(), { "turn_on", "media_player.fixture", {} })
state(media, "media_player.fixture", "on", { supported_features = features })
state(media, "remote.fixture", "on", { current_activity = "com.google.android.tvlauncher" })
T.eq("Plex opens through the remote", ExecuteCommand("LAUNCH_APP", { APP_NAME = "Plex" }), true)
T.eq("remote turn_on with the Android package", last(), {
  "turn_on",
  "remote.fixture",
  { activity = "com.plexapp.android" },
})
T.eq(
  "a mini-app the catalog doesn't know opens by its own Android TV package",
  { ExecuteCommand("LAUNCH_APP", { APP_NAME = "TuneIn", APPLE_TV_ID = "", ANDROID_TV_ID = "tunein.player" }), last() },
  { true, { "turn_on", "remote.fixture", { activity = "tunein.player" } } }
)
T.eq("a mini-app's own Android TV package wins over the catalog's", {
  ExecuteCommand("LAUNCH_APP", { APP_NAME = "Disney+", ANDROID_TV_ID = "com.disney.disneyplus.shield" }),
  last()[3],
}, { true, { activity = "com.disney.disneyplus.shield" } })
T.eq("Up passes through as a remote key", ExecuteCommand("APP_PASSTHROUGH", { COMMAND = "UP" }), true)
T.eq("DPAD_UP is sent", last(), { "send_command", "remote.fixture", { command = "DPAD_UP" } })
T.eq("Back from the room", ReceivedFromProxy(5001, "CANCEL"), true)
T.eq("BACK is sent", last()[3], { command = "BACK" })
Properties["Info Button"] = "Home (Hold)"
T.eq("a mapped button sends its action", ReceivedFromProxy(5001, "INFO"), true)
T.eq("a long Home on Android TV", last(), { "send_command", "remote.fixture", { command = "HOME", hold_secs = 1 } })
Properties["Star Button"] = "Do Nothing"
before = #requests
T.eq("a button set to Do Nothing sends nothing", ReceivedFromProxy(5001, "STAR"), false)
T.eq("nothing was sent", #requests, before)
Properties["Room Off"] = "Suspend"
T.eq("the room's Off sends Room Off through the remote", ReceivedFromProxy(5001, "OFF"), true)
T.eq("SLEEP on Android TV", last(), { "send_command", "remote.fixture", { command = "SLEEP" } })
Properties["Room Off"] = "Do Nothing"
T.eq("Room Off set to Do Nothing stops the player as before", ReceivedFromProxy(5001, "OFF"), true)
T.eq("media_stop", last()[1], "media_stop")
Properties["Room Off"] = "Turn Off"
T.eq("a player that cannot turn off is stopped instead", ReceivedFromProxy(5001, "OFF"), true)
T.eq("media_stop instead", last()[1], "media_stop")
state(media, "media_player.fixture", "on", { supported_features = features + 256 })
T.eq("Room Off can turn the player off", ReceivedFromProxy(5001, "OFF"), true)
T.eq("through the player, not its remote", last(), { "turn_off", "media_player.fixture", {} })
state(media, "media_player.fixture", "on", { supported_features = features })
Properties["Room Off"] = "Home"
for _, case in ipairs({
  { "Guide Button", "GUIDE", "Volume_Up", "VOLUME_UP" },
  { "Red Button", "PROGRAM_A", "Prog_Red", "PROG_RED" },
  { "Custom 1 Button", "CUSTOM_1", "Media_Fast_Forward", "MEDIA_FAST_FORWARD" },
}) do
  local property, command, choice, key = unpack(case)
  Properties[property] = choice
  T.eq(property .. " set to " .. choice .. " sends " .. key, { ReceivedFromProxy(5001, command), last()[3] }, {
    true,
    { command = key },
  })
  Properties[property] = nil
end
Properties["Player Type"] = "Apple TV"
T.eq("Player Type overrides the remote", launch.platform(media), "apple_tv")
T.eq("Select on Apple TV", ReceivedFromProxy(5001, "ENTER"), true)
T.eq("select is sent", last()[3], { command = "select" })
Properties["Custom 1 Button"] = "Media_Play_Pause"
T.eq("an Android TV media key has its Apple TV command", ReceivedFromProxy(5001, "CUSTOM_1"), true)
T.eq("play_pause is sent", last()[3], { command = "play_pause" })
Properties["Custom 1 Button"] = "Guide"
before = #requests
T.eq("a key Apple TV's remote does not have sends nothing", ReceivedFromProxy(5001, "CUSTOM_1"), false)
T.eq("nothing was sent to Apple TV", #requests, before)
Properties["Custom 1 Button"] = nil
media:destroy()
Properties["Remote Entity ID"], Properties["Player Type"] = "", "Automatic"

T.section("Auto Power Rooms watch the player when it turns on and turn off after it does")
local roomVideo, roomCommands = { [21] = 0, [22] = 777, [23] = 0 }, {}
local savedVariable, savedSend, savedProxies = C4.GetDeviceVariable, C4.SendToDevice, C4.GetProxyDevicesById
function C4:GetDeviceVariable(device, variable)
  return variable == 1000 and roomVideo[device] or savedVariable(self, device, variable)
end
function C4:SendToDevice(device, command, params)
  roomCommands[#roomCommands + 1] = { device, command, params }
end
function C4:GetProxyDevicesById()
  return "777"
end
local rooms = require("ha.media-rooms")
Properties["Auto Power Rooms"], Properties["Delay For Auto Off"] = "21,22", "30 seconds"
rooms.commanded()
rooms.changed({ state = "on" }, { state = "standby" })
T.eq("a player Control4 just woke turns no room on", roomCommands, {})
local realTime = os.time
os.time = function()
  return realTime() + 60
end
rooms.changed({ state = "standby" }, { state = "on" })
rooms.changed({ state = "on" }, { state = "standby" })
os.time = realTime
CancelTimer("HA.MediaRooms.Off")
T.eq("only the room that was off watches the player", roomCommands, {
  { 21, "SELECT_VIDEO_DEVICE", { deviceid = 777 } },
})
roomCommands = {}
rooms.changed({ state = "playing" }, nil)
T.eq("the first state after a start changes no room", roomCommands, {})
roomVideo[21] = 777
rooms.changed({ state = "standby" }, { state = "playing" })
T.eq("nothing turns off before the delay", roomCommands, {})
ShimFireTimers()
T.eq("both rooms still watching the player turn off", roomCommands, {
  { 21, "ROOM_OFF", {} },
  { 22, "ROOM_OFF", {} },
})
roomCommands = {}
rooms.changed({ state = "standby" }, { state = "playing" })
rooms.changed({ state = "on" }, { state = "standby" })
ShimFireTimers()
T.eq("turning back on cancels the pending off", roomCommands, {})
rooms.changed({ state = "standby" }, { state = "playing" })
rooms.changed({ state = "playing" }, nil)
ShimFireTimers()
T.eq("an active state after lost feedback cancels the pending off and turns nothing on", roomCommands, {})
Properties["Delay For Auto Off"] = "Disabled"
rooms.changed({ state = "off" }, { state = "on" })
ShimFireTimers()
T.eq("Disabled never turns rooms off", roomCommands, {})
Properties["Delay For Auto Off"] = "10 seconds"
rooms.changed({ state = "off" }, { state = "on" })
Properties["Delay For Auto Off"] = "Disabled"
rooms.delayChanged()
ShimFireTimers()
T.eq("turning auto off to Disabled cancels a room-off already waiting", roomCommands, {})
-- Two Custom Apps on one HA Media Apps, each watched in its own room.
local topology = require("ha.media-topology")
local savedSwitcher, savedProvider = topology.switcher, C4.GetBoundProviderDevice
topology.switcher = function()
  return 600
end
function C4:GetBoundProviderDevice(device, binding)
  if device == 600 then
    return ({ [3101] = 801, [3102] = 802 })[binding] or 0
  end
  return savedProvider(self, device, binding)
end
roomVideo[21], roomVideo[22] = 801, 802
Properties["Delay For Auto Off"] = "10 seconds"
rooms.changed({ state = "off" }, { state = "on" })
ShimFireTimers()
T.eq("rooms watching either copy of the same app turn off", roomCommands, {
  { 21, "ROOM_OFF", {} },
  { 22, "ROOM_OFF", {} },
})
roomCommands = {}
topology.switcher, C4.GetBoundProviderDevice = savedSwitcher, savedProvider
C4.GetDeviceVariable, C4.SendToDevice, C4.GetProxyDevicesById = savedVariable, savedSend, savedProxies
Properties["Auto Power Rooms"] = ""

-- Media App ------------------------------------------------------------------
T.section("The Custom App publishes its name and app IDs")
local mediaApp = require("ha.media-app")
Properties["App Name"], Properties["Apple TV App ID"], Properties["Android TV App ID"] =
  "Fixture TV", "fixture.apple", ""
T.eq("the custom app from its properties", mediaApp.identity(), {
  APP_NAME = "Fixture TV",
  HA_APPLE_TV_ID = "fixture.apple",
  HA_ANDROID_TV_ID = "",
})
Properties["App Name"] = ""
T.eq("an empty custom name keeps the default", mediaApp.identity().APP_NAME, "Custom App")
do
  local configInfo = C4.GetDriverConfigInfo
  function C4:GetDriverConfigInfo(name)
    return name == "version" and "20261128" or configInfo(self, name)
  end
  mediaApp.install()
  T.eq("a Media App reports no running revision before it starts", UIR.HA_SUITE_RUNNING_VERSION(), nil)
  OnDriverLateInit()
  T.eq(
    "a Media App reports its running revision for the suite update",
    UIR.HA_SUITE_RUNNING_VERSION(),
    "<version>20261128</version>"
  )
  C4.GetDriverConfigInfo = configInfo
end
do
  local proxies, consumers = C4.GetProxyDevicesById, C4.GetBoundConsumerDevices
  function C4:GetProxyDevicesById()
    return "950"
  end
  function C4:GetBoundConsumerDevices(device, binding)
    return device == 950 and binding == 3101 and { [960] = "Bedroom Apps" } or {}
  end
  local displayName = C4.GetDeviceDisplayName
  function C4:GetDeviceDisplayName(id)
    return id == 960 and "Bedroom Apps" or displayName(self, id)
  end
  local shown, updateProperty = nil, C4.UpdateProperty
  function C4:UpdateProperty(name, value)
    if name == "Connected Players" then
      shown = value
    end
  end
  Properties["Connected Players"] = "Not connected"
  ExecuteCommand("HA_MEDIA_APP_STATUS", {})
  C4.UpdateProperty = updateProperty
  T.eq("a status request shows the players the App output was connected to", shown, "Bedroom Apps")
  C4.GetProxyDevicesById, C4.GetBoundConsumerDevices, C4.GetDeviceDisplayName = proxies, consumers, displayName
end

T.section("Renaming the Custom App renames it in the room, unless Composer renamed it")
do
  local CUSTOM, CUSTOM_PROXY = 970, 971
  ShimSetDevices({
    [CUSTOM] = {
      deviceName = "Custom App",
      driverFileName = "HA.App.Custom.c4z",
      roomId = 1,
      proxies = { [CUSTOM_PROXY] = true },
    },
    [CUSTOM_PROXY] = { deviceName = "Custom App", driverFileName = "proxy.c4i", roomId = 1 },
  })
  local id = C4.GetDeviceID
  function C4:GetDeviceID()
    return CUSTOM
  end
  persist:set("HA.MediaApp.Name", nil)
  mediaApp.install()
  Properties["App Name"] = "Kids TV"
  OnPropertyChanged("App Name")
  T.eq("the room shows the new App Name", C4:GetDeviceDisplayName(CUSTOM_PROXY), "Kids TV")
  C4:RenameDevice(CUSTOM_PROXY, "Playroom")
  Properties["App Name"] = "Cartoons"
  OnPropertyChanged("App Name")
  T.eq("a name chosen in Composer is kept", C4:GetDeviceDisplayName(CUSTOM_PROXY), "Playroom")
  Properties["App Name"] = ""
  C4.GetDeviceID = id
  ShimResetDevices()
end

T.section("A Media App shared by players in two rooms controls only the room's player")
do
  local APP_PROXY, KITCHEN_SWITCHER, DEN_SWITCHER = 950, 960, 961
  local saved = {
    proxies = C4.GetProxyDevicesById,
    consumers = C4.GetBoundConsumerDevices,
    devices = C4.GetDevices,
    send = C4.SendToDevice,
  }
  local forwarded = {}
  function C4:GetProxyDevicesById()
    return tostring(APP_PROXY)
  end
  local DEN_TV, RACK = 970, 20
  local savedProvider = C4.GetBoundProviderDevice
  local rackFed = {}
  function C4:GetBoundConsumerDevices(device, binding)
    if device == APP_PROXY and binding == 3101 then
      return { [KITCHEN_SWITCHER] = "Kitchen", [DEN_SWITCHER] = "Den" }
    end
    return binding == 2110 and rackFed[device] or {}
  end
  function C4:GetBoundProviderDevice(device, binding)
    return device == 14 and binding == 1 and DEN_TV or 0
  end
  function C4:GetDevices(filter)
    local id = tonumber(filter and filter.DeviceIds)
    local rooms = { [KITCHEN_SWITCHER] = 12, [DEN_SWITCHER] = 13 }
    return rooms[id] and { [id] = { roomId = rooms[id] } } or {}
  end
  function C4:SendToDevice(device, command)
    forwarded[#forwarded + 1] = { device, command }
  end
  ReceivedFromProxy(5001, "PAUSE", { ROOMID = "13" })
  T.eq("Pause from the den reaches only the den's player", forwarded, { { DEN_SWITCHER, "PASSTHROUGH" } })
  forwarded = {}
  ReceivedFromProxy(5001, "PAUSE", { ROOMID = "99" })
  T.eq("a command from a room with no player of its own reaches both, as before", #forwarded, 2)
  -- Both switchers sit in the rack; the den's output feeds the TV in room 14.
  function C4:GetDevices(filter)
    local id = tonumber(filter and filter.DeviceIds)
    return id and { [id] = { roomId = RACK } } or {}
  end
  rackFed[DEN_SWITCHER] = { [DEN_TV] = "Den TV" }
  forwarded = {}
  ReceivedFromProxy(5001, "PAUSE", { ROOMID = "14" })
  T.eq("Pause from a rack-fed room reaches only the player feeding its display", forwarded, {
    { DEN_SWITCHER, "PASSTHROUGH" },
  })
  C4.GetBoundProviderDevice = savedProvider
  C4.GetProxyDevicesById, C4.GetBoundConsumerDevices = saved.proxies, saved.consumers
  C4.GetDevices, C4.SendToDevice = saved.devices, saved.send
end

-- HA Media Apps ----------------------------------------------------------------
T.section("HA Media Apps opens the app a room routes to and passes its controls on")
local SELF, SWITCHER, PLAYER, PLAYER_PROXY = 900, 901, 910, 911
local HBO, UNIVERSAL, UNIVERSAL_PROTOCOL, LEGACY = 920, 930, 931, 940
local CBS, CBS_PROTOCOL, TUNEIN, TUNEIN_PROTOCOL = 932, 933, 934, 935
local sent = {}
local saved = {
  id = C4.GetDeviceID,
  proxies = C4.GetProxyDevicesById,
  provider = C4.GetBoundProviderDevice,
  consumers = C4.GetBoundConsumerDevices,
  variables = C4.GetDeviceVariables,
  name = C4.GetDeviceDisplayName,
  send = C4.SendToDevice,
}
local providers = {
  [SWITCHER] = {
    [2100] = PLAYER_PROXY,
    [3101] = HBO,
    [3102] = UNIVERSAL,
    [3103] = LEGACY,
    [3104] = CBS,
    [3105] = TUNEIN,
  },
  [PLAYER_PROXY] = { [5001] = PLAYER },
  [UNIVERSAL] = { [5001] = UNIVERSAL_PROTOCOL },
  [CBS] = { [5001] = CBS_PROTOCOL },
  [TUNEIN] = { [5001] = TUNEIN_PROTOCOL },
}
local deviceVariables = {
  [HBO] = { { name = "APP_NAME", value = "HBO Max" }, { name = "HA_APPLE_TV_ID", value = "com.wbd.stream" } },
  [UNIVERSAL_PROTOCOL] = {
    { name = "APP_NAME", value = "Disney+" },
    { name = "UM_ROKU", value = "291097" },
    { name = "UM_AMAZON", value = "com.disney.disneyplus.fire" },
    { name = "UM_NV_SHIELD", value = "com.disney.disneyplus.shield" },
  },
  [LEGACY] = {},
  [CBS_PROTOCOL] = { { name = "APP_NAME", value = "CBS All Access" } },
  [TUNEIN_PROTOCOL] = { { name = "APP_NAME", value = "TuneIn" }, { name = "UM_NV_SHIELD", value = "tunein.player" } },
}
function C4:GetDeviceID()
  return SELF
end
function C4:GetProxyDevicesById()
  return tostring(SWITCHER)
end
function C4:GetBoundProviderDevice(device, binding)
  return (providers[device] or {})[binding] or 0
end
function C4:GetBoundConsumerDevices(device, binding)
  return device == SWITCHER and binding == 2110 and { [PLAYER_PROXY] = "Fixture Player" } or {}
end
function C4:GetDeviceVariables(device)
  return deviceVariables[device] or {}
end
function C4:GetDeviceDisplayName(device)
  return device == LEGACY and "Paramount+" or "Fixture"
end
function C4:SendToDevice(device, command, params)
  sent[#sent + 1] = { device, command, params }
end
Properties["Last App"], Properties["Media Player"] = "", ""
local switcher = require("ha.media-apps")
switcher.install()
T.eq("HA Media Apps reports no running revision before it starts", UIR.HA_SUITE_RUNNING_VERSION(), nil)
OnDriverLateInit()
local configInfo = C4.GetDriverConfigInfo
function C4:GetDriverConfigInfo(name)
  return name == "version" and "20261128" or configInfo(self, name)
end
T.eq(
  "HA Media Apps reports its running revision for the suite update",
  UIR.HA_SUITE_RUNNING_VERSION(),
  "<version>20261128</version>"
)
C4.GetDriverConfigInfo = configInfo
T.eq("the player is found through Player Video In", { switcher.player() }, { PLAYER, PLAYER_PROXY })
local shown, shimUpdate = nil, C4.UpdateProperty
function C4:UpdateProperty(name, value)
  if name == "Media Player" then
    shown = value
  end
end
ExecuteCommand("HA_MEDIA_APPS_STATUS", {})
C4.UpdateProperty = shimUpdate
T.eq("the Media Player's status refresh names the player Device Setup connected", shown, "Fixture")
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3101", OUTPUT = "2110" })
T.eq("a Media App opens by its name and IDs, the catalog filling the one it lacks", sent[#sent], {
  PLAYER,
  "LAUNCH_APP",
  { APP_NAME = "HBO Max", APPLE_TV_ID = "com.wbd.stream", ANDROID_TV_ID = "com.wbd.stream" },
})
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3102" })
T.eq("a universal mini-app opens by its own Android TV package and the catalog's Apple TV ID", sent[#sent][3], {
  APP_NAME = "Disney+",
  APPLE_TV_ID = "com.disney.disneyplus",
  ANDROID_TV_ID = "com.disney.disneyplus.shield",
})
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3103" })
T.eq("an older app driver opens by its room name", sent[#sent][3].APP_NAME, "Paramount+")
ShimSetDevices({ [CBS_PROTOCOL] = { deviceName = "CBS", driverFileName = "um_CBS_All_Access.c4z" } })
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3104" })
ShimResetDevices()
T.eq("a mini-app whose name the catalog doesn't know opens as the catalog app its file is", sent[#sent][3], {
  APP_NAME = "Paramount+",
  APPLE_TV_ID = "com.cbsvideo.app",
  ANDROID_TV_ID = "com.cbs.ott",
})
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3105" })
T.eq("a mini-app the catalog doesn't know opens by its name and its own Android TV package", sent[#sent][3], {
  APP_NAME = "TuneIn",
  APPLE_TV_ID = "",
  ANDROID_TV_ID = "tunein.player",
})
local count = #sent
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3110" })
T.eq("an empty input opens nothing", #sent, count)
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "1" })
T.eq("an input outside the App range opens nothing", #sent, count)
ReceivedFromProxy(5001, "PASSTHROUGH", { PASSTHROUGH_COMMAND = "PLAY", ROOMID = "12" })
T.eq("room controls pass on to the player", sent[#sent], {
  PLAYER,
  "APP_PASSTHROUGH",
  { COMMAND = "PLAY", ROOMID = "12" },
})

T.section("Room Player keeps the room on its own player beside a Media Player that only opens apps")
local NATIVE, ROOM, OTHER_ROOM = 950, 12, 13
local savedByName, savedVariable = C4.GetDevicesByC4iName, C4.GetDeviceVariable
function C4:GetDevicesByC4iName(name)
  return name == "roomdevice.c4i" and { [ROOM] = true, [OTHER_ROOM] = true } or {}
end
function C4:GetDeviceVariable(device, variable)
  return variable == 1000 and (device == ROOM and HBO or 0) or nil
end
Properties["Passthrough Mode"] = "Off"
OnPropertyChanged("Passthrough Mode")
sent = {}
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3101" })
ShimFireTimers()
T.eq("with Passthrough Mode off and no Room Player, the room watching the app switches to the Media Player", sent, {
  {
    PLAYER,
    "LAUNCH_APP",
    { APP_NAME = "HBO Max", APPLE_TV_ID = "com.wbd.stream", ANDROID_TV_ID = "com.wbd.stream" },
  },
  { ROOM, "SELECT_VIDEO_DEVICE", { deviceid = PLAYER_PROXY } },
})
Properties["Room Player"] = tostring(NATIVE)
OnPropertyChanged("Room Player")
sent = {}
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3101" })
ShimFireTimers()
T.eq("with Room Player set, the app still opens through the Media Player and the room switches to Room Player", sent, {
  {
    PLAYER,
    "LAUNCH_APP",
    { APP_NAME = "HBO Max", APPLE_TV_ID = "com.wbd.stream", ANDROID_TV_ID = "com.wbd.stream" },
  },
  { ROOM, "SELECT_VIDEO_DEVICE", { deviceid = NATIVE } },
})
Properties["Passthrough Mode"] = "On"
OnPropertyChanged("Passthrough Mode")
sent = {}
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3101" })
ShimFireTimers()
T.eq("with Passthrough Mode on, the room keeps the app selected", #sent, 1)
ReceivedFromProxy(5001, "PASSTHROUGH", { PASSTHROUGH_COMMAND = "UP", ROOMID = "12" })
T.eq("the app's room controls go to Room Player as its own commands", sent[#sent], {
  NATIVE,
  "UP",
  { ROOMID = "12" },
})
ReceivedFromProxy(5001, "PASSTHROUGH", { PASSTHROUGH_COMMAND = "OFF" })
T.eq("with Passthrough Mode on, the room's Off reaches Room Player through the app", sent[#sent], { NATIVE, "OFF", {} })
Properties["Passthrough Mode"] = "Off"
OnPropertyChanged("Passthrough Mode")
sent = {}
ReceivedFromProxy(5001, "PASSTHROUGH", { PASSTHROUGH_COMMAND = "OFF" })
T.eq(
  "Passthrough Mode turned off with the app showing: the room never switched, so its Off still reaches Room Player",
  sent,
  { { NATIVE, "OFF", {} } }
)
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3101" })
sent = {}
ReceivedFromProxy(5001, "PASSTHROUGH", { PASSTHROUGH_COMMAND = "OFF" })
T.eq("an Off before any room has switched to Room Player still reaches it", sent, { { NATIVE, "OFF", {} } })
ShimFireTimers()
sent = {}
ReceivedFromProxy(5001, "PASSTHROUGH", { PASSTHROUGH_COMMAND = "OFF" })
T.eq(
  "once the room has switched to Room Player, the app's Off is not passed on: the room turns its player off itself",
  sent,
  {}
)
ReceivedFromProxy(5001, "SET_INPUT", { INPUT = "3101" })
sent = {}
ReceivedFromProxy(5001, "PASSTHROUGH", { PASSTHROUGH_COMMAND = "OFF" })
T.eq("another room opening an app on the shared player doesn't make the first room's Off pass on again", sent, {})
ShimFireTimers()
Properties["Room Player"] = "951"
sent = {}
ReceivedFromProxy(5001, "PASSTHROUGH", { PASSTHROUGH_COMMAND = "OFF" })
T.eq(
  "rooms were switched to a different player than Room Player is now, so the Off reaches the new one",
  sent,
  { { 951, "OFF", {} } }
)
Properties["Room Player"] = tostring(NATIVE)
Properties["Passthrough Mode"] = "On"
Properties["Room Player"] = ""

T.section("A migration sets Room Player and Passthrough Mode as the original had them")
local savedUpdate = C4.UpdateProperty
function C4:UpdateProperty(name, value)
  Properties[name] = value
end
EC.HA_MEDIA_APPS_CONFIGURE({ ROOM_PLAYER = tostring(NATIVE), PASSTHROUGH_MODE = "Off" })
T.eq(
  "both settings take the original's values",
  { Properties["Room Player"], Properties["Passthrough Mode"] },
  { tostring(NATIVE), "Off" }
)
EC.HA_MEDIA_APPS_CONFIGURE({ ROOM_PLAYER = "", PASSTHROUGH_MODE = "On" })
T.eq("an empty Room Player clears it", { Properties["Room Player"], Properties["Passthrough Mode"] }, { "", "On" })
EC.HA_MEDIA_APPS_CONFIGURE({ ROOM_PLAYER = "Kitchen", PASSTHROUGH_MODE = "Sometimes" })
T.eq(
  "values the original could not have had change nothing",
  { Properties["Room Player"], Properties["Passthrough Mode"] },
  {
    "",
    "On",
  }
)
C4.UpdateProperty = savedUpdate
C4.GetDevicesByC4iName, C4.GetDeviceVariable = savedByName, savedVariable
for key, value in pairs({
  GetDeviceID = saved.id,
  GetProxyDevicesById = saved.proxies,
  GetBoundProviderDevice = saved.provider,
  GetBoundConsumerDevices = saved.consumers,
  GetDeviceVariables = saved.variables,
  GetDeviceDisplayName = saved.name,
  SendToDevice = saved.send,
}) do
  C4[key] = value
end

T.section("Apps setup puts HA Media Apps between the player and the display, then adds each app")
local setupApps = require("ha.media-apps-setup")
local ME, ME_PROXY, TV = C4:GetDeviceID(), C4:GetDeviceID() + 1, 500
-- This Media Player in room 1, its driver and proxy, with extra devices.
local function playerDevices(extra)
  local devices = {
    [ME] = {
      deviceName = "Fixture Player",
      driverFileName = "HA.Media.Player.c4z",
      roomId = 1,
      proxies = { [ME_PROXY] = true },
    },
    [ME_PROXY] = { deviceName = "Fixture Player", driverFileName = "proxy.c4i", roomId = 1 },
  }
  for id, row in pairs(extra or {}) do
    devices[id] = row
  end
  return devices
end
-- Adds the apps keys names for an adapter; returns the replies, which an add
-- still running keeps adding to.
local function addApps(adapter, keys)
  local replies = {}
  setupApps.add(adapter, keys, function(reply)
    replies[#replies + 1] = reply
  end)
  return replies
end
-- The project's other mini-apps, in the Great Room on its TV's App inputs, as
-- { file, APP_NAME, output class, other variables }: catalog Universal
-- Minidrivers, one the catalog doesn't know with its own Android TV package, a
-- legacy suite mini-app and a TV maker's own app.
local LG_TV, OTHER_ROOM = 600, 2
local projectMiniApps = {
  { "um_netflix.c4z", "Netflix" },
  { "um_hbo_max.c4z", "Max" },
  { "um_plex.c4z", "Plex" },
  { "um_youtube.c4z", "YouTube" },
  { "um_hulu.c4z", "Hulu" },
  { "um_Peacock.c4z", "Peacock" },
  { "um_tunein.c4z", "TuneIn", "RF_MINI_APP", { UM_NV_SHIELD = "tunein.player" } },
  { require("ha.legacy-identity").file("media_player_miniapp_netflix"), "Netflix" },
  { "lg_lgcontentstore.c4z", "LG Content Store", "RF_LG_TV_APP" },
}
local driverFiles = { unpack(packages.all) }
for _, app in ipairs(projectMiniApps) do
  driverFiles[#driverFiles + 1] = app[1]
end
-- The driver of the project's index-th mini-app; its proxy is the next ID.
local function projectApp(index)
  return 700 + index * 2
end
-- The mini-apps' connections to their proxies and their TV.
local function wireProject()
  for index, app in ipairs(projectMiniApps) do
    local protocol = projectApp(index)
    C4:Bind(protocol, 5001, protocol + 1, 5001, "PROXY")
    C4:Bind(protocol + 1, 3101, LG_TV, 3100 + index, app[3] or "RF_MINI_APP")
  end
end
-- The project as devices plus the mini-apps above, wired to their TV.
local function setProject(devices)
  devices[LG_TV] = { deviceName = "LG Television", driverFileName = "lg_tv.c4z", roomId = OTHER_ROOM }
  for index, app in ipairs(projectMiniApps) do
    local variables = { APP_NAME = app[2] }
    for name, value in pairs(app[4] or {}) do
      variables[name] = value
    end
    umDevice(devices, projectApp(index), app[1], app[2] .. " on LG", OTHER_ROOM, variables)
  end
  ShimSetDevices(devices)
  wireProject()
end
setProject(playerDevices({
  [TV] = { deviceName = "Fixture TV", driverFileName = "tv.c4i", roomId = 1 },
}))
ShimSetDriverFiles(driverFiles)
C4:Bind(ME_PROXY, 2001, TV, 3000, "HDMI")
local savedBindings = C4.GetBindingsByDevice
function C4:GetBindingsByDevice(device)
  local byBinding = {}
  for _, c in ipairs(ShimConnections()) do
    if c.provider == tonumber(device) then
      local row = byBinding[c.providerBinding]
        or {
          bindingid = c.providerBinding,
          provider = true,
          bindingclasses = { { class = c.class } },
          boundconsumers = {},
        }
      row.boundconsumers[#row.boundconsumers + 1] =
        { deviceid = c.consumer, bindingid = c.consumerBinding, boundclasses = { c.class } }
      byBinding[c.providerBinding] = row
    end
  end
  local list = {}
  for _, row in pairs(byBinding) do
    list[#list + 1] = row
  end
  return { bindings = list }
end
local installs = {}
local player = {
  entity = "media_player.fixture",
  confirmed = function()
    return { sources = { Netflix = true, ["HBO Max"] = true } }
  end,
  -- No remote: the player is an Apple TV.
  helper = function() end,
  consumer = {
    request = function(_, operation, entity, args)
      installs[#installs + 1] = { operation, entity, args.files }
      return deferred.new():resolve({ status = "installed" })
    end,
  },
}
local offer = setupApps.view(player)
local offered = {}
for _, app in ipairs(offer.apps) do
  offered[#offered + 1] = { app.key, app.name, app.slug }
end
T.eq("Device Setup offers the project's mini-apps the player opens, listed ones first, then the Custom App", offered, {
  { "um_hbo_max.c4z", "Max", "hbomax" },
  { "um_netflix.c4z", "Netflix", "netflix" },
  { "um_hulu.c4z", "Hulu", "hulu" },
  { "um_Peacock.c4z", "Peacock", "peacock" },
  { "um_plex.c4z", "Plex", "plex" },
  { "um_youtube.c4z", "YouTube", "youtube" },
  { "custom", "Custom App", "custom" },
})
T.eq("the page is told which entry is the Custom App", offer.custom, "custom")
do
  -- An Android TV: its remote reports the foreground app. Home Assistant
  -- lists no sources, so each app opens by its Android TV package.
  local androidTV = {
    entity = player.entity,
    consumer = player.consumer,
    confirmed = function()
      return { sources = {} }
    end,
    helper = function()
      return { attributes = { current_activity = "com.google.android.tvlauncher" } }, "remote.fixture"
    end,
  }
  local function offers(owner)
    local keys = {}
    for _, app in ipairs(setupApps.view(owner).apps) do
      keys[app.key] = true
    end
    return keys
  end
  T.eq(
    "a mini-app the catalog doesn't know is offered on an Android TV by its own package, not on an Apple TV",
    { offers(androidTV)["um_tunein.c4z"], offers(player)["um_tunein.c4z"] },
    { true, nil }
  )
end
local replies = addApps(player, { "um_hbo_max.c4z", "um_netflix.c4z" })
T.eq("the Coordinator is asked only for HA Media Apps", installs, {
  { "install_apps", "media_player.fixture", { "HA.Media.Apps.c4z" } },
})
-- The drivers asked to refresh their Connected Players while run runs.
local function appStatusRequests(run)
  local asked, send = {}, C4.SendToDevice
  function C4:SendToDevice(device, command, params)
    if command == "HA_MEDIA_APP_STATUS" then
      asked[#asked + 1] = device
    end
    return send(self, device, command, params)
  end
  run()
  C4.SendToDevice = send
  return asked
end
-- The driver behind an app's proxy.
local function appDriver(file)
  local proxy = setupApps.connected(setupApps.switcher())[file]
  return proxy and C4:GetBoundProviderDevice(proxy, 5001)
end
local function answerRounds(rounds)
  for _ = 1, rounds do
    ShimAnswerAdds()
    ShimFireTimers()
  end
end
local statusAsked, appStatusAsked = {}, {}
local shimSend = C4.SendToDevice
function C4:SendToDevice(device, command, params)
  if command == "HA_MEDIA_APPS_STATUS" then
    statusAsked[#statusAsked + 1] = device
  elseif command == "HA_MEDIA_APP_STATUS" then
    appStatusAsked[#appStatusAsked + 1] = device
  end
  return shimSend(self, device, command, params)
end
answerRounds(4)
C4.SendToDevice = shimSend
local switch = setupApps.switcher()
local switchDriver = C4:GetBoundProviderDevice(switch, 5001)
T.eq("HA Media Apps is asked to refresh its Media Player status once it is wired in", statusAsked, { switchDriver })
T.truthy("the player now feeds HA Media Apps", switch)
T.eq("the display now takes HA Media Apps' output", C4:GetBoundProviderDevice(TV, 3000), switch)
T.eq("a player feeding a display leaves the room's endpoint alone", C4:GetBoundProviderDevice(C4:RoomGetId(), 1), 0)
local files = setupApps.connected(switch)
T.truthy("a copy of Max is on an App input", files["um_hbo_max.c4z"])
T.truthy("a copy of Netflix is on an App input", files["um_netflix.c4z"])
local copies = {}
for _, file in ipairs({ "um_hbo_max.c4z", "um_netflix.c4z" }) do
  local id = appDriver(file)
  local row = C4:GetDevices({ DeviceIds = tostring(id) })[id] or {}
  copies[#copies + 1] = { row.deviceName, row.roomId }
end
T.eq("the copies are in the player's room, named by their app", copies, {
  { "Max", C4:RoomGetId() },
  { "Netflix", C4:RoomGetId() },
})
T.eq("the TV keeps its own Netflix", C4:GetBoundProviderDevice(LG_TV, 3101), projectApp(1) + 1)
local connectedApps = {}
for _, proxy in pairs(files) do
  connectedApps[#connectedApps + 1] = C4:GetBoundProviderDevice(proxy, 5001)
end
table.sort(connectedApps)
table.sort(appStatusAsked)
T.eq("each connected app is asked to refresh its Connected Players", appStatusAsked, connectedApps)
T.eq("the result names both apps", replies[#replies], {
  message = "Added Max and Netflix to the room. They appear in its Watch menu.",
})
local view = setupApps.view(player)
T.eq(
  "Device Setup shows them added",
  { view.apps[1].added, view.apps[2].added, view.apps[3].added },
  { true, true, false }
)
T.eq(
  "adding an app already there does nothing",
  addApps(player, { "um_netflix.c4z" }),
  { { message = "The chosen apps are already added." } }
)
for _, case in ipairs({
  { "a file the project doesn't have", "um_fixture.c4z" },
  { "a legacy mini-app", projectMiniApps[8][1] },
  { "a TV maker's app", "lg_lgcontentstore.c4z" },
  { "an app the Apple TV can't open", "um_tunein.c4z" },
}) do
  T.eq(case[1] .. " is refused", addApps(player, { case[2] })[1], { error = "Choose the apps to add." })
end
ShimResetDynamicBindings()

T.section("A player with no display connection is watched on HA Media Apps in its room")
setProject(playerDevices())
replies = addApps(player, { "um_plex.c4z" })
answerRounds(3)
switch = setupApps.switcher()
T.truthy("HA Media Apps was added", switch)
T.eq("it is the room's video endpoint", C4:GetBoundProviderDevice(C4:RoomGetId(), 1), switch)
T.eq("Plex was added", replies[#replies], { message = "Added Plex to the room. It appears in its Watch menu." })
T.section("Apps setup reports what it could not add and stays usable")
ShimResetDynamicBindings()
setProject(playerDevices())
local refusing = {
  entity = player.entity,
  confirmed = player.confirmed,
  helper = player.helper,
  consumer = {
    request = function()
      return deferred.new():reject({ kind = "request_failed" })
    end,
  },
}
replies = addApps(refusing, { "um_netflix.c4z" })
T.eq("an install the Coordinator could not finish is reported", replies[#replies], {
  error = "The Home Assistant Connection could not install the app drivers. Update the suite and try again.",
})
T.eq("nothing was added", ShimPendingAdds(), 0)
refusing.consumer.request = function()
  return deferred.new():reject({ kind = "busy" })
end
replies = addApps(refusing, { "um_netflix.c4z" })
T.eq("an install refused during a driver update says so", replies[#replies], {
  error = "A driver update is being installed. Try adding apps again once it finishes.",
})
-- Director cannot add a driver it does not have.
ShimSetDriverFiles({ "HA.Media.Apps.c4z", "um_netflix.c4z" })
replies = addApps(player, { "um_netflix.c4z", "um_youtube.c4z" })
answerRounds(4)
T.eq("the result names the app that was not added and what to do", replies[#replies], {
  error = "Added Netflix to the room. It appears in its Watch menu. Not added: YouTube. Select Add apps to try again."
    .. " If it still fails, add the Universal Minidriver for YouTube to the room in Composer.",
})
replies = addApps(player, { "um_hulu.c4z", "um_Peacock.c4z", "custom" })
answerRounds(6)
T.eq("the Composer step names only the apps that need a Universal Minidriver", replies[#replies], {
  error = "Not added: Hulu, Peacock and Custom App. Select Add apps to try again."
    .. " If it still fails, add the Universal Minidrivers for Hulu and Peacock to the room in Composer.",
})
replies = addApps(player, { "um_youtube.c4z" })
T.eq(
  "a later add starts, so a failed add left nothing running",
  replies[1],
  { message = "Adding apps…", pending = true }
)
-- Director answers only after the add timed out.
ShimFireTimers()
ShimFireTimers()
T.eq("the add that never answered is reported", replies[#replies], {
  error = "Not added: YouTube. Select Add apps to try again. If it still fails, add the Universal Minidriver for YouTube to the room in Composer.",
})
ShimSetDriverFiles(driverFiles)
local lateAsked = appStatusRequests(ShimAnswerAdds)
T.truthy(
  "a YouTube that arrives late still takes a free App input",
  setupApps.connected(setupApps.switcher())["um_youtube.c4z"]
)
T.eq("the late YouTube is asked to refresh its Connected Players", lateAsked, { appDriver("um_youtube.c4z") })
-- HA Media Apps refuses the new app's connection once.
local bindBeforeRefusal = C4.Bind
function C4:Bind(provider, providerBinding, consumer, consumerBinding, class)
  if class == "RF_MINI_APP" then
    return
  end
  return bindBeforeRefusal(self, provider, providerBinding, consumer, consumerBinding, class)
end
replies = addApps(player, { "um_plex.c4z" })
answerRounds(3)
C4.Bind = bindBeforeRefusal
T.eq("an app that could not be connected is reported", replies[#replies], {
  error = "Not added: Plex. Select Add apps to try again. If it still fails, add the Universal Minidriver for Plex to the room in Composer.",
})
local reusedAsked = appStatusRequests(function()
  replies = addApps(player, { "um_plex.c4z" })
  answerRounds(3)
end)
T.eq("the reused Plex is asked to refresh its Connected Players", reusedAsked, { appDriver("um_plex.c4z") })
-- The Plex copies in this room (room 1); the project's other one is elsewhere.
local plexes = 0
for id in pairs(C4:GetDevicesByC4iName("um_plex.c4z") or {}) do
  local row = C4:GetDevices({ DeviceIds = tostring(id) })[id]
  plexes = plexes + (row and tonumber(row.roomId) == 1 and 1 or 0)
end
T.eq("the next add connects that Plex instead of adding another", {
  plexes,
  setupApps.connected(setupApps.switcher())["um_plex.c4z"] ~= nil,
  replies[#replies].message,
}, { 1, true, "Connected Plex, already in the room. It appears in its Watch menu." })

T.section("Apps setup says when every App input on HA Media Apps is in use")
do
  local switch, filled = setupApps.switcher(), select(2, setupApps.apps(setupApps.switcher()))
  for _, input in ipairs(filled) do
    C4:Bind(9000 + input, 3101, switch, input, "RF_MINI_APP")
  end
  T.eq("every App input is taken", select(2, setupApps.apps(switch)), {})
  T.eq("the result says so and how to free one", addApps(player, { "um_hulu.c4z" }), {
    { message = "Adding apps…", pending = true },
    {
      error = "Not added: Hulu. All 25 App inputs on HA Media Apps are in use."
        .. " Disconnect an app you don't need from one in Composer, then select Add apps again.",
    },
  })
  for _, input in ipairs(filled) do
    C4:Unbind(switch, input)
  end
end

T.section("Choosing another player while apps are added stops the add")
do
  local before = {}
  for id in pairs(C4:GetDevicesByC4iName("HA.App.Custom.c4z") or {}) do
    before[id] = true
  end
  local switching
  switching = {
    entity = player.entity,
    confirmed = player.confirmed,
    helper = player.helper,
    consumer = {
      request = function()
        -- The installer picks another player while the drivers install.
        switching.entity = "media_player.other"
        return deferred.new():resolve({ status = "installed" })
      end,
    },
  }
  replies = addApps(switching, { "custom" })
  answerRounds(3)
  T.eq("the add stops and says why", replies[#replies], {
    error = "The media player was changed while its apps were being added. Add the apps again.",
  })
  local added = 0
  for id in pairs(C4:GetDevicesByC4iName("HA.App.Custom.c4z") or {}) do
    added = added + (before[id] and 0 or 1)
  end
  T.eq("no app is added for the player that was left", added, 0)
  T.eq("a later add starts, so the stopped add left nothing running", addApps(player, { "custom" })[1], {
    message = "Adding apps…",
    pending = true,
  })
  answerRounds(3)
end

T.section("A player chosen while Director adds an app leaves that app unbound")
do
  local switching = {
    entity = player.entity,
    confirmed = player.confirmed,
    helper = player.helper,
    consumer = {
      request = function()
        return deferred.new():resolve({ status = "installed" })
      end,
    },
  }
  replies = addApps(switching, { "um_Peacock.c4z" })
  -- The installer picks another player before Director answers the add.
  switching.entity = "media_player.other"
  answerRounds(3)
  T.eq("the add stops and says why", replies[#replies], {
    error = "The media player was changed while its apps were being added. Add the apps again.",
  })
  local added = 0
  for id in pairs(C4:GetDevicesByC4iName("um_Peacock.c4z") or {}) do
    if (C4:GetDevices({ DeviceIds = tostring(id) })[id] or {}).roomId ~= OTHER_ROOM then
      local proxy = require("ha.media-topology").proxyOf(id) or id
      added = added + 1
      T.eq(
        "the app added for the player that was left is not bound",
        next(C4:GetBoundConsumerDevices(proxy, setupApps.APP_OUTPUT) or {}),
        nil
      )
    end
  end
  T.eq("Director added the app before the player changed", added, 1)
end

T.section("A display that refuses HA Media Apps gets every moved connection back")
ShimResetDynamicBindings()
local TV2 = 502
setProject(playerDevices({
  [TV] = { deviceName = "Fixture TV", driverFileName = "tv.c4i", roomId = 1 },
  [TV2] = { deviceName = "Fixture Projector", driverFileName = "tv.c4i", roomId = 1 },
}))
-- The TV is bound first, so it has moved by the time the projector refuses.
C4:Bind(ME_PROXY, 2001, TV, 3000, "HDMI")
C4:Bind(ME_PROXY, 2001, TV2, 3000, "HDMI")
local savedBind = C4.Bind
function C4:Bind(provider, providerBinding, consumer, ...)
  -- The projector takes only the player's output.
  if consumer == TV2 and provider ~= ME_PROXY then
    return
  end
  return savedBind(self, provider, providerBinding, consumer, ...)
end
replies = addApps(player, { "um_netflix.c4z" })
for _ = 1, 2 do
  ShimAnswerAdds()
  ShimFireTimers()
end
C4.Bind = savedBind
T.eq("the add is reported as failed", replies[#replies], {
  error = "HA Media Apps could not be added. Check the project in Composer and try again.",
})
T.eq(
  "both displays take the player's output again",
  { C4:GetBoundProviderDevice(TV, 3000), C4:GetBoundProviderDevice(TV2, 3000) },
  { ME_PROXY, ME_PROXY }
)
local feeds = {}
for id in pairs(C4:GetBoundConsumerDevices(ME_PROXY, 2001) or {}) do
  feeds[#feeds + 1] = tonumber(id)
end
table.sort(feeds)
T.eq("and the player feeds only the displays, not HA Media Apps", feeds, { TV, TV2 })

T.section("HA Media Apps refusing the player's output gives the displays their connection back")
ShimResetDynamicBindings()
wireProject()
C4:Bind(ME_PROXY, 2001, TV, 3000, "HDMI")
function C4:Bind(provider, providerBinding, consumer, ...)
  -- HA Media Apps' input refuses the player.
  if provider == ME_PROXY and consumer ~= TV and consumer ~= TV2 then
    return
  end
  return savedBind(self, provider, providerBinding, consumer, ...)
end
replies = addApps(player, { "um_netflix.c4z" })
for _ = 1, 2 do
  ShimAnswerAdds()
  ShimFireTimers()
end
C4.Bind = savedBind
T.eq("the add is reported as failed", replies[#replies], {
  error = "HA Media Apps could not be added. Check the project in Composer and try again.",
})
T.eq("the display takes the player's output again", C4:GetBoundProviderDevice(TV, 3000), ME_PROXY)
local switchers = 0
for _ in pairs(C4:GetDevicesByC4iName(packages.switcher) or {}) do
  switchers = switchers + 1
end
T.eq("a second attempt reuses the unconnected HA Media Apps instead of adding another", switchers, 1)

T.section("A player with no display and no free room endpoint is not added")
ShimResetDynamicBindings()
setProject(playerDevices({
  [TV] = { deviceName = "Fixture TV", driverFileName = "tv.c4i", roomId = 1 },
}))
C4:Bind(TV, 7000, C4:RoomGetId(), 1, "VIDEO_SELECTION")
C4:Bind(TV, 7000, C4:RoomGetId(), 1000, "VIDEO_SELECTION")
replies = addApps(player, { "um_netflix.c4z" })
for _ = 1, 2 do
  ShimAnswerAdds()
  ShimFireTimers()
end
T.eq("the installer is told how to give the apps a way into the room", replies[#replies], {
  error = "Connect the media player's video output to the room's display in Composer, then add the apps again.",
})

T.section("Audio refusing HA Media Apps gives the video connection back too")
ShimResetDynamicBindings()
local AMP = 503
setProject(playerDevices({
  [TV] = { deviceName = "Fixture TV", driverFileName = "tv.c4i", roomId = 1 },
  [AMP] = { deviceName = "Fixture Receiver", driverFileName = "receiver.c4i", roomId = 1 },
}))
C4:Bind(ME_PROXY, 2001, TV, 3000, "HDMI")
-- Wired optical, which the receiver keeps when it gets the player back.
C4:Bind(ME_PROXY, 4001, AMP, 4000, "DIGITAL_OPTICAL")
function C4:Bind(provider, providerBinding, consumer, ...)
  -- The receiver takes only the player's audio.
  if consumer == AMP and provider ~= ME_PROXY then
    return
  end
  return savedBind(self, provider, providerBinding, consumer, ...)
end
replies = addApps(player, { "um_netflix.c4z" })
for _ = 1, 2 do
  ShimAnswerAdds()
  ShimFireTimers()
end
C4.Bind = savedBind
T.eq("the add is reported as failed", replies[#replies], {
  error = "HA Media Apps could not be added. Check the project in Composer and try again.",
})
T.eq(
  "the display and the receiver take the player's outputs again",
  { C4:GetBoundProviderDevice(TV, 3000), C4:GetBoundProviderDevice(AMP, 4000) },
  { ME_PROXY, ME_PROXY }
)
local receiverClass
for _, c in ipairs(ShimConnections()) do
  if c.consumer == AMP and c.consumerBinding == 4000 then
    receiverClass = c.class
  end
end
T.eq("the receiver is connected with optical again, not stereo", receiverClass, "DIGITAL_OPTICAL")
local videoFeeds = {}
for id in pairs(C4:GetBoundConsumerDevices(ME_PROXY, 2001) or {}) do
  videoFeeds[#videoFeeds + 1] = tonumber(id)
end
T.eq("and the player's video feeds only the display", videoFeeds, { TV })

T.section("Apps setup connects a free mini-app in the room, copies one the room's TV uses, and adds the Custom App")
do
  ShimResetDynamicBindings()
  ShimSetDevices(playerDevices())
  local empty = {}
  for _, app in ipairs(setupApps.view(player).apps) do
    empty[#empty + 1] = app.key
  end
  T.eq("a project with no mini-apps offers only the Custom App", empty, { "custom" })
  local HULU, NETFLIX, ROOM_TV = 760, 762, 650
  local devices = playerDevices({
    [TV] = { deviceName = "Fixture TV", driverFileName = "tv.c4i", roomId = 1 },
    [ROOM_TV] = { deviceName = "Den TV", driverFileName = "lg_tv.c4z", roomId = 1 },
  })
  umDevice(devices, HULU, "um_hulu.c4z", "Hulu", 1, { APP_NAME = "Hulu" })
  umDevice(devices, NETFLIX, "um_netflix.c4z", "Netflix", 1, { APP_NAME = "Netflix" })
  setProject(devices)
  C4:Bind(HULU, 5001, HULU + 1, 5001, "PROXY")
  C4:Bind(NETFLIX, 5001, NETFLIX + 1, 5001, "PROXY")
  C4:Bind(NETFLIX + 1, 3101, ROOM_TV, 3101, "RF_MINI_APP")
  C4:Bind(ME_PROXY, 2001, TV, 3000, "HDMI")
  installs = {}
  replies = addApps(player, { "um_hulu.c4z", "um_netflix.c4z", "custom" })
  T.eq("the Coordinator is asked for HA Media Apps and the Custom App only", installs, {
    { "install_apps", "media_player.fixture", { "HA.Media.Apps.c4z", "HA.App.Custom.c4z" } },
  })
  answerRounds(4)
  local connected = setupApps.connected(setupApps.switcher())
  T.eq("the room's free Hulu is connected as it is", connected["um_hulu.c4z"], HULU + 1)
  T.truthy("Netflix is a new copy", connected["um_netflix.c4z"] and connected["um_netflix.c4z"] ~= NETFLIX + 1)
  T.eq("the room's TV keeps its own Netflix", C4:GetBoundProviderDevice(ROOM_TV, 3101), NETFLIX + 1)
  T.truthy("the Custom App is added and connected", connected["HA.App.Custom.c4z"])
  T.eq("the result says what was added and what was connected", replies[#replies], {
    message = "Added Netflix and Custom App to the room and connected Hulu, already in it. They appear in its Watch menu."
      .. " Set App Name in the Custom App's Properties in Composer.",
  })
  local tunein = {
    entity = player.entity,
    helper = player.helper,
    consumer = player.consumer,
    confirmed = function()
      return { sources = { TuneIn = true } }
    end,
  }
  local listedKeys = {}
  for _, app in ipairs(setupApps.view(tunein).apps) do
    listedKeys[app.key] = true
  end
  T.truthy("a mini-app the catalog doesn't know is offered when Home Assistant lists it", listedKeys["um_tunein.c4z"])
  -- HA Media Apps connects a copy added to its room itself, and may do so
  -- before Device Setup gets to it: here, just as Device Setup checks.
  local switch = setupApps.switcher()
  local savedAppOn, raced = rawget(setupApps, "appOn"), 0
  function setupApps.appOn(proxy, on)
    for id, row in pairs(C4:GetDevices({ C4iNames = "um_plex.c4z" }, "1") or {}) do
      local copy = row and setupApps.proxyOf(id)
      if copy and next(C4:GetBoundConsumerDevices(copy, 3101) or {}) == nil then
        C4:Bind(copy, 3101, switch, select(2, setupApps.apps(switch))[1], "RF_MINI_APP")
        raced = raced + 1
      end
    end
    return require("ha.media-topology").appOn(proxy, on)
  end
  replies = addApps(player, { "um_plex.c4z" })
  answerRounds(2)
  setupApps.appOn = savedAppOn
  T.eq("the race happened", raced, 1)
  local inputs = 0
  for _, app in ipairs((setupApps.apps(switch))) do
    if setupApps.fileOf(C4:GetBoundProviderDevice(app, 5001)) == "um_plex.c4z" then
      inputs = inputs + 1
    end
  end
  T.eq("a copy HA Media Apps connected first is on one App input", inputs, 1)
  T.eq("and counts as added", replies[#replies], {
    message = "Added Plex to the room. It appears in its Watch menu.",
  })
end
C4.GetBindingsByDevice = savedBindings
ShimResetDevices()
ShimResetBindings()

T.section("HA Media Apps connects a mini-app an installer adds to its room")
do
  -- This driver is HA Media Apps in room 1, its App inputs on its proxy.
  local ROOM, ELSEWHERE = 1, 2
  local appInputs = {}
  for input = 3101, 3125 do
    appInputs[#appInputs + 1] = { id = input, type = 5, provider = false, name = "App", class = "RF_MINI_APP" }
  end
  local devices = {
    [ME] = {
      deviceName = "Den Apps",
      driverFileName = "HA.Media.Apps.c4z",
      roomId = ROOM,
      proxies = { [ME_PROXY] = true },
    },
    [ME_PROXY] = { deviceName = "Den Apps", driverFileName = "avswitch.c4i", roomId = ROOM },
  }
  local function reset()
    ShimResetDynamicBindings()
    for id in pairs(devices) do
      if id ~= ME and id ~= ME_PROXY then
        devices[id] = nil
      end
    end
    ShimSetDevices(devices)
    ShimSetDeviceBindings(ME_PROXY, appInputs)
    Properties["Added App"] = ""
  end
  ShimSetRoom(ROOM)
  Properties["Added App"] = ""
  local shimUpdateProperty = C4.UpdateProperty
  function C4:UpdateProperty(name, value)
    Properties[name] = value
  end
  -- A Universal Minidriver as Director adds it: the driver, then its proxy,
  -- whose App output the driver adds as it starts.
  local function addDriver(id, name, room, file)
    umDevice(devices, id, file or "um_hulu.c4z", name, room)
    ShimSetDevices(devices)
    ShimSetDeviceBindings(
      id + 1,
      { { id = 5001, type = 2, provider = false, name = "MEDIA_PLAYER", class = "MEDIA_PLAYER" } }
    )
    C4:Bind(id, 5001, id + 1, 5001, "MEDIA_PLAYER")
  end
  local function addOutput(proxy)
    ShimSetDeviceBindings(proxy, {
      { id = 3101, type = 5, provider = true, name = "Hulu", class = "RF_MINI_APP" },
      { id = 5001, type = 2, provider = false, name = "MEDIA_PLAYER", class = "MEDIA_PLAYER" },
    })
  end
  -- A system event as Director sends it: numbers as ulong parameters, the
  -- rest as strings.
  local function soapEvent(name, params)
    local names, body = {}, {}
    for key in pairs(params) do
      names[#names + 1] = key
    end
    table.sort(names)
    for _, key in ipairs(names) do
      local value = params[key]
      body[#body + 1] = ('<param name="%s" type="%s">%s</param>'):format(
        key,
        type(value) == "number" and "ulong" or "string",
        tostring(value)
      )
    end
    OnSystemEvent(('<c4soap async="1" name="%s" result="0">%s</c4soap>'):format(name, table.concat(body)))
  end
  local function itemAdded(id, parent, itemType, room)
    soapEvent("OnItemAdded", { iditem = id, idparent = parent, itemtype = itemType, idroom = room })
  end
  local function variableAdded(device, name)
    soapEvent("OnVariableAdded", { iddevice = device, idvariable = 1001, name = name, type = 1, value = "" })
  end
  -- Adds a Universal Minidriver in the order a Control4 controller reports it.
  local function add(id, name, room)
    addDriver(id, name, room)
    itemAdded(id, room, 6, room)
    itemAdded(id + 1, id, 7, room)
    addOutput(id + 1)
    variableAdded(id + 1, "POWER_STATE")
    variableAdded(id, "APP_NAME")
  end

  T.eq("HA Media Apps listens for added items", ShimSystemEvents()[C4SystemEvents.OnItemAdded], 0)
  T.eq("and for added variables", ShimSystemEvents()[C4SystemEvents.OnVariableAdded], 0)
  T.eq("and for added connections", ShimSystemEvents()[C4SystemEvents.OnBindingAdded], 0)

  reset()
  addDriver(800, "Hulu", ROOM)
  itemAdded(800, ROOM, 6, ROOM)
  itemAdded(801, 800, 7, ROOM)
  T.eq("a new proxy without its App output yet waits", C4:GetBoundProviderDevice(ME_PROXY, 3101), 0)
  addOutput(801)
  variableAdded(801, "POWER_STATE")
  T.eq("another variable doesn't connect it", C4:GetBoundProviderDevice(ME_PROXY, 3101), 0)
  variableAdded(800, "APP_NAME")
  T.eq(
    "its APP_NAME, added once its App output exists, connects it to the first free App input",
    C4:GetBoundProviderDevice(ME_PROXY, 3101),
    801
  )
  T.eq(
    "the status names the driver as Composer shows it, and the input",
    Properties["Added App"],
    "Hulu is connected to App 1."
  )
  variableAdded(800, "APP_NAME")
  local inputs = 0
  for _, proxy in ipairs((topology.apps(ME_PROXY))) do
    inputs = inputs + (proxy == 801 and 1 or 0)
  end
  T.eq("it is connected once", inputs, 1)

  addDriver(804, "Custom App", ROOM, "HA.App.Custom.c4z")
  addOutput(805)
  itemAdded(804, ROOM, 6, ROOM)
  itemAdded(805, 804, 7, ROOM)
  T.eq(
    "a mini-app whose App output exists when its proxy is added connects at once",
    C4:GetBoundProviderDevice(ME_PROXY, 3102),
    805
  )

  reset()
  ShimSetDevices(umDevice(devices, 810, "um_hulu.c4z", "Hulu", ROOM))
  addOutput(811)
  C4:Bind(810, 5001, 811, 5001, "MEDIA_PLAYER")
  variableAdded(810, "APP_NAME")
  T.eq("a mini-app already in the project is left as it is", C4:GetBoundProviderDevice(ME_PROXY, 3101), 0)
  T.eq("and nothing is said about it", Properties["Added App"], "")

  add(820, "Hulu", ELSEWHERE)
  T.eq("a mini-app added to another room is left alone", C4:GetBoundProviderDevice(ME_PROXY, 3101), 0)
  T.eq("without a status", Properties["Added App"], "")

  addDriver(830, "Den Player", ROOM, "apple_tv.c4z")
  itemAdded(830, ROOM, 6, ROOM)
  itemAdded(831, 830, 7, ROOM)
  variableAdded(830, "APP_NAME")
  T.eq("a media player with no App output is not a mini-app", C4:GetBoundProviderDevice(ME_PROXY, 3101), 0)
  T.eq("and is not mentioned", Properties["Added App"], "")

  addDriver(840, "Hulu", ROOM)
  itemAdded(840, ROOM, 6, ROOM)
  itemAdded(841, 840, 7, ROOM)
  addOutput(841)
  C4:Bind(841, 3101, 650, 3101, "RF_MINI_APP")
  variableAdded(840, "APP_NAME")
  T.eq("a mini-app the installer already connected keeps its connection", C4:GetBoundProviderDevice(650, 3101), 841)
  T.eq("and is not also connected here", C4:GetBoundProviderDevice(ME_PROXY, 3101), 0)

  reset()
  devices[650] = { deviceName = "Den TV", driverFileName = "lg_tv.c4z", roomId = ROOM }
  ShimSetDevices(devices)
  ShimSetDeviceBindings(650, { { id = 3101, type = 5, provider = false, name = "App", class = "RF_MINI_APP" } })
  add(850, "Hulu 2", ROOM)
  T.eq(
    "with another device in the room taking apps, the installer chooses",
    C4:GetBoundProviderDevice(ME_PROXY, 3101),
    0
  )
  T.eq(
    "the status names the mini-app and the other device",
    Properties["Added App"],
    "Hulu 2 is not connected: Den TV in this room also has App inputs. Connect it in Composer."
  )
  local function bindingAdded(provider, consumer, input)
    soapEvent("OnBindingAdded", {
      iddeviceprovider = provider,
      idbindingprovider = 3101,
      iddeviceconsumer = consumer,
      idbindingconsumer = input,
      classname = "RF_MINI_APP",
    })
  end
  C4:Bind(851, 3101, ME_PROXY, 3104, "RF_MINI_APP")
  bindingAdded(851, ME_PROXY, 3104)
  T.eq(
    "once Device Setup connects it here, the status says so",
    Properties["Added App"],
    "Hulu 2 is connected to App 4."
  )
  add(880, "Max", ROOM)
  C4:Bind(881, 3101, 650, 3101, "RF_MINI_APP")
  bindingAdded(881, 650, 3101)
  T.eq(
    "once the installer connects it to the other device in Composer, the status names that device",
    Properties["Added App"],
    "Max is connected to Den TV."
  )
  add(890, "Peacock", ROOM)
  bindingAdded(851, 650, 3101)
  T.eq(
    "another app's connection leaves the status as it is",
    Properties["Added App"],
    "Peacock is not connected: Den TV in this room also has App inputs. Connect it in Composer."
  )
  C4:Bind(891, 3101, ME_PROXY, 3105, "RF_MINI_APP")
  ShimPersistLand()
  OnDriverLateInit()
  T.eq(
    "an app connected while the driver was restarting is reported once it starts",
    Properties["Added App"],
    "Peacock is connected to App 5."
  )

  -- A legacy player's Virtual Switcher, whose App inputs take only the legacy
  -- mini-apps' class: while it is in the room, a Universal Minidriver the
  -- installer adds for its migration is left for the migration to connect.
  reset()
  devices[659] = {
    deviceName = "Den Apple TV",
    driverFileName = require("ha.legacy-identity").file("media_player_appletv"),
    roomId = ROOM,
    proxies = { [660] = true },
  }
  devices[660] = { deviceName = "Den Apple TV Virtual Switcher", driverFileName = "avswitch.c4i", roomId = ROOM }
  ShimSetDevices(devices)
  C4:Bind(659, 5003, 660, 5001, "AVSWITCH")
  ShimSetDeviceBindings(
    660,
    { { id = 3201, type = 5, provider = false, name = "Mini App 1", class = "RF_HOMEASSISTANT_APP" } }
  )
  add(855, "Netflix", ROOM)
  T.eq(
    "with a legacy Virtual Switcher in the room, an added mini-app is left unconnected",
    C4:GetBoundProviderDevice(ME_PROXY, 3101),
    0
  )
  T.eq(
    "and the status says to remove or migrate the old driver",
    Properties["Added App"],
    "Netflix is not connected: the old Den Apple TV Virtual Switcher in this room also has App inputs."
      .. " Remove the old Den Apple TV Virtual Switcher in Composer, then connect Netflix, or migrate it in Quick Setup."
  )

  reset()
  for input = 3101, 3125 do
    C4:Bind(900 + input - 3100, 3101, ME_PROXY, input, "RF_MINI_APP")
  end
  add(860, "Hulu", ROOM)
  T.eq("with every App input taken, it stays unconnected", next(C4:GetBoundConsumerDevices(861, 3101) or {}), nil)
  T.eq("and the status says why", Properties["Added App"], "Hulu is not connected: all 25 App inputs are in use.")

  reset()
  local bind = C4.Bind
  function C4:Bind(provider, binding, ...)
    if provider ~= 871 then
      return bind(self, provider, binding, ...)
    end
  end
  add(870, "Hulu", ROOM)
  C4.Bind = bind
  T.eq(
    "a connection Director refuses is reported",
    Properties["Added App"],
    "Hulu is not connected: Director did not connect it. Connect it in Composer."
  )
  C4.UpdateProperty = shimUpdateProperty
end
ShimResetDevices()
ShimResetBindings()
ShimSetRoom(nil)

T.section("HA Media Apps passes through every class the player's outputs offer")
do
  local root = debug.getinfo(1, "S").source:sub(2):match("^(.*)test/[^/]+$") or "../"
  local function classes(file, id)
    local handle = assert(io.open(root .. "drivers/" .. file .. "/driver.xml"))
    local xml = handle:read("*a")
    handle:close()
    local connection = assert(xml:match("<id>" .. id .. "</id>(.-)</connection>"), file .. " " .. id)
    local set = {}
    for name in connection:gmatch("<classname>(.-)</classname>") do
      set[name] = true
    end
    return set
  end
  local topology = require("ha.media-topology")
  local function sorted(set)
    local list = {}
    for name in pairs(set) do
      list[#list + 1] = name
    end
    table.sort(list)
    return list
  end
  for _, wiring in ipairs({
    { topology.PLAYER_VIDEO, topology.VIDEO_IN, topology.SWITCH_VIDEO, topology.VIDEO_CLASSES },
    { topology.PLAYER_AUDIO, topology.AUDIO_IN, topology.SWITCH_AUDIO, topology.AUDIO_CLASSES },
  }) do
    local expected = {}
    for _, name in ipairs(wiring[4]) do
      expected[name] = true
    end
    expected = sorted(expected)
    T.eq(
      ("the player's %d offers the classes setup moves"):format(wiring[1]),
      sorted(classes("media-player", wiring[1])),
      expected
    )
    for _, id in ipairs({ wiring[2], wiring[3] }) do
      T.eq(("HA Media Apps %d offers the same classes"):format(id), sorted(classes("media-apps", id)), expected)
    end
  end
end

T.section("Every button action and auto-off delay in driver.xml has a meaning in the driver")
do
  local launch, rooms = require("ha.media-launch"), require("ha.media-rooms")
  local root = debug.getinfo(1, "S").source:sub(2):match("^(.*)test/[^/]+$") or "../"
  local handle = assert(io.open(root .. "drivers/media-player/driver.xml"))
  local xml = handle:read("*a")
  handle:close()
  local function items(name)
    local property = assert(xml:match("<name>" .. name:gsub("%p", "%%%0") .. "</name>(.-)</property>"), name)
    local list = {}
    for item in property:gmatch("<item>(.-)</item>") do
      list[#list + 1] = item
    end
    return list
  end
  local names = { "Room Off" }
  for _, name in pairs(launch.buttons) do
    names[#names + 1] = name
  end
  -- The legacy Android TV player's keys that Apple TV's remote has no command for.
  local androidOnly = {
    Info = true,
    Guide = true,
    Volume_Mute = true,
    Mute = true,
    Media_Record = true,
    Prog_Red = true,
    Prog_Green = true,
    Prog_Yellow = true,
    Prog_Blue = true,
  }
  for _, name in ipairs(names) do
    for _, item in ipairs(items(name)) do
      if launch.services[item] then
        T.truthy(
          name .. ": " .. item .. " acts on the player",
          require("ha.media-features").bits[launch.services[item]]
        )
      elseif item ~= "Do Nothing" then
        T.eq(
          name .. ": " .. item .. " sends a key on " .. (androidOnly[item] and "Android TV" or "both platforms"),
          { launch.actions.android_tv[item] ~= nil, launch.actions.apple_tv[item] ~= nil },
          { true, not androidOnly[item] }
        )
      end
    end
  end
  for _, item in ipairs(items("Delay For Auto Off")) do
    if item ~= "Disabled" then
      T.truthy("Delay For Auto Off: " .. item .. " has a delay", rooms.delays[item])
    end
  end
end

T.finish()
