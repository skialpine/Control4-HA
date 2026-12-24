-- Shared validation for the versioned Coordinator/consumer boundary; AGPL-3.0.
local codec = require("ha.codec")
local endpointState = require("ha.endpoint-state")
local ids = require("ha.identities")
local families = require("ha.endpoint-families")
local metrics = require("ha.performance").shared
local deviceData = require("ha.device-data")
require("lib.utils")
local M = { maxEntities = 16 }
local loadDomains = { light = true, switch = true, input_boolean = true }
-- Explicitly selected helpers a family uses beside its primary endpoint; the
-- consumer scopes them per instance. A humidifier is also a family of its own.
local auxiliaryDomains =
  { select = true, input_select = true, button = true, input_button = true, remote = true, humidifier = true }
local otherDomains = { event = true, number = true }
for domain in pairs(auxiliaryDomains) do
  otherDomains[domain] = true
end

function M.integer(value)
  return type(value) == "number" and value > 0 and value == math.floor(value) and value < 2147483648
end

function M.registryId(value)
  return type(value) == "string" and #value == 32 and value:match("^[a-f0-9]+$") ~= nil
end

-- The domain of a well-formed entity ID, or nil.
local function entityDomain(value)
  if type(value) ~= "string" or #value > 255 then
    return nil
  end
  return value:match("^([a-z][a-z0-9_]*)%.[a-z0-9_]+$")
end

M.entityDomain = entityDomain

function M.entity(value)
  local domain = entityDomain(value)
  return loadDomains[domain] == true or otherDomains[domain] == true or families.domains[domain] == true
end

function M.endpointDomain(value)
  local domain = entityDomain(value)
  return (loadDomains[domain] or families.domains[domain]) and domain or nil
end

function M.auxiliaryDomain(value)
  local domain = entityDomain(value)
  return auxiliaryDomains[domain] and domain or nil
end

-- A stateless helper such as a button reports "unknown" until its first press.
function M.reportsAvailable(entity, state)
  if state == "unavailable" or type(state) ~= "string" then
    return false
  end
  local domain = M.auxiliaryDomain(entity)
  return state ~= "unknown" or domain == "button" or domain == "input_button"
end

function M.family(value)
  return value == "light" or value == "switch" or value == "relay" or M.endpointFamily(value)
end

-- The families that can also use a device's buttons and indicator lights.
function M.usesButtons(value)
  return value == "light" or value == "switch"
end

function M.endpointFamily(value)
  local definition = type(value) == "string" and families[value]
  return type(definition) == "table" and definition.domain ~= nil
end

function M.loadDomain(value)
  local domain = entityDomain(value)
  return loadDomains[domain] and domain or nil
end

function M.entities(value)
  if not codec.isArray(value) or #value > M.maxEntities then
    return nil
  end
  local result = {}
  for _, entity in ipairs(value) do
    if not M.entity(entity) or result[entity] then
      return nil
    end
    result[entity] = true
  end
  return result
end

function M.state(value, entity)
  return codec.isObject(value)
    and value.entity_id == entity
    and type(value.state) == "string"
    and codec.isObject(value.attributes)
end

function M.consumerInput(device)
  if not M.integer(device) then
    return nil
  end
  local inputs = GetDeviceBindings(device, nil, false, nil, ids.coordinatorClass)
  local suite, light = inputs[ids.coordinatorBinding], inputs[ids.lightCoordinatorBinding]
  if suite and light then
    return nil
  end
  if light then
    return ids.lightCoordinatorBinding, light
  elseif suite then
    return ids.coordinatorBinding, suite
  end
end

local function peerMatches(peer, device, binding, expectedClass)
  if
    type(peer) ~= "table"
    or tonumber(peer.deviceid) ~= device
    or tonumber(peer.bindingid) ~= binding
    or type(peer.boundclasses) ~= "table"
  then
    return false
  end
  for _, class in pairs(peer.boundclasses) do
    if class == expectedClass then
      return true
    end
  end
  return false
end

local function declaresLegacyClass(binding)
  for _, declared in pairs(Select(binding, "bindingclasses") or {}) do
    if Select(declared, "class") == ids.legacyCoordinatorClass then
      return true
    end
  end
  return false
end

