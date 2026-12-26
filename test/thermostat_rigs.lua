-- The HA Thermostat and Humidifier for the thermostat conformance run, through test/endpoint_rig.lua.
local D = require("thermostat_drivers")
local codec = require("ha.codec")
local endpointRig = require("endpoint_rig")

local modeName = { off = "Off", heat = "Heat", cool = "Cool", heat_cool = "Heat/Cool" }
local modeKey = { Off = "off", Heat = "heat", Cool = "cool", ["Heat/Cool"] = "heat_cool" }

local function rig(family, humidityRole, dual)
  local entity = family .. ".fixture"
  return {
    name = humidityRole and ("HA " .. humidityRole) or dual and "HA Thermostat dual setpoints" or "HA Thermostat",
    settleMs = 100,
    load = function(h, initial)
      local state = initial
        or {
          temperature = 20,
          single = 21,
          heat = 19,
          cool = 26,
          hvacMode = "Heat",
          fanMode = "auto",
          humidity = 48,
          humidityMode = "Auto",
          [humidityRole or "humidify"] = 50,
        }
      local function observe()
        local attributes, current
        if humidityRole then
          current = state.humidityMode == "Off" and "off" or "on"
          attributes = {
            current_humidity = state.humidity,
            humidity = state[humidityRole],
            device_class = humidityRole == "dehumidify" and "dehumidifier" or "humidifier",
            min_humidity = 20,
            max_humidity = 80,
            target_humidity_step = 5,
            supported_features = 1,
            available_modes = codec.array({ "auto", "manual" }),
            mode = state.humidityMode == "Manual" and "manual" or "auto",
            action = current == "off" and "off" or "idle",
          }
        else
          current = modeKey[state.hvacMode]
          attributes = {
            supported_features = dual and 10 or 9,
            temperature_unit = "C",
            hvac_action = "idle",
            current_temperature = state.temperature,
            temperature = state.single,
            target_temp_low = state.heat,
            target_temp_high = state.cool,
            hvac_modes = codec.array({ "off", "heat", "cool", "heat_cool" }),
            fan_modes = codec.array({ "auto", "high" }),
            fan_mode = state.fanMode,
            min_temp = 7,
            max_temp = 35,
            target_temp_step = 0.5,
          }
        end
        return current, attributes
      end
      local function apply(args)
        local p, action = args.parameters, args.action
        if action == "set_temperature" then
          if dual then
            state.heat, state.cool = p.target_temp_low, p.target_temp_high
          else
            state.single = p.temperature
          end
        elseif action == "set_hvac_mode" then
          state.hvacMode = modeName[p.hvac_mode]
        elseif action == "set_fan_mode" then
          state.fanMode = p.fan_mode
        elseif action == "set_humidity" then
          state[humidityRole] = p.humidity
        elseif action == "turn_off" then
          state.humidityMode = "Off"
        elseif action == "turn_on" then
          state.humidityMode = "Auto"
        elseif action == "set_mode" then
          state.humidityMode = p.mode == "manual" and "Manual" or "Auto"
        else
          error("Unexpected fixture action " .. action)
        end
      end

      local device = endpointRig.load(h, {
        family = family,
        folder = family,
        entity = entity,
        drivers = D,
        observe = observe,
        apply = apply,
        fresh = not initial,
        forget = { "HA.Thermostat.Hold" },
        prepare = function()
          if family == "climate" then
            Properties["Setpoint Precision"] = "0.5"
          end
        end,
      })
      h.thermostat = device.driver
      return {
        state = function()
          return state
        end,
        set = function(changes)
          for key, value in pairs(changes) do
            state[key] = value
          end
          device.report()
        end,
        drop = device.drop,
        back = device.back,
      }
    end,
  }
end

return {
  version = require("thermostat_rig").VERSION,
  rigs = {
    climate = { rig("climate"), rig("climate", nil, true) },
    humidifier = { rig("humidifier", "humidify"), rig("humidifier", "dehumidify") },
  },
}
