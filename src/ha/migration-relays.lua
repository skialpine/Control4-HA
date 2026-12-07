-- Transfer only the exact provider connections recorded in a reviewed migration.
local ids = require("ha.identities")
local codec = require("ha.codec")
local contract = require("ha.contract")
local topology = require("ha.media-topology")
require("lib.bindings")
local M = {}

function M.provider(device, port, class)
  local id, binding = contract.boundProvider(device, port, class or "RELAY")
  if id == 0 then
    return 0, 0
  end
  return id, binding
end

local function connections(cp)
  if cp.mappedConnections then
    return cp.mappedConnections
  end
  local found = {}
  for _, edge in ipairs(cp.source.edges) do
    if edge.binding == 1 and edge.owner == cp.source.id and edge.direction == "output" then
      found[#found + 1] = { device = edge.device, port = edge.port, from = 1, to = ids.relay, class = "RELAY" }
    end
  end
  return found
end

-- The replacement's proxy that `which` names: true for its first proxy, or a
-- proxy file, such as "security.c4i", for its proxy of that type.
function M.replacementProxy(replacement, which)
  local proxies = { C4:GetProxyDevicesById(replacement) }
  if which == true then
    return tonumber(proxies[1])
  end
  for _, raw in ipairs(proxies) do
    local id = tonumber(raw)
    local rows = id and C4:GetDevices({ DeviceIds = tostring(id) }) or {}
    local row = rows[id] or rows[tostring(id)]
    if type(row) == "table" and row.driverFileName == which then
      return id
    end
  end
end

-- A role marked onProxy lands on the replacement's proxy (see
-- replacementProxy), for example the native Open, Closed and Toggle links of a
-- cover proxy. One marked companion lands on the HA Media Apps the
-- replacement's video output feeds.
function M.target(edge, replacement)
  if edge.companion then
    local proxy = M.replacementProxy(replacement, true)
    return proxy and topology.switcher(proxy)
  elseif edge.proxy then
    return M.replacementProxy(replacement, edge.proxy)
  end
  return replacement
end

-- The original's device a moved connection was on: the driver, or one of its
-- proxies for an original with more than one.
local function origin(edge, source)
  return edge.owner or source.id
end

-- Whether a device is the original driver or one of its proxies.
function M.member(source, id)
  if id == source.id then
    return true
  end
  for _, proxy in ipairs(source.proxies or {}) do
    if proxy.id == id then
      return true
    end
  end
  return false
end

local function key(edge)
  return tostring(edge.device) .. "." .. tostring(edge.port)
end

-- An output's far end is the consumer it feeds; an input's far end is the
-- provider feeding it. These read, break and make the edge between a driver
-- port and that far end for either direction.
local function connected(edge, owner, port)
  if edge.input then
    local peer, pin = M.provider(owner, port, edge.class)
    return peer == edge.device and pin == edge.port
  end
  local peer, pin = M.provider(edge.device, edge.port, edge.class)
  return peer == owner and pin == port
end

local function free(edge, owner, port)
  if edge.input then
    return M.provider(owner, port, edge.class) == 0
  end
  return M.provider(edge.device, edge.port, edge.class) == 0
end

local function detach(edge, owner, port)
  if edge.input then
    C4:Unbind(owner, port)
  else
    C4:Unbind(edge.device, edge.port)
  end
end

local function attach(edge, owner, port)
  if edge.input then
    Bind(edge.device, edge.port, owner, port, edge.class)
  else
    Bind(owner, port, edge.device, edge.port, edge.class)
  end
end

function M.canRestore(cp, replacement, current)
  local original = cp.source
  local planned = {}
  for _, edge in ipairs(connections(cp)) do
    local id = key(edge)
    local target = M.target(edge, replacement)
    if
      not (
        connected(edge, origin(edge, original), edge.from)
        or (target and connected(edge, target, edge.to))
        or (cp.pending and cp.pending[id] == true and free(edge, origin(edge, original), edge.from))
      )
    then
      return false
    end
    planned[id] = edge.from
  end
  for _, edge in ipairs(current.edges) do
    if
      M.member(original, edge.owner)
      and (edge.direction == "output" or (cp.mappedConnections and edge.direction == "input"))
      and (cp.mappedConnections or edge.binding == 1)
      and planned[key(edge)] ~= edge.binding
    then
      return false
    end
  end
  return true
end

-- The first moved connection that is no longer on the replacement, or nil.
function M.missing(cp, replacement)
  for _, edge in ipairs(connections(cp)) do
    local target = M.target(edge, replacement)
    if not target or not connected(edge, target, edge.to) then
      return edge
    end
  end
end

function M.transferred(cp, replacement)
  return M.missing(cp, replacement) == nil
end

