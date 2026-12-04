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
  "Mini App 1 lands on HA Media Apps' first App input, named as Composer shows it",
  { first.new, first.companion, first.provider, first.name },
  { 3101, true, false, "App 1 on HA Media Apps" }
)
T.eq("Mini App 25 lands on its last App input", last.new, 3125)
local room = assessment.destination(7000, player, SWITCHER)
T.eq(
  "the room output moves only from an Additional Video End-Point, not the room's own Video End-Point",
  { legacyProfile.accepts(room, { port = 1001 }), legacyProfile.accepts(room, { port = 1 }) },
  { true, false }
)
T.eq("the room output lands on HA Media Apps' room output", { room.new, room.companion, room.class }, {
  7000,
  true,
  "VIDEO_SELECTION",
})
T.eq(
  "the player's own outputs have no role, so a player that is the room's own stays",
  { assessment.destination(2001, player, OSD), assessment.destination(2000, player, SWITCHER) },
  {}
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
  [PLEX_APP] = { roomId = 3, driverFileName = "HA.App.Plex.c4z" },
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
T.eq(
  "Control4's own player in the room is chosen, not the original or a Media App",
  companion.roomPlayer(source),
  NATIVE
)
devices[420] = { roomId = 3, driverFileName = "media_player.c4i" }
devices[421] = { roomId = 3, driverFileName = "roku.c4z" }
protocolOf[420] = 421
T.eq("with two other players, the installer chooses", companion.roomPlayer(source), nil)
devices[420], devices[421], protocolOf[420] = nil, nil, nil
local racked = {
  id = PLAYER,
  room_id = 3,
  name = "Bedroom Apple TV",
  proxies = player.proxies,
  edges = { { owner = SWITCHER, binding = 7000, device = 4, port = 1001 } },
}
T.eq(
  "an original in an equipment room takes the player of the room it selects in",
  companion.roomPlayer(racked),
  OTHER_ROOM
)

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
function C4:SendToDevice(device, command, params)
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
companion.prepare(source, REPLACEMENT_PROXY):next(function(proxy)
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
companion.prepare(source, REPLACEMENT_PROXY)
T.eq("a companion already set up is left as it is", sent, {})
companion.refresh(REPLACEMENT_PROXY)
T.eq(
  "after naming it is asked to show the Media Player's new name",
  sent,
  { { COMPANION_DRIVER, "HA_MEDIA_APPS_STATUS" } }
)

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
prepared = nil
companion.prepare(source, REPLACEMENT_PROXY):next(function(proxy)
  prepared = proxy
end)
T.eq("the idle one is connected", prepared, COMPANION)
T.eq("the replacement now feeds its video and audio inputs", {
  links[COMPANION .. ".2100"],
  links[COMPANION .. ".4100"],
}, { { REPLACEMENT_PROXY, 2001 }, { REPLACEMENT_PROXY, 4001 } })

T.finish()