local function retainedPair(device, provider)
  local found = C4:GetDevices({ DeviceIds = device .. "," .. provider }) or {}
  local function matches(id, expected, family)
    local row = found[id] or found[tostring(id)]
    local file = row and row.driverFileName
    local known = file == expected.file
    if not known and family then
      for _, candidate in ipairs(families.files(family)) do
        known = known or candidate == file
      end
    end
    return row
      and known
      and not (type(row.protocol) == "table" and next(row.protocol))
      and deviceData.get(id, "model") == expected.model
  end
  if not matches(provider, ids.packages.coordinator) then
    return false
  end
  -- Every package that keeps its predecessor's input may use the legacy edge.
  for family, package in pairs(ids.packages) do
    if
      (family == "light" or package.retainsLegacyInput)
      and matches(device, package, families[family] and family or nil)
    then
      return true
    end
  end
  return false
end

-- Share the native binding projection within one synchronous inspection.
function M.coordinatorOutput(provider, outputs)
  local binding = outputs and outputs[provider]
  if binding == nil then
    local span = metrics:start("binding.output_read")
    binding = GetDeviceBindings(provider, nil, true, nil, ids.coordinatorClass)[ids.coordinatorBinding] or false
    metrics:finish(span, binding and "ok" or "rejected")
    if outputs then
      outputs[provider] = binding
    end
  end
  return binding
end

