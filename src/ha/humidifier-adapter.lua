-- A Home Assistant humidifier or dehumidifier on the native thermostat
-- surface, showing humidity: its modes, its target within the reported
-- range and whether it is running. The Thermostat shows the same controls for
-- a humidifier it is linked to.
local Adapter = require("ha.endpoint-adapter")
local contract = require("ha.contract")
local humidityControl = require("ha.humidity-control")
local Thermostat = require("lib.thermostat")

local UNAVAILABLE = 1000
local definition = { family = "humidifier" }

function definition.supports(entity)
  return contract.entityDomain(entity) == "humidifier"
end

function definition.decode(raw, attributes)
  local control = humidityControl.fromHumidifier({ state = raw, attributes = attributes })
  if control then
    control.label = raw == "on" and "On" or "Off"
  end
  return control
end

local fields = { "on", "role", "current", "target", "minimum", "maximum", "step", "mode", "action" }

function definition.same(current, previous)
  for _, field in ipairs(fields) do
    if current[field] ~= previous[field] then
      return false
    end
  end
  return current.modes.csv == previous.modes.csv
end

function definition.install(adapter)
  adapter.thermostat:start()
end

function definition.publish(control, _, kind, adapter)
  if kind == "lost" then
    C4:FireEventByID(UNAVAILABLE)
  end
  if not control then
    adapter.thermostat:lost()
    adapter.thermostat:show({ message = "" })
    return
  end
  local device, report = humidityControl.describe(control, control.current)
  report.kind = "final"
  report.message = control.current ~= nil and "% Humidity" or ""
  adapter.thermostat:declare(device)
  adapter.thermostat:report(report)
end

return {
  new = function()
    local owner = Adapter.new(definition)
    owner.thermostat = Thermostat.new({
      refresh = function()
        if owner.consumer then
          owner.consumer:refreshSelected()
        end
      end,
      send = function(_, command)
        if command.kind ~= "state" then
          return
        end
        local function refused(result)
          if result ~= "accepted" then
            owner.thermostat:refused(command.id)
          end
        end
        local function send(action, params, onResult)
          return owner:command(action, params, onResult)
        end
        if not humidityControl.send(owner:confirmed(), command, send, refused) then
          refused()
        end
      end,
    }, { api = Thermostat.API, customHumidityModes = true, misreportHumidityAsTemperature = true })
    return owner
  end,
}
