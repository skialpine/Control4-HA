-- Native fan control based on the capabilities and speed reported by Home Assistant.
require("lib.utils")
local bit = require("bit")
local contract = require("ha.contract")
local codec = require("ha.codec")
local Adapter = require("ha.endpoint-adapter")
local values = require("lib.values")
local families = require("ha.endpoint-families")
local persist = require("lib.persist")

local proxy = 5001
local power = { ON = "turn_on", OFF = "turn_off", TOGGLE = "toggle" }
local buttons = { [200] = "turn_on", [201] = "turn_off", [202] = "toggle" }
local cycleButtons = { [203] = 1, [204] = -1 }
local cycleThrough = 205
local definition = { family = "fan" }
local setSpeedFeature, oscillateFeature, presetFeature = 1, 2, 8
local oscillationOn, oscillationOff, presetPrefix = "Oscillation on", "Oscillation off", "Preset · "

-- Legacy fan Speeds, thresholds and power-on setting carry over during migration.
local speedChoices = {}
for count = 2, 9 do
  speedChoices[tostring(count)] = true
end
definition.migrationSettings = {
  domain = "fan",
  properties = {
    Speeds = speedChoices,
    ["Speed thresholds"] = function(value)
      return type(value) == "string" and #value <= 64 and (value == "" or value:match("^[%d,]+$") ~= nil)
    end,
    ["Power on speed"] = { ["Previous speed"] = true, ["Preset speed"] = true },
  },
}

function definition.supports(entity)
  return contract.entityDomain(entity) == "fan"
end

local function percent(value)
  if type(value) == "number" and value >= 0 and value <= 100 and value == math.floor(value) then
    return value
  end
end

local function reportedFeatures(features)
  if type(features) ~= "number" or features < 0 or features > 2147483647 or features ~= math.floor(features) then
    return 0
  end
  return features
end

-- An installer or BP variant can fix the speed count Programming uses.
local function fixedSpeeds()
  local count = tonumber(Properties["Speeds"])
  if count and count >= 2 and count <= 9 and count == math.floor(count) then
    return count
  end
end

