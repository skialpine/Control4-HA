-- Family-neutral selection and routing over the template binding helpers.
local codec = require("ha.codec")
local contract = require("ha.contract")
local ids = require("ha.identities")
local deferred = require("deferred")
local operations = require("ha.operations")
local Readiness = require("ha.readiness")
local lifetime = require("ha.lifetime")
local log = require("lib.logging")
local metrics = require("ha.performance").shared
local Selection = require("ha.selection")
local mediaAppPackages = require("ha.media-app-packages")
require("lib.utils")
local Consumer = {}
Consumer.__index = Consumer
local SESSION_KEY = "HA.Consumer.Session"
local REJOIN_DELAYS = { 2000, 5000, 10000 }

function Consumer.new(onMessage, options)
  local session = lifetime.next(SESSION_KEY)
  return setmetatable({
    device = C4:GetDeviceID(),
    session = session,
    selection = 0,
    entities = {},
    pending = {},
    requestSerial = 0,
    prefix = "HA.Consumer." .. C4:GetDeviceID() .. "." .. session .. ".",
    onMessage = onMessage,
    readiness = Readiness.new(),
    options = options or {},
    bootFloor = 0,
  }, Consumer)
end

function Consumer:_provider()
  return contract.provider(self.device)
end

function Consumer:_send(op, request)
  if not self.provider or self.destroyed then
    return false
  end
  local message = {
    version = ids.api,
    op = op,
    consumer = self.device,
    session = self.session,
    selection = self.selection,
  }
  if op == "select" then
    message.entities = codec.array(self.entities)
    message.family = self.options.family
  end
  if request then
    for _, key in ipairs({ "request_id", "operation", "entity_id", "arguments" }) do
      message[key] = request[key]
    end
  end
  local ok = pcall(SendSecretToDevice, self.provider, "HA_SUITE_V1", { PAYLOAD = codec.encode(message) })
  return ok
end

function Consumer:_cancelRejoin()
  if self.rejoin then
    self.rejoin = nil
    pcall(CancelTimer, self.prefix .. "rejoin")
  end
end

function Consumer:_scheduleRejoin()
  if self.rejoin or not self.provider or not self.wanted then
    return
  end
  local recovery = {}
  self.rejoin = recovery
  local function schedule(attempt)
    local delay = REJOIN_DELAYS[attempt]
    if delay then
      SetTimer(self.prefix .. "rejoin", delay, function()
        if self.rejoin ~= recovery or not self:_current() then
          return
        end
        -- Use the exact existing registration. A live Coordinator can respond
        -- from its cache, while a replacement can rebuild the scoped selection.
        self:_send("select")
        if self.rejoin == recovery then
          schedule(attempt + 1)
        end
      end)
    end
  end
  schedule(1)
end

function Consumer:_invalidate(reason, entity)
  local retiring = self.retiring
  self.retiring = true
  for _, cleanup in ipairs(self.options.cleanup or {}) do
    if not pcall(cleanup, reason, entity) then
      log:warn("HA consumer cleanup failed; other resources were retired")
    end
  end
  self.retiring = retiring
end

function Consumer:_current()
  if self.destroyed or self.retiring then
    return false
  end
  local ok, current = true, true
  if self.options.isCurrent then
    ok, current = pcall(self.options.isCurrent)
  end
  local bindingOk, provider = pcall(self._provider, self)
  if not ok or not current or not bindingOk or (self.provider and provider ~= self.provider) then
    -- Retire before inspecting a routing payload: a delayed property callback
    -- must not let unrelated/foreign messages preserve the old held outputs.
    self:release("selection_or_binding")
    return false
  end
  return true
end

function Consumer:release(reason)
  if self.destroyed or self.retiring then
    return
  end
  self.commissionOffer = nil
  self:_cancelRejoin()
  self.retiring = true
  self:_invalidate(reason or "release")
  self:_retireRequests()
  if self.selection > 0 then
    self:_send("release")
  end
  self.provider, self.entities, self.wanted = nil, {}, nil
  self.readiness:select(nil, false)
  self.boot, self.epoch = nil, nil
  self.retiring = false
end