local function outputPeers(binding, provider, device, outputs)
  local peers = binding and binding.boundconsumers or {}
  if not outputs then
    return peers
  end
  outputs.peers = outputs.peers or {}
  local byDevice = outputs.peers[provider]
  if not byDevice then
    byDevice = {}
    for _, peer in pairs(peers) do
      local id = type(peer) == "table" and tonumber(peer.deviceid)
      if id then
        local matches = byDevice[id] or {}
        matches[#matches + 1] = peer
        byDevice[id] = matches
      end
    end
    outputs.peers[provider] = byDevice
  end
  return byDevice[device] or {}
end

-- The provider bound to one of a device's inputs, read from both the binding
-- table and Director. Returns 0 when the input is verifiably empty, the
-- provider and its output binding when both agree, and nil otherwise.
function M.boundProvider(device, input, class)
  local rows = GetDeviceBindings(device, nil, false, nil, class)
  local row = type(rows) == "table" and rows[input]
  if not row or tonumber(row.deviceid) ~= device then
    return nil
  end
  local peer = Select(row, "boundprovider", "bound")
  local bound = tonumber(C4:GetBoundProviderDevice(device, input))
  if bound == 0 and not peer and not row.isbound then
    return 0
  end
  if M.integer(bound) and tonumber(Select(peer, "deviceid")) == bound then
    return bound, tonumber(Select(peer, "bindingid"))
  end
end

-- Both ends must declare the suite class and agree on the exact peer and edge.
-- The canonical upgraded pair may retain its reciprocal legacy-class edge.
local function verifiedProvider(device, inputId, input, provider, outputs)
  if not M.integer(provider) or provider == device then
    return nil
  end
  local binding = M.coordinatorOutput(provider, outputs)
  local bound = input.boundprovider and input.boundprovider.bound
  local suite = peerMatches(bound, provider, ids.coordinatorBinding, ids.coordinatorClass)
  local legacy = inputId == ids.lightCoordinatorBinding
    and peerMatches(bound, provider, ids.coordinatorBinding, ids.legacyCoordinatorClass)
  for _, peer in pairs(outputPeers(binding, provider, device, outputs)) do
    if suite and peerMatches(peer, device, inputId, ids.coordinatorClass) then
      return provider
    elseif
      legacy
      and peerMatches(peer, device, inputId, ids.legacyCoordinatorClass)
      and declaresLegacyClass(input)
      and declaresLegacyClass(binding)
      and retainedPair(device, provider)
    then
      return provider
    end
  end
end

-- Outputs may be shared by callers building one synchronous project inventory.
function M.consumerBinding(device, outputs)
  local span = metrics:start("binding.validation")
  local inputId, input = M.consumerInput(device)
  local owner
  if inputId then
    local provider = tonumber(C4:GetBoundProviderDevice(device, inputId))
    if provider == 0 and not (input.isbound or Select(input, "boundprovider", "bound")) then
      owner = 0
    else
      owner = verifiedProvider(device, inputId, input, provider, outputs) or false
    end
  end
  metrics:finish(span, M.integer(owner) and "ok" or "rejected")
  return inputId, owner
end

-- Whether a consumer's Coordinator input is still bound to the provider it
-- selected: one Director call, cheap enough for every message. The full check
-- is M.consumerBinding, done when the consumer selects.
function M.stillBound(device, input, provider)
  local ok, bound = pcall(C4.GetBoundProviderDevice, C4, device, input)
  return ok and M.integer(input) and tonumber(bound) == provider
end

function M.provider(device, outputs)
  local _, owner = M.consumerBinding(device, outputs)
  return M.integer(owner) and owner or nil
end

-- A SHA-256 digest in lowercase hex: catalog revisions and release asset hashes.
local Pages = require("extend.catalog")
M.sha256 = Pages.sha256
local catalogRevision = M.sha256

-- A read's result crosses the Device Link in pages (ha.data-reads): each page
-- well under what a Device Link message carries, and the whole result bounded.
M.DATA_PAGE_BYTES = 12288
M.DATA_MAX_BYTES = 262144
M.DATA_MAX_PAGES = math.ceil(M.DATA_MAX_BYTES / (M.DATA_PAGE_BYTES - 3))
function M.dataPage(value)
  return codec.isObject(value)
    and M.integer(value.count)
    and value.count <= M.DATA_MAX_PAGES
    and M.integer(value.index)
    and value.index <= value.count
    and type(value.chunk) == "string"
    and #value.chunk <= M.DATA_PAGE_BYTES
end

-- The most rows a catalog may hold.
M.CATALOG_MAX_ROWS = Pages.maxRows
function M.catalogSensor(value)
  return entityDomain(value) == "sensor"
end
-- Both sides can check whether a view proof belongs to the current lifetime.
function M.catalogView(coordinator, boot, epoch, consumer, revision, family)
  if coordinator and boot and epoch and family and catalogRevision(revision) then
    return C4:Hash(
      "SHA256",
      codec.encode(codec.array({
        coordinator,
        boot,
        epoch,
        consumer.device,
        consumer.session,
        consumer.selection,
        family,
        revision,
      }))
    )
  end
end

function M.catalogQuery(value)
  if not codec.isObject(value) then
    return false
  end
  for key in pairs(value) do
    if
      key ~= "revision"
      and key ~= "cursor"
      and key ~= "family"
      and key ~= "names_sensor"
      and key ~= "refresh"
      and key ~= "known_view"
    then
      return false
    end
  end
  if
    value.known_view ~= nil
    and (
      not catalogRevision(value.known_view)
      or not value.family
      or value.cursor ~= nil
      or value.revision ~= nil
      or (value.names_sensor ~= nil and value.names_sensor ~= "")
    )
  then
    return false
  end
  if value.refresh ~= nil and (type(value.refresh) ~= "boolean" or value.cursor ~= nil) then
    return false
  end
  if
    value.names_sensor ~= nil
    and (value.family == nil or (value.names_sensor ~= "" and not M.catalogSensor(value.names_sensor)))
  then
    return false
  end
  if value.family ~= nil and not M.family(value.family) then
    return false
  end
  if value.revision ~= nil and not catalogRevision(value.revision) then
    return false
  end
  if value.cursor ~= nil and (not M.integer(value.cursor) or value.cursor > M.CATALOG_MAX_ROWS + 1) then
    return false
  end
  return value.cursor == nil or (value.revision ~= nil and value.cursor > 1)
end
function M.catalogRow(value)
  if
    not codec.isObject(value)
    or not codec.isObject(value.attributes)
    or type(value.name) ~= "string"
    or #value.name > 4096
    or (value.available ~= nil and type(value.available) ~= "boolean")
    or (not loadDomains[value.domain] and not families.domains[value.domain])
  then
    return false
  end
  if type(value.entity_id) ~= "string" or #value.entity_id > 255 then
    return false
  end
  local choice = value.attributes.device_choice
  if choice ~= nil then
    -- A device choice is a light, switch or buttons-only ("event") device,
    -- never an endpoint family's row.
    if
      (families.domains[value.domain] and value.domain ~= "event")
      or not codec.isObject(choice)
      or choice.type ~= "device_choice"
      or choice.version ~= 1
      or choice.choice_id ~= value.entity_id
      or type(choice.device_id) ~= "string"
      or #choice.device_id ~= 32
      or not choice.device_id:match("^[a-f0-9]+$")
    then
      return false
    end
    local endpoint = value.entity_id:match("^device:" .. choice.device_id .. ":([a-f0-9]+)$")
    return (endpoint ~= nil and #endpoint == 32) or value.entity_id == "device:" .. choice.device_id .. ":none"
  end
  return entityDomain(value.entity_id) == value.domain
end
local function catalogHeader(value)
  return codec.isObject(value)
    and catalogRevision(value.revision)
    and (value.source == "native" or value.source == "companion")
    and type(value.total) == "number"
    and value.total >= 0
    and value.total <= M.CATALOG_MAX_ROWS
    and value.total == math.floor(value.total)
    and (value.family == nil or M.family(value.family))
end

function M.catalogUnchanged(value, knownView)
  return catalogHeader(value)
    and catalogRevision(knownView)
    and value.view == knownView
    and value.unchanged == true
    and value.entities == nil
    and value.cursor == nil
    and value.next_cursor == nil
end

function M.catalogPage(value)
  if
    not catalogHeader(value)
    or not M.integer(value.cursor)
    or value.cursor > value.total + 1
    or value.unchanged ~= nil
    or (value.view ~= nil and (value.cursor ~= 1 or not catalogRevision(value.view)))
    or not codec.isArray(value.entities)
    or #value.entities > 50
  then
    return false
  end
  for _, item in ipairs(value.entities) do
    if not M.catalogRow(item) then
      return false
    end
  end
  local following = value.next_cursor
  return (following == codec.null and value.cursor + #value.entities == value.total + 1)
    or (
      M.integer(following)
      and following == value.cursor + #value.entities
      and following <= value.total
      and following > value.cursor
    )
end

-- An event name an installer can read: up to 160 characters, not blank, with
-- no control characters. Returns the name or nil.
function M.eventName(name)
  return type(name) == "string" and #name <= 160 and name:match("%S") and not name:find("%c") and name or nil
end

-- A migrating legacy Event or Select's event names, staged on the replacement
-- as one setting: the names joined with ", ", none containing a comma.
M.programmingEvents = "Programming events"
local EVENT_LIST_LIMIT = 1500

local function listable(name)
  return M.eventName(name) and not name:find(",")
end

-- The staged value for `names`, or nil when a name or the list cannot be carried.
function M.encodeEventNames(names)
  local list = {}
  for _, name in pairs(names) do
    if not listable(name) then
      return nil
    end
    list[#list + 1] = name
  end
  table.sort(list)
  local value = table.concat(list, ", ")
  return #value <= EVENT_LIST_LIMIT and value or nil
end

-- The names in a staged value, or nil when it is malformed.
function M.decodeEventNames(value)
  if type(value) ~= "string" or value == "" or #value > EVENT_LIST_LIMIT then
    return nil
  end
  local names = {}
  for name in (value .. ", "):gmatch("(.-), ") do
    if not listable(name) then
      return nil
    end
    names[#names + 1] = name
  end
  return names
end

-- A lock user's PIN and name, as the Lock checks them before sending and the
-- Coordinator before acting: Lock Code Manager reports the configured code's
-- length, not the lock's limits, so the lock's own limits are Home Assistant's.
M.LOCK_PIN_MAX = 16
-- What the Lock and Coordinator say when Lock Code Manager does not manage a
-- lock.
M.LOCK_NOT_MANAGED =
  "Lock Code Manager does not manage this lock. Install it from the Home Assistant marketplace and set it up with this lock."
M.LOCK_NAME_MAX = 64
-- The most changes a Lock's History lists.
M.LOCK_HISTORY_ITEMS = 50

-- Why a PIN (a non-empty string) cannot be sent, or nil when it can.
function M.lockPinProblem(pin)
  if not pin:match("^%d+$") then
    return "A PIN can only contain digits."
  elseif #pin > M.LOCK_PIN_MAX then
    return "A PIN is up to " .. M.LOCK_PIN_MAX .. " digits."
  end
end

-- A user's name without surrounding spaces, or nil when it is not one.
function M.lockName(value)
  local name = type(value) == "string" and value:match("^%s*(.-)%s*$")
  local shown = name and name ~= "" and #name <= M.LOCK_NAME_MAX
  -- Users shows a name only if it passes the safe-text rule, so a name it
  -- would hide is refused here.
  return shown and endpointState.safeText(name) == name and name or nil
end

return M
