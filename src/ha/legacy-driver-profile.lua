-- Declared interfaces for legacy HA drivers that require staged replacement.
-- Each profile is the family adapter for the shared migration engine: identity,
-- gateway link, proxies, connection roles, event map, selection domains and the
-- native commands with a verified Programming mapping.
local codec = require("ha.codec")
local ids = require("ha.identities")
local identity = require("ha.legacy-identity")
local contract = require("ha.contract")
local identified = require("ha.migration-states").origin.legacy
local haUrl = require("ha.ha-url")
local notifications = require("ha.notifications")
local M = {}

local input = { class = "HOMEASSISTANT_DEVICES", name = "Home Assistant connection", provider = false }
local lightRoles = {
  [5] = input,
  [5001] = { class = "LIGHT_V2", name = "Light", provider = true },
}
-- Brightness links land on the Light's On, Off and Toggle links; White
-- temperature and Hue links keep their IDs on the Light.
local brightness = { off = ids.lightLinks.bottom, on = ids.lightLinks.top, toggle = ids.lightLinks.toggle }
for _, aspect in ipairs({ { "Brightness", 81 }, { "White temperature", 82 }, { "Hue", 83 } }) do
  for _, action in ipairs({ { "off", 0 }, { "on", 5 }, { "toggle", 10 } }) do
    local id = aspect[2] + action[2]
    lightRoles[id] = {
      class = "BUTTON_LINK",
      name = aspect[1] .. " " .. action[1],
      provider = true,
      new = aspect[2] == 81 and brightness[action[1]] or id,
    }
  end
end

local gatewayFile = identity.file("gateway")
-- The separate legacy suite reaches Home Assistant through its own gateway.
local legacyGateway = { input = 5, class = "HOMEASSISTANT_DEVICES", port = 5, files = { gatewayFile } }

-- The BP Switch reaches Home Assistant through this Coordinator itself.
local coordinatorGateway = {
  input = 999,
  class = "HA_DEVICE",
  port = ids.coordinatorBinding,
  files = { ids.packages.coordinator.file },
  self = true,
}

local profiles = {
  -- The BP Switch 106 in the field. Its On, Off and Toggle button links land on
  -- the suite Switch's Top, Bottom and Toggle links.
  ["HA.Switch.c4z"] = {
    family = "switch",
    model = "HA Switch",
    manufacturer = "BP",
    version = "106",
    proxies = {},
    gateway = coordinatorGateway,
    bindings = {
      [999] = { class = "HA_DEVICE", name = "Home Assistant connection", provider = false },
      [1] = { class = "RELAY", name = "Relay", provider = true, new = ids.relay },
      [200] = { class = "BUTTON_LINK", name = "On button", provider = true, new = ids.links.top },
      [201] = { class = "BUTTON_LINK", name = "Off button", provider = true, new = ids.links.bottom },
      [202] = { class = "BUTTON_LINK", name = "Toggle button", provider = true, new = ids.links.toggle },
    },
    events = {},
    -- Its Entity ID property and ENTITY_ID variable must name the same entity.
    selectionVariable = "ENTITY_ID",
    -- A Switch can control a dimmable light, which the catalog lists as a light.
    loadFamilies = { "switch", "light" },
  },
  [identity.file("light")] = {
    family = "light",
    model = "Home Assistant Light",
    manufacturer = "Home Assistant",
    version = "20261008",
    proxies = { "light_v2.c4i" },
    gateway = legacyGateway,
    bindings = lightRoles,
    events = { [1] = ids.lightUnavailableEvent },
    nativePower = { ON = "TurnOn", OFF = "TurnOff" },
    scenes = true,
  },
  [identity.file("switch")] = {
    family = "switch",
    model = "Home Assistant Switch",
    manufacturer = "Home Assistant",
    version = "20261008",
    proxies = { "uibutton.c4i" },
    gateway = legacyGateway,
    bindings = {
      [5] = input,
      [10] = { class = "RELAY", name = "Relay", provider = true, new = ids.relay },
      [5001] = { class = "UIBUTTON", name = "Switch", provider = true },
    },
    events = { [1] = ids.events.stateOn, [2] = ids.events.stateOff, [3] = ids.events.unavailable },
    domains = { switch = true, input_boolean = true },
    nativePower = { Select = "Toggle" },
  },
}

-- Why a saved setting keeps the original for review, naming the property and,
-- when given, its value.
local function unmatched(name, value)
  local saved = value ~= nil and ("’s “%s”"):format(tostring(value)) or ""
  return nil,
    false,
    nil,
    ("The original driver’s %s%s has no matching setting on the new driver."):format(name, saved)
      .. " Change it in the original’s Properties in Composer, then refresh the list."
end

-- Settings a legacy driver saved, translated to the suite driver's properties.
-- A value outside the declared choices leaves the original for review.
local function choices(map)
  return function(properties)
    local settings, original, changed = {}, {}, false
    for legacy, rule in pairs(map) do
      local value = properties[legacy]
      local mapped = value == nil and rule.default or rule.values[value]
      if not mapped then
        return unmatched(legacy, value)
      end
      settings[rule.property], original[legacy] = mapped, value
      changed = changed or mapped ~= rule.default
    end
    if changed then
      return settings, true, original
    end
    return nil, true
  end