function Consumer:select(entities)
  if self.destroyed or self.retiring then
    return false
  end
  local wanted = contract.entities(entities)
  if not wanted then
    return false
  end
  self.commissionOffer = nil
  self:_cancelRejoin()
  self.retiring = true
  self:_retireRequests()
  self:_invalidate("selection")
  self.retiring = false
  local bindingOk, provider = pcall(self._provider, self)
  if not bindingOk then
    provider = nil
  end
  if self.provider ~= provider then
    self:release()
    self.bootFloor, self.bootRetried = 0, false
  end
  self.selection = self.selection + 1
  self.entities = {}
  for i, entity in ipairs(entities) do
    self.entities[i] = entity
  end
  self.wanted = wanted
  self.provider = provider
  self.boot, self.epoch = nil, nil
  self.readiness:select(wanted, provider ~= nil)
  self:_scheduleRejoin()
  return self:_send("select")
end

function Consumer:_retireRequests(reason)
  local pending = self.pending
  self.pending = {}
  for id, request in pairs(pending) do
    pcall(CancelTimer, self.prefix .. id)
    if request.operation == "prepare" then
      self.readiness:prepare(request.entity, "failed", reason or "retired")
    end
    request.promise:reject({ kind = reason or "retired" })
  end
end

local function isSetupOperation(operation)
  return operation == "catalog" or operation == "resolve" or operation == "verify_target"
end

function Consumer:request(operation, entity, arguments)
  local promise = deferred.new()
  local browsing = operation == "catalog"
  local resolving = operation == "resolve"
  local verifying = operation == "verify_target"
  local reading = operation == "read_load"
  local installing = operation == "install_apps"
  local dataRead = operation == "data"
  local files = installing and mediaAppPackages.files(arguments.files)
  local setup = isSetupOperation(operation)
  if not self:_current() or not self.wanted or (not setup and not self.wanted[entity]) or not self.provider then
    promise:reject({ kind = "unbound" })
    return promise
  end
  if
    (browsing and not contract.catalogQuery(arguments))
    or (resolving and not Selection.query(arguments))
    or (verifying and not operations.verifyTarget(entity, arguments))
    or (reading and not operations.readLoad(entity, arguments))
    or (installing and not files)
    or (dataRead and not (codec.isObject(arguments) and type(arguments.read) == "string"))
    or (
      not setup
      and not reading
      and not installing
      and not dataRead
      and not operations.build(operation, entity, arguments)
    )
  then
    promise:reject({ kind = "invalid_request" })
    return promise
  end
  self.requestSerial = self.requestSerial + 1
  local id = self.requestSerial
  local request = {
    promise = promise,
    operation = operation,
    entity = entity,
    arguments = {
      device_id = arguments.device_id,
      source_registry_id = arguments.source_registry_id,
      family = arguments.family,
      choice_id = arguments.choice_id,
      event_control = arguments.event_control,
      event_registry_id = arguments.event_registry_id,
      load_entity = arguments.load_entity,
      load_registry_id = arguments.load_registry_id,
      files = files or nil,
      known_view = browsing and arguments.known_view or nil,
    },
  }
  self.pending[id] = request
  if operation == "prepare" then
    self.readiness:prepare(entity, "pending")
  end
  SetTimer(
    self.prefix .. id,
    (operation == "resolve" or installing) and 45000 or operation == "prepare" and 35000 or dataRead and 40000 or 15000,
    function()
      if self.pending[id] == request then
        self.pending[id] = nil
        if operation == "prepare" then
          self.readiness:prepare(entity, "failed", "timeout")
        end
        promise:reject({ kind = "timeout" })
      end
    end
  )
  if
    not self:_send("request", { request_id = id, operation = operation, entity_id = entity, arguments = arguments })
    and self.pending[id] == request
  then
    self.pending[id] = nil
    pcall(CancelTimer, self.prefix .. id)
    if operation == "prepare" then
      self.readiness:prepare(entity, "failed", "disconnected")
    end
    promise:reject({ kind = "disconnected" })
  end
  return promise
end

-- Refresh only the current subscription set when the user requests fresh device states.
function Consumer:refreshSelected()
  return self:_current() and self.wanted and next(self.wanted) ~= nil and self:_send("refresh_selected")
end

function Consumer:acknowledge(data)
  if not metrics.enabled or not self.provider or not self.wanted or not self.wanted[data.entity_id] then
    return false
  end
  local proof = self.readiness:view(data.entity_id)
  local arguments = operations.acknowledgment(codec.object(data))
  if not arguments or not (proof.transport and proof.subscription and proof.snapshot) or not self:_current() then
    return false
  end
  return self:_send("acknowledge", { arguments = arguments })
end

