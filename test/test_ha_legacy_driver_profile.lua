local T = require("testlib")
local assessment = require("ha.migration-assessment")
local project = require("ha.commissioning-project")
local Upgrade = require("ha.migration")

local filename = require("ha.legacy-identity").file("light")
local room = {
  roomId = 7,
  roomName = "Hall",
  deviceName = "Legacy lamp",
  driverFileName = filename,
  proxies = { [81] = { driverFileName = "light_v2.c4i" } },
}
local metadata = { manufacturer = "Home Assistant", model = "Home Assistant Light ", version = "20261008" }
local properties = {
  ["Device Address Selection"] = "Automatic",
  ["Entity ID Selected"] = "[switch.lamp] Hall lamp",
  ["Entity ID"] = "light.stale_manual",
}
local bindings = {}
for _, id in ipairs({ 5, 81, 82, 83, 86, 87, 88, 91, 92, 93, 5001 }) do
  local class = id == 5 and "HOMEASSISTANT_DEVICES" or id == 5001 and "LIGHT_V2" or "BUTTON_LINK"
  bindings[id] = { bindingclasses = { { class = class } }, provider = id ~= 5 }
end

-- Gateway 45 shares the Light's properties table, as the gateway origin tests read its Port and SSL.
local fixtures = require("ha_fixtures")
fixtures.project({
  [80] = { row = room, metadata = metadata, properties = properties },
  [45] = {
    row = { driverFileName = require("ha.legacy-identity").file("gateway") },
    metadata = {},
    properties = properties,
  },
})
-- The tests below change full binding rows, which the project's
-- { class, provider } bindings cannot express.
fixtures.deviceBindings(function(id)
  return id == 80 and bindings or {}
end)

