-- Reviewed connection moves can land on the replacement's proxy as well as the driver.
local T = require("testlib")
local relays = require("ha.migration-relays")
local fixtures = require("ha_fixtures")

local original, replacement, proxy, keypad, blind = 85, 61, 62, 90, 63
-- An original's Virtual Switcher proxy, a media app on it, and HA Media Apps.
local switcher, app, apps = 86, 95, 64
-- consumer device and port -> { provider device, provider port }
local links = { [keypad .. ".1"] = { original, 200 }, [keypad .. ".2"] = { original, 1 } }
local ports = {
  [original] = { [200] = "BUTTON_LINK", [1] = "RELAY" },
  [replacement] = { [999] = "SKIALPINE_HA_SUITE_V1", [4] = "RELAY", [5001] = "BLIND" },
  [proxy] = { [300] = "BUTTON_LINK" },
  [blind] = { [999] = "HA_DEVICE", [5001] = "BLIND" },
  [switcher] = { [3201] = "RF_HOMEASSISTANT_APP" },
  [apps] = { [999] = "SKIALPINE_HA_SUITE_V1", [3101] = "RF_HOMEASSISTANT_APP" },
}
-- Each replacement's Coordinator input; every other port is an output, except
-- the App inputs a media app connects to.
local inputs = { [replacement] = 999, [blind] = 999 }
local appInputs = { [switcher] = { [3201] = true }, [apps] = { [3101] = true } }
-- What a move says when a reviewed connection has no matching port on the replacement.
local portRefused = { error = "A replacement connection port could not be verified." }

function C4:GetProxyDevicesById(id)
  return id == replacement and proxy or nil
end

function C4:GetBoundProviderDevice(device, port)
  local link = links[device .. "." .. port]
  return link and link[1] or 0
end

function C4:Unbind(device, port)
  links[device .. "." .. port] = nil
end

function Bind(provider, port, device, input)
  links[device .. "." .. input] = { provider, port }
end

-- Each consumer's inputs, by class: the keypad's, and later a TV's and a room's.
local consumerInputs = { [keypad] = { [1] = "BUTTON_LINK", [2] = "RELAY" } }