-- Failure statuses a result may report verbatim; any other failure becomes
-- invalid_response.
local RESULT_FAILURES = {
  rejected = true,
  timeout = true,
  disconnected = true,
  busy = true,
  invalid_response = true,
  permission_denied = true,
  not_found = true,
  unavailable = true,
  invalid_catalog = true,
  unsupported_catalog_version = true,
  invalid_revision_confirmation = true,
  incomplete_catalog = true,
  invalid_filtered_catalog = true,
  filtered_read_failed = true,
  read_failed = true,
  redirect_refused = true,
  request_failed = true,
  catalog_unverified = true,
  revision_changed = true,
  invalid_cursor = true,
  invalid_family = true,
  invalid_endpoint_metadata = true,
  filtered_registry_failed = true,
  unsupported_endpoint = true,
  indicator_unavailable = true,
  invalid_code = true,
  unsupported_preparation_version = true,
  too_large = true,
  invalid_request = true,
  unsupported = true,
}

local function decodeWire(message)
  local span = metrics:start("consumer.decode")
  local ok, decoded = pcall(codec.decode, message)
  metrics:finish(span, ok and "ok" or "rejected")
  return ok, decoded
end

-- Retire everything tied to the previous transport when the boot or epoch moves on.
function Consumer:_retireTransport()
  self:_invalidate("transport")
  self:_retireRequests("disconnected")
  self.readiness:select(self.wanted, true)
end

function Consumer:_fromProvider(message)
  return codec.isObject(message)
    and message.version == ids.api
    and self.provider
    and message.coordinator == self.provider
    and contract.integer(message.boot)
end

function Consumer:_forSelection(message)
  return not self.destroyed
    and self.wanted
    and message.session == self.session
    and message.selection == self.selection
    and codec.isObject(message.data)
end

function Consumer:_receiveReset(message)
  if
    not self.wanted
    or message.boot < self.bootFloor
    or (message.boot == self.bootFloor and (self.boot ~= nil or self.bootRetried))
  then
    return false
  end
  self.bootRetried = message.boot == self.bootFloor
  self.bootFloor = message.boot
  return self:select(codec.array(self.entities))
end

-- A Coordinator's epoch counts its connections to Home Assistant: 0 until the
-- first, so a device that registers before then is answered with 0.
local function epoch(value)
  return value == 0 or contract.integer(value)
end

function Consumer:_receiveSelected(message)
  if
    message.boot < self.bootFloor
    or not epoch(message.epoch)
    or (message.boot == self.boot and message.epoch < self.epoch)
  then
    return false
  end
  if self.boot and message.boot > self.boot then
    self:_retireTransport()
  end
  self.boot, self.bootFloor, self.epoch = message.boot, message.boot, message.epoch
  if next(self.wanted) == nil then
    self:_cancelRejoin()
  end
  return true
end

-- Accept a message from the current boot, retiring older work on a new epoch.
function Consumer:_advanceEpoch(message)
  if message.boot ~= self.boot or not epoch(message.epoch) or message.epoch < self.epoch then
    return false
  end
  if message.epoch > self.epoch then
    self:_retireTransport()
    self.epoch = message.epoch
  end
  return true
end

function Consumer:_commissionAck(ticket, applied, rejected)
  return self:_send(
    "commission_ack",
    { request_id = ticket, arguments = { applied = applied == true, rejected = not applied and rejected or nil } }
  )
end

function Consumer:_receiveCommissionOffer(data)
  local stage = data.stage_settings == true
  local reason = stage and self.options.stageSettings == nil and "settings_unsupported"
    or not self.options.mayCommission(data.family, data.key) and "target_refused"
    or nil
  local accept = reason == nil
  self.commissionOffer = accept
      and { ticket = data.ticket, choice_id = data.key, family = data.family, stageSettings = stage }
    or nil
  return self:_send("commission_claim", { request_id = data.ticket, arguments = { accept = accept, reason = reason } })
end

function Consumer:_receiveCommissionApply(message)
  local data = message.data
  local offer = self.commissionOffer
  self.commissionOffer = nil
  local settings = data.settings
  if
    not offer
    or offer.ticket ~= data.ticket
    or (offer.stageSettings and (data.config ~= nil or not codec.isObject(settings)))
    or (not offer.stageSettings and not Selection.valid(data.config, offer))
  then
    return false
  end
  if not self.options.mayCommission(offer.family, offer.choice_id) then
    return self:_commissionAck(data.ticket, false)
  end
  if offer.stageSettings then
    return self.options.stageSettings(offer.choice_id, settings, function(applied, rejected)
      if
        self.selection == message.selection
        and self.boot == message.boot
        and self.epoch == message.epoch
        and self:_current()
      then
        return self:_commissionAck(
          data.ticket,
          applied and self.options.mayCommission(offer.family, offer.choice_id),
          rejected
        )
      end
    end)
  end
  return self:_commissionAck(data.ticket, self.options.applyCommission(data.config, settings))
