-- Native ThermostatV2 humidity controls: humidity modes, a humidify or
-- dehumidify setpoint within Home Assistant's range, and the humidifier's
-- state. A Home Assistant humidifier supplies all of them; a climate entity
-- that sets a target humidity supplies only the setpoint.
local codec = require("ha.codec")
local log = require("lib.logging")
local values = require("lib.values")

local M = {}
local roleLabels = { humidify = "Humidify", dehumidify = "Dehumidify" }
local actions = { humidifying = "Humidifying", drying = "Dehumidifying", idle = "Idle", off = "Off" }
-- The humidifier's MODES feature: Home Assistant then reports available_modes.
local MODES_FEATURE = 1
local UNAVAILABLE = "Humidity control is unavailable."

local function number(raw, low, high)
  local value = tonumber(raw)
  return value and value >= low and value <= high and value or nil
end

local function modeName(value)
  return type(value) == "string" and #value > 0 and #value <= 64 and not value:find("[%c,]") and value or nil
end

local function label(mode)
  return (mode:gsub("_", " "):gsub("^%l", string.upper))
end

-- Modes the native list can show, keyed both ways. Labels that collide with
-- Off or another mode are left out, so every label selects one mode.
local function modeList(raw, role)
  local list, byLabel, labels = { "Off" }, { off = false }, {}
  if codec.isArray(raw) then
    for index = 1, math.min(#raw, 32) do
      local mode = modeName(raw[index])
      local text = mode and label(mode)
      if text and byLabel[text:lower()] == nil then
        byLabel[text:lower()], labels[mode] = mode, text
        list[#list + 1] = text
      end
    end
  end
  if #list == 1 then
    list[2] = roleLabels[role]
  end
  return { list = list, byLabel = byLabel, labels = labels, csv = table.concat(list, ",") }
end

local function features(attrs)
  local value = number(attrs.supported_features, 0, 2147483647) or 0
  return value == math.floor(value) and value or 0
end

-- The controls a Home Assistant humidifier state offers, or nil.
function M.fromHumidifier(state)
  local attrs = state and state.attributes
  if not attrs or (state.state ~= "on" and state.state ~= "off") then
    return nil
  end
  local role = attrs.device_class == "dehumidifier" and "dehumidify" or "humidify"
  local minimum = number(attrs.min_humidity, 0, 100) or 0
  local maximum = number(attrs.max_humidity, 0, 100) or 100
  if minimum >= maximum then
    minimum, maximum = 0, 100
  end
  local withModes = bit.band(features(attrs), MODES_FEATURE) ~= 0
  return {
    power = true,
    on = state.state == "on",
    role = role,
    current = number(attrs.current_humidity, 0, 100),
    target = number(attrs.humidity, 0, 100),
    minimum = minimum,
    maximum = maximum,
    step = number(attrs.target_humidity_step, 1, 50) or 1,
    modes = modeList(withModes and attrs.available_modes, role),
    mode = withModes and modeName(attrs.mode) or nil,
    action = actions[attrs.action],
  }
end

-- The setpoint of a climate entity that sets a target humidity, or nil.
function M.fromClimate(state)
  if not state or not state.canSetHumidity then
    return nil
  end
  return {
    role = "humidify",
    target = state.targetHumidity,
    minimum = state.minimumHumidity,
    maximum = state.maximumHumidity,
    step = state.humidityStep or 1,
  }
end

local function modeLabel(control)
  if control.power and not control.on then
    return "Off"
  end
  return control.mode and control.modes.labels[control.mode] or roleLabels[control.role]
end

-- DYNAMIC_CAPABILITIES_CHANGED parameters for these controls.
function M.capabilities(control)
  local params = {
    CAN_HUMIDIFY = control ~= nil and control.role == "humidify",
    CAN_DEHUMIDIFY = control ~= nil and control.role == "dehumidify",
  }
  if control then
    local key = control.role:upper() .. "_SETPOINT_"
    params[key .. "MIN"] = control.minimum
    params[key .. "MAX"] = control.maximum
    params[key .. "RESOLUTION"] = control.step
  end
  return params
end

-- Send what changed since the last publication, with the room's current
-- humidity when known; no controls clear them.
function M.publish(published, control, notify, current)
  -- The proxy takes a whole percentage; Home Assistant may report a fraction.
  current = current and math.floor(current + 0.5)
  if current ~= nil and current ~= published.humidity then
    published.humidity = current
    notify("HUMIDITY_CHANGED", { HUMIDITY = current })
  end
  if not control then
    published.humidityModes, published.humidityMode, published.humidityState = nil, nil, nil
    published.humiditySetpoint = nil
    return
  end
  -- Modes need power control; a thermostat's own target humidity has none, so
  -- the modes of a humidifier it no longer links to are withdrawn.
  if not control.power and published.humidityModes then
    published.humidityModes, published.humidityMode, published.humidityState = nil, nil, nil
    notify("ALLOWED_HUMIDITY_MODES_CHANGED", { MODES = "" })
  end
  if control.power and control.modes.csv ~= published.humidityModes then
    published.humidityModes = control.modes.csv
    notify("ALLOWED_HUMIDITY_MODES_CHANGED", { MODES = control.modes.csv })
  end
  local mode = control.power and modeLabel(control)
  if mode and mode ~= published.humidityMode then
    published.humidityMode = mode
    notify("HUMIDITY_MODE_CHANGED", { MODE = mode })
  end
  local state = control.power and (control.action or (control.on and "Idle" or "Off")) or nil
  if state and state ~= published.humidityState then
    published.humidityState = state
    notify("HUMIDITY_STATE_CHANGED", { STATE = state })
  end
  local setpoint = control.target and control.role .. ":" .. control.target
  if setpoint and setpoint ~= published.humiditySetpoint then
    published.humiditySetpoint = setpoint
    notify(control.role:upper() .. "_SETPOINT_CHANGED", { SETPOINT = control.target })
  end
end

local function rangeText(control)
  return ("%s–%s%%"):format(control.minimum, control.maximum)
end

-- A setpoint request as Home Assistant's value, or nil and the reason.
function M.target(control, raw)
  local value = tonumber(raw)
  if not control then
    return nil, UNAVAILABLE
  end
  if not value or value < control.minimum or value > control.maximum then
    return nil, ("%s%% is outside the accepted range %s."):format(tostring(raw), rangeText(control))
  end
  local stepped = control.minimum + math.floor((value - control.minimum) / control.step + 0.5) * control.step
  -- Home Assistant takes a whole percentage.
  return math.floor(math.min(stepped, control.maximum) + 0.5)
end

-- Run one proxy humidity command. send(action, parameters, onResult) reaches
-- the entity that owns the control. Returns whether a request was sent and,
-- when refused, why.
function M.command(control, command, parameters, send)
  local role = command:match("_SETPOINT_(%u+)$")
  role = role and role:lower()
  if role and not control then
    return false, UNAVAILABLE
  end
  if role then
    if control.role ~= role then
      return false, "This device does not " .. role .. "."
    end
    local raw = parameters.SETPOINT
    if command:find("^INC_") or command:find("^DEC_") then
      if not control.target then
        return false, "The current target humidity is unknown."
      end
      local delta = command:find("^INC_") and control.step or -control.step
      raw = math.max(control.minimum, math.min(control.maximum, control.target + delta))
    end
    local value, reason = M.target(control, raw)
    if not value then
      return false, reason
    end
    return send("set_humidity", { humidity = value })
  end
  if command ~= "SET_MODE_HUMIDITY" then
    return false
  end
  local requested = type(parameters.MODE) == "string" and parameters.MODE:lower() or nil
  if not control then
    return false, UNAVAILABLE
  end
  if not control.power or not requested then
    return false, "This device has no humidity modes."
  end
  if requested == "off" then
    return send("turn_off", {})
  end
  local mode = control.modes.byLabel[requested]
  if mode == nil and requested ~= roleLabels[control.role]:lower() then
    return false, ("%s is not a current mode. Current modes: %s."):format(parameters.MODE, control.modes.csv)
  end
  if not mode then
    return send("turn_on", {})
  end
  if control.on then
    return send("set_mode", { mode = mode })
  end
  -- Home Assistant sets a mode without turning the humidifier on.
  return send("turn_on", {}, function(result)
    if result == "accepted" then
      send("set_mode", { mode = mode })
    end
  end)
end

-- Run a command and record a refusal's reason for Programming.
function M.run(control, command, parameters, send)
  local sent, reason = M.command(control, command, parameters, send)
  if reason then
    M.refuse(reason)
  end
  return sent
end

function M.refuse(reason)
  values:update("Last Command Result", reason, "STRING")
  log:warn("Humidity: %s", reason)
  return false
end

M.commands = {
  "SET_MODE_HUMIDITY",
  "SET_SETPOINT_HUMIDIFY",
  "SET_SETPOINT_DEHUMIDIFY",
  "INC_SETPOINT_HUMIDIFY",
  "DEC_SETPOINT_HUMIDIFY",
  "INC_SETPOINT_DEHUMIDIFY",
  "DEC_SETPOINT_DEHUMIDIFY",
}

return M