end

profiles[identity.file("blind")] = {
  family = "blinds",
  model = "Home Assistant Blind",
  manufacturer = "Home Assistant",
  version = "20261008",
  proxies = { "blind.c4i" },
  gateway = legacyGateway,
  bindings = {
    [5] = input,
    [5001] = { class = "BLIND", name = "Blind", provider = true },
    [90] = { class = "BUTTON_LINK", name = "Step-by-step", provider = true, new = 203 },
    [91] = { class = "RELAY", name = "Relay", provider = true, new = 4 },
    [92] = { class = "CONTACT_SENSOR", name = "Closed contact", provider = true, new = 2 },
    [93] = { class = "CONTACT_SENSOR", name = "Opened contact", provider = true, new = 3 },
  },
  events = { [1] = 1004 },
  domains = { cover = true },
  settings = choices({
    ["Control Method"] = {
      property = "Control method",
      default = "Automatic",
      values = { ["Auto Detect"] = "Automatic", Default = "Lift", Tilt = "Tilt" },
    },
    ["Blind Type"] = {
      property = "Position control",
      default = "Automatic",
      values = { ["Auto Detect"] = "Automatic", Positional = "Positional", ["Non-Positional"] = "Open and close" },
    },
  }),
}

-- A legacy Blind on a garage door moves to Garage Door, which keeps its
-- relay, contacts and Step-by-Step link but has no blind proxy. The proxy's
-- open, closed, opening and closing events move to the driver's door events.
local blind = profiles[identity.file("blind")]
-- Only the relay lands elsewhere: on the Garage Door's own relay.
local garageBindings = { [91] = { class = "RELAY", name = "Relay", provider = true, new = 1 } }
for id, role in pairs(blind.bindings) do
  garageBindings[id] = garageBindings[id] or role
end
blind.variants = {
  garage = setmetatable({
    family = "garage",
    bindings = garageBindings,
    events = { [1] = 1004 },
    proxyEventMap = { [1] = 1000, [2] = 1001, [8] = 1002, [9] = 1003 },
    proxyEvents = false,
    settings = false,
  }, { __index = blind }),
}

-- The legacy sensor has no proxy and no settings beyond its selection. Once
-- it knows its reading's type it adds a Temperature or Humidity output, on the
-- same ids and classes as the suite sensor's, so either may be absent.
profiles[identity.file("sensor")] = {
  family = "sensor",
  model = "Home Assistant Sensor",
  manufacturer = "Home Assistant",
  version = "20261008",
  proxies = {},
  gateway = legacyGateway,
  bindings = {
    [5] = input,
    [500] = { class = "TEMPERATURE_VALUE", name = "Temperature", provider = true, new = 500, dynamic = true },
    [600] = { class = "HUMIDITY_VALUE", name = "Humidity", provider = true, new = 600, dynamic = true },
  },
  events = { [1] = 1002 },
  domains = { sensor = true },
}