function M.destinationIssue(cp, replacement, undo)
  -- Reviewed ports on the replacement, and on each of its proxies by device.
  local reviewed, proxyReviewed = {}, {}
  for _, edge in ipairs(connections(cp)) do
    local device = undo and origin(edge, cp.source) or M.target(edge, replacement)
    local port = undo and edge.from or edge.to
    -- An output lands on a provider port, an input on a consumer port.
    local destination = device and GetDeviceBindings(device, nil, not edge.input, nil, edge.class)[port]
    if not destination or tonumber(destination.deviceid) ~= device or destination.provider ~= not edge.input then
      return undo and "An original driver connection port could not be verified."
        or "A replacement connection port could not be verified."
    end
    -- An App input on the companion takes only this app, which may already be
    -- there after an interruption; another app there would lose its input.
    if edge.companion and edge.input and not undo then
      for _, provider in pairs(destination.boundprovider or {}) do
        if key({ device = provider.deviceid, port = provider.bindingid }) ~= key(edge) then
          return "Review the apps connected to HA Media Apps in Composer, then recheck migration."
        end
      end
    end
    -- The companion's other ports are its own; only the replacement's are
    -- checked for unreviewed connections below.
    if not edge.companion then
      local scope = reviewed
      if edge.proxy then
        proxyReviewed[device] = proxyReviewed[device] or {}
        scope = proxyReviewed[device]
      end
      scope[port] = scope[port] or {}
      scope[port][key(edge)] = true
    end
  end
  if undo then
    return
  end
  -- A link that lands on one of the replacement's proxies shares its port with
  -- nothing but the reviewed links.
  for proxyDevice, ports in pairs(proxyReviewed) do
    local proxyBindings = GetDeviceBindings(proxyDevice)
    for port, keys in pairs(ports) do
      local binding = proxyBindings[port]
      for _, peer in pairs(binding and binding.boundconsumers or {}) do
        if not keys[key({ device = peer.deviceid, port = peer.bindingid })] then
          return "Review the extra connections on the replacement in Composer, then recheck migration."
        end
      end
    end
  end
  local bindings = GetDeviceBindings(replacement)
  local inputId = ids.coordinatorInput(cp.source.family)
  local input = bindings[inputId]
  if not input or tonumber(input.deviceid) ~= replacement or input.provider ~= false then
    return "Control4 could not verify the replacement's connections. Recheck migration."
  end
  -- The replacement's links to its own proxies are not migration connections.
  local own = { [ids.proxy] = true }
  local package = ids.packages[cp.source.family]
  for port in pairs(package and package.proxies or {}) do
    own[tonumber(port)] = true
  end
  for port, binding in pairs(bindings) do
    if port ~= inputId and not own[port] then
      local found = false
      for _, peer in pairs(binding.boundconsumers or {}) do
        found = true
        if not (reviewed[port] and reviewed[port][key({ device = peer.deviceid, port = peer.bindingid })]) then
          return "Review the extra connections on the replacement in Composer, then recheck migration."
        end
      end
      local expected = reviewed[port]
      for _, provider in pairs(binding.boundprovider or {}) do
        -- A reviewed input may already be connected after an interruption.
        if not (expected and expected[key({ device = provider.deviceid, port = provider.bindingid })]) then
          return "Review the extra connections on the replacement in Composer, then recheck migration."
        end
        found = true
      end
      if binding.isbound and not found then
        return "Review the extra connections on the replacement in Composer, then recheck migration."
      end
    end
  end
end

-- Director connects a newly added driver's autobind outputs, such as a
-- partition's Room Selection, to every room that has none. On the staged
-- replacement only the reviewed rooms stay, as on the original, which may have
-- none. outputs lists those autobind outputs as { proxy = file, port = id }.
-- Returns false when a room other than the reviewed ones is still connected.
function M.releaseAutobound(cp, replacement, outputs)
  local reviewed = {}
  for _, edge in ipairs(connections(cp)) do
    if edge.autobind then
      reviewed[key(edge)] = true
    end
  end
  local function extra(output)
    local device = M.replacementProxy(replacement, output.proxy)
    local binding = device and GetDeviceBindings(device)[output.port]
    local found = {}
    for _, peer in pairs(binding and binding.boundconsumers or {}) do
      local consumer, port = tonumber(peer.deviceid), tonumber(peer.bindingid)
      if consumer and port and not reviewed[key({ device = consumer, port = port })] then
        found[#found + 1] = { consumer, port }
      end
    end
    return found
  end
  for _, output in ipairs(outputs) do
    for _, link in ipairs(extra(output)) do
      C4:Unbind(link[1], link[2])
    end
  end
  for _, output in ipairs(outputs) do
    if #extra(output) > 0 then
      return false
    end
  end
  return true
end

function M.move(cp, me, undo, save)
  local issue = M.destinationIssue(cp, me, undo)
  if issue then
    return { error = issue }
  end
  local original = cp.source
  for _, edge in ipairs(connections(cp)) do
    local destination = M.target(edge, me)
    if not destination then
      return { error = "The replacement's proxy could not be verified. Recheck migration." }
    end
    local fromId, fromPort, toId, toPort = origin(edge, original), edge.from, destination, edge.to
    if undo then
      fromId, fromPort, toId, toPort = toId, toPort, fromId, fromPort
    end
    cp.pending = cp.pending or codec.object({})
    local edgeKey = key(edge)
    local prior = cp.pending[edgeKey]
    if connected(edge, toId, toPort) then
      -- Already reached the requested topology before an interruption.
    elseif connected(edge, fromId, fromPort) or (prior == true and free(edge, fromId, fromPort)) then
      cp.completed_revision = nil
      cp.pending[edgeKey] = true
      save()
      if not free(edge, fromId, fromPort) then
        detach(edge, fromId, fromPort)
        if not free(edge, fromId, fromPort) then
          return { error = "A connection could not be disconnected. Inspect it in Composer and resume." }
        end
      end
      attach(edge, toId, toPort)
      if not connected(edge, toId, toPort) then
        return {
          error = "The new connection was not verified. Inspect the saved plan and resume or restore.",
        }
      end
    else
      return { error = "A device now connects elsewhere. Review it in Composer before resuming." }
    end
    if cp.pending[edgeKey] then
      cp.pending[edgeKey] = nil
      save()
    end
  end
  return {}
end

return M
