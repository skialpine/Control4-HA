-- Fixtures shared by the HA family tests. The template's own fixtures live in
-- c4_fixtures.lua; these model the suite's Coordinator link.
local deferred = require("deferred")
local operations = require("ha.operations")

local M = {}

--- A Consumer stand-in for an adapter under test.
--- `ready` names the entities with confirmed evidence: one entity ID, a set of
--- them, or a function returning either, for a test that changes it.
--- Each request is appended to `requests` (a list, or a function returning the
--- current one for a test that replaces it) as { rpc, promise, operation,
--- target, arguments }, where rpc is the Home Assistant call the
--- Coordinator would send. A request that call cannot express fails the test,
--- unless options.unchecked is set. refreshSelected counts its calls.
function M.consumer(requests, ready, options)
  options = options or {}
  local consumer = { readiness = {}, refreshes = 0 }
  local function isReady(entity)
    local current = type(ready) == "function" and ready() or ready
    if type(current) == "table" then
      return current[entity] == true
    end
    return entity == current
  end
  function consumer.readiness:view(entity)
    return { evidence_ready = isReady(entity) }
  end
  function consumer:_current()
    return true
  end
  function consumer:request(operation, entity, arguments)
    local promise = deferred.new()
    local rpc = operations.build(operation, entity, arguments)
    if not options.unchecked then
      assert(rpc, "the adapter sent a request the Coordinator would refuse")
    end
    local list = type(requests) == "function" and requests() or requests
    list[#list + 1] = {
      rpc = rpc,
      promise = promise,
      operation = operation,
      target = entity,
      arguments = arguments,
    }
    return promise
  end
  function consumer:refreshSelected()
    self.refreshes = self.refreshes + 1
    return true
  end
  return consumer
end

--- Installs Director stand-ins for a project of drivers, for migration
--- assessment tests. `drivers` maps each driver's device ID to { row,
--- metadata, properties, bindings }: row is its C4:GetDevices row (with any
--- proxies), metadata answers C4:GetDeviceData, properties GetDeviceProperties,
--- and bindings maps each binding ID to { class, provider }. Each proxy listed
--- in a row answers C4:GetDevices with its driver.
function M.project(drivers)
  local proxies = {}
  for id, driver in pairs(drivers) do
    for proxy, row in pairs(driver.row.proxies or {}) do
      proxies[tostring(proxy)] = { protocol = { [id] = true }, driverFileName = row.driverFileName }
    end
  end
  function C4:GetDevices(filter)
    local found = {}
    for id, driver in pairs(drivers) do
      local row = driver.row
      if filter.DeviceIds == tostring(id) or filter.C4iNames and filter.C4iNames:find(row.driverFileName, 1, true) then
        found[id] = row
      end
    end
    local proxy = proxies[filter.DeviceIds or ""]
    if proxy then
      found[tonumber(filter.DeviceIds)] = proxy
    end
    return found
  end
  function C4:GetDeviceData(id, field)
    local driver = drivers[id]
    return driver and driver.metadata[field] or nil
  end
  function GetDeviceBindings(id)
    local result = {}
    for binding, spec in pairs(drivers[id] and drivers[id].bindings or {}) do
      result[binding] = { bindingclasses = { { class = spec[1] } }, provider = spec[2] }
    end
    return result
  end
  function GetDeviceProperties(id)
    return drivers[id] and drivers[id].properties or nil
  end
end

--- Runs `fn` while a saved suite update is pending and returns its result.
--- The real check is restored even when `fn` raises.
function M.whileSuiteUpdatePending(fn)
  local SuiteUpdate = require("ha.release-install")
  local pending = SuiteUpdate.pending
  SuiteUpdate.pending = function()
    return true
  end
  local ok, result = pcall(fn)
  SuiteUpdate.pending = pending
  if not ok then
    error(result, 0)
  end
  return result
end

return M