end

function Consumer:_receiveCommission(message)
  if not contract.integer(message.data.ticket) or not self.options.mayCommission then
    return false
  end
  if message.kind == "commission_offer" then
    return self:_receiveCommissionOffer(message.data)
  end
  return self:_receiveCommissionApply(message)
end

-- Settle a matched pending request from its result receipt.
function Consumer:_settleResult(request, data)
  if
    data.status == "resolved"
    and data.operation == "resolve"
    and Selection.valid(data.resolved, request.arguments)
  then
    request.promise:resolve(data.resolved)
  elseif
    data.status == "catalog"
    and data.operation == "catalog"
    and (contract.catalogPage(data.catalog) or contract.catalogUnchanged(data.catalog, request.arguments.known_view))
    and data.catalog.family == request.arguments.family
  then
    request.promise:resolve(data.catalog)
  elseif data.status == "installed" and data.operation == "install_apps" then
    request.promise:resolve({ status = "installed" })
  elseif data.status == "accepted" and (data.operation == "service" or data.operation == "indicator") then
    request.promise:resolve({ status = "accepted" })
  elseif
    data.status == "load_state"
    and data.operation == "read_load"
    and contract.state(data.load_state, request.entity)
  then
    request.promise:resolve(data.load_state)
  elseif data.status == "verified" and data.operation == "verify_target" then
    if not request.arguments.event_control then
      request.promise:resolve({ status = "verified" })
    elseif operations.eventReceiptMatches(data.resolved, request.entity, request.arguments) then
      request.promise:resolve({
        status = "verified",
        event_registry_id = data.resolved.event_registry_id,
        load_registry_id = data.resolved.load_registry_id,
      })
    else
      request.promise:reject({ kind = "invalid_response" })
    end
  elseif
    data.status == "prepared"
    and data.operation == "prepare"
    and operations.prepared(codec.object({ response = data.prepared }), request.entity, request.arguments)
  then
    self.readiness:prepare(data.entity_id, "prepared", nil, data.prepared.input_ready)
    request.promise:resolve({ status = "prepared", prepared = data.prepared })
  else
    local failure = RESULT_FAILURES[data.status] and data.status or "invalid_response"
    if data.operation == "prepare" then
      self.readiness:prepare(data.entity_id, "failed", failure)
    end
    request.promise:reject({ kind = failure })
  end
end

function Consumer:_receiveResult(data)
  local operation = data.operation
  local request = self.pending[data.request_id]
  if
    not contract.integer(data.request_id)
    or (not isSetupOperation(operation) and operation ~= "service" and operation ~= "indicator" and operation ~= "prepare" and operation ~= "read_load" and operation ~= "install_apps" and operation ~= "data")
    or type(data.status) ~= "string"
  then
    return false
  end
  if not request then
    return true
  end -- valid receipt for already-retired work
  if request.entity ~= data.entity_id or request.operation ~= data.operation then
    return false
  end
  if data.status == "data" then
    -- A read's result arrives in pages; settle once they are all in.
    local page = data.page
    if operation ~= "data" or not contract.dataPage(page) or (request.count and request.count ~= page.count) then
      return false
    end
    request.count, request.chunks = page.count, request.chunks or {}
    request.chunks[page.index] = page.chunk
    for index = 1, page.count do
      if not request.chunks[index] then
        return true
      end
    end
  end
  self.pending[data.request_id] = nil
  pcall(CancelTimer, self.prefix .. data.request_id)
  if data.status ~= "data" then
    self:_settleResult(request, data)
  else
    local ok, value = pcall(codec.decode, table.concat(request.chunks))
    if ok then
      request.promise:resolve(value)
    else
      request.promise:reject({ kind = "invalid_response" })
    end
  end
  return true
end

-- Entity stream handlers: each returns the kind to deliver, or nil to reject.
local function receiveState(self, kind, data)
  if not contract.state(data, data.entity_id) then
    self:_invalidate("malformed", data.entity_id)
    return nil
  end
  if not self.readiness:view(data.entity_id).snapshot then
    kind = "snapshot"
  end
  self.readiness:state(data)
  if not contract.reportsAvailable(data.entity_id, data.state) then
    self:_invalidate("entity", data.entity_id)
  end
  return kind