-- The suite's GetDeviceBindings filters these by provider and class as on a controller.
fixtures.deviceBindings(function(device)
  local rows = {}
  if consumerInputs[device] then
    for input, class in pairs(consumerInputs[device]) do
      local link = links[device .. "." .. input]
      rows[input] = {
        class = class,
        provider = false,
        isbound = link ~= nil,
        boundprovider = link and { bound = { deviceid = link[1], bindingid = link[2] } } or nil,
      }
    end
    return rows
  end
  for port, class in pairs(ports[device] or {}) do
    local consumers = {}
    for key, link in pairs(links) do
      if link[1] == device and link[2] == port then
        local id, input = key:match("^(%d+)%.(%d+)$")
        consumers[#consumers + 1] = { deviceid = tonumber(id), bindingid = tonumber(input) }
      end
    end
    local consumer = port == inputs[device] or (appInputs[device] and appInputs[device][port])
    local link = consumer and links[device .. "." .. port]
    rows[port] = {
      class = class,
      provider = not consumer,
      boundconsumers = consumers,
      isbound = link ~= nil,
      boundprovider = link and { bound = { deviceid = link[1], bindingid = link[2] } } or nil,
    }
  end
  return rows
end)

local plan = {
  source = { id = original, family = "garage", edges = {} },
  mappedConnections = {
    { from = 200, to = 300, device = keypad, port = 1, class = "BUTTON_LINK", proxy = true },
    { from = 1, to = 4, device = keypad, port = 2, class = "RELAY" },
  },
}
local function save() end

T.section("A keypad link moves to the replacement proxy and the relay to the driver")
T.eq("the proxy role resolves to the replacement's proxy", relays.target({ proxy = true }, replacement), proxy)
T.eq("an ordinary role stays on the replacement driver", relays.target({}, replacement), replacement)
T.eq("both destination ports verify before the move", relays.destinationIssue(plan, replacement, false), nil)
T.eq("the move completes", relays.move(plan, replacement, false, save), {})
T.eq("the keypad now drives the proxy's Open link", links[keypad .. ".1"], { proxy, 300 })
T.eq("the relay now drives the garage relay", links[keypad .. ".2"], { replacement, 4 })
T.truthy("the transfer verifies against the proxy", relays.transferred(plan, replacement))

T.section("Undo returns both links to the original driver")
T.eq("the undo completes", relays.move(plan, replacement, true, save), {})
T.eq("the keypad returns to the original's link", links[keypad .. ".1"], { original, 200 })
T.eq("the relay returns to the original's relay", links[keypad .. ".2"], { original, 1 })

T.section("An unreviewed link already on the proxy's port blocks the move")
links["91.1"] = { proxy, 300 }
T.eq(
  "another keypad on the proxy's Open link must be reviewed first",
  relays.destinationIssue(plan, replacement, false),
  "Review the extra connections on the replacement in Composer, then recheck migration."
)
links["91.1"] = nil

T.section("A Blinds replacement verifies on the input it keeps from its predecessor")
T.eq(
  "the retained Coordinator input is the one checked",
  relays.destinationIssue(
    { source = { id = original, family = "blinds", edges = {} }, mappedConnections = {} },
    blind,
    false
  ),
  nil
)

T.section("A port whose class differs from the reviewed connection's is refused")
T.eq(
  "the relay cannot land on a port that only declares another class",
  relays.move({
    source = plan.source,
    mappedConnections = { { from = 1, to = 4, device = keypad, port = 2, class = "CONTACT_SENSOR" } },
  }, replacement, false, save),
  portRefused
)
T.eq("the relay keeps its original link", links[keypad .. ".2"], { original, 1 })

T.section("A connection on one of the original's proxies moves from that proxy and back")
inputs[apps] = 999
links[switcher .. ".3201"] = { app, 3101 }
local onProxy = {
  source = { id = original, family = "garage", edges = {}, proxies = { { id = switcher, file = "avswitch.c4i" } } },
  mappedConnections = {
    {
      from = 3201,
      to = 3101,
      device = app,
      port = 3101,
      class = "RF_HOMEASSISTANT_APP",
      input = true,
      owner = switcher,
    },
  },
}
T.truthy("the original's proxy counts as part of the original", relays.member(onProxy.source, switcher))
T.eq("the app link moves off the original's proxy", relays.move(onProxy, apps, false, save), {})
T.eq("the app now feeds the replacement's App input", links[apps .. ".3101"], { app, 3101 })
T.eq("the original's proxy input is left free", links[switcher .. ".3201"], nil)
T.truthy("a restore check finds the moved link on the replacement", relays.canRestore(onProxy, apps, { edges = {} }))
T.eq("the undo completes", relays.move(onProxy, apps, true, save), {})
T.eq("the app returns to the original proxy's input", links[switcher .. ".3201"], { app, 3101 })
T.eq("the replacement's App input is left free", links[apps .. ".3101"], nil)

T.section("A companion connection lands on the HA Media Apps the replacement feeds")
function C4:GetBoundConsumerDevices(device, port)
  local found = {}
  for key, link in pairs(links) do
    if link[1] == device and link[2] == port then
      found[tonumber(key:match("^(%d+)%."))] = true
    end
  end
  return found
end
links[apps .. ".2100"] = { proxy, 2001 }
local toCompanion = {
  source = onProxy.source,
  mappedConnections = {
    {
      from = 3201,
      to = 3101,
      device = app,
      port = 3101,
      class = "RF_HOMEASSISTANT_APP",
      input = true,
      owner = switcher,
      companion = true,
    },
  },
}
T.eq("the companion role resolves to HA Media Apps", relays.target({ companion = true }, replacement), apps)
T.eq("the app link moves to HA Media Apps", relays.move(toCompanion, replacement, false, save), {})
T.eq("the app now feeds HA Media Apps' App input", links[apps .. ".3101"], { app, 3101 })
T.truthy("the transfer verifies against HA Media Apps", relays.transferred(toCompanion, replacement))
T.eq("the undo completes", relays.move(toCompanion, replacement, true, save), {})
T.eq("the app returns to the original proxy's input", links[switcher .. ".3201"], { app, 3101 })
links[apps .. ".3101"] = { 96, 3101 }
T.eq(
  "another app already on the App input blocks the move",
  relays.move(toCompanion, replacement, false, save),
  { error = "Review the apps connected to HA Media Apps in Composer, then recheck migration." }
)
T.eq("that app keeps its input", links[apps .. ".3101"], { 96, 3101 })
links[apps .. ".3101"] = nil
links[apps .. ".2100"] = nil
T.eq(
  "without the player feeding HA Media Apps, nothing moves",
  relays.move(toCompanion, replacement, false, save),
  portRefused
)
T.eq("the app keeps its original input", links[switcher .. ".3201"], { app, 3101 })

T.section("A room's own player moves its display and room connections to HA Media Apps and the Media Player")
local TV, ROOM = 97, 7
consumerInputs[TV] = { [1013] = "HDMI" }
consumerInputs[ROOM] = { [1] = "VIDEO_SELECTION", [3] = "AUDIO_SELECTION" }
ports[switcher][2000] = "HDMI"
ports[switcher][7000] = { "VIDEO_SELECTION", "AUDIO_SELECTION", "AUDIO_VOLUME" }
ports[apps][2110], ports[apps][7000] = "HDMI", "VIDEO_SELECTION"
ports[proxy][7000] = "AUDIO_SELECTION"
-- The Media Player feeds HA Media Apps; the Virtual Switcher feeds the TV and
-- is the room's video and audio selection.
links[apps .. ".2100"] = { proxy, 2001 }
links[TV .. ".1013"] = { switcher, 2000 }
links[ROOM .. ".1"], links[ROOM .. ".3"] = { switcher, 7000 }, { switcher, 7000 }
local roomPlayer = {
  source = onProxy.source,
  mappedConnections = {
    { from = 2000, to = 2110, device = TV, port = 1013, class = "HDMI", owner = switcher, companion = true },
    { from = 7000, to = 7000, device = ROOM, port = 1, class = "VIDEO_SELECTION", owner = switcher, companion = true },
    { from = 7000, to = 7000, device = ROOM, port = 3, class = "AUDIO_SELECTION", owner = switcher, proxy = true },
  },
}
local function roomLinks()
  return { links[TV .. ".1013"], links[ROOM .. ".1"], links[ROOM .. ".3"] }
end
T.eq("every destination port verifies before the move", relays.destinationIssue(roomPlayer, replacement, false), nil)
T.eq("the move completes", relays.move(roomPlayer, replacement, false, save), {})
T.eq(
  "HA Media Apps feeds the TV and is the room's video; the Media Player is the room's audio",
  roomLinks(),
  { { apps, 2110 }, { apps, 7000 }, { proxy, 7000 } }
)
T.truthy("the transfer verifies", relays.transferred(roomPlayer, replacement))
T.eq("the undo completes", relays.move(roomPlayer, replacement, true, save), {})
T.eq(
  "each returns to the Virtual Switcher",
  roomLinks(),
  { { switcher, 2000 }, { switcher, 7000 }, { switcher, 7000 } }
)
links[apps .. ".2100"] = nil

T.section("A replacement without a proxy cannot receive a proxy link")
function C4:GetProxyDevicesById()
  return nil
end
T.eq("the move refuses before disconnecting anything", relays.move(plan, replacement, false, save), portRefused)
T.eq("the keypad keeps its original link", links[keypad .. ".1"], { original, 200 })

T.finish()
