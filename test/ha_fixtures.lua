-- Fixtures shared by the HA family tests. The template's own fixtures live in
-- c4_fixtures.lua; these model the suite's Coordinator link.
require("ha_shim")
local deferred = require("deferred")
local operations = require("ha.operations")

require("lib.utils")

-- Source tests run before preprocessing fills the host manifest.
local installed = require("ha.installed-suite")
local children = {}
for _, child in ipairs(installed.packages) do
  if child ~= installed.coordinator then
    children[#children + 1] = string.format("%q", child.file)
  end
end
package.loaded["lib.embedded"] =
  require("c4_fixtures").builtEmbedded('["example.c4z"] = { ' .. table.concat(children, ", ") .. " },")

local M = {}
local shimGetDevices = C4.GetDevices
-- The shim's SendToProxy checks its arguments as a controller does.
local shimSendToProxy = C4.SendToProxy
-- The suite's own GetDeviceBindings, kept before any test replaces the global.
local realGetDeviceBindings = GetDeviceBindings
assert(
  debug.getinfo(realGetDeviceBindings, "S").source:find("lib/utils.lua", 1, true),
  "require ha_fixtures before replacing GetDeviceBindings"
)

--- `value` as the far end reads it: encoded to JSON and decoded again.
function M.wire(value)
  local codec = require("ha.codec")
  return codec.decode(codec.encode(value))
end

-- Model native cold reads of JSON object text. The normal shim keeps strings.
function M.coldStoredObject(key)
  ShimPersistLand()
  local stored = assert(C4:PersistGetValue(key, true))
  C4:PersistSetValue(key, assert(JSON:decode(stored)), true)
  ShimPersistLand()
  require("lib.persist")._persist[key] = nil
end

--- Lets one test act as several drivers: C4:GetDeviceID answers `first`, and
--- the returned at(device, fn) runs fn as `device`, then answers as before
--- and returns fn's result, or raises its error.
function M.devices(first)
  local current = first
  function C4:GetDeviceID()
    return current
  end
  return function(device, fn)
    local previous = current
    current = device
    local ok, result = pcall(fn)
    current = previous
    assert(ok, result)
    return result
  end
end

--- Puts every suite package in the Coordinator's own package, as a release
--- carries them, so InstallDrivers can install any of them in the driver store.
--- With `installed`, the driver store already has them too, so installing them
--- writes nothing.
function M.carryPackages(installed)
  local files = ShimFiles(installed and "C4Z_ROOT" or "C4Z/c4z")
  for _, package in pairs(require("ha.identities").packages) do
    files[package.file] = files[package.file] or ("Carried " .. package.file)
  end
  local apps = require("ha.media-app-packages").switcher
  files[apps] = files[apps] or ("Carried " .. apps)
end

--- Answers C4:GetBindingsByDevice for other drivers from `model`, so the suite's
--- own GetDeviceBindings applies its provider and class filters as on a
--- controller. `model(deviceId)` returns the device's bindings, read on each
--- call so a test can change them. Each binding ID maps to { class, provider }
--- plus any other field of Director's row (name, type, isbound, boundprovider,
--- boundconsumers, or bindingclasses in place of class); deviceid defaults to
--- the device. A nil answer leaves the device to the stub installed before.
--- Returns a restore function.
function M.deviceBindings(model)
  local saved, savedLookup = C4.GetBindingsByDevice, GetDeviceBindings
  function C4:GetBindingsByDevice(id)
    local device = tonumber(id)
    local declared = model(device)
    if declared == nil then
      return saved(self, id)
    end
    local rows = {}
    for bindingId, spec in pairs(declared) do
      -- class is one class, or a list for a port that declares several.
      local classes = {}
      for _, class in ipairs(type(spec.class) == "table" and spec.class or { spec.class }) do
        classes[#classes + 1] = { class = class }
      end
      local row = { bindingid = bindingId, deviceid = device, bindingclasses = classes }
      for field, value in pairs(spec) do
        if field ~= "class" then
          row[field] = value
        end
      end
      rows[#rows + 1] = row
    end
    table.sort(rows, function(a, b)
      return a.bindingid < b.bindingid
    end)
    return { bindings = rows }
  end
  GetDeviceBindings = realGetDeviceBindings
  return function()
    C4.GetBindingsByDevice, GetDeviceBindings = saved, savedLookup
  end
end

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
    if operation == "data" then
      -- A read the Coordinator runs: its Home Assistant request, or the read
      -- itself when the Coordinator answers it without one.
      local read = require("ha.data-reads").build(entity, arguments)
      rpc = read and (read.rpc or { read = arguments.read, parameters = arguments.parameters })
    end
    if not options.unchecked then
      assert(rpc, "the adapter sent a request the Coordinator would refuse")
    end
    -- Reads a test answers at once by name, kept out of the request list.
    local answer = operation == "data" and options.answers and options.answers[arguments.read]
    if answer then
      promise:resolve(M.wire(answer))
      return promise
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
--- The rows go into the shim's device registry, so C4:GetDevices answers
--- them as Director does, including comma-separated DeviceIds and C4iNames.
function M.project(drivers)
  local devices = {}
  for id, driver in pairs(drivers) do
    devices[id] = driver.row
    for proxy, row in pairs(driver.row.proxies or {}) do
      devices[tonumber(proxy)] = { protocol = { [id] = true }, driverFileName = row.driverFileName }
    end
  end
  ShimSetDevices(devices)
  C4.GetDevices = shimGetDevices
  function C4:GetDeviceData(id, field)
    local driver = drivers[id]
    return driver and driver.metadata[field] or nil
  end
  -- Read on each call, as a test may change a driver's bindings afterwards.
  M.deviceBindings(function(id)
    local model = {}
    for binding, spec in pairs(drivers[id] and drivers[id].bindings or {}) do
      model[binding] = { class = spec[1], provider = spec[2] }
    end
    return model
  end)
  function GetDeviceProperties(id)
    return drivers[id] and drivers[id].properties or nil
  end
end

--- A rig for one adapter under test. It creates the adapter from `module`,
--- starts it, binds it to `entity` and records what it sends:
---   rig.notes    each C4:SendToProxy as { binding, command, params, direction }
---   rig.events   each C4:FireEventByID id
---   rig.requests each consumer request (see M.consumer)
---   rig.results  each bind result
--- opts.ready     what the consumer treats as ready (default: entity), as for M.consumer
--- opts.unchecked passed to M.consumer
--- opts.consumer  a consumer to bind instead of M.consumer's
--- opts.bindArgs  extra arguments bind passes after the result callback
--- opts.project   send states through the endpoint projection, as the Coordinator does
---                 (set rig.artwork to the Coordinator's artwork resolver for media pictures)
--- opts.bind      false to bind later with rig.bind(target); rig.bind(nil) binds no entity
function M.adapter(module, entity, opts)
  opts = opts or {}
  local codec = require("ha.codec")
  local rig = { entity = entity, notes = {}, events = {}, requests = {}, results = {} }
  function C4:SendToProxy(...)
    local binding, command, params, direction = ...
    rig.notes[#rig.notes + 1] = { binding = binding, command = command, params = params, direction = direction }
    return shimSendToProxy(self, ...)
  end
  function C4:FireEventByID(id)
    rig.events[#rig.events + 1] = id
  end
  rig.consumer = opts.consumer
    or M.consumer(rig.requests, opts.ready or entity, { unchecked = opts.unchecked, answers = opts.answers })
  local family = module:match("^ha%.(.+)%-adapter$")
  if family == "climate" or family == "humidifier" then
    local drivers = require("thermostat_drivers")
    ShimSetCapabilities(require("c4_fixtures").capabilities(assert(drivers.xml(drivers.root(), family))))
  end
  rig.owner = require(module).new()
  rig.owner:start()
  -- Binds the rig's entity, `target`, or no entity when passed an explicit nil.
  function rig.bind(...)
    local target = select("#", ...) == 0 and entity or ...
    rig.owner:bind(rig.consumer, target, function(status)
      rig.results[#rig.results + 1] = status
    end, unpack(opts.bindArgs or {}))
  end
  if opts.bind ~= false then
    rig.bind()
  end
  -- Sends the adapter a state message for its entity, or for `target`.
  function rig.send(kind, state, attributes, target, updated)
    local id = target or entity
    local message = codec.object({
      entity_id = id,
      state = state,
      attributes = codec.object(attributes or {}),
      last_updated = updated,
    })
    if opts.project then
      message = require("ha.endpoint-state").project(message, id:match("^[^.]+"), rig.artwork)
    end
    rig.owner:message(kind, message)
  end
  -- The params of the newest note with `command`, sent after note number `since`.
  function rig.lastNote(command, since)
    for index = #rig.notes, (since or 0) + 1, -1 do
      if rig.notes[index].command == command then
        return rig.notes[index].params
      end
    end
  end
  function rig.lastRequest()
    local request = rig.requests[#rig.requests]
    return request and request.rpc
  end
  return rig
end

--- Lock Code Manager's replies as recorded from a test Home Assistant, decoded;
--- with `entity`, the recorded front door is that lock.
function M.lockCodeManager(entity)
  local here = debug.getinfo(1, "S").source:match("^@(.*[/])") or ""
  local text = assert(io.open(here .. "fixtures/lock-code-manager.json")):read("*a")
  if entity then
    text = text:gsub("lock%.lcm_front_door", entity)
  end
  return require("ha.codec").decode(text)
end

--- A deferred already resolved with value.
function M.resolved(value)
  return deferred.new():resolve(value)
end

--- What a migration tells the installer when Quick Setup could not install
--- file, or Control4 could not load it: nothing changed, reinstall, retry.
function M.notInstalled(file)
  return "Quick Setup could not install "
    .. file
    .. ", so nothing changed and the old driver remains in place."
    .. " Choose Update Drivers on Home Assistant Connection, then choose Retry driver setup."
end

function M.notLoaded(file)
  return "Control4 could not load "
    .. file
    .. ", so nothing changed and the old driver remains in place."
    .. " Choose Update Drivers on Home Assistant Connection, then choose Retry driver setup."
end

return M