end

local function receiveReadiness(self, kind, data)
  for _, key in ipairs({ "transport", "subscription", "snapshot", "available" }) do
    if type(data[key]) ~= "boolean" then
      return nil
    end
  end
  self.readiness:update(data)
  if data.transport then
    self:_cancelRejoin()
  else
    self:_scheduleRejoin()
  end
  if not data.transport or not data.subscription or not data.snapshot or not data.available then
    self:_invalidate("readiness", data.entity_id)
  end
  return kind
end

local function receiveFailure(self, kind, data)
  if type(data.boundary) ~= "string" or type(data.kind) ~= "string" then
    return nil
  end
  self:_invalidate("source_failure", data.entity_id)
  return kind
end

-- Something Home Assistant reported about the entity that is not its state,
-- such as Lock Code Manager naming who used a code.
local function receiveNotice(self, kind, data)
  return type(data.notice) == "string" and kind or nil
end

local STREAM_HANDLERS = {
  notice = receiveNotice,
  state = receiveState,
  snapshot = receiveState,
  readiness = receiveReadiness,
  failure = receiveFailure,
}

function Consumer:_deliver(kind, data)
  if self.onMessage then
    local span = metrics:start("consumer.handler")
    local handled = pcall(self.onMessage, kind, data)
    metrics:finish(span, handled and "ok" or "failed")
    if not handled then
      self:_invalidate("handler", data.entity_id)
      return false
    end
  end
  return true
end

-- Route a current-epoch entity message: results settle requests; stream kinds
-- update readiness and reach the driver's handler.
function Consumer:_receiveRouted(message)
  local kind, data = message.kind, message.data
  if not self.wanted[data.entity_id] and not (kind == "result" and isSetupOperation(data.operation)) then
    return false
  end
  if kind == "result" then
    return self:_receiveResult(data)
  end
  local handle = STREAM_HANDLERS[kind]
  kind = handle and handle(self, kind, data)
  if not kind then
    return false
  end
  return self:_deliver(kind, data)
end

-- Direct calls use decoded test/transport data. The driver passes its wire string
-- so binding and pending property changes are checked once, before decoding.
-- Why a Coordinator message was not taken, at Debug, with the counters that
-- decide it; never the payload, which can carry state.
function Consumer:_dropped(reason, message)
  if log:isEnabled() and log:getLogLevel() >= log.LogLevel.DEBUG then
    local m = type(message) == "table" and message or {}
    pcall(
      log.debug,
      log,
      "Coordinator message dropped (%s): kind %s, coordinator %s/%s, boot %s/%s, epoch %s/%s, session %s/%s, selection %s/%s",
      reason,
      tostring(m.kind),
      tostring(m.coordinator),
      tostring(self.provider),
      tostring(m.boot),
      tostring(self.boot),
      tostring(m.epoch),
      tostring(self.epoch),
      tostring(m.session),
      tostring(self.session),
      tostring(m.selection),
      tostring(self.selection)
    )
  end
  return false
end

function Consumer:receive(message)
  if not self:_current() then
    return self:_dropped(self.destroyed and "destroyed" or "not current")
  end
  if type(message) == "string" then
    local ok, decoded = decodeWire(message)
    if not ok then
      return self:_dropped("undecodable")
    end
    message = decoded
  end
  if not self:_fromProvider(message) then
    return self:_dropped("not from the bound Coordinator", message)
  end
  if message.kind == "reset" then
    return self:_receiveReset(message) or self:_dropped("reset not needed", message)
  end
  if not self:_forSelection(message) then
    return self:_dropped(self.wanted and "another selection" or "nothing selected", message)
  end
  if message.kind == "selected" then
    return self:_receiveSelected(message) or self:_dropped("stale selected", message)
  end
  if not self:_advanceEpoch(message) then
    return self:_dropped("stale boot or epoch", message)
  end
  if message.kind == "commission_offer" or message.kind == "commission_apply" then
    return self:_receiveCommission(message)
  end
  return self:_receiveRouted(message) or self:_dropped("not taken", message)
end

function Consumer:destroy()
  if self.destroyed or self.retiring then
    return
  end
  self:release("destroyed")
  self.destroyed = true
end

return Consumer
