-- Use the real driver chunks and their Coordinator connection; fake only Director's binding lookup
-- and the Coordinator's replies to selections and HA service traffic.
local D = require("thermostat_drivers")
local F = require("ha_fixtures")
local codec = require("ha.codec")
local ids = require("ha.identities")
local persist = require("lib.persist")

local modeName = { off = "Off", heat = "Heat", cool = "Cool", heat_cool = "Heat/Cool" }
local modeKey = { Off = "off", Heat = "heat", Cool = "cool", ["Heat/Cool"] = "heat_cool" }

local function rig(family, humidityRole, dual)
  local entity = family .. ".fixture"
  return {
    name = humidityRole and ("HA " .. humidityRole) or dual and "HA Thermostat dual setpoints" or "HA Thermostat",
    settleMs = 100,
    load = function(h, initial)
      local driver = C4:GetDeviceID()
      local coordinator, input = driver + 1, ids.coordinatorInput(family)
      local previousProvider, previousProperty = C4.GetBoundProviderDevice, C4.UpdateProperty
      local previousSend = SendSecretToDevice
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
      local transport, epoch, lease = true, 1, nil

      local restoreBindings = F.deviceBindings(function(target)
        if target == driver then
          return {
            [input] = {
              class = ids.coordinatorClass,
              provider = false,
              boundprovider = {
                bound = {
                  deviceid = coordinator,
                  bindingid = ids.coordinatorBinding,
                  boundclasses = { ids.coordinatorClass },
                },
              },
            },
          }
        elseif target == coordinator then
          return {
            [ids.coordinatorBinding] = {
              class = ids.coordinatorClass,
              provider = true,
              boundconsumers = { { deviceid = driver, bindingid = input, boundclasses = { ids.coordinatorClass } } },
            },
          }
        end
      end)
      function C4:GetBoundProviderDevice(target, binding)
        if target == driver and binding == input then
          return coordinator
        end
        return previousProvider(self, target, binding)
      end
      function C4:UpdateProperty(name, value)
        Properties[name] = value
      end

      local function emit(kind, data)
        EC.HA_SUITE_V1({
          PAYLOAD = codec.encode({
            version = ids.api,
            coordinator = coordinator,
            boot = 1,
            epoch = epoch,
            session = lease.session,
            selection = lease.selection,
            kind = kind,
            data = data,
          }),
        })
      end
      local function readiness(snapshotted)
        emit("readiness", {
          entity_id = entity,
          transport = transport,
          subscription = transport,
          snapshot = transport and snapshotted,
          available = transport and snapshotted,
        })
      end
      local function report()
        if not lease or not transport then
          return
        end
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
        emit("state", { entity_id = entity, state = current, attributes = codec.object(attributes) })
        readiness(true)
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

      function SendSecretToDevice(target, command, parameters)
        if target ~= coordinator or command ~= "HA_SUITE_V1" then
          return previousSend(target, command, parameters)
        end
        local data = codec.decode(parameters.PAYLOAD)
        if data.op == "select" then
          lease = data
          emit("selected", codec.object({}))
          if data.entities[1] == entity then
            readiness(false)
            report()
          end
        elseif data.op == "request" and transport then
          assert(data.entity_id == entity)
          assert(data.operation == "service" or data.operation == "verify_target")
          if data.operation == "service" then
            h.clock.at(10, function()
              apply(data.arguments)
              report()
            end)
          end
          emit("result", {
            entity_id = entity,
            request_id = data.request_id,
            operation = data.operation,
            status = data.operation == "service" and "accepted" or "verified",
          })
        end
      end
      local restoreClock = h.clock.restore
      local destroy
      h.clock.restore = function()
        if destroy then
          destroy()
        end
        restoreBindings()
        C4.GetBoundProviderDevice, C4.UpdateProperty = previousProvider, previousProperty
        SendSecretToDevice = previousSend
        restoreClock()
      end
      if not initial then
        persist:delete("HA.DeviceSelection")
        persist:delete("HA.Thermostat.Hold")
        ShimPersistLand()
      end
      local sharedProperties = assert(io.open(D.root() .. "/src/ha/endpoint-properties.xml"))
      D.seedProperties(sharedProperties:read("*a"))
      sharedProperties:close()
      h.thermostat = assert(D.load(D.root(), family))
      destroy = OnDriverDestroyed
      if family == "climate" then
        Properties["Setpoint Precision"] = "0.5"
      end
      OnDriverInit()
      OnDriverLateInit()
      if not initial then
        UpdateProperty("Manual entity ID", entity, true)
      end
      return {
        state = function()
          return state
        end,
        set = function(changes)
          for key, value in pairs(changes) do
            state[key] = value
          end
          report()
        end,
        drop = function()
          transport, epoch = false, epoch + 1
          readiness(false)
        end,
        back = function()
          transport, epoch = true, epoch + 1
          readiness(false)
          report()
        end,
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
