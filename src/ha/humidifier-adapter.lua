-- A Home Assistant humidifier or dehumidifier on the native thermostat
-- surface, showing only humidity: its modes, its target within the reported
-- range and whether it is running. The Thermostat shows the same controls for
-- a humidifier it is linked to.
local Adapter = require("ha.endpoint-adapter")
local contract = require("ha.contract")
local humidityControl = require("ha.humidity-control")
local thermostatProxy = require("ha.thermostat-proxy")

local UNAVAILABLE = 1000
local notify = thermostatProxy.notify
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
  adapter.published = {}
  adapter:handle(RFP, thermostatProxy.binding, function(_, command, parameters)
    return humidityControl.run(adapter:confirmed(), command, parameters or {}, function(...)
      return adapter:command(...)
    end)
  end)
end

function definition.publish(control, _, kind, adapter)
  if kind == "lost" then
    C4:FireEventByID(UNAVAILABLE)
  end
  thermostatProxy.connection(adapter, control ~= nil)
  -- Without a state every command is refused, so the controls are withdrawn.
  local capabilities = humidityControl.capabilities(control)
  capabilities.HAS_HUMIDITY = control ~= nil and control.current ~= nil
  capabilities.HAS_TEMPERATURE = false
  thermostatProxy.capabilities(adapter.published, capabilities)
  if not control then
    adapter.published = { capabilities = adapter.published.capabilities }
    return
  end
  humidityControl.publish(adapter.published, control, notify, control.current)
end

return {
  new = function()
    return Adapter.new(definition)
  end,
}