-- The legacy 2-6 speed fans keep their thresholds and power-on behavior on the
-- suite Fan package with their speed count.
local powerStates = { ["Previous State"] = "Previous speed", Preset = "Preset speed" }
local function fanSettings(count)
  return function(properties)
    local tops = {}
    for speed = 1, count - 1 do
      local name = ("Speed %d Threshold (1-100)"):format(speed)
      local value = tonumber(properties[name])
      if not value or value ~= math.floor(value) or value < 1 or value > 99 or (tops[#tops] or 0) >= value then
        return unmatched(name, properties[name])
      end
      tops[#tops + 1] = value
    end
    local power = powerStates[properties["Default Fan Power State"] or "Previous State"]
    if not power then
      return unmatched("Default Fan Power State", properties["Default Fan Power State"])
    end
    local original = { ["Default Fan Power State"] = properties["Default Fan Power State"] }
    for speed = 1, count - 1 do
      local name = ("Speed %d Threshold (1-100)"):format(speed)
      original[name] = properties[name]
    end
    return { ["Speed thresholds"] = table.concat(tops, ","), ["Power on speed"] = power }, true, original
  end
end
for count = 2, 6 do
  profiles[identity.file(("fan_%d_speed"):format(count))] = {
    family = "fan",
    model = "Home Assistant",
    manufacturer = identity.vendor,
    version = "20261008",
    proxies = { "fan.c4i" },
    gateway = legacyGateway,
    bindings = {
      [5] = input,
      [5001] = { class = "FAN", name = "Fan", provider = true },
      -- The manual does not describe this link; its name suggests on, each
      -- speed in turn, then off, which the suite Cycle Button Link does.
      [90] = { class = "BUTTON_LINK", name = "Toggle / cycle", provider = true, new = 205 },
      [91] = { class = "BUTTON_LINK", name = "Cycle up", provider = true, new = 203 },
      [92] = { class = "BUTTON_LINK", name = "Cycle down", provider = true, new = 204 },
      -- Added for a fan that oscillates. The suite Fan oscillates by command,
      -- so a connected Oscillation output leaves the original in place.
      [10] = { class = "RELAY", name = "Oscillation", provider = true, dynamic = true },
    },
    events = { [1] = 1002 },
    domains = { fan = true },
    speeds = count,
    settings = fanSettings(count),
  }
end

-- The legacy Event and Select add one event per event type or option, in the
-- order Home Assistant lists them: event n is the name in variable
-- `eventVariable .. n`. The suite drivers name their events the same way, so
-- the replacement declares those names before review and Programming moves to
-- the event of the same name.
local function namedEvents(label)
  return function(_, _, names)
    if type(names) ~= "table" then
      return nil, false
    end
    if not next(names) then
      return nil, true
    end
    local value = contract.encodeEventNames(names)
    if not value then
      return nil, false
    end
    return { [contract.programmingEvents] = value }, true, { [label] = value }
  end
end
for kind, names in pairs({
  event = { "Event types", "STATUS_EVENT_ATTRIBUTES_EVENT_TYPES_" },
  select = { "Options", "STATUS_SELECT_ATTRIBUTES_OPTIONS_" },
}) do
  profiles[identity.file(kind)] = {
    family = kind,
    model = "Home Assistant " .. kind:sub(1, 1):upper() .. kind:sub(2),
    manufacturer = "Home Assistant",
    version = "20261008",
    proxies = {},
    gateway = legacyGateway,
    bindings = { [5] = input },
    events = {},
    eventVariable = names[2],
    domains = { [kind] = true },
    settings = namedEvents(names[1]),
  }
end

-- A thermostat proxy's Room Selection feeds each room's temperature and
-- temperature control. Director connects a new thermostat to every room with
-- none; the migration keeps only the original's rooms. The suite Humidifier
-- reports no temperature, so a room's temperature link stays with the original
-- and goes when the installer removes it.
local function thermostatRooms(reportsTemperature)
  local function room(class)
    return {
      class = class,
      name = "Room selection",
      provider = true,
      new = 7000,
      onProxy = "thermostatV2.c4i",
      autobind = true,
    }
  end
  local role = room("TEMPERATURE_CONTROL")
  role.byClass = {
    TEMPERATURE = reportsTemperature and room("TEMPERATURE")
      or { class = "TEMPERATURE", name = "Room temperature", provider = true, stays = true },
  }
  return { ["thermostatV2.c4i"] = { [7000] = role } }
end

-- The legacy Humidifier shows humidity on a thermostat's temperature, so only
-- its own unavailable event has an equivalent; thermostat events do not.
profiles[identity.file("humidifier")] = {
  family = "humidifier",
  model = "Home Assistant Humidifier",
  manufacturer = "Home Assistant",
  version = "20261008",
  proxies = { "thermostatV2.c4i" },
  gateway = legacyGateway,
  bindings = { [5] = input, [5001] = { class = "THERMOSTAT", name = "Thermostat", provider = true } },
  proxyBindings = thermostatRooms(false),
  events = { [1] = 1000 },
  domains = { humidifier = true },
}

-- A legacy driver's alerts land on the suite's notification settings, and its
-- email address on Notification email. Its master switch turned every alert
-- off, so the alerts carry over only while it is on. `names` maps each legacy
-- Notify On setting to the suite's.
local NOTIFICATIONS = "Automatic Notifications (4Sight Required)"
local alertChoices = { Off = "Off", ["Push Only"] = "Push", ["Email Only"] = "Email", Both = "Push and email" }
local function alerts(names)
  local map = {}
  for legacy, property in pairs(names) do
    map[legacy] = { property = property, default = "Off", values = alertChoices }
  end
  local notify = choices(map)
  return function(properties)
    local enabled = properties[NOTIFICATIONS]
    if enabled ~= nil and enabled ~= "On" and enabled ~= "Off" then
      return unmatched(NOTIFICATIONS, enabled)
    end
    local settings, mapped, original, issue
    if enabled == "Off" then
      mapped, original = true, { [NOTIFICATIONS] = enabled }
    else
      settings, mapped, original, issue = notify(properties)
    end
    if not mapped then
      return nil, false, nil, issue
    end
    local email = properties["Email Address"]
    if email == nil or email == "" then
      return settings, true, original
    end
    if not notifications.carriedEmail(email) then
      return unmatched("Email Address")
    end
    settings, original = settings or {}, original or {}
    settings[notifications.EMAIL], original["Email Address"] = email, email
    return settings, true, original
  end
end

profiles[identity.file("binarysensor")] = {
  family = "binary_sensor",
  model = "Home Assistant Binary Sensor",
  manufacturer = "Home Assistant",
  version = "20261008",
  proxies = {},
  gateway = legacyGateway,
  bindings = { [5] = input, [10] = { class = "CONTACT_SENSOR", name = "Sensor", provider = true, new = 1 } },
  events = { [1] = 1000, [2] = 1001, [3] = 1002 },
  domains = { binary_sensor = true },
  settings = alerts({
    ["Notify On Sensor State Breach"] = "Notify when active",
    ["Notify On Sensor State Reset"] = "Notify when inactive",
    ["Notify On Sensor State Unavailable"] = "Notify when unavailable",
  }),
}

-- The legacy Lock has no proxy; the suite Lock adds one and keeps its relay.
profiles[identity.file("lock")] = {
  family = "lock",
  model = "Home Assistant Lock",
  manufacturer = "Home Assistant",
  version = "20261008",
  proxies = {},
  gateway = legacyGateway,
  bindings = { [5] = input, [10] = { class = "RELAY", name = "Lock state", provider = true, new = 10 } },
  events = { [1] = 1002 },
  domains = { lock = true },
}

-- The legacy Alarm has a security panel proxy and a partition proxy, as the
-- suite Alarm Panel does. Rooms select its partition through the partition's
-- Room Selection, which moves to the new partition, and Programming on either
-- proxy moves to the replacement's proxy of the same type.
local ALARM_ZONES = "Alarm Zones (Binary Sensors)"
local alarmAlerts = alerts({
  ["Notify On Arming"] = "Notify when armed",
  ["Notify On Disarming"] = "Notify when disarmed",
  ["Notify On Alarm"] = "Notify when the alarm goes off",
  ["Notify On Alarm State Unavailable"] = "Notify when unavailable",
})
local offer = { True = "On", False = "Off" }
local alarmChoices = {
  -- Not asking for a code to arm becomes Automatic, which asks only when Home
  -- Assistant needs one.
  ["PIN Required to Arm"] = {
    property = "Require code to arm",
    default = "Automatic",
    values = { True = "On", False = "Automatic" },
  },
}
for _, mode in ipairs({ "Home", "Away", "Night", "Vacation", "Custom Bypass" }) do
  alarmChoices["Supports Arm " .. mode] = { property = "Offer arm " .. mode:lower(), default = "On", values = offer }
end
alarmChoices = choices(alarmChoices)
local zoneAdvice = "Migrate each binary sensor in the original alarm’s Alarm Zones (Binary Sensors) first,"
  .. " or remove it from that list in Composer, then refresh the list."

-- The Entity ID a suite Binary Sensor has selected, or nil.
local function selectedEndpoint(id)
  for _, item in pairs(C4:GetDeviceVariables(id) or {}) do
    if item.name == "Selected Endpoint" then
      return item.value
    end
  end
end

-- The legacy alarm's zones as the suite Binary Sensors selecting the same
-- entities: their IDs for Alarm zones and the original sensors' names. nil
-- when a zone has no migrated sensor.
local function alarmZones(value)
  local zones, names = {}, {}
  if value == nil or value == "" then
    return "", ""
  end
  if type(value) ~= "string" then
    return nil
  end
  local suite = {}
  for raw in pairs(C4:GetDevices({ C4iNames = ids.packages.binary_sensor.file }) or {}) do
    local id = tonumber(raw)
    local entity = id and selectedEndpoint(id)
    if contract.entity(entity) then
      suite[entity] = suite[entity] == nil and id or false
    end
  end
  for raw in value:gmatch("[^,]+") do
    local id = tonumber(raw)
    local rows = id and C4:GetDevices({ DeviceIds = tostring(id) }) or {}
    local row = rows[id] or rows[tostring(id)]
    if type(row) ~= "table" or row.driverFileName ~= identity.file("binarysensor") then
      return nil
    end
    local ok, properties = pcall(GetDeviceProperties, id)
    local entity = ok and M.selection(properties, profiles[identity.file("binarysensor")])
    local match = entity and suite[entity]
    if not match then
      return nil
    end
    zones[#zones + 1], names[#names + 1] = tostring(match), tostring(row.deviceName)
  end
  return table.concat(zones, ","), table.concat(names, ", ")
end

profiles[identity.file("alarm")] = {
  family = "alarm_control_panel",
  model = "Home Assistant Alarm Control Panel",
  manufacturer = identity.vendor,
  version = "20261008",
  proxies = { "securitypanel.c4i", "security.c4i" },
  gateway = legacyGateway,
  -- The driver's links to its own two proxies stay with it.
  bindings = {
    [5] = input,
    [5001] = { class = "SECURITY_PANEL", name = "Security panel", provider = true },
    [5002] = { class = "SECURITY", name = "Security partition", provider = true },
  },
  proxyBindings = {
    ["security.c4i"] = {
      [7002] = {
        class = "SECURITY_SYSTEM",
        name = "Room selection",
        provider = true,
        new = 7002,
        onProxy = "security.c4i",
        -- Director connects a new partition to every room with no security
        -- system; the migration keeps only the original's rooms.
        autobind = true,
      },
    },
  },
  events = { [1] = 1002, [2] = 1010, [3] = 1011, [4] = 1012, [5] = 1013 },
  proxyEvents = { ["securitypanel.c4i"] = true, ["security.c4i"] = true },
  domains = { alarm_control_panel = true },
  settings = function(properties)
    -- The original checked its own PIN in Control4; the suite leaves the code
    -- to Home Assistant, so a saved PIN has no equivalent to carry.
    local pin = properties["PIN Code Authentication"]
    if pin ~= nil and pin ~= "" then
      return nil,
        false,
        nil,
        "This alarm checks its own PIN in Control4. The new Alarm Panel leaves the code to Home Assistant."
          .. " Check that Home Assistant asks for the alarm’s code, clear PIN Code Authentication in the original’s"
          .. " Properties in Composer, then refresh the list."
    end
    local settings, mapped, original, issue = alarmChoices(properties)
    if not mapped then
      return nil, false, nil, issue
    end
    settings, original = settings or {}, original or {}
    for legacy, property in pairs({
      ["Entry Delay(seconds)"] = "Entry delay (seconds)",
      ["Exit Delay(seconds)"] = "Exit delay (seconds)",
    }) do
      local value = properties[legacy]
      local seconds = tonumber(value or "60")
      if not seconds or seconds ~= math.floor(seconds) or seconds < 0 or seconds > 600 then
        return unmatched(legacy, value)
      end
      if seconds ~= 60 then
        settings[property], original[legacy] = tostring(seconds), value
      end
    end
    local zones, zoneNames = alarmZones(properties[ALARM_ZONES])
    if not zones then
      return nil, false, nil, zoneAdvice
    elseif zones ~= "" then
      settings["Alarm zones"], original[ALARM_ZONES] = zones, zoneNames
    end
    local alertSettings, alertsMapped, alertsOriginal, alertsIssue = alarmAlerts(properties)
    if not alertsMapped then
      return nil, false, nil, alertsIssue
    end
    for name, value in pairs(alertSettings or {}) do
      settings[name] = value
    end
    for name, value in pairs(alertsOriginal or {}) do
      original[name] = value
    end
    if not next(settings) then
      return nil, true
    end
    return settings, true, original
  end,
  -- The review names the zones instead of showing their device IDs.
  describe = function(settings)
    local shown = {}
    for name, value in pairs(settings) do
      shown[name] = value
    end
    if type(settings["Alarm zones"]) == "string" then
      local names = {}
      for id in settings["Alarm zones"]:gmatch("[^,]+") do
        names[#names + 1] = tostring(C4:GetDeviceDisplayName(tonumber(id)) or id)
      end
      shown["Alarm zones"] = table.concat(names, ", ")
    end
    return shown
  end,
}

-- The legacy Climate keeps its thermostat proxy and custom setpoint limits; a
-- temperature sensor on its Temperature In moves to the suite's input.
local customLimits = { True = "On", False = "Off" }
profiles[identity.file("climate")] = {
  family = "climate",
  model = "Home Assistant Climate",
  manufacturer = "Home Assistant",
  version = "20261008",
  proxies = { "thermostatV2.c4i" },
  gateway = legacyGateway,
  bindings = {
    [5] = input,
    [500] = { class = "TEMPERATURE_VALUE", name = "Temperature in", provider = false, new = 1 },
    [5001] = { class = "THERMOSTAT", name = "Thermostat", provider = true },
  },
  proxyBindings = thermostatRooms(true),
  events = { [1] = 1002 },
  domains = { climate = true },
  settings = function(properties)
    local enabled = customLimits[properties["Custom Minimum/Maximum Setpoint"] or "False"]
    local function limit(name)
      local value = tonumber(properties[name] or "0")
      return value and value == math.floor(value) and value >= 0 and value <= 230 and tostring(value) or nil
    end
    local low, high = limit("Custom Setpoint Minimum"), limit("Custom Setpoint Maximum")
    for _, check in ipairs({
      { "Custom Minimum/Maximum Setpoint", enabled },
      { "Custom Setpoint Minimum", low },
      { "Custom Setpoint Maximum", high },
    }) do
      if check[2] == nil then
        return unmatched(check[1], properties[check[1]])
      end
    end
    if enabled == "Off" and low == "0" and high == "0" then
      return nil, true
    end
    return {
      ["Custom setpoint limits"] = enabled,
      ["Custom setpoint minimum"] = low,
      ["Custom setpoint maximum"] = high,
    },
      true,
      {
        ["Custom Minimum/Maximum Setpoint"] = properties["Custom Minimum/Maximum Setpoint"],
        ["Custom Setpoint Minimum"] = properties["Custom Setpoint Minimum"],
        ["Custom Setpoint Maximum"] = properties["Custom Setpoint Maximum"],
      }
  end,
}

-- A legacy Apple TV or Android TV player becomes a Media Player with HA Media
-- Apps as its companion. Its Mini App inputs, room output and AV outputs are on
-- the Virtual Switcher, its third proxy. Each mini-app stays with the legacy
-- suite, and its replacement takes the same-numbered App input
-- (ha.migration-mini-apps). A player that only launches apps feeds a room's
-- Additional Video End-Point and nothing on its outputs. One that is the room's
-- own player is on the room's Video End-Point, feeds the display from its AV
-- outputs and may carry the room's audio and volume: its video selection and AV
-- outputs move to HA Media Apps, and its audio and volume selections to the
-- Media Player's Room Audio.
local playerSettings = { "Remote Entity ID", "Auto Power Rooms", "Delay For Auto Off", "Room Off" }
for _, name in ipairs({ "Home", "Menu", "Custom 1", "Custom 2", "Custom 3", "Red", "Green", "Yellow", "Blue" }) do
  playerSettings[#playerSettings + 1] = name .. " Button"
end
for _, name in ipairs({ "Star", "Pound", "Info", "Guide", "Prev" }) do
  playerSettings[#playerSettings + 1] = name .. " Button"
end
local switcherRoles = {
  -- The room output: by the class it is bound with (see M.resolve).
  [7000] = {
    class = "VIDEO_SELECTION",
    name = "Room Selection on HA Media Apps",
    provider = true,
    new = 7000,
    companion = true,
    byClass = {
      AUDIO_SELECTION = { class = "AUDIO_SELECTION", name = "Room Audio", provider = true, new = 7000, onProxy = true },
      AUDIO_VOLUME = { class = "AUDIO_VOLUME", name = "Room Audio", provider = true, new = 7000, onProxy = true },
    },
  },
  -- The display connections, bound again with the class they use.
  [2000] = { name = "Video output on HA Media Apps", provider = true, new = 2110, companion = true, boundClass = true },
  [4000] = { name = "Audio output on HA Media Apps", provider = true, new = 4110, companion = true, boundClass = true },
}
-- miniApp is the input's number, 1 to 25, which the replacement takes on HA
-- Media Apps.
for app = 1, 25 do
  switcherRoles[3200 + app] = { class = "RF_HOMEASSISTANT_APP", provider = false, miniApp = app }
end
for kind, platform in pairs({
  appletv = { "AppleTV", "Apple TV", "apple_tv" },
  androidtv = { "AndroidTV", "Android TV", "android_tv" },
}) do
  profiles[identity.file("media_player_" .. kind)] = {
    family = "media_player",
    model = "Home Assistant Media Player - " .. platform[1],
    -- The platform its mini-apps open apps on, as the app catalog names it.
    platform = platform[3],
    manufacturer = identity.vendor,
    version = "20261008",
    proxies = { "media_player.c4i", "media_service.c4i", "avswitch.c4i" },
    gateway = legacyGateway,
    -- The driver's links to its own three proxies stay with it.
    bindings = {
      [5] = input,
      [5001] = { class = "MEDIA_PLAYER", name = "Media player", provider = true },
      [5002] = { class = "MediaService", name = "Apps", provider = true },
      [5003] = { class = "AVSWITCH", name = "Virtual Switcher", provider = true },
    },
    proxyBindings = { ["avswitch.c4i"] = switcherRoles },
    events = {},
    domains = { media_player = true },
    companion = "HA Media Apps",
    -- Each setting carries under its own name; the Media Player checks the
    -- values when they are staged.
    settings = function(properties)
      local settings, original = { ["Player Type"] = platform[2] }, {}
      for _, name in ipairs(playerSettings) do
        local value = properties[name]
        if value ~= nil and value ~= "" then
          if type(value) ~= "string" or #value > 255 then
            return unmatched(name)
          end
          settings[name], original[name] = value, value
        end
      end
      return settings, true, original
    end,
  }
end

-- These replacements use the original's proxy type, which reports the same
-- events for the same states.
for _, kind in ipairs({
  "light",
  "blind",
  "climate",
  "fan_2_speed",
  "fan_3_speed",
  "fan_4_speed",
  "fan_5_speed",
  "fan_6_speed",
}) do
  profiles[identity.file(kind)].proxyEvents = true
end

function M.contains(filename)
  return profiles[filename] ~= nil
end

-- The role for one connection of a port: the role itself, or for a port with
-- byClass the role for the class the connection is bound with. A role marked
-- boundClass binds again with that class, and one marked stays is left with the
-- original. nil when the connection cannot move.
function M.resolve(role, edge)
  if role.byClass and edge.class ~= role.class then
    return role.byClass[edge.class]
  elseif role.boundClass then
    if not edge.class then
      return nil
    end
    local resolved = {}
    for key, value in pairs(role) do
      resolved[key] = value
    end
    resolved.class = edge.class
    return resolved
  end
  return role
end

-- The profile that identified source, by its model, maker and version.
function M.forSource(source)
  local profile = source and source.origin == identified and profiles[source.file] or nil
  return profile and profile.variants and profile.variants[source.family] or profile
end

-- The replacement's proxy outputs Director connects on its own when it is
-- added, as { proxy = file, port = id }.
function M.autobindOutputs(profile)
  local outputs = {}
  for file, roles in pairs(profile and profile.proxyBindings or {}) do
    for _, role in pairs(roles) do
      if role.autobind then
        outputs[#outputs + 1] = { proxy = file, port = role.new }
      end
    end
  end
  return outputs
end

-- Every family a legacy driver can move to: its own, and one per variant, such
-- as Garage Door for a legacy Blind on a garage door.
function M.families(source)
  local profile = source and source.origin == identified and profiles[source.file] or nil
  local result = { source and source.family }
  for family in pairs(profile and profile.variants or {}) do
    result[#result + 1] = family
  end
  return result
end

-- Where Programming on one of the original's events belongs on the
-- replacement: { event = id } on the driver, { event = id, onProxy = true } on
-- its proxy, { event = id, onProxy = file } on its proxy of that type when the
-- profile lists proxyEvents by proxy file, or { name = name } for the driver's
-- event of that name. nil when the event has no verified equivalent. `name` is
-- the original event's name.
function M.replacementEvent(source, reference, name)
  local profile = M.forSource(source)
  if not profile then
    return nil
  end
  if reference.device == source.id then
    local mapped = profile.events[reference.event]
    if mapped then
      return { event = mapped }
    end
    return profile.eventVariable and type(name) == "string" and { name = name } or nil
  end
  for index, proxy in ipairs(source.proxies or {}) do
    if reference.device == proxy.id then
      if type(profile.proxyEvents) == "table" then
        return profile.proxyEvents[proxy.file] and { event = reference.event, onProxy = proxy.file } or nil
      elseif index > 1 then
        return nil
      elseif profile.proxyEventMap then
        local mapped = profile.proxyEventMap[reference.event]
        return mapped and { event = mapped } or nil
      elseif profile.proxyEvents then
        return { event = reference.event, onProxy = true }
      end
    end
  end
end

-- The old gateway link is a separate connection from the suite Coordinator.
-- A missing or inconsistent edge cannot prove that the old load is detached.
function M.gateway(source)
  local profile = M.forSource(source)
  if not profile then
    return
  end
  return M.gatewayAt(source.id, profile.gateway)
end

-- The input, class and Coordinator port of the original's gateway link.
function M.gatewayLink(source)
  local profile = M.forSource(source)
  return profile and profile.gateway or legacyGateway
end

-- Returns the gateway device, 0 when the link is verifiably empty, or nil when
-- the link cannot be proven.
function M.gatewayAt(id, link)
  local bound, port = contract.boundProvider(id, link.input, link.class)
  if bound == 0 then
    return 0
  elseif not bound or port ~= link.port then
    return
  end
  for _, file in ipairs(link.files) do
    local gateways = C4:GetDevicesByC4iName(file) or {}
    if gateways[bound] or gateways[tostring(bound)] then
      return bound
    end
  end
end

function M.networkAddresses()
  local ok, addresses = pcall(function()
    -- Director exposes the live gateway address here. Project XML returned by
    -- DriverWorks can omit the network bindings present in a Composer backup.
    local connections = C4:GetNetworkConnections()
    assert(type(connections) == "table")
    local result, remaining = {}, 4096
    local function collect(row, depth)
      if type(row) ~= "table" or depth == 0 then
        return
      end
      local device = tonumber(row.deviceid)
      if not contract.integer(device) or not tonumber(row.bindingid) then
        for _, child in pairs(row) do
          remaining = remaining - 1
          assert(remaining >= 0)
          collect(child, depth - 1)
        end
      elseif tonumber(row.bindingid) == 6000 then
        local address = row.address
        local valid = type(address) == "string" and #address <= 253 and address:match("^[%w%.%-]+$")
        result[device] = result[device] == nil and valid or false
      end
    end
    collect(connections, 4)
    return result
  end)
  return ok and addresses or {}
end

function M.canonicalOrigin(url)
  local authority, scheme = haUrl.authority(url)
  if authority then
    local host, port = authority:match("^([^:]+):(%d+)$")
    return scheme
      .. "://"
      .. (host or authority):lower()
      .. ":"
      .. (tonumber(port) or (scheme == "https" and 443 or 80))
  end
end

function M.gatewayOrigin(gateway, addresses)
  local address = addresses[gateway]
  local ok, properties = pcall(GetDeviceProperties, gateway)
  if not address or not ok or type(properties) ~= "table" then
    return nil
  end
  local port = tonumber(properties.Port)
  local tls = properties["Use SSL"]
  if not port or port ~= math.floor(port) or (tls ~= "True" and tls ~= "False") then
    return nil
  end
  return M.canonicalOrigin((tls == "True" and "https://" or "http://") .. address .. ":" .. port)
end

function M.identify(filename, model, manufacturer, version)
  local profile = profiles[filename]
  if
    profile
    and type(model) == "string"
    and model:match("^%s*(.-)%s*$") == profile.model
    and manufacturer == profile.manufacturer
    and (profile.versions and profile.versions[tostring(version)] or tostring(version) == profile.version)
  then
    return profile
  end
end

function M.byFile(filename)
  return profiles[filename]
end

function M.files()
  local result = {}
  for filename in pairs(profiles) do
    result[#result + 1] = filename
  end
  table.sort(result)
  return table.concat(result, ",")
end

-- A target outside the profile's domains is never returned.
local function selectable(profile, value)
  local accepted = profile and profile.domains
  if accepted then
    local domain = contract.endpointDomain(value)
    return domain ~= nil and accepted[domain] == true
  end
  return contract.loadDomain(value) ~= nil
end

-- The original's selection settings: its mode, Manual Entity ID, and the
-- Automatic selection as an entity ID with its label, if any.
local function readSelection(properties)
  local mode = properties["Device Address Selection"]
  local manual, automatic = properties["Entity ID"], properties["Entity ID Selected"]
  if automatic == "[No Devices Selected]" then
    automatic = nil
  end
  local name
  if type(automatic) == "string" and #automatic <= 512 then
    local id, label = automatic:match("^%[([a-z_]+%.[a-z0-9_]+)%]%s+(.+)$")
    if id then
      automatic = id
      name = #label <= 160 and not label:find("%c") and label or nil
    end
  end
  return mode, manual, automatic, name
end

-- Up to two values as distinct entity IDs, in order.
function M.distinctEntities(first, second)
  local entities = {}
  for _, value in ipairs({ first or false, second or false }) do
    if contract.entity(value) and value ~= entities[1] then
      entities[#entities + 1] = value
    end
  end
  return entities
end

-- Every Home Assistant entity the original may use, whatever its family or
-- connections, so another driver's migration waits only for one it may share:
-- an empty list when its settings select none, nil when they cannot be read.
-- A Manual Entity ID and a different Automatic selection both count, since
-- either may be the one in use.
function M.claims(properties, profile, variable)
  if profile and profile.selectionVariable then
    if type(properties) ~= "table" or variable == nil then
      return nil
    end
    return M.distinctEntities(properties["Entity ID"], variable)
  end
  if
    type(properties) ~= "table"
    or type(properties["Entity ID"]) ~= "string" and type(properties["Entity ID Selected"]) ~= "string"
  then
    return nil
  end
  local mode, manual, automatic = readSelection(properties)
  if mode == "Automatic" then
    return M.distinctEntities(automatic)
  end
  return M.distinctEntities(manual, automatic)
end

-- The original's selected entity, or nil, true when its settings name two.
-- variable is the profile's selectionVariable as the original reports it.
function M.selection(properties, profile, variable)
  if type(properties) ~= "table" then
    return
  end
  if profile and profile.selectionVariable then
    local entity = properties["Entity ID"]
    if entity == variable and selectable(profile, entity) then
      return entity
    elseif contract.entity(entity) and contract.entity(variable) then
      return nil, true
    end
    return
  end
  local mode, manual, automatic, name = readSelection(properties)
  local value = mode == "Manual" and manual or mode == "Automatic" and automatic or nil
  if selectable(profile, value) then
    if mode == "Manual" and automatic ~= nil and automatic ~= "" and automatic ~= value then
      return nil, true
    end
    return value, nil, name
  end
end

local lightTypes = {
  ["Auto Detect"] = "Automatic",
  ["On/Off Only"] = "On/off",
  Dimmable = "Dimmable",
  ["Dimmable (CCT)"] = "Dimmable with white temperature",
  ["Color Only"] = "Color",
  ["Color / CCT"] = "Color and white temperature",
}

-- Returns the suite settings to stage, or nil when the defaults apply; false
-- when a saved setting has no verified equivalent; the original values; and,
-- when the profile can say, what the installer should change to migrate.
-- entity is the Home Assistant entity the replacement will control; events
-- maps the original's event IDs to the names it published, or is nil when
-- they could not be read.
function M.familySettings(properties, profile, entity, events)
  if not (profile and profile.settings) then
    return nil, true
  end
  if type(properties) ~= "table" then
    return nil, false
  end
  -- An empty property reads back as an empty table; each profile sees "".
  local read = {}
  for name, value in pairs(properties) do
    read[name] = type(value) == "table" and next(value) == nil and "" or value
  end
  local settings, mapped, original, issue = profile.settings(read, entity, events)
  -- The replacement receives the settings as a JSON object.
  return settings and codec.object(settings), mapped, original, not mapped and issue or nil
end

function M.lightSettings(properties)
  if type(properties) ~= "table" then
    return
  end
  local kind, format = lightTypes[properties["Light Type"]], properties["Preferred Color Mode"]
  local low = tonumber(properties["Color Temperature (K) - Minimum"])
  local high = tonumber(properties["Color Temperature (K) - Maximum"])
  if
    kind
    and (format == "HS" or format == "RGB" or format == "XY")
    and low
    and high
    and low >= 1000
    and high <= 9000
    and low < high
    and low == math.floor(low)
    and high == math.floor(high)
  then
    return { kind = kind, format = format, minK = low, maxK = high }
  end
end

-- The light's saved type, color format and white range become the suite
-- Light's compatibility overrides. An on/off light controlling a switch needs
-- none; any other light without a valid mapping cannot migrate yet.
profiles[identity.file("light")].settings = function(properties, entity)
  local source = M.lightSettings(properties)
  local original = source and { kind = source.kind } or nil
  if source and source.kind == "On/off" and contract.loadDomain(entity) ~= "light" then
    return nil, true, original
  end
  if not source then
    local _, _, _, issue = unmatched("Light Type, Preferred Color Mode or color temperature range")
    return nil, false, original, issue
  end
  local settings = require("ha.light-compatibility").migrationSettings(entity, source)
  if not settings then
    return nil,
      false,
      original,
      "The original driver’s Light Type, Preferred Color Mode or color temperature range doesn’t fit the light"
        .. " Home Assistant reports. Check them in the original’s Properties in Composer, then refresh the list."
  end
  -- The overrides carry the original type, format and range unchanged.
  local same = {}
  for name, value in pairs(settings) do
    same[name] = value
  end
  return settings, true, same
end

return M
