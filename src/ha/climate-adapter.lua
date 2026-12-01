-- ThermostatV2 presentation and standard Home Assistant climate actions.
local endpoint = require("ha.endpoint-adapter")
local contract = require("ha.contract")
local codec = require("ha.codec")
local comfort = require("ha.climate-comfort")
local humidityControl = require("ha.humidity-control")
local thermostatProxy = require("ha.thermostat-proxy")
local values = require("lib.values")
local proxy = thermostatProxy.binding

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
  return from == "C" and c2f(value) or f2c(value)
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

local function setpointRequest(adapter, role, parameters)
  local state = adapter:confirmed()
  local value = state and target(state, parameters)
  if value == nil then
    return false
  end
  if usesRange(state) then
    return setRangePoint(adapter, state, role, value)
  end
  if state.single == nil or (role == "heat" and state.mode ~= "heat") or (role == "cool" and state.mode ~= "cool") then
    return false
  end
  return adapter:command("set_temperature", { temperature = value })
end

local function setpoint(adapter, role, parameters)
  local sent = setpointRequest(adapter, role, parameters)
  if sent then
    comfort.manualChange(adapter)
  end
  return sent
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
        return adapter:helperCommand("humidifier", action, parameters, function(result)
          if adapter.onResult then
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

local notify = thermostatProxy.notify

-- The proxy owns the display scale in its SCALE variable (1100). An untouched
-- proxy holds the bare letter "F"; a chosen scale is the whole word and outlives
-- a driver reload. Readings travel in the thermostat's own unit and the proxy converts.
local SCALE_VARIABLE = 1100

local function proxyDevice()
  return (next(C4:GetBoundConsumerDevices(C4:GetDeviceID(), proxy) or {}))
end

local function displayScale()
  local id = proxyDevice()
  local ok, raw = false, nil
  if id then
    ok, raw = pcall(C4.GetDeviceVariable, C4, id, SCALE_VARIABLE)
  end
  local chosen = ok and type(raw) == "string" and #raw > 1 and TemperatureScaleLetter(raw) or nil
  return chosen or TemperatureScaleLetter(C4:GetTemperatureScale()) or "F"
end

local function applyScale(adapter, letter)
  if letter ~= adapter.reportedScale then
    adapter.reportedScale = letter
    notify("SCALE_CHANGED", { SCALE = letter })
  end
end

local function announceScale(adapter)
  applyScale(adapter, displayScale())
end

-- Readings go to the proxy as text in the thermostat's own unit, so a
-- Fahrenheit thermostat is never rounded through Celsius.
local function reading(value)
  return value ~= nil and tostring(value) or nil
end

local function effectiveTemperature(adapter, state)
  return comfort.remoteTemperature(adapter, state.unit, core) or state.temperature
end

local function capabilities(adapter, state, control)
  local range = usesRange(state)
  local hasTarget = state.unit and (range or state.single ~= nil) or false
  local params = humidityControl.capabilities(control)
  for name, value in pairs({
    HAS_SINGLE_SETPOINT = hasTarget and not range,
    HAS_HUMIDITY = state.humidity ~= nil or (control ~= nil and control.current ~= nil),
    HAS_TEMPERATURE = state.unit ~= nil and effectiveTemperature(adapter, state) ~= nil,
    CAN_PRESET = true,
    CAN_PRESET_SCHEDULE = Properties["Scheduling Enabled"] == "True",
  }) do
    params[name] = value
  end
  local display = precision("Display Precision")
  if display then
    -- As the ESPHome thermostat this driver follows sends them. The native
    -- thermostat shows 0 degrees after a driver reload when the Celsius step is
    -- 1 or more, so whole degrees go as 0.5; Fahrenheit steps of 2 or more
    -- truncate instead of rounding, so they go as 1.
    params.TEMPERATURE_RESOLUTION_C = display >= 1 and 0.5 or display
    params.TEMPERATURE_RESOLUTION_F = display <= 0.1 and 0.2 or 1
  end
  if hasTarget and state.minimum and state.maximum then
    for _, role in ipairs(range and { "HEAT", "COOL" } or { "SINGLE" }) do
      for _, unit in ipairs({ "C", "F" }) do
        local key = role .. "_SETPOINT_"
        params[key .. "MIN_" .. unit] = convert(state.minimum, state.unit, unit)
        params[key .. "MAX_" .. unit] = convert(state.maximum, state.unit, unit)
        params[key .. "RESOLUTION_" .. unit] = resolution(state, unit)
      end
    end
  end
  return params
end

local function publishCapabilities(adapter, state, control)
  thermostatProxy.capabilities(adapter.published, capabilities(adapter, state, control))
end

-- Outputs that also change with installer options, helpers and the remote sensor.
local function publishOptions(adapter, state)
  local published = adapter.published
  comfort.updateComfortLists(adapter)
  if Properties["Comfort Status"] ~= nil then
    UpdateProperty("Comfort Status", comfort.status(adapter))
  end
  if state then
    local control = humidity(adapter, state)
    publishCapabilities(adapter, state, control)
    humidityControl.publish(published, control, notify, state.humidity or (control and control.current))
    values:update("Target humidity", control and control.target or -1, "NUMBER")
    local temperature = effectiveTemperature(adapter, state)
    local current = state.unit and reading(temperature)
    local key = current and current .. state.unit
    if key and published.temperature ~= key then
      published.temperature = key
      notify("TEMPERATURE_CHANGED", { TEMPERATURE = current, SCALE = state.unit })
    end
    local fields = comfort.presetFieldsXml(state, core)
    if fields and published.fields ~= fields then
      published.fields = fields
      notify("PRESET_FIELDS_CHANGED", { XML = fields })
    end
  end
  comfort.publishExtras(adapter, state)
end

local function refresh(adapter, force)
  if force then
    adapter.published = {}
  end
  publishOptions(adapter, adapter:confirmed() and adapter.state or nil)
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

local proxyCommands = {
  SET_MODE_HVAC = function(adapter, parameters)
    return comfort.selectOption(adapter, "hvac_mode", parameters.MODE)
  end,
  SET_MODE_FAN = function(adapter, parameters)
    return comfort.selectOption(adapter, "fan_mode", parameters.MODE)
  end,
  SET_SETPOINT_HEAT = function(adapter, parameters)
    return setpoint(adapter, "heat", parameters)
  end,
  SET_SETPOINT_COOL = function(adapter, parameters)
    return setpoint(adapter, "cool", parameters)
  end,
  SET_SETPOINT_SINGLE = function(adapter, parameters)
    return setpoint(adapter, "single", parameters)
  end,
  -- Display only: Home Assistant keeps its own unit, readings travel in Celsius.
  SET_SCALE = function(adapter, parameters)
    local letter = TemperatureScaleLetter(parameters.SCALE)
    if letter ~= "C" and letter ~= "F" then
      return false
    end
    applyScale(adapter, letter)
    return true
  end,
  SET_MODE_HOLD = function(adapter, parameters)
    return comfort.setHold(adapter, parameters.MODE)
  end,
  SET_PRESETS = function(adapter, parameters)
    return comfort.storePresets(adapter, parameters.XML)
  end,
  SET_PRESET = function(adapter, parameters)
    return comfort.applyPreset(adapter, core, parameters.NAME)
  end,
  SET_EVENT = function(adapter, parameters)
    return comfort.applyPreset(adapter, core, parameters.PRESET or parameters.NAME)
  end,
  EXTRAS_CHANGE_COMFORT = function(adapter, parameters)
    return comfort.selectComfort(adapter, parameters.value)
  end,
  SET_REMOTE_SENSOR = function(adapter, parameters)
    comfort.setRemoteSensor(adapter, parameters.IN_USE)
    refresh(adapter)
    return true
  end,
}
for _, command in ipairs(humidityControl.commands) do
  proxyCommands[command] = function(adapter, parameters)
    local control, send = humidity(adapter, adapter:confirmed())
    return humidityControl.run(control, command, parameters, send)
  end
end
for command, field in pairs(comfort.extrasCommands) do
  proxyCommands[command] = function(adapter, parameters)
    return comfort.selectOption(adapter, field, parameters.value)
  end
end

local function install(adapter)
  adapter.published = {}
  -- Reread the thermostat so changed custom limits apply at once.
  for _, name in ipairs({ "Custom setpoint limits", "Custom setpoint minimum", "Custom setpoint maximum" }) do
    adapter:handle(OPC, (name:gsub("%W+", "_")), function()
      adapter:refreshProperties()
      return adapter.consumer ~= nil and adapter.entity ~= nil and adapter.consumer:refreshSelected()
    end)
  end
  -- A Navigator scale change reaches the proxy variable even when SET_SCALE does not reach the driver.
  adapter.scaleProxy = proxyDevice()
  if adapter.scaleProxy then
    RegisterVariableListener(adapter.scaleProxy, SCALE_VARIABLE, function()
      announceScale(adapter)
    end)
  end
  adapter:handle(RFP, proxy, function(_, command, parameters)
    local handler = proxyCommands[command]
    return handler ~= nil and handler(adapter, parameters or {}) or false
  end)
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
      notify("HVAC_STATE_CHANGED", { STATE = value })
    end
  end)
  comfort.install(adapter, function(force)
    refresh(adapter, force)
  end)
