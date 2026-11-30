-- The ThermostatV2 proxy link shared by the Thermostat and the Humidifier.
local M = { binding = 5001 }

function M.notify(command, parameters)
  C4:SendToProxy(M.binding, command, parameters, "NOTIFY")
end

local function signature(params)
  local names = {}
  for name in pairs(params) do
    names[#names + 1] = name
  end
  table.sort(names)
  for index, name in ipairs(names) do
    names[index] = name .. "=" .. tostring(params[name])
  end
  return table.concat(names, ";")
end

-- DYNAMIC_CAPABILITIES_CHANGED, sent only when the parameters change.
function M.capabilities(published, params)
  local key = signature(params)
  if published.capabilities ~= key then
    published.capabilities = key
    M.notify("DYNAMIC_CAPABILITIES_CHANGED", params)
  end
end

-- CONNECTION, sent only when it changes. The proxy answers every CONNECTION
-- with SET_PRESETS and SET_EVENTS.
function M.connection(adapter, connected)
  if adapter.connected ~= connected then
    adapter.connected = connected
    M.notify("CONNECTION", { CONNECTED = tostring(connected) })
  end
end

return M
