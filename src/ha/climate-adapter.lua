-- ThermostatV2 presentation and standard Home Assistant climate actions.
local endpoint = require("ha.endpoint-adapter")
local contract = require("ha.contract")
local codec = require("ha.codec")
local comfort = require("ha.climate-comfort")
local humidityControl = require("ha.humidity-control")
local Thermostat = require("lib.thermostat")
local ThermostatScale = require("lib.thermostat.scale")
local values = require("lib.values")

local modes = {
  off = "Off",
  heat = "Heat",
  cool = "Cool",
  heat_cool = "Heat/Cool",
  auto = "Auto",
  dry = "Dry",
  fan_only = "Fan Only",
}
local actions = {
  heating = "Heating",
  cooling = "Cooling",
  idle = "Idle",
  off = "Off",
  fan = "Fan",
  drying = "Drying",
  defrosting = "Defrosting",
  preheating = "Preheating",
}
-- Home Assistant prefixes its units with a degree sign; the template reads the rest.
local function scale(raw)
  local letter = type(raw) == "string" and TemperatureScaleLetter((raw:gsub("^°", ""))) or nil
  return (letter == "C" or letter == "F") and letter or nil
end

local function number(raw, low, high)
  local value = tonumber(raw)
  return value and value >= low and value <= high and value or nil
end

local function degrees(raw)
  return number(raw, -200, 500)
end

local function convert(value, from, to)
  if from == to then
    return value
  end
  return from == "C" and ThermostatScale.c2f(value) or ThermostatScale.f2c(value)
end