T.section("Legacy HA sources require their declared protocol and proxy")
local listed = C4:GetDevices({ DeviceIds = "80,81" })
T.truthy("a comma-separated lookup lists the Light and its proxy", listed[80] and listed[81])
T.eq("the review discovers the Light", #assessment.sources(), 1)
local function inspect()
  return assessment.assess(81, { skipPrograms = true })
end
local light = inspect()
T.truthy("matching bindings and proxy are recognized", light.interfaces)
T.eq("automatic selection keeps the switch-as-Light target", { light.family, light.entity }, { "light", "switch.lamp" })
T.eq(
  "the original's unavailable event has no equivalent",
  assessment.programReference({ device = 80, event = 1 }, light).target,
  nil
)
T.eq(
  "an event on the Light's proxy maps to the same event on the replacement's proxy",
  assessment.programReference({ device = 81, event = 1 }, light).target,
  { event = 1, onProxy = true }
)
T.eq(
  "the same event ID on an unrelated device has no mapping",
  assessment.programReference({ device = 99, event = 1 }, light).target,
  nil
)
T.contains(
  "a script on an event without an equivalent keeps the original and says what to do",
  require("ha.migration-programming").programmingBlock(
    { readable = true, attached = { { device = 80, event = 1 } }, incoming = {} },
    light
  ),
  "The original stays in place. Remove its actions in Composer, then refresh the list."
)
local moved = {}
for _, id in ipairs({ 81, 86, 91, 82, 87, 92, 83, 88, 93 }) do
  moved[#moved + 1] = assessment.destination(id, light).new
end
T.eq(
  "Brightness links land on the Light's Off, On and Toggle links; White temperature and Hue links keep their IDs",
  moved,
  { 201, 200, 202, 82, 87, 92, 83, 88, 93 }
)
room.proxies[82] = { driverFileName = "light_v2.c4i" }
T.falsy("multiple proxies are ambiguous", inspect().interfaces)
room.proxies[82] = nil
bindings[87].provider = false
T.falsy("mismatched binding direction blocks qualification", inspect().interfaces)
bindings[87].provider = true
metadata.version = "20261009"
T.eq("unqualified revisions are rejected", inspect(), nil)
metadata.version = "20261008"
properties["Device Address Selection"] = "Manual"
T.truthy("conflicting manual and current target remains unresolved", inspect().selection_disagrees)
properties["Entity ID Selected"] = "light.stale_manual"
T.eq("verified manual selection resolves", inspect().entity, "light.stale_manual")
properties["Entity ID Selected"] = "[No Devices Selected]"
T.eq("the live empty automatic selector does not conflict with a manual entity", inspect().entity, "light.stale_manual")
properties["Entity ID Selected"] = "light.stale_manual"
T.eq("unreadable capability settings have no verified equivalent", inspect().settingsMapped, false)
properties["Light Type"] = "Color / CCT"
properties["Preferred Color Mode"] = "HS"
properties["Color Temperature (K) - Minimum"] = "2750"
properties["Color Temperature (K) - Maximum"] = "5500"
T.eq("review projects only recognized settings", inspect().settings, {
  kind = "Color and white temperature",
  format = "HS",
  range = "2750-5500",
})

T.section("Incoming native proxy actions keep their known semantics")
local function action(target, command)
  return { device = target, cmdcond = { xml = "<devicecommand><command>" .. command .. "</command></devicecommand>" } }
end
local references = assessment.assess(81, {
  lighting = { scenes = {}, groups = {} },
  programming = {
    event_mgr = {
      {
        deviceid = 120,
        eventid = 7,
        codeitem = { device = 0, subitems = { action(81, "OFF"), action(81, "UNMAPPED") } },
      },
    },
  },
}).programs
T.eq("agent event and both references are inventoried", {
  references.incoming[1].device,
  references.incoming[1].event,
  references.incoming[1].actionCount,
}, { 120, 7, 2 })
T.eq("only a known unconditional power action is mapped", references.incoming[1].commands, { TurnOff = 1 })

T.section("An identity check can skip scene snapshots while still verifying programming")
do
  local previous, projectReads = C4.GetProjectItems, 0
  function C4:GetProjectItems()
    projectReads = projectReads + 1
    return "<systemitems/>"
  end
  local programming = { event_mgr = {} }
  local baseline = assessment.assess(81, { programming = programming })
  T.eq("a full legacy assessment reads device groups and scene definitions", projectReads, 2)
  projectReads = 0
  local current = assessment.assess(81, { programming = programming, skipLighting = true })
  T.eq("the cutover identity check runs without a redundant project read", projectReads, 0)
  T.eq("the identity check still captures the source and programming", {
    current.entity,
    current.interfaces,
    current.programs,
  }, { baseline.entity, baseline.interfaces, baseline.programs })
  C4.GetProjectItems = previous
end

T.section("Native Light power events can carry a single verified Timer Agent action")
do
  local previous = C4.GetProjectItems
  function C4:GetProjectItems()
    return "<systemitems><item><id>120</id><c4i>control4_agent_timer.c4i</c4i></item></systemitems>"
  end
  local action = {
    device = 120,
    type = 1,
    cmdcond = {
      xml = "<devicecommand><command>StartTimer</command><params><param><name>id</name>"
        .. '<value type="INTEGER"><static>7</static></value></param></params></devicecommand>',
    },
  }
  local event = { deviceid = 81, eventid = 5100, codeitem = { device = 0, subitems = { action } } }
  local function proof()
    local report = assessment.assess(81, {
      lighting = { scenes = {}, groups = {} },
      programming = { event_mgr = { event } },
    })
    return report.programs.attached[1].timerScript
  end
  local saved = proof()
  T.truthy("the saved timer command and argument produce a verification fingerprint", saved)
  action.cmdcond.xml = action.cmdcond.xml:gsub(">7<", ">8<")
  T.truthy("a different timer cannot pass the saved fingerprint", proof() ~= saved)
  action.device = 121
  T.falsy("an action on a different device cannot be accepted as a timer action", proof())
  action.device = 120
  event.codeitem.subitems[2] = { device = 120 }
  T.falsy("a multi-action script remains blocked", proof())
  C4.GetProjectItems = previous
end

T.section("Read-only ownership checks include additional legacy peers")
bindings[5].isbound = true
bindings[5].deviceid = 80
bindings[5].boundprovider = { bound = { deviceid = 45, bindingid = 5 } }
function C4:GetBoundProviderDevice(id, port)
  return id == 80 and port == 5 and 45 or 0
end
function C4:GetDevicesByC4iName(file)
  return file == require("ha.legacy-identity").file("gateway") and { [45] = true } or {}
end
T.eq("normal commissioning stays scoped", #project.inventory(), 0)
T.eq("additional inventory reports the verified provider and selection", {
  project.inventory(true)[1].legacy_provider,
  project.inventory(true)[1].selected,
}, { 45, "light.stale_manual" })
local wizard = {
  coordinator = 42,
  hub = {
    catalog = {
      endpointKeys = function(_, keys)
        return { [keys[1]] = true, ["light.stale_manual"] = true }
      end,
    },
  },
}
local source = { id = 90, origin = light.origin }
local free, conflict = Upgrade.checkOwnership(wizard, { source = source }, nil, {
  entity_id = "switch.alias",
  registry_id = "registry",
})
T.falsy("a verified alias cannot acquire a second owner", free)
T.eq("review can name the conflicting project device", conflict.name, "Legacy lamp")
bindings[5].boundprovider = nil
T.eq("incomplete binding evidence does not establish ownership", project.inventory(true)[1].legacy_provider, nil)
T.falsy(
  "inconclusive ownership keeps the review pending",
  Upgrade.checkOwnership(wizard, { source = source }, nil, {
    entity_id = "switch.alias",
    registry_id = "registry",
  })
)

T.section("The Switch profile has a distinct proxy and semantic relay")
local profile = require("ha.legacy-driver-profile").identify(
  require("ha.legacy-identity").file("switch"),
  "Home Assistant Switch",
  "Home Assistant",
  "20261008"
)
T.eq("the Switch declares its own proxy and relay port", { profile.proxies[1], profile.bindings[10].class }, {
  "uibutton.c4i",
  "RELAY",
})
do
  local oldFilename, oldProxy, oldModel, oldBindings =
    filename, room.proxies[81].driverFileName, metadata.model, bindings
  filename = require("ha.legacy-identity").file("switch")
  room.driverFileName, room.proxies[81].driverFileName = filename, "uibutton.c4i"
  metadata.model = "Home Assistant Switch"
  bindings = {
    [5] = { bindingclasses = { { class = "HOMEASSISTANT_DEVICES" } }, provider = false },
    [10] = { bindingclasses = { { class = "RELAY" } }, provider = true },
    [5001] = { bindingclasses = { { class = "UIBUTTON" } }, provider = true },
  }
  local report = assessment.assess(80, {
    programming = {
      event_mgr = {
        { deviceid = 120, eventid = 7, codeitem = { device = 0, subitems = { action(81, "Select") } } },
      },
    },
  })
  T.truthy("the source identifies as the legacy Switch", report and report.interfaces)
  T.eq("its native Select retains Toggle semantics", report.programs.incoming[1].positions, { ["1"] = "Toggle" })
  filename, room.driverFileName, room.proxies[81].driverFileName = oldFilename, oldFilename, oldProxy
  metadata.model, bindings = oldModel, oldBindings
end
T.section("Configured gateway origins include the actual port and TLS choice")
do
  local legacy = require("ha.legacy-driver-profile")
  local previous = C4.GetNetworkConnections
  local rows = {
    { deviceid = 45, bindingid = 6001, address = "Unrelated.Test" },
    { deviceid = 45, bindingid = 6000, address = "Ha.Test" },
  }
  C4.GetNetworkConnections = function()
    return { IP = rows }
  end
  properties.Port, properties["Use SSL"] = "8124", "False"
  T.eq(
    "the legacy HTTP route includes its configured port",
    legacy.gatewayOrigin(45, legacy.networkAddresses()),
    "http://ha.test:8124"
  )
  T.eq(
    "the same host through a different route stays distinct",
    legacy.canonicalOrigin("https://ha.test:8444"),
    "https://ha.test:8444"
  )
  T.eq("implicit HTTPS port and host case normalize", legacy.canonicalOrigin("https://HA.Test/"), "https://ha.test:443")
  rows[3] = rows[2]
  T.eq(
    "ambiguous binding evidence does not provide an origin",
    legacy.gatewayOrigin(45, legacy.networkAddresses()),
    nil
  )
  C4.GetNetworkConnections = previous
end
T.section("A profile's gateway link and selection domains are explicit")
do
  local legacy = require("ha.legacy-driver-profile")
  local previous = { C4.GetBoundProviderDevice, C4.GetDevicesByC4iName }
  local link = { input = 999, class = "HA_DEVICE", port = 1, files = { "HA.Coordinator.c4z" } }
  local bound = 30
  local restoreBindings = fixtures.deviceBindings(function()
    return {
      [999] = {
        class = "HA_DEVICE",
        provider = false,
        isbound = bound ~= 0,
        boundprovider = bound ~= 0 and { bound = { deviceid = bound, bindingid = 1 } } or nil,
      },
    }
  end)
  C4.GetBoundProviderDevice = function()
    return bound
  end
  C4.GetDevicesByC4iName = function(_, file)
    return file == "HA.Coordinator.c4z" and { [30] = {} } or {}
  end
  T.eq("an original on a Coordinator link reports that Coordinator", legacy.gatewayAt(83, link), 30)
  bound = 31
  T.eq("a device that is not a declared gateway file proves nothing", legacy.gatewayAt(83, link), nil)
  bound = 0
  T.eq("an empty link is verifiably released", legacy.gatewayAt(83, link), 0)
  bound = 30
  T.eq(
    "a link on an input of another class proves nothing",
    legacy.gatewayAt(83, { input = 999, class = "OTHER_CLASS", port = 1, files = link.files }),
    nil
  )
  restoreBindings()
  C4.GetBoundProviderDevice, C4.GetDevicesByC4iName = unpack(previous)

  local switchProfile =
    legacy.identify(require("ha.legacy-identity").file("switch"), "Home Assistant Switch", "Home Assistant", "20261008")
  local manual = { ["Device Address Selection"] = "Manual" }
  manual["Entity ID"] = "light.kitchen"
  T.eq("a Switch profile refuses a light target", legacy.selection(manual, switchProfile), nil)
  manual["Entity ID"] = "input_boolean.guest"
  T.eq("a Switch profile accepts its declared domains", legacy.selection(manual, switchProfile), "input_boolean.guest")
end

T.section("Original BP families update in place, so none declares a migration")
do
  local legacy = require("ha.legacy-driver-profile")
  T.eq(
    "the BP Garage Door is not identified for migration",
    legacy.identify("HA.Garage.Door.c4z", "HA Garage Door", "BP", 101),
    nil
  )
  local inPlace = {}
  for _, file in ipairs({
    "HA.Garage.Door.c4z",
    "HA.Thermostat.c4z",
    "HA.Binary.Sensor.c4z",
    "HA.Fan.c4z",
    "HA.Fan.3-speed.c4z",
    "HA.Blinds.c4z",
    "HA.Lock.c4z",
    "HA.Alarm.Panel.c4z",
    "HA.Media.Player.c4z",
  }) do
    inPlace[#inPlace + 1] = legacy.contains(file)
  end
  T.eq("families that update in place have no migration profile", inPlace, {
    false,
    false,
    false,
    false,
    false,
    false,
    false,
    false,
    false,
  })
end

T.section("Migration scan waits for a verified device catalog")
do
  local deferred = require("deferred")
  local setupPage = require("ha.setup-page")
  local originalCommands = setupPage.commands
  local handler
  setupPage.commands = function()
    return function(_, _, callback)
      handler = callback
    end
  end
  local online = { verified = false, scanned = 0 }
  local request
  online.catalog = {
    hasVerifiedSnapshot = function()
      return online.verified
    end,
    refresh = function(_, force)
      request = deferred.new()
      request.force = force
      return request
    end,
  }
  online.catalogFor = function()
    return online.catalog
  end
  online.switchUpgrade = {
    scanReadiness = function()
      return 2026112325
    end,
    list = function()
      online.scanned = online.scanned + 1
      return { { state = "ready", id = 80 } }
    end,
    start = function()
      return { started = true }
    end,
    resume = function()
      return { resumed = true }
    end,
  }
  online.online = true
  require("ha.switch-upgrade-page").install(function()
    return online
  end)
  setupPage.commands = originalCommands
  local listFailed = "Could not load the Home Assistant device list. Check the connection and try again."
  local reply
  local function send(params)
    reply = nil
    handler(online, params, function(result)
      reply = result
    end)
  end
  send({ action = "scan" })
  T.eq("a cold scan waits for discovery", { request.force, online.scanned }, { false, 0 })
  online.verified = true
  request:resolve({})
  T.eq("a successful discovery lets the scan offer the driver", reply.rows[1].state, "ready")
  send({ action = "scan", refresh = true })
  T.eq("refresh checks Home Assistant again before scanning", { request.force, online.scanned }, { true, 1 })
  request:reject({ kind = "timeout" })
  T.eq("discovery failure is shown instead of an incorrect blocked driver list", reply.error, listFailed)
  T.eq("failure never scans the stale catalog", online.scanned, 1)
  local records = { { source = { origin = "Legacy HA" }, phase = "prepared" } }
  online.switchUpgrade.preview = { records = records }
  send({ action = "start" })
  T.eq("legacy start waits for fresh registry data", { request.force, reply }, { true })
  request:resolve({})
  T.truthy("legacy start proceeds after catalog refresh", reply.started)
  online.switchUpgrade.batch = { records = records }
  request = nil
  send({ action = "resume" })
  T.eq("legacy resume reuses an available catalog for its exact runtime checks", { reply.resumed, request }, { true })
  online.verified = false
  send({ action = "resume" })
  T.eq("legacy resume refreshes after loss of the verified snapshot", { request.force, reply }, { true })
  request:reject({ kind = "timeout" })
  T.eq("legacy resume reports failed recovery of its catalog", reply.error, listFailed)
  send({ action = "resume" })
  online.verified = true
  request:resolve({})
  T.truthy("reconnection allows resume without an unrelated browse", reply.resumed)

  -- A legacy Event reads the Event list, which is separate from lights and switches.
  local sources = assessment.sources
  assessment.sources = function()
    return { { origin = "Legacy HA", family = "event" } }
  end
  local events = { verified = false }
  events.hasVerifiedSnapshot = function()
    return events.verified
  end
  events.refresh = function()
    events.request = deferred.new()
    return events.request
  end
  online.catalogFor = function(_, family)
    return family == "event" and events or online.catalog
  end
  online.switchUpgrade.preview, online.switchUpgrade.batch, online.scanned = nil, nil, 0
  send({ action = "scan", refresh = true })
  request:resolve({})
  T.eq("the scan also waits for the Event list", { reply, online.scanned }, { nil, 0 })
  events.verified = true
  events.request:resolve({})
  T.eq("both lists let the scan run", { reply.rows[1].state, online.scanned }, { "ready", 1 })
  assessment.sources = sources
end

T.section("A legacy light's saved capabilities map through the shared settings hook")
local profiles = require("ha.legacy-driver-profile")
local lightProfile = profiles.identify(filename, "Home Assistant Light", "Home Assistant", "20261008")
local colorProperties = {
  ["Light Type"] = "Color / CCT",
  ["Preferred Color Mode"] = "HS",
  ["Color Temperature (K) - Minimum"] = "2700",
  ["Color Temperature (K) - Maximum"] = "5500",
}
local settings, mapped, original = profiles.familySettings(colorProperties, lightProfile, "light.lamp")
T.eq("a color light's type, format and range become its overrides", { settings, mapped }, {
  { kind = "Color and white temperature", format = "HS", range = "2700-5500" },
  true,
})
T.eq("the original values are kept for the review", original, {
  kind = "Color and white temperature",
  format = "HS",
  range = "2700-5500",
})
colorProperties["Light Type"] = "Auto Detect"
local automatic = { profiles.familySettings(colorProperties, lightProfile, "light.lamp") }
T.eq("an automatic type has no verified equivalent", { automatic[1], automatic[2], automatic[3] }, {
  nil,
  false,
  { kind = "Automatic" },
})
T.contains("the review names the light settings to check", automatic[4], "Light Type, Preferred Color Mode")
colorProperties["Light Type"] = "On/Off Only"
T.eq(
  "an on/off light controlling a switch needs no overrides",
  { profiles.familySettings(colorProperties, lightProfile, "switch.lamp") },
  { nil, true, { kind = "On/off" } }
)

T.section("Legacy Binary Sensor, Lock and Climate profiles map connections, events and settings")
do
  local legacy = require("ha.legacy-driver-profile")
  local file = require("ha.legacy-identity").file
  local binary = legacy.identify(file("binarysensor"), "Home Assistant Binary Sensor", "Home Assistant", "20261008")
  T.truthy("a legacy Binary Sensor is recognized", binary)
  T.eq("its contact moves to the suite contact output", binary.bindings[10].new, 1)
  T.eq("On, Off and Unavailable keep their Programming", binary.events, { [1] = 1000, [2] = 1001, [3] = 1002 })
  local mapped, ok = binary.settings({
    ["Notify On Sensor State Breach"] = "Both",
    ["Notify On Sensor State Reset"] = "Off",
    ["Notify On Sensor State Unavailable"] = "Push Only",
    ["Email Address"] = "owner@example.com",
  })
  T.eq("its alerts and email move to the suite notification settings", { mapped, ok }, {
    {
      ["Notify when active"] = "Push and email",
      ["Notify when inactive"] = "Off",
      ["Notify when unavailable"] = "Push",
      ["Notification email"] = "owner@example.com",
    },
    true,
  })
  T.eq("alerts left off need no settings", { binary.settings({}) }, { nil, true })
  T.eq("alerts behind the master switch stay off when it is off", (binary.settings({
    ["Automatic Notifications (4Sight Required)"] = "Off",
    ["Notify On Sensor State Breach"] = "Both",
    ["Email Address"] = "owner@example.com",
  })), { ["Notification email"] = "owner@example.com" })
  T.eq(
    "an alert choice with no equivalent keeps the original for review",
    select(2, binary.settings({ ["Notify On Sensor State Breach"] = "Pager" })),
    false
  )

  local lock = legacy.identify(file("lock"), "Home Assistant Lock", "Home Assistant", "20261008")
  T.truthy("a legacy Lock is recognized", lock)
  T.eq("its lock state relay keeps its connection", lock.bindings[10].new, 10)
  T.eq("its unavailable event keeps its Programming", lock.events, { [1] = 1002 })

  local climate = legacy.identify(file("climate"), "Home Assistant Climate ", "Home Assistant", "20261008")
  T.truthy("a legacy Climate is recognized despite its trailing model space", climate)
  T.eq("its thermostat proxy reports the same events", climate.proxyEvents, true)
  T.eq("its temperature input moves to the suite's input", climate.bindings[500].new, 1)
  T.eq("custom setpoint limits carry over", {
    climate.settings({
      ["Custom Minimum/Maximum Setpoint"] = "True",
      ["Custom Setpoint Minimum"] = "18",
      ["Custom Setpoint Maximum"] = "30",
    }),
  }, {
    { ["Custom setpoint limits"] = "On", ["Custom setpoint minimum"] = "18", ["Custom setpoint maximum"] = "30" },
    true,
    {
      ["Custom Minimum/Maximum Setpoint"] = "True",
      ["Custom Setpoint Minimum"] = "18",
      ["Custom Setpoint Maximum"] = "30",
    },
  })
  T.eq("default limits need no settings", { climate.settings({}) }, { nil, true })
  local humidifier = legacy.identify(file("humidifier"), "Home Assistant Humidifier", "Home Assistant", "20261008")
  local function rooms(profile, class)
    return legacy.resolve(profile.proxyBindings["thermostatV2.c4i"][7000], { class = class })
  end
  T.eq("Climate's room temperature and temperature control move to the new thermostat's rooms", {
    rooms(climate, "TEMPERATURE").new,
    rooms(climate, "TEMPERATURE_CONTROL").new,
    rooms(climate, "TEMPERATURE_CONTROL").onProxy,
  }, { 7000, 7000, "thermostatV2.c4i" })
  T.eq("Humidifier's room temperature control moves, and its room temperature stays with the original", {
    rooms(humidifier, "TEMPERATURE_CONTROL").new,
    rooms(humidifier, "TEMPERATURE").new,
    rooms(humidifier, "TEMPERATURE").stays,
  }, { 7000, nil, true })
  for label, profile in pairs({ Climate = climate, Humidifier = humidifier }) do
    T.eq(
      label .. " releases the rooms Director connects on its own",
      legacy.autobindOutputs(profile),
      { { proxy = "thermostatV2.c4i", port = 7000 } }
    )
  end
  local outOfRange = { climate.settings({ ["Custom Setpoint Maximum"] = "300" }) }
  T.eq("a limit out of range keeps the original for review", outOfRange[2], false)
  T.contains("the review names the limit and its value", outOfRange[4], "Custom Setpoint Maximum’s “300”")
end

-- Every port a profile moves a connection to exists on the suite driver, faces
-- the same way and accepts the class it is bound with.
do
  local legacy = require("ha.legacy-driver-profile")
  local root = (arg[0]:match("^(.*[/])") or "") .. "../"
  local folders = { binary_sensor = "binary-sensor", alarm_control_panel = "alarm", media_player = "media-player" }
  local function ports(family)
    local xml = assert(io.open(root .. "drivers/" .. (folders[family] or family) .. "/driver.xml"))
    local body = xml:read("*a")
    xml:close()
    local result = {}
    for connection in body:gmatch("<connection>(.-)</connection>") do
      local classes = {}
      for class in connection:gmatch("<classname>(.-)</classname>") do
        classes[class] = true
      end
      result[tonumber(connection:match("<id>(%d+)</id>"))] =
        { consumer = connection:match("<consumer>(%a+)</consumer>") == "True", classes = classes }
    end
    return result
  end
  local mismatches = {}
  local function check(file, family, role)
    if role.new and not role.companion then
      -- A proxy's own room ports come with the proxy, not the driver file.
      local port = ports(family)[role.new]
      local problem = not port and not role.onProxy and "missing"
        or port and role.class and not role.boundClass and not port.classes[role.class] and role.class
        or port and role.provider ~= nil and port.consumer == role.provider and "direction"
      if problem then
        mismatches[#mismatches + 1] = table.concat({ file, family, tostring(role.new), problem }, " ")
      end
    end
    for _, byClass in pairs(role.byClass or {}) do
      check(file, family, byClass)
    end
  end
  for file in legacy.files():gmatch("[^,]+") do
    local profile = legacy.byFile(file)
    for name, variant in pairs(profile.variants or { [profile.family] = profile }) do
      for _, role in pairs(variant.bindings or {}) do
        check(file, variant.family or name, role)
      end
      for _, roles in pairs(variant.proxyBindings or {}) do
        for _, role in pairs(roles) do
          check(file, variant.family or name, role)
        end
      end
    end
  end
  T.eq("every connection a profile moves has a matching port on the suite driver", mismatches, {})
end

T.finish()