end

local function publish(state, previous, kind, adapter)
  if kind == "lost" then
    C4:FireEventByID(1002)
  end
  adapter.published = adapter.published or {}
  local intent = adapter.rangeIntent
  if
    intent
    and not intent.inFlight
    and sameRangeScope(adapter, intent, state)
    and equalRange(state, intent.accepted)
  then
    adapter.rangeIntent = nil
  end
  thermostatProxy.connection(adapter, state ~= nil)
  if not state then
    adapter.published = {}
    values:update("Current HVAC action", "Unavailable", "STRING")
    values:update("Comfort Setting", "", "STRING")
    values:update("Target humidity", -1, "NUMBER")
    values:update("Swing mode", "", "STRING")
    publishOptions(adapter, nil)
    return
  end
  local prior = previous or {}
  local range = usesRange(state)
  local priorRange = usesRange(previous) or false
  local changedScale = state.unit ~= prior.unit
  local control = humidity(adapter, state)
  announceScale(adapter)
  publishCapabilities(adapter, state, control)
  if not prior.hvac or state.hvac.csv ~= prior.hvac.csv then
    notify("ALLOWED_HVAC_MODES_CHANGED", { MODES = state.hvac.csv })
  end
  if not prior.fans or state.fans.csv ~= prior.fans.csv then
    notify("ALLOWED_FAN_MODES_CHANGED", { MODES = state.fans.csv })
  end
  if state.mode ~= prior.mode then
    notify("HVAC_MODE_CHANGED", { MODE = state.label })
  end
  -- A report without an action shows idle, or off, not the last action.
  local action = state.action or (state.mode == "off" and "Off" or "Idle")
  if action ~= adapter.published.action then
    adapter.published.action = action
    notify("HVAC_STATE_CHANGED", { STATE = action })
  end
  -- A mode Home Assistant withdraws is cleared, not left showing.
  local fan = comfort.current(state, "fans", "fan")
  if fan ~= (adapter.published.fan or "") then
    adapter.published.fan = fan
    notify("FAN_MODE_CHANGED", { MODE = fan })
  end
  if state.unit then
    if range then
      if changedScale or not priorRange or state.low ~= prior.low then
        notify("HEAT_SETPOINT_CHANGED", { SETPOINT = reading(state.low), SCALE = state.unit })
      end
      if changedScale or not priorRange or state.high ~= prior.high then
        notify("COOL_SETPOINT_CHANGED", { SETPOINT = reading(state.high), SCALE = state.unit })
      end
    elseif state.single and (changedScale or priorRange or state.single ~= prior.single) then
      notify("SINGLE_SETPOINT_CHANGED", { SETPOINT = reading(state.single), SCALE = state.unit })
    end
  end
  values:update("Current HVAC action", state.action or "Unknown", "STRING")
  values:update("Comfort Setting", comfort.current(state, "presets", "preset"), "STRING")
  values:update("Target humidity", control and control.target or -1, "NUMBER")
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
  local number = tonumber(value)
  return type(value) == "string" and number ~= nil and number == math.floor(number) and number >= 0 and number <= 230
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
    if adapter.published then
      publishOptions(adapter, adapter:confirmed() and adapter.state or nil)
    end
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
    if adapter and adapter.scaleProxy then
      UnregisterVariableListener(adapter.scaleProxy, SCALE_VARIABLE)
      adapter.scaleProxy = nil
    end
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
    return endpoint.new(definition)
  end,
}