-- Optional installer thresholds: the highest percentage of each speed below
-- the top one, as the legacy fan drivers saved them. Blank uses even steps.
local function thresholds(count)
  local raw = Properties["Speed thresholds"]
  if not fixedSpeeds() or type(raw) ~= "string" or raw == "" or count < 2 then
    return nil
  end
  local list, last = {}, 0
  for item in (raw .. ","):gmatch("%s*([^,]*)%s*,") do
    local value = tonumber(item)
    if not value or value ~= math.floor(value) or value <= last or value >= 100 then
      return nil
    end
    list[#list + 1], last = value, value
  end
  return #list == count - 1 and list or nil
end

local function percentFor(speed, count)
  if count == 0 then
    return speed
  end
  local steps = thresholds(count)
  if steps then
    return steps[speed] or 100
  end
  -- Home Assistant maps each ordered speed to its integer percentage boundary.
  return math.floor(speed * 100 / count)
end

-- Each speed covers the percentages up to its boundary, as Home Assistant maps them.
local function speedFor(percentage, count)
  if count == 0 then
    return percentage
  end
  for speed = 1, count - 1 do
    if percentage <= percentFor(speed, count) then
      return speed
    end
  end
  return count
end

-- The speed count Home Assistant reports.
local function reportedCount(features, step)
  if bit.band(features, setSpeedFeature) == 0 then
    return 1
  end
  if type(step) == "number" and step >= 1 and step <= 100 then
    local count = 100 / step
    local rounded = math.floor(count + 0.5)
    if rounded <= 9 and math.abs(count - rounded) < 0.01 then
      return rounded
    end
  end
  -- Zero is the fan proxy capability for a percentage scale.
  return 0
end

local function presetModes(features, raw)
  if bit.band(features, presetFeature) == 0 or not codec.isArray(raw) or #raw > 64 then
    return {}
  end
  local names, seen = {}, {}
  for _, name in ipairs(raw) do
    if type(name) == "string" and #name > 0 and #name <= 120 and not name:find("%c") and not seen[name] then
      seen[name] = true
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names, seen
end

function definition.decode(raw, attributes)
  if raw ~= "on" and raw ~= "off" then
    return nil
  end
  local features = reportedFeatures(attributes.supported_features)
  local reportedLevels = reportedCount(features, attributes.percentage_step)
  local count = reportedLevels ~= 1 and fixedSpeeds() or reportedLevels
  local on = raw == "on"
  local percentage, speed
  if not on then
    percentage, speed = 0, 0
  elseif count == 1 then
    speed = 1
  else
    local reported = percent(attributes.percentage)
    if reported and reported > 0 then
      percentage = reported
      speed = speedFor(percentage, count)
    end
  end
  local label = not on and "Off" or percentage and ("On · " .. percentage .. "%") or "On"
  local canOscillate = bit.band(features, oscillateFeature) ~= 0
  local oscillating
  if canOscillate and type(attributes.oscillating) == "boolean" then
    oscillating = attributes.oscillating
  end
  local presets, known = presetModes(features, attributes.preset_modes)
  return {
    on = on,
    percentage = percentage,
    speed = speed,
    levels = count,
    reportedLevels = reportedLevels,
    label = label,
    canOscillate = canOscillate,
    oscillating = oscillating,
    presets = presets,
    preset = known and known[attributes.preset_mode] and attributes.preset_mode or nil,
  }
end

function definition.same(current, previous)
  return current.on == previous.on
    and current.percentage == previous.percentage
    and current.speed == previous.speed
    and current.levels == previous.levels
    and current.canOscillate == previous.canOscillate
    and current.oscillating == previous.oscillating
    and current.preset == previous.preset
    and table.concat(current.presets, "\n") == table.concat(previous.presets, "\n")
end

local function options(state)
  local list = {}
  if state then
    if state.canOscillate then
      list[#list + 1] = oscillationOn
      list[#list + 1] = oscillationOff
    end
    for _, name in ipairs(state.presets) do
      list[#list + 1] = presetPrefix .. name
    end
  end
  return list
end

local CANNOT_OSCILLATE = "This fan can't oscillate."

-- Why the fan can't take an option: it can't oscillate, or it has no such preset.
local function optionRefusal(adapter, state, option)
  if option == oscillationOn or option == oscillationOff then
    return adapter:refuse(CANNOT_OSCILLATE)
  elseif type(option) ~= "string" then
    return adapter:refuse("Choose an option for this fan.")
  elseif #state.presets == 0 then
    return adapter:refuse("This fan has no presets.")
  end
  local name = option:sub(1, #presetPrefix) == presetPrefix and option:sub(#presetPrefix + 1) or option
  return adapter:refuse(
    ("%s is not a preset this fan offers. Choose one of: %s."):format(name, table.concat(state.presets, ", "))
  )
end

local function setOption(adapter, option)
  local state = adapter:confirmed()
  if not state then
    return adapter:unready()
  end
  if state.canOscillate and (option == oscillationOn or option == oscillationOff) then
    return adapter:command("oscillate", { oscillating = option == oscillationOn })
  end
  for _, name in ipairs(state.presets) do
    if option == presetPrefix .. name then
      return adapter:command("set_preset_mode", { preset_mode = name })
    end
  end
  return optionRefusal(adapter, state, option)
end

-- The top speed: a percentage fan (zero levels) has a speed per percent.
local function topSpeed(state)
  return state.levels == 0 and 100 or state.levels
end

local function setSpeed(adapter, state, speed)
  if not speed or speed < 0 or speed > topSpeed(state) or speed ~= math.floor(speed) then
    return adapter:refuse("Choose a fan speed from 0 to " .. topSpeed(state) .. ".")
  end
  if speed == 0 then
    return adapter:command("turn_off", {})
  elseif state.levels == 1 then
    return adapter:command("turn_on", {})
  end
  return adapter:command("set_percentage", { percentage = percentFor(speed, state.levels) })
end

local presetKey = "HA.Fan.PresetSpeed"

-- The Control4 preset speed, defaulting to the highest available speed.
local function presetSpeed(state)
  local saved = tonumber(persist:get(presetKey))
  local top = state and topSpeed(state) > 1 and topSpeed(state) or nil
  if saved and top and saved >= 1 and saved <= top then
    return saved
  end
  return top
end

-- The speed the proxy last showed.
local shown

-- The speed the proxy shows. A fan that is on with no percentage, as many
-- report in a preset mode such as auto, keeps its last speed, or else the
-- preset speed, so Control4 does not show it off.
local function shownSpeed(state)
  if state.speed ~= nil or not state.on then
    return state.speed
  end
  if shown and shown >= 1 and shown <= topSpeed(state) then
    return shown
  end
  return presetSpeed(state) or 1
end

local function publishProxy(state, previous)
  if not state or not previous then
    C4:SendToProxy(proxy, "ONLINE_CHANGED", { STATE = state ~= nil }, "NOTIFY")
  end
  if not state then
    return
  end
  if not previous or state.levels ~= previous.levels then
    C4:SendToProxy(proxy, "DYNAMIC_CAPABILITIES_CHANGED", { DISCRETE_LEVELS = state.levels }, "NOTIFY")
  end
  local speed = shownSpeed(state)
  if speed ~= nil and (not previous or speed ~= shown or state.levels ~= previous.levels) then
    C4:SendToProxy(proxy, "CURRENT_SPEED", { SPEED = speed }, "NOTIFY")
    shown = speed
  end
end

-- The speed a power-on request starts at: nil lets Home Assistant resume.
local function onPercentage(state, fromButton)
  if not state or state.levels == 1 then
    return nil
  end
  -- BP Fan sent full speed from Toggle and the Top button link.
  if fromButton and Properties["Toggle and button speed"] == "Full speed" then
    return 100
  end
  -- The legacy fans could start at the Control4 preset speed.
  if Properties["Power on speed"] == "Preset speed" then
    local preset = presetSpeed(state)
    return preset and percentFor(preset, state.levels) or nil
  end
end

-- Without a chosen starting speed, Home Assistant's own on and toggle apply.
local function powerAction(adapter, action, fromButton)
  local state = adapter:confirmed()
  local percentage = onPercentage(state, fromButton or action == "toggle")
  if not percentage then
    return adapter:command(action, {})
  elseif action == "toggle" and state.on then
    return adapter:command("turn_off", {})
  end
  return adapter:command("set_percentage", { percentage = percentage })
end

-- Cycling starts from the speed Control4 shows, which a fan in a preset mode
-- reports without a percentage.
local function cycle(adapter, step)
  local state = adapter:confirmed()
  if not state then
    return adapter:unready()
  end
  local speed = shownSpeed(state)
  if not (speed and topSpeed(state) > 1) then
    return false
  end
  local target = speed + step
  if target < 0 or target > topSpeed(state) then
    return false
  end
  return setSpeed(adapter, state, target)
end

local seededKey = "HA.Fan.SpeedsSeeded"

-- On the first suite start, keep the speed count and button behavior of the
-- BP package this device was updated from.
local function seedPredecessor()
  if persist:get(seededKey) then
    return
  end
  persist:set(seededKey, true)
  -- GetDriverFileName is absent on some controller OS versions.
  local file = C4.GetDriverFileName and C4:GetDriverFileName()
  if type(file) ~= "string" then
    local device = C4:GetDeviceID()
    local rows = C4:GetDevices({ DeviceIds = tostring(device) }) or {}
    local row = rows[device] or rows[tostring(device)]
    file = row and row.driverFileName
  end
  local package, speeds = families.fan, nil
  for _, variant in ipairs(package.variants) do
    if variant.file == file then
      speeds = variant.speeds
    end
  end
  if not speeds and file == package.file and (Properties["Entity ID"] or "") ~= "" then
    speeds = package.speeds
  end
  if speeds and Properties["Speeds"] ~= nil then
    UpdateProperty("Speeds", tostring(speeds))
    UpdateProperty("Toggle and button speed", "Full speed")
  end
end

local function recount(adapter)
  local state = adapter.state
  if not state or state.levels == 1 then
    return
  end
  local previous = {}
  for key, value in pairs(state) do
    previous[key] = value
  end
  state.levels = fixedSpeeds() or state.reportedLevels
  if state.percentage then
    state.speed = speedFor(state.percentage, state.levels)
  end
  adapter:publish(state, previous, "state")
end

-- Speed thresholds apply only to a fixed speed count.
definition.managedProperties = { "Speed thresholds" }
function definition.offersProperty(_, name)
  return name == "Speed thresholds" and fixedSpeeds() ~= nil
end

function definition.install(adapter)
  seedPredecessor()
  for _, name in ipairs({ "Speeds", "Speed_thresholds" }) do
    adapter:handle(OPC, name, function()
      adapter:refreshProperties()
      recount(adapter)
    end)
  end
  local commands = { Turn_On = power.ON, Turn_Off = power.OFF, Toggle = power.TOGGLE }
  for name, action in pairs(commands) do
    adapter:handle(EC, name, function()
      return action == power.OFF and adapter:command(action, {}) or powerAction(adapter, action)
    end)
  end
  adapter:handle(GCPL, "Set_Fan_Option", function(parameter)
    return parameter == "Option" and options(adapter:confirmed()) or {}
  end)
  adapter:handle(EC, "Set_Fan_Option", function(params)
    return setOption(adapter, params.Option)
  end)
  -- The legacy fans' Programming commands, kept under their names.
  adapter:handle(EC, "Oscillate", function(params)
    local state = adapter:confirmed()
    if not state then
      return adapter:unready()
    end
    local value = params.Oscillation
    if not state.canOscillate then
      return adapter:refuse(CANNOT_OSCILLATE)
    elseif value ~= "True" and value ~= "False" then
      return adapter:refuse("Choose True or False for Oscillation.")
    end
    return adapter:command("oscillate", { oscillating = value == "True" })
  end)
  adapter:handle(GCPL, "Set_Preset", function(parameter)
    local state = adapter:confirmed()
    return parameter == "Preset" and state and state.presets or {}
  end)
  adapter:handle(EC, "Set_Preset", function(params)
    return setOption(adapter, presetPrefix .. tostring(params.Preset))
  end)
  for binding, action in pairs(buttons) do
    adapter:handle(RFP, binding, function(_, command, params)
      if command == "DO_CLICK" or (command == "BUTTON_ACTION" and tonumber(params.ACTION) == 2) then
        return action == power.OFF and adapter:command(action, {}) or powerAction(adapter, action, true)
      end
    end)
  end
  -- Each press turns the fan on, steps up a speed, then turns it off after the top speed.
  adapter:handle(RFP, cycleThrough, function(_, command, params)
    if command == "DO_CLICK" or (command == "BUTTON_ACTION" and tonumber(params.ACTION) == 2) then
      local state = adapter:confirmed()
      if not state then
        return adapter:unready()
      elseif not state.on then
        return powerAction(adapter, power.ON)
      end
      local speed = shownSpeed(state)
      if speed < topSpeed(state) then
        return setSpeed(adapter, state, speed + 1)
      end
      return adapter:command(power.OFF, {})
    end
  end)
  for binding, step in pairs(cycleButtons) do
    adapter:handle(RFP, binding, function(_, command, params)
      if command == "DO_CLICK" or (command == "BUTTON_ACTION" and tonumber(params.ACTION) == 2) then
        return cycle(adapter, step)
      end
    end)
  end
  adapter:handle(TC, "IS_AVAILABLE", function()
    return adapter:confirmed() ~= nil
  end)
  adapter:handle(RFP, proxy, function(_, command, params)
    if command == "ON" or command == "TOGGLE" then
      return powerAction(adapter, power[command])
    elseif power[command] then
      return adapter:command(power[command], {})
    elseif command == "DESIGNATE_PRESET" then
      local preset = tonumber(params.PRESET)
      local current = adapter:confirmed()
      if preset and preset == math.floor(preset) and preset >= 1 and (not current or preset <= topSpeed(current)) then
        persist:set(presetKey, preset)
        C4:SendToProxy(proxy, "PRESET_SPEED", { SPEED = preset }, "NOTIFY")
        return true
      end
      return adapter:refuse(
        current and "Choose a preset speed from 1 to " .. topSpeed(current) .. "."
          or "Choose a preset speed of 1 or more."
      )
    end
    local state = adapter:confirmed()
    if command == "GET_CURRENT_STATE" then
      publishProxy(state)
    elseif command == "GET_SETUP" then
      local count = state and state.levels or 1
      local preset = presetSpeed(state)
      return (
        "<fan_setup><speeds_count>%d</speeds_count><can_reverse>false</can_reverse>"
        .. "<can_set_preset>%s</can_set_preset>%s</fan_setup>"
      ):format(
        count,
        preset and "true" or "false",
        preset and ("<preset_speed>%d</preset_speed>"):format(preset) or ""
      )
    elseif command == "GET_STATE" then
      local speed = state and shownSpeed(state)
      if speed then
        return ("<fan_state><current_speed>%d</current_speed></fan_state>"):format(speed)
      end
    elseif command == "SET_SPEED" then
      if not state then
        return adapter:unready()
      end
      return setSpeed(adapter, state, tonumber(params.SPEED))
    elseif command == "CYCLE_SPEED_UP" then
      return cycle(adapter, 1)
    elseif command == "CYCLE_SPEED_DOWN" then
      return cycle(adapter, -1)
    end
  end)
end

function definition.publish(state, previous, kind)
  values:update("Speed Reported", state ~= nil and state.percentage ~= nil, "BOOL")
  if state and state.percentage ~= nil then
    values:update("Speed Percent", state.percentage, "NUMBER")
  end
  if
    (state and state.canOscillate)
    or (previous and previous.canOscillate)
    or (kind == "initial" and values:getValue("Oscillation state"))
  then
    local oscillating = state and state.oscillating
    local status = oscillating == true and "On" or oscillating == false and "Off" or "Unavailable"
    values:update("Oscillation state", status, "STRING")
  end
  if
    (state and #state.presets > 0)
    or (previous and #previous.presets > 0)
    or (kind == "initial" and values:getValue("Fan preset"))
  then
    values:update("Fan preset", state and state.preset or "", "STRING")
  end
  publishProxy(state, previous)
  if kind == "lost" then
    C4:FireEventByID(1002)
  end
end

return {
  new = function()
    return Adapter.new(definition)
  end,
}