local function keys(raw, labels)
  local list, byLabel, allowed, ordered = {}, {}, {}, {}
  if codec.isArray(raw) then
    for index = 1, math.min(#raw, 32) do
      local item = raw[index]
      if comfort.optionName(item) then
        local label = not labels and item or labels[item]
        if label and not allowed[item] and not byLabel[label:lower()] then
          allowed[item], byLabel[label:lower()] = true, item
          list[#list + 1] = label
          ordered[#ordered + 1] = item
        end
      end
    end
  end
  return { allowed = allowed, byLabel = byLabel, list = list, keys = ordered, csv = table.concat(list, ",") }
end

-- The legacy climate driver could narrow the setpoint range. Every thermostat
-- offers that; the custom limits never widen Home Assistant's own range.
local function customLimits()
  if Properties["Custom setpoint limits"] ~= "On" then
    return nil
  end
  local low, high = tonumber(Properties["Custom setpoint minimum"]), tonumber(Properties["Custom setpoint maximum"])
  if low and high and low < high then
    return { minimum = low, maximum = high }
  end
end

local function customLimit(name, reported, pick)
  local limits = customLimits()
  if reported == nil or not limits then
    return reported
  end
  return pick(reported, limits[name])
end

-- Home Assistant's setpoint range, narrowed by the custom limits. Limits that
-- leave no range, such as values in the other temperature unit, are ignored.
local function setpointRange(attrs)
  local reportedMinimum, reportedMaximum = degrees(attrs.min_temp), degrees(attrs.max_temp)
  local minimum = customLimit("minimum", reportedMinimum, math.max)
  local maximum = customLimit("maximum", reportedMaximum, math.min)
  if minimum and maximum and minimum >= maximum then
    return { minimum = reportedMinimum, maximum = reportedMaximum }
  end
  return { minimum = minimum, maximum = maximum }
end

local function decode(state, attrs)
  if not modes[state] then
    return nil
  end
  local range = setpointRange(attrs)
  local features = number(attrs.supported_features, 0, 2147483647) or 0
  local supported = function(flag)
    return features == math.floor(features) and bit.band(features, flag) ~= 0
  end
  return {
    label = modes[state],
    mode = state,
    action = actions[attrs.hvac_action],
    hvac = keys(attrs.hvac_modes, modes),
    fans = keys(supported(8) and attrs.fan_modes),
    fan = type(attrs.fan_mode) == "string" and attrs.fan_mode or nil,
    presets = keys(supported(16) and attrs.preset_modes),
    preset = type(attrs.preset_mode) == "string" and attrs.preset_mode or nil,
    swings = keys(supported(32) and attrs.swing_modes),
    swing = type(attrs.swing_mode) == "string" and attrs.swing_mode or nil,
    unit = scale(attrs.temperature_unit) or scale(attrs.unit_of_measurement),
    temperature = degrees(attrs.current_temperature),
    minimum = range.minimum,
    maximum = range.maximum,
    step = number(attrs.target_temp_step, 0.01, 20),
    single = supported(1) and degrees(attrs.temperature) or nil,
    low = supported(2) and degrees(attrs.target_temp_low) or nil,
    high = supported(2) and degrees(attrs.target_temp_high) or nil,
    humidity = number(attrs.current_humidity, 0, 100),
    targetHumidity = supported(4) and number(attrs.humidity or attrs.target_humidity, 0, 100) or nil,
    minimumHumidity = number(attrs.min_humidity, 0, 100) or 0,
    maximumHumidity = number(attrs.max_humidity, 0, 100) or 100,
    humidityStep = number(attrs.target_humidity_step, 1, 50),
    canSetHumidity = supported(4),
    canSingle = supported(1),
    canRange = supported(2),
  }
end

local function validRange(state)
  return state.low ~= nil and state.high ~= nil and state.low <= state.high
end

local function usesRange(state)
  return state and validRange(state) and (state.mode == "heat_cool" or state.single == nil)
end

local function equalRange(left, right)
  return left and right and left.low == right.low and left.high == right.high
end

local function sameRangeScope(adapter, intent, state)
  return usesRange(state)
    and adapter.generation == intent.generation
    and state.mode == intent.mode
    and state.unit == intent.unit
end

local function sendRange(adapter, intent, state)
  local requested = intent.desired
  if not state.minimum or not state.maximum or requested.low < state.minimum or requested.high > state.maximum then
    adapter.rangeIntent = nil
    return false
  end
  intent.inFlight, intent.baseline, intent.previous = true, state, intent.accepted
  local sent = adapter:command(
    "set_temperature",
    { target_temp_low = requested.low, target_temp_high = requested.high },
    function(status)
      if adapter.rangeIntent ~= intent then
        return
      end
      local current = adapter:confirmed()
      intent.inFlight = false
      if status ~= "accepted" or not sameRangeScope(adapter, intent, current) then
        adapter.rangeIntent = nil
      else
        intent.accepted = requested
        if not equalRange(requested, intent.desired) then
          -- Home Assistant requires a full pair. Wait for the first service
          -- result before sending the latest edits, even if feedback is delayed.
          sendRange(adapter, intent, current)
        elseif equalRange(current, requested) then
          adapter.rangeIntent = nil
        end
      end
    end
  )
  if not sent then
    adapter.rangeIntent = nil
  end
  return sent
end

local function setRangePoint(adapter, state, role, value)
  if role == "single" then
    return false
  end
  local intent = adapter.rangeIntent
  if intent then
    local awaitingFeedback = not equalRange(state, intent.desired)
      and (equalRange(state, intent.baseline) or equalRange(state, intent.previous))
    if not sameRangeScope(adapter, intent, state) or not intent.inFlight and not awaitingFeedback then
      adapter.rangeIntent = nil
      intent = nil
    end
  end
  local base = intent and intent.desired or state
  local low, high = role == "heat" and value or base.low, role == "cool" and value or base.high
  if low > high then
    return false
  end
  intent = intent or { generation = adapter.generation, mode = state.mode, unit = state.unit }
  intent.desired = { low = low, high = high }
  adapter.rangeIntent = intent
  return intent.inFlight or sendRange(adapter, intent, state)
end

local function target(state, parameters)
  local unit = state.unit
  if not unit or not state.minimum or not state.maximum then
    return nil
  end
  local preferred = unit == "C" and "CELSIUS" or "FAHRENHEIT"
  local alternative = unit == "C" and "FAHRENHEIT" or "CELSIUS"
  local value = degrees(parameters[preferred])
  if not value and parameters[preferred] == nil then
    local source = scale(alternative)
    value = degrees(parameters[alternative])
    if not value then
      source = scale(parameters.SCALE)
      value = degrees(parameters.SETPOINT)
    end
    if not value or not source then
      return nil
    end
    value = convert(value, source, unit)
  end
  if not value or value < state.minimum - 0.000001 or value > state.maximum + 0.000001 then
    return nil
  end
  if state.step then
    value = state.minimum + math.floor((value - state.minimum) / state.step + 0.5) * state.step
  end
  if value >= state.minimum and value <= state.maximum then
    return value
  end
end

-- The humidity controls and the entity that owns them: a linked Home Assistant
-- humidifier, such as an ecobee's, or else the thermostat's own target humidity.
-- A linked humidifier that is unavailable offers none.
local function humidity(adapter, state)
  local linked, entity = adapter:helper("humidifier")
  if entity then
    return humidityControl.fromHumidifier(linked),
      function(action, parameters, onResult)
        -- Report the humidifier's outcome as the thermostat's own commands do.
        return adapter:helperCommand("humidifier", action, parameters, function(result, latest)
          if latest and adapter.onResult then
            adapter.onResult(result)
          end
          if onResult then
            onResult(result)
          end
        end)
      end
  end
  return humidityControl.fromClimate(state),
    function(action, parameters, onResult)
      return adapter:command(action, parameters, onResult)
    end
end

local function setTargetHumidity(adapter, raw)
  local control, send = humidity(adapter, adapter:confirmed())
  local value, reason = humidityControl.target(control, raw)
  if not value then
    return humidityControl.refuse(reason)
  end
  return send("set_humidity", { humidity = value })
end

local function precision(name)
  local value = tonumber(Properties[name])
  return value and value > 0 and value <= 5 and value or nil
end

-- The native resolution never claims finer steps than Home Assistant accepts.
local function resolution(state, unit)
  local step = state.step
    and state.unit
    and (unit == state.unit and state.step or state.step * (unit == "F" and 9 / 5 or 5 / 9))
  local value = math.max(step or 0, precision("Setpoint Precision") or 0)
  return value > 0 and value or nil
end

-- A preset's temperature request in the mode it selects, or nil when it has none.
local function presetTemperature(state, mode, preset)
  local function value(role)
    local celsius, fahrenheit = tonumber(preset[role .. "_setpoint_c"]), tonumber(preset[role .. "_setpoint_f"])
    if celsius == nil and fahrenheit == nil then
      return nil
    end
    return target(state, { CELSIUS = celsius, FAHRENHEIT = fahrenheit })
  end
  local heat, cool, single = value("heat"), value("cool"), value("single")
  if state.canRange and (mode == "heat_cool" or not state.canSingle) and (heat or cool) then
    local low, high = heat or state.low, cool or state.high
    if low and high and low <= high then
      return { target_temp_low = low, target_temp_high = high }
    end
    return nil
  end
  local chosen = single or (mode == "heat" and heat) or (mode == "cool" and cool) or nil
  if state.canSingle and chosen then
    return { temperature = chosen }
  end
end

local core = { convert = convert, modeLabels = modes, resolution = resolution, presetTemperature = presetTemperature }

local extraOptions = { comfortSwitch = "comfort", presetMode = "preset_mode", swingMode = "swing_mode" }

local function publishOptions(adapter, state)
  comfort.updateComfortLists(adapter)
  if Properties["Comfort Status"] ~= nil then
    UpdateProperty("Comfort Status", comfort.status(adapter))
  end
  if not state then
    return
  end
  local control = humidity(adapter, state)
  local device, report = humidityControl.describe(control, state.humidity or (control and control.current))
  local unit = state.unit
  local range = unit and usesRange(state)
  local single = unit and state.single
  local function celsius(value)
    return unit and value and convert(value, unit, "C") or nil
  end
  device.setpoints = range and "dual" or single and "single" or "none"
  device.ranges = {}
  if unit and state.minimum and state.maximum then
    local limits = { min = celsius(state.minimum), max = celsius(state.maximum) }
    if range then
      device.ranges.heat, device.ranges.cool = limits, limits
    elseif single then
      device.ranges.single = limits
    end
    device.setpointOrigin = limits.min
  end
  local display = precision("Display Precision")
  device.temperatureResolution = display
    and {
      c = display >= 1 and 0.5 or display,
      f = display <= 0.1 and 0.2 or 1,
    }
  local resolutionC, resolutionF = resolution(state, "C"), resolution(state, "F")
  if resolutionC and resolutionF then
    device.setpointResolution = {
      c = ThermostatScale.resolution(resolutionC).c,
      f = ThermostatScale.resolution(resolutionF * 5 / 9).f,
    }
  end
  device.step = state.step and (unit == "F" and state.step * 5 / 9 or state.step) or nil
  device.hvacModes = state.hvac.list
  device.fanModes = state.fans.list
  device.holdModes = comfort.holdModes()
  device.schedule = Properties["Scheduling Enabled"] == "True"
  device.presets = true
  device.temperature = celsius(state.temperature) ~= nil
  device.reportScale = unit
  local presetFacts = table.concat({
    unit or "",
    state.minimum or "",
    state.maximum or "",
    tostring(state.canSingle),
    tostring(state.canRange),
    resolutionC or "",
    resolutionF or "",
    state.hvac.csv,
    state.fans.csv,
    state.presets.csv,
    state.swings.csv,
  }, "\0")
  if adapter.presetFacts ~= presetFacts then
    adapter.presetFacts, adapter.presetFieldsXml = presetFacts, comfort.presetFieldsXml(state, core)
  end
  device.presetFieldsXml = adapter.presetFieldsXml
  device.extras, report.extras = comfort.extras(adapter, state)
  device.feedback = { confirmedOnly = true }
  report.kind, report.complete = "final", true
  report.temperature = celsius(state.temperature)
  report.single = not range and celsius(single) or nil
  report.heat = range and celsius(state.low) or nil
  report.cool = range and celsius(state.high) or nil
  report.hvacMode = state.label
  report.hvacState = state.action or (state.mode == "off" and "Off" or "Idle")
  local fan = comfort.current(state, "fans", "fan")
  report.fanMode = fan ~= "" and fan or nil
  report.holdMode = adapter.hold.mode
  adapter.thermostat:declare(device, true)
  adapter.thermostat:report(report)
  values:update("Target humidity", control and control.target or -1, "NUMBER")
end

local function refresh(adapter)
  publishOptions(adapter, adapter:confirmed())
end

local function comfortChoices(adapter)
  local state = adapter:confirmed()
  local list, seen = {}, {}
  local mapping = comfort.comfort(adapter)
  for _, name in ipairs(mapping and mapping.list or {}) do
    list[#list + 1], seen[name:lower()] = name, true
  end
  for _, label in ipairs(state and state.presets.list or {}) do
    if not seen[label:lower()] then
      list[#list + 1] = label
    end
  end
  return list
end

-- Saved BP scripts select Home, Away or Sleep through the mode helper. Any
-- other name is a Home Assistant preset on the thermostat itself.
local function setComfort(adapter, raw)
  local mapping = comfort.comfort(adapter)
  if mapping and type(raw) == "string" then
    for _, name in ipairs(mapping.list) do
      if name:lower() == raw:lower() then
        return comfort.selectComfort(adapter, name)
      end
    end
  end
  return comfort.selectOption(adapter, "preset_mode", raw)
end

local function extra(adapter, id, value)
  local option = extraOptions[id]
  if option == "comfort" then
    return comfort.selectComfort(adapter, value)
  elseif option then
    return comfort.selectOption(adapter, option, value)
  end
  return false
end

local function sendState(adapter, command)
  local state = adapter:confirmed()
  if not state then
    return false
  end
  local set = command.sets
  if set.hvacMode then
    return comfort.selectOption(adapter, "hvac_mode", command.hvacMode)
  elseif set.fanMode then
    return comfort.selectOption(adapter, "fan_mode", command.fanMode)
  end
  local kind = set.heat and "heat" or set.cool and "cool" or set.single and "single"
  if not kind then
    local control, send = humidity(adapter, state)
    return humidityControl.send(control, command, send)
  end
  if not state.unit then
    return false
  end
  local native = convert(command[kind], "C", state.unit)
  local value = target(state, { SETPOINT = native, SCALE = state.unit })
  if not value then
    return false
  end
  local sent
  if usesRange(state) then
    sent = setRangePoint(adapter, state, kind, value)
  elseif kind == "single" and state.single then
    sent = adapter:command("set_temperature", { temperature = value })
  end
  if sent then
    comfort.manualChange(adapter)
  end
  return sent == true
end

local function install(adapter)
  -- Reread the thermostat so changed custom limits apply at once.
  for _, name in ipairs({ "Custom setpoint limits", "Custom setpoint minimum", "Custom setpoint maximum" }) do
    adapter:handle(OPC, (name:gsub("%W+", "_")), function()
      adapter:refreshProperties()
      return adapter.consumer ~= nil and adapter.entity ~= nil and adapter.consumer:refreshSelected()
    end)
  end
  adapter:handle(EC, "Set_Comfort_Setting", function(parameters)
    return setComfort(adapter, parameters.Mode)
  end)
  adapter:handle(GCPL, "Set_Comfort_Setting", function()
    return comfortChoices(adapter)
  end)
  adapter:handle(EC, "Set_Swing_Mode", function(parameters)
    return comfort.selectOption(adapter, "swing_mode", parameters.Mode)
  end)
  adapter:handle(GCPL, "Set_Swing_Mode", function()
    local state = adapter:confirmed()
    return state and state.swings.list or {}
  end)
  adapter:handle(EC, "Set_Target_Humidity", function(parameters)
    return setTargetHumidity(adapter, parameters.Percent)
  end)
  values:setCallback("FORCED_STATE", function(value)
    -- BP Thermostat let Programming override the displayed HVAC state.
    if type(value) == "string" and value ~= "" and #value <= 32 then
      adapter.thermostat:showAction(value)
    end
  end)
  comfort.install(adapter, function()
    refresh(adapter)
  end)
  adapter.thermostat:start()
end

local function publish(state, previous, kind, adapter)
  if kind == "lost" then
    C4:FireEventByID(1002)
  end
  local intent = adapter.rangeIntent
  if
    intent
    and not intent.inFlight
    and sameRangeScope(adapter, intent, state)
    and equalRange(state, intent.accepted)
  then
    adapter.rangeIntent = nil
  end
  if not state then
    adapter.thermostat:lost()
    values:update("Current HVAC action", "Unavailable", "STRING")
    values:update("Comfort Setting", "", "STRING")
    values:update("Target humidity", -1, "NUMBER")
    values:update("Swing mode", "", "STRING")
    publishOptions(adapter, nil)
    return
  end
  values:update("Current HVAC action", state.action or "Unknown", "STRING")
  values:update("Comfort Setting", comfort.current(state, "presets", "preset"), "STRING")
  -- Added after the predecessor variables so updated devices keep their order.
  values:update("Swing mode", comfort.current(state, "swings", "swing"), "STRING")
  publishOptions(adapter, state)
end

local stateFields = {
  "mode",
  "action",
  "fan",
  "preset",
  "swing",
  "unit",
  "temperature",
  "minimum",
  "maximum",
  "step",
  "single",
  "low",
  "high",
  "humidity",
  "targetHumidity",
  "minimumHumidity",
  "maximumHumidity",
  "humidityStep",
  "canSetHumidity",
  "canSingle",
  "canRange",
}

-- Each setting shown only while the property it depends on has the given value.
local conditionalProperties = {
  ["Mode Selection Entity ID"] = { "Mode States Enabled", "True" },
  ["Home Mode Selection"] = { "Mode States Enabled", "True" },
  ["Away Mode Selection"] = { "Mode States Enabled", "True" },
  ["Sleep Mode Selection"] = { "Mode States Enabled", "True" },
  ["Clear Hold Entity ID"] = { "Hold Modes Enabled", "True" },
  ["Custom setpoint minimum"] = { "Custom setpoint limits", "On" },
  ["Custom setpoint maximum"] = { "Custom setpoint limits", "On" },
}
local managedProperties = { "Comfort Status" }
for name in pairs(conditionalProperties) do
  managedProperties[#managedProperties + 1] = name
end
table.sort(managedProperties)

local function setpointLimit(value)
  local limit = tonumber(value)
  return type(value) == "string" and limit ~= nil and limit == math.floor(limit) and limit >= 0 and limit <= 230
end

local definition = {
  family = "climate",
  -- A legacy Climate's custom setpoint limits carry over during migration.
  migrationSettings = {
    domain = "climate",
    properties = {
      ["Custom setpoint limits"] = { On = true, Off = true },
      ["Custom setpoint minimum"] = setpointLimit,
      ["Custom setpoint maximum"] = setpointLimit,
    },
  },
  supports = function(entity)
    return contract.entityDomain(entity) == "climate"
  end,
  decode = decode,
  install = install,
  publish = publish,
  auxiliaries = function()
    return comfort.auxiliaries()
  end,
  helper = function(adapter, _, entity)
    comfort.helperChanged(adapter, adapter.helperRoles and adapter.helperRoles[entity])
    refresh(adapter)
  end,
  -- BP Thermostat 108 registered FORCED_STATE before ENTITY_ID.
  restoreVariables = function()
    if not values:getValue("FORCED_STATE") then
      values:update("FORCED_STATE", Variables.FORCED_STATE or "", "STRING", true)
    end
  end,
  managedProperties = managedProperties,
  offersProperty = function(_, name)
    if name == "Comfort Status" then
      return (Properties["Comfort Status"] or "") ~= ""
    end
    local condition = conditionalProperties[name]
    return condition ~= nil and Properties[condition[1]] == condition[2]
  end,
  destroy = function(adapter)
    adapter.thermostat:destroy()
    comfort.destroy()
    values:setCallback("FORCED_STATE", nil)
  end,
  same = function(state, previous)
    for _, field in ipairs(stateFields) do
      if state[field] ~= previous[field] then
        return false
      end
    end
    return state.hvac.csv == previous.hvac.csv
      and state.fans.csv == previous.fans.csv
      and state.presets.csv == previous.presets.csv
      and state.swings.csv == previous.swings.csv
  end,
}

return {
  new = function()
    local owner = endpoint.new(definition)
    owner.thermostat = Thermostat.new({
      refresh = function()
        if owner.consumer then
          owner.consumer:refreshSelected()
        end
      end,
      presetStore = comfort.presetStore,
      acceptPresetField = comfort.acceptPresetField,
      remoteStore = comfort.remoteStore,
      allowScheduledPreset = function()
        return owner:confirmed() ~= nil and not comfort.held(owner)
      end,
      applyPreset = function(_, name, fields)
        return comfort.applyPreset(owner, core, name, fields)
      end,
      setHold = function(_, mode)
        return comfort.setHold(owner, mode)
      end,
      setpointInput = function(_, kind, parameters)
        local state = owner:confirmed()
        if
          not state
          or (usesRange(state) and kind == "single")
          or (not usesRange(state) and kind ~= "single" and kind ~= state.mode)
        then
          return nil
        end
        local value = target(state, parameters)
        return value and convert(value, state.unit, "C") or nil
      end,
      modeLabel = function(_, aspect, value)
        if aspect == "hvacMode" then
          return modes[value] or value
        end
        return value
      end,
      forwardHumidityMode = true,
      validateSetpoint = function(_, kind, value)
        if kind == "humidify" or kind == "dehumidify" then
          local control = humidity(owner, owner:confirmed())
          if not control or kind ~= control.role then
            return false
          end
          local requested, reason = humidityControl.target(control, value)
          return requested ~= nil or humidityControl.refuse(reason)
        end
        return true
      end,
      legacyExtra = function(_, command, params)
        if command == "EXTRAS_CHANGE_COMFORT" then
          return extra(owner, "comfortSwitch", params.value)
        end
        local field = comfort.extrasCommands[command]
        if field then
          return comfort.selectOption(owner, field, params.value)
        end
      end,
      send = function(_, command)
        if command.kind == "state" then
          return sendState(owner, command)
        elseif command.kind == "extra" then
          return extra(owner, command.extra.id, command.extra.value)
        end
        return false
      end,
    }, {
      api = Thermostat.API,
      remoteSensor = 1,
      setpoints = { "dual", "none" },
      customFanModes = true,
      customHumidityModes = true,
      remoteUntilUnavailable = true,
    })
    return owner
  end,
}
