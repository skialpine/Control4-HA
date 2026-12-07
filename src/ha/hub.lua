-- Shared exact-entity resources. HA protocol is carried by template transports.
local codec = require("ha.codec")
local ids = require("ha.identities")
local contract = require("ha.contract")
local operations = require("ha.operations")
local protocol = require("ha.protocol-operations")
local indicators = require("ha.indicators")
local lifetime = require("ha.lifetime")
local log = require("lib.logging")
local Catalog = require("ha.catalog")
local catalogNames = require("ha.catalog-names")
local Choices = require("ha.choices")
local metrics = require("ha.performance").shared
local Selection = require("ha.selection")
local Transfer = require("ha.commission-transfer")
local Installation = require("ha.installation-scope")
local SnapshotQueue = require("ha.snapshot-queue")
local Artwork = require("ha.media-artwork")
local Images = require("ha.browse-images")
local endpointState = require("ha.endpoint-state")
local Filtered = require("ha.filtered-state")
require("lib.utils")
local programmedService = require("ha.programmed-service")
local lockCodes = require("ha.lock-code-manager")
local mediaAppPackages = require("ha.media-app-packages")
local SuiteUpdate = require("ha.release-install")
local dataReads = require("ha.data-reads")
local deferred = require("deferred")
-- Home Assistant's reasons for refusing an alarm or lock code, so a refused
-- code is told apart from other refusals.
local codeRefusals = { invalid_code = true, invalid_code_format = true, add_default_code = true }
local Hub = {}
Hub.__index = Hub
local serial = 0
local integer = contract.integer
local MAX_FAILURES = 3
local SWITCH_WAIT_LIMIT, SWITCH_WAIT_MS = 4, 4000

function Hub.new(connection, emit)
  serial = serial + 1
  local self = setmetatable({
    connection = connection,
    emit = emit,
    consumers = {},
    leases = {},
    entities = {},
    pending = {},
    -- Reads waiting for a subscription's first event, by request id.
    firstEvents = {},
    snapshotQueue = SnapshotQueue.new(),
    scopedCatalogs = {},
    switchServices = {},
    serial = 0,
    epoch = 0,
    prefix = "HA.Hub." .. serial .. ".",
    online = false,
    boot = lifetime.next("HA.Hub.Session"),
  }, Hub)
  -- A player's picture, once read, goes again to the drivers showing it.
  self.images = Images.new(connection)
  self.folders, self.browsing = dataReads.folders(), {}
  self.artwork = Artwork.new(connection, function(entity)
    local entry = self.entities[entity]
    if not self.destroyed and entry and entry.state then
      for device in pairs(entry.members) do
        local consumer = self.consumers[device]
        if consumer then
          self:_emit(consumer, "state", entry.state)
        end
      end
    end
  end)
  self.transfer = Transfer.new(self)
  self.installation = Installation.new(self)
  local function catalogRequest(message, callback)
    return self:_request(message, callback)
  end
  self.catalog = Catalog.new(catalogRequest, function()
    return connection:readCatalog()
  end, function(rows, active, native, preferred)
    return Choices.enrich(rows, catalogRequest, active, native, preferred)
  end, true)
  self.filtered = Filtered.new(self)
  connection.discardMessage = function(raw, invalid)
    return self.filtered:discardMessage(raw, invalid)
  end
  local prior = connection.onState
  connection.onState = function(state, detail)
    if prior then
      prior(state, detail)
    end
    self:_transport(state == "connected")
    if state == "connecting" then
      self:retry()
    end
  end
  connection.onMessage = function(message, bytes)
    self:_message(message, bytes)
  end
  self:_transport(connection.state == "connected")
  return self
end

function Hub:catalogFor(family)
  if not contract.endpointFamily(family) then
    return self.catalog
  end
  if not self.scopedCatalogs[family] then
    local function request(message, callback)
      return self:_request(message, callback)
    end
    self.scopedCatalogs[family] = Catalog.new(request, function()
      return self.connection:readCatalog(family)
    end, function(rows, active, native)
      return Choices.enrich(rows, request, active, native)
    end, false, family)
  end
  return self.scopedCatalogs[family]
end

function Hub:_owns(device, outputs)
  local ok, provider = pcall(contract.provider, device, outputs)
  return ok and provider == C4:GetDeviceID()
end

function Hub:_consumerState(state)
  local domain = contract.endpointDomain(state.entity_id)
  if domain == "climate" then
    return self.connection:addClimateScale(state)
  end
  return endpointState.project(state, domain or contract.auxiliaryDomain(state.entity_id), function(id, picture)
    return self.artwork:address(id, picture)
  end)
end

-- A consumer joins self.consumers only once Director shows it bound here, and
-- a binding change (OBC[1], reconcileBindings) prunes one that no longer is.
-- So delivery needs no Director read per message.
function Hub:_emit(consumer, kind, data)
  if not self.destroyed and self.consumers[consumer.device] == consumer then
    if kind == "snapshot" or kind == "state" then
      data = self:_consumerState(data)
    elseif kind == "result" and data.load_state then
      data.load_state = self:_consumerState(data.load_state)
    end
    local span = metrics:start("consumer.dispatch")
    local sent = pcall(self.emit, consumer.device, {
      version = ids.api,
      coordinator = C4:GetDeviceID(),
      boot = self.boot,
      epoch = self.epoch,
      session = consumer.session,
      selection = consumer.selection,
      kind = kind,
      data = data,
    })
    metrics:finish(span, sent and "ok" or "failed")
  end
end

function Hub:_members(entry, kind, data, legacyStamp)
  if legacyStamp and legacyStamp == entry.legacy and self.legacy then
    local delivery = entry.legacyInitialized and kind or "snapshot"
    local ok, sent = pcall(self.legacy.deliver, self.legacy, delivery, data, legacyStamp)
    if entry.legacy == legacyStamp then
      entry.legacyInitialized = ok and sent == true
    end
  end
  for device in pairs(entry.members) do
    local consumer = self.consumers[device]
    if consumer then
      self:_emit(consumer, kind, data)
    end
  end
end

local function available(state)
  -- An event entity reads unknown until its first event; its projection says none.
  if state ~= nil and contract.endpointDomain(state.entity_id) == "event" then
    state = endpointState.project(state, "event")
  end
  return state ~= nil and contract.reportsAvailable(state.entity_id, state.state)
end

function Hub:_readiness(entry, consumer)
  local data = {
    entity_id = entry.entity,
    transport = self.online,
    subscription = entry.ready == true,
    snapshot = entry.state ~= nil,
    available = available(entry.state),
  }
  if consumer then
    self:_emit(consumer, "readiness", data)
  else
    self:_members(entry, "readiness", data)
  end
end

function Hub:_request(message, callback, register, timeout, timingName)
  self.serial = self.serial + 1
  local id = self.serial
  local operation = timingName
    or message.type == "subscribe_trigger" and "subscription.confirm"
    or message.type == "unsubscribe_events" and "subscription.release"
    or message.type == "config/entity_registry/get_entries" and "catalog.registry"
    or message.service == "prepare_device" and "preparation.round_trip"
    or message.service == "get_devices" and "catalog.page"
    or "service.round_trip"
  local span = metrics:start(operation)
  local tracing = log:isEnabled() and log:getLogLevel() >= log.LogLevel.TRACE
  if tracing then
    pcall(log.trace, log, "HA request %d started: %s", id, operation)
  end
  if span then
    self.pendingTimings = self.pendingTimings or {}
    self.pendingTimings[id] = span
  end
  if span or tracing then
    local done = callback
    callback = function(ok, result)
      local kind = type(result) == "table" and result.kind
      local outcome = (kind == "timeout" or kind == "disconnected" or kind == "retired") and kind or "rejected"
      outcome = ok and "accepted" or outcome
      if span then
        self.pendingTimings[id] = nil
        metrics:finish(span, outcome)
      end
      if tracing then
        pcall(log.trace, log, "HA request %d completed: %s", id, outcome)
      end
      return done(ok, result)
    end
  end
  message.id = id
  if register then
    register(id)
  end
  self.pending[id] = callback
  SetTimer(self.prefix .. id, timeout or 10000, function()
    if self.pending[id] == callback then
      self.pending[id] = nil
      callback(false, { kind = "timeout" })
    end
  end)
  local sent, accepted = pcall(self.connection.send, self.connection, message)
  if (not sent or not accepted) and self.pending[id] == callback then
    pcall(CancelTimer, self.prefix .. id)
    self.pending[id] = nil
    callback(false, { kind = "disconnected" })
  end
  return id
end

-- The saved Composer command belongs to this Coordinator. Child-driver
-- operations continue to use their own selection and binding checks.
function Hub:programmedService(params, done)
  if self.destroyed or not self.online then
    return done(false, "Connect to Home Assistant, then run the saved action again.")
  end
  local request, problem = programmedService.request(params)
  if not request then
    return done(false, problem)
  end
  local function complete(status)
    if status == "accepted" then
      done(true)
    elseif status == "disconnected" or status == "timeout" then
      done(false, "Home Assistant did not confirm the saved action. Check the device before running it again.")
    else
      done(false, "Home Assistant declined the saved action. Check Service, Entity ID, Data and account permissions.")
    end
  end
  local entity = request.target and request.target.entity_id
  if
    request.domain == "switch"
    and contract.loadDomain(entity) == "switch"
    and (request.service == "turn_on" or request.service == "turn_off" or request.service == "toggle")
  then
    self:_switchService(request, complete)
  else
    self:_request(request, function(ok, result)
      complete(ok and "accepted" or result.kind)
    end)
  end
end

-- Home Assistant's services, one line each, for the installer to find what a
-- Call Service command takes. done(lines) or done(nil, problem).
function Hub:services(done)
  if self.destroyed or not self.online then
    return done(nil, "Connect to Home Assistant, then print its services again.")
  end
  self:_request({ type = "get_services" }, function(ok, result)
    if ok and type(result) == "table" then
      done(programmedService.describe(result))
    else
      done(nil, "Home Assistant did not list its services. Try again once it is connected.")
    end
  end, nil, nil, "services.list")
end

-- BP service packets have no request ID or response callback. Use the same
-- sequencer and bounded acceptance measurement as the saved Composer action.
function Hub:legacyService(request)
  if self.online and not self.destroyed then
    self:_request(request, function() end)
  end
end

function Hub:_read(entry)
  if entry.reading or not entry.ready or (entry.readFailures or 0) >= MAX_FAILURES then
    return
  end
  local read = {}
  entry.reading = read
  local epoch, queuedRevision = self.epoch, entry.revision
  local queued, ready = metrics:start("snapshot.queue"), metrics:start("snapshot.ready")
  local function current()
    return not self.destroyed and self.epoch == epoch and self.entities[entry.entity] == entry and entry.reading == read
  end
  local function discard(outcome)
    metrics:finish(queued, outcome)
    metrics:finish(ready, outcome)
    if current() then
      entry.reading = false
      if outcome == "failed" and not entry.state then
        self:_readFailed(entry, "read_failed")
      end
    end
  end
  self.snapshotQueue:push(function(release)
    if not current() then
      discard("retired")
      return release()
    end
    if entry.revision ~= queuedRevision and entry.state and (not entry.legacy or entry.legacyInitialized) then
      discard("accepted")
      return release()
    end
    metrics:finish(queued, "ok")
    local revision, stamp = entry.revision, entry.legacy
    self.connection
      :readState(entry.entity)
      :next(function(state)
        if not current() then
          return metrics:finish(ready, "retired")
        end
        entry.reading = false
        if entry.revision ~= revision then
          return metrics:finish(ready, "retired")
        end
        if not contract.state(state, entry.entity) then
          metrics:finish(ready, "rejected")
          return self:_readFailed(entry, "invalid_state")
        end
        local publish = metrics:start("snapshot.publish")
        entry.state = state
        entry.readFailures = 0
        self:_members(entry, "snapshot", state, stamp)
        self:_readiness(entry)
        metrics:finish(publish, "ok")
        metrics:finish(ready, "ok")
        if entry.legacy and entry.legacy ~= stamp and self.entities[entry.entity] == entry then
          self:_read(entry)
        end
      end, function(failure)
        if not current() then
          return metrics:finish(ready, "retired")
        end
        entry.reading = false
        metrics:finish(ready, failure.kind)
        if not entry.state then
          self:_readFailed(entry, failure.kind)
        end
      end)
      :next(release, release)
  end, discard)
end

function Hub:_retryTimer(entry, boundary, work, failures)
  local epoch = self.epoch
  SetTimer(self.prefix .. boundary .. "." .. entry.entity, 1000 * failures, function()
    if not self.destroyed and self.online and self.epoch == epoch and self.entities[entry.entity] == entry then
      if boundary == "read" and entry.state then
        return
      end
      work(self, entry)
    end
  end)
end

function Hub:_readFailed(entry, kind)
  entry.readFailures = (entry.readFailures or 0) + 1
  self:_members(entry, "failure", { entity_id = entry.entity, boundary = "snapshot", kind = kind })
  self:_readiness(entry)
  if
    entry.readFailures < MAX_FAILURES
    and kind ~= "permission_denied"
    and kind ~= "not_found"
    and kind ~= "redirect_refused"
  then
    self:_retryTimer(entry, "read", self._read, entry.readFailures)
  end
end

-- Lock Code Manager's code-use events, once a read finds a lock it manages:
-- one subscription for every lock, each event sent to the children of the
-- lock it names.
function Hub:_credentialEvents()
  if self.credentialSubscription or not self.online then
    return
  end
  self.credentialSubscription = true
  self:_request({ type = "subscribe_events", event_type = lockCodes.USED_EVENT }, function(ok)
    if not ok then
      self.credentialSubscription = nil
    end
  end, function(id)
    self.credentialSubscription = id
  end, nil, "subscription.confirm")
end

function Hub:_credentialUsed(event)
  local target, notice = lockCodes.used(event)
  local entry = target and self.entities[target]
  if not entry or not entry.ready then
    return
  end
  notice.entity_id = entry.entity
  self:_members(entry, "notice", notice)
end

function Hub:_start(entry)
  if not self.online or entry.subscription or entry.filteredDenied or (entry.subFailures or 0) >= MAX_FAILURES then
    return
  end
  local epoch = self.epoch
  if contract.endpointDomain(entry.entity) == "climate" and entry.climateEpoch ~= epoch then
    if entry.climatePending ~= epoch then
      entry.climatePending = epoch
      self.connection:climateScale():next(function(unit)
        if self.epoch ~= epoch or self.entities[entry.entity] ~= entry then
          return
        end
        -- Without Home Assistant's unit the thermostat has no temperatures, so
        -- ask again; once the retries run out, modes and fans still work.
        entry.scaleFailures = not unit and (entry.scaleFailures or 0) + 1 or nil
        if unit or entry.scaleFailures >= MAX_FAILURES then
          entry.climateUnit = unit
          entry.climateEpoch, entry.scaleFailures = epoch, nil
          return self:_start(entry)
        end
        entry.climatePending = nil
        self:_retryTimer(entry, "subscribe", self._start, entry.scaleFailures)
      end)
    end
    return
  end
  if self.filtered:eligible(entry) and (contract.endpointDomain(entry.entity) ~= "climate" or entry.climateUnit) then
    if not entry.filtered then
      self.filtered:queue(entry)
    end
    return
  end
  if entry.filtered or entry.filteredNext or self.filtered.queued[entry.entity] then
    self.filtered:remove(entry)
    entry.ready, entry.state, entry.reading = false, nil, false
    entry.revision = entry.revision + 1
    self:_readiness(entry)
  end
  self:_request({
    type = "subscribe_trigger",
    trigger = { platform = "state", entity_id = entry.entity },
  }, function(ok, result)
    if self.destroyed or self.epoch ~= epoch then
      return
    end
    if self.entities[entry.entity] ~= entry then
      -- A pending subscribe may finish after the last owner released it. Wait
      -- for its success before unsubscribing, so a late ack cannot leak it.
      if ok then
        self:_unsubscribe(entry.subscription)
      elseif result.kind == "timeout" then
        self.connection:recover()
      end
      return
    end
    if ok then
      entry.ready = true
      entry.subFailures = 0
      self:_readiness(entry)
      self:_read(entry)
    else
      entry.ready = false
      entry.subscription = nil
      entry.subFailures = (entry.subFailures or 0) + 1
      self:_members(
        entry,
        "failure",
        { entity_id = entry.entity, boundary = "subscription", kind = result.kind or "rejected" }
      )
      self:_readiness(entry)
      if result.kind == "timeout" then
        self.connection:recover()
      elseif entry.subFailures < MAX_FAILURES and result.kind ~= "permission_denied" then
        self:_retryTimer(entry, "subscribe", self._start, entry.subFailures)
      end
    end
  end, function(id)
    entry.subscription = id
  end)
end

function Hub:_unsubscribe(subscription, missingOk)
  if self.online then
    self:_request({ type = "unsubscribe_events", subscription = subscription }, function(ok, result)
      if not ok and not self.destroyed and not (missingOk and result.kind == "not_found") then
        self.connection:recover()
      end
    end)
  end
end

function Hub:_stop(entry)
  self.entities[entry.entity] = nil
  self.filtered:remove(entry)
  self.artwork:forget(entry.entity)
  pcall(CancelTimer, self.prefix .. "read." .. entry.entity)
  pcall(CancelTimer, self.prefix .. "subscribe." .. entry.entity)
  if entry.subscription then
    if entry.ready then
      self:_unsubscribe(entry.subscription)
    end
  end
end

function Hub:watchLegacy(stamps, requested, retireOnly)
  if self.destroyed then
    return
  end
  -- A new plan can reuse subscriptions that still have owners. A rejected
  -- request may revoke a stale plan but cannot authorize its replacement.
  for entity, entry in pairs(self.entities) do
    if entry.legacy and (not stamps[entity] or (retireOnly and entry.legacy ~= stamps[entity])) then
      entry.legacy, entry.legacyInitialized = nil, nil
      if not next(entry.members) then
        self:_stop(entry)
      end
    end
  end
  if retireOnly then
    return
  end
  for entity, stamp in pairs(stamps) do
    local entry = self.entities[entity]
    if not entry then
      entry = { entity = entity, members = {}, revision = 0 }
      self.entities[entity] = entry
    end
    local changed = entry.legacy ~= stamp
    entry.legacy = stamp
    if changed or entity == requested then
      if changed then
        entry.legacyInitialized = false
      end
      entry.readFailures, entry.subFailures = 0, 0
      if entry.filtered or entry.filteredNext then
        self:_start(entry)
      elseif entry.ready then
        self:_read(entry)
      else
        self:_start(entry)
      end
    end
  end
end

function Hub:_release(consumer)
  self:_retireRequests(consumer)
  self.consumers[consumer.device] = nil
  for entity in pairs(consumer.entities) do
    local entry = self.entities[entity]
    if entry then
      entry.members[consumer.device] = nil
      if next(entry.members) == nil and not entry.legacy then
        self:_stop(entry)
      end
    end
  end
end

function Hub:_retireRequests(consumer)
  for id in pairs(consumer.requests or {}) do
    if self.firstEvents[id] then
      self.firstEvents[id](false, { kind = "retired" })
    end
    if self.pendingTimings then
      metrics:finish(self.pendingTimings[id], "retired")
      self.pendingTimings[id] = nil
    end
    self.pending[id] = nil
    pcall(CancelTimer, self.prefix .. id)
  end
  consumer.requests = {}
end

function Hub:_readLoad(entity, active, finish)
  local entry = self.entities[entity]
  if not entry or not entry.ready then
    return finish("unavailable")
  end
  local revision = entry.revision
  local function done(state, status)
    if not active() then
      return
    end
    if self.entities[entity] ~= entry then
      return finish("unavailable")
    end
    -- Pushed evidence takes precedence over the reply to an in-flight read.
    if entry.revision ~= revision then
      state, status = entry.state, "unavailable"
    end
    if contract.state(state, entity) then
      finish("load_state", nil, state)
    else
      finish(status)
    end
  end
  self.connection:readState(entity):next(function(state)
    done(state, "invalid_response")
  end, function(failure)
    done(nil, failure.kind)
  end)
end

local function finishWaitingSwitches(lane, status)
  local waiting = lane.waiting
  lane.waiting = {}
  for _, job in ipairs(waiting) do
    job.finish(status)
  end
end

function Hub:_advanceSwitch(entity, lane)
  if self.switchServices[entity] ~= lane then
    return
  end
  while not lane.active and #lane.waiting > 0 do
    table.remove(lane.waiting, 1).start()
  end
  if not lane.active and self.switchServices[entity] == lane then
    self.switchServices[entity] = nil
  end
end

function Hub:_switchService(rpc, reply, consumer, requestId)
  local entity = rpc.target.entity_id
  local lane = self.switchServices[entity]
  if not lane then
    lane = { waiting = {} }
    self.switchServices[entity] = lane
  end
  if #lane.waiting >= SWITCH_WAIT_LIMIT then
    return reply("busy")
  end
  local job = {}
  local key = "switch." .. (consumer and (consumer.device .. "." .. requestId) or tostring(job))
  local timer = self.prefix .. key
  local waiting = lane.active and metrics:start("service.switch_queue") or nil
  local queued = lane.active
  if consumer then
    consumer.requests[key] = true
  end
  function job.finish(status)
    metrics:finish(waiting, status == "timeout" and "timeout" or "retired")
    pcall(CancelTimer, timer)
    if consumer then
      if not consumer.requests[key] then
        return
      end
      consumer.requests[key] = nil
    end
    reply(status)
  end
  function job.start()
    if consumer and (not consumer.requests[key] or self.consumers[consumer.device] ~= consumer) then
      job.finish("retired")
      return
    end
    if consumer and queued then
      local entry = self.entities[entity]
      if not entry or not entry.ready or not available(entry.state) then
        return job.finish("unavailable")
      end
    end
    pcall(CancelTimer, timer)
    metrics:finish(waiting, "ok")
    lane.active = true
    -- Keep the lane reserved until the HA result even if the initiating
    -- consumer reselects. Its expired lease cannot receive a reply.
    self:_request(rpc, function(ok, result)
      local status = ok and "accepted" or result.kind or "rejected"
      if status == "timeout" or status == "disconnected" then
        finishWaitingSwitches(lane, status)
      end
      job.finish(status)
      lane.active = false
      self:_advanceSwitch(entity, lane)
    end, nil, nil, operations.timingName(rpc))
  end
  if
    lane.active
    and not SetTimer(timer, SWITCH_WAIT_MS, function()
      for index, waitingJob in ipairs(lane.waiting) do
        if waitingJob == job then
          table.remove(lane.waiting, index)
          job.finish("timeout")
          break
        end
      end
    end)
  then
    return job.finish("busy")
  end
  lane.waiting[#lane.waiting + 1] = job
  self:_advanceSwitch(entity, lane)
end

-- A request must carry a request_id newer than the consumer's last one.
local function freshRequest(consumer, message)
  return integer(message.request_id) and message.request_id > (consumer.lastRequest or 0)
end

-- A Media Player asks for the HA Media Apps and Media App packages it is about
-- to add. Only the Coordinator carries them, so it installs them here.
function Hub:_installApps(consumer, message)
  local files = protocol.check("install_apps", message.entity_id, message.arguments)
  if not freshRequest(consumer, message) or not consumer.entities[message.entity_id] or not files then
    return false
  end
  consumer.lastRequest = message.request_id
  local device = consumer.device
  local function reply(status)
    if not self.destroyed and self.consumers[device] == consumer then
      self:_emit(consumer, "result", {
        entity_id = message.entity_id,
        request_id = message.request_id,
        operation = message.operation,
        status = status,
      })
    end
  end
  if SuiteUpdate:pending() then
    reply("busy")
    return true
  end
  mediaAppPackages.install(files):next(function()
    reply("installed")
  end, function()
    reply("request_failed")
  end)
  return true
end

-- Watch a resolve, verify_target or read_load request until it finishes or times out.
function Hub:_watchedRequest(consumer, message, reply)
  local resolving, reading = message.operation == "resolve", message.operation == "read_load"
  local key, epoch = message.operation .. "." .. consumer.device .. "." .. message.request_id, self.epoch
  consumer.requests[key] = true
  local timing = not reading and metrics:start(resolving and "selection.commit" or "selection.verify")
  if timing then
    self.pendingTimings = self.pendingTimings or {}
    self.pendingTimings[key] = timing
  end
  local function active()
    return not self.destroyed
      and self.online
      and self.epoch == epoch
      and consumer.requests[key]
      and self.consumers[consumer.device] == consumer
  end
  local function finish(status, resolved, loadState)
    if not consumer.requests[key] then
      return
    end
    consumer.requests[key] = nil
    if self.pendingTimings then
      self.pendingTimings[key] = nil
    end
    pcall(CancelTimer, self.prefix .. key)
    local success = status == "resolved" or status == "verified" or status == "load_state"
    metrics:finish(timing, success and "ok" or status == "timeout" and "timeout" or "failed")
    reply(status, nil, nil, resolved, loadState)
  end
  SetTimer(self.prefix .. key, protocol.coordinatorTimeout(message.operation), function()
    finish("timeout")
  end)
  if resolving then
    Selection.resolve(self:catalogFor(message.arguments.family), function(...)
      return self:_request(...)
    end, message.arguments, active):next(function(resolved)
      finish("resolved", resolved)
    end, function(failure)
      finish(failure.kind)
    end)
  elseif not reading then
    self:_verifyTarget(message, active, finish)
  elseif contract.endpointDomain(message.entity_id) == "climate" then
    self.connection:climateScale():next(function()
      if active() then
        self:_readLoad(message.entity_id, active, finish)
      end
    end)
  else
    self:_readLoad(message.entity_id, active, finish)
  end
end

function Hub:_verifyTarget(message, active, finish)
  local args, entity = message.arguments, message.entity_id
  if args.registry_id or args.event_control then
    local entityIds = args.event_control and operations.eventRegistryTargets(entity, args)
      or operations.registryTargets(entity, args)
    self:_request({ type = "config/entity_registry/get_entries", entity_ids = entityIds }, function(ok, response)
      if active() then
        if args.event_control then
          local receipt = ok and operations.eventRegistryReceipt(response, entity, args)
          finish(receipt and "verified" or "unavailable", receipt or nil)
        else
          finish(ok and operations.registryMatches(response, entity, args) and "verified" or "unavailable")
        end
      end
    end)
    return
  end
  self.connection:readState(entity):next(function(state)
    if active() then
      local ready, reason = operations.targetAvailable(entity, state, args)
      finish(ready and "verified" or reason or "unavailable")
    end
  end, function(failure)
    if active() then
      finish(failure.kind)
    end
  end)
end

-- Read one catalog page, with display names from the names sensor when one is set.
function Hub:_browseCatalog(consumer, message, reply)
  local args = message.arguments
  local key = "catalog." .. message.request_id
  local catalog = self:catalogFor(args.family)
  consumer.requests[key] = true
  local function page(rev, view)
    if not consumer.requests[key] then
      return
    end
    local values, failure = catalog:read(rev, args.cursor, args.family)
    if not values then
      consumer.requests[key] = nil
      reply(failure)
      return
    end
    local function finish(names, unavailable)
      if not consumer.requests[key] then
        return
      end
      consumer.requests[key] = nil
      if not catalog:hasVerifiedSnapshot(rev) then
        reply("revision_changed")
        return
      end
      if names then
        catalogNames.apply(values, names)
      end
      if unavailable then
        values.names_unavailable = true
      end
      if values.next_cursor == codec.null then
        consumer.catalogNames = nil
      end
      values.view = view
      reply("catalog", nil, values)
    end
    local sensor = args.names_sensor
    if not sensor or sensor == "" or (sensor == catalogNames.default and values.source == "companion") then
      return finish()
    end
    local previous = consumer.catalogNames
    if args.cursor and previous and previous.sensor == sensor and previous.rev == rev then
      return finish(previous.names, previous.unavailable)
    end
    local function remember(names, unavailable)
      if not consumer.requests[key] then
        return
      end
      consumer.catalogNames = { sensor = sensor, rev = rev, names = names, unavailable = unavailable }
      finish(names, unavailable)
    end
    self.connection:readCatalogNames(sensor):next(function(names)
      remember(names)
    end, function(err)
      remember(nil, sensor ~= catalogNames.default or err.kind ~= "not_found")
    end)
  end
  if args.cursor then
    page(args.revision)
  else
    catalog:refresh(args.refresh):next(function(metadata)
      if not consumer.requests[key] then
        return
      end
      local view
      if not args.names_sensor or args.names_sensor == "" then
        view = contract.catalogView(C4:GetDeviceID(), self.boot, self.epoch, consumer, metadata.revision, args.family)
      end
      local confirmed = view and args.known_view == view and catalog:verifiedMetadata(metadata.revision, args.family)
      if confirmed then
        consumer.requests[key] = nil
        confirmed.view, confirmed.unchanged = view, true
        reply("catalog", nil, confirmed)
        return
      end
      page(metadata.revision, view)
    end, function(failure)
      consumer.requests[key] = nil
      reply(failure.kind)
    end)
  end
end

-- Send an HA service call built from the request.
function Hub:_callService(consumer, message, reply, rpc)
  if message.operation == "indicator" then
    local entity, args = message.entity_id, message.arguments
    local entry = self.entities[entity]
    local meta = entry and entry.ready and indicators.metadata(entry.state, entity, args.device, args.control)
    if
      not meta
      or meta.bridge_session_id ~= args.session
      or not indicators.allowed(meta, args.id, args.field, args.value)
    then
      reply("indicator_unavailable")
      return
    end
  end
  if message.operation == "service" and rpc.domain == "switch" then
    self:_switchService(rpc, reply, consumer, message.request_id)
    return
  end
  local id
  self:_request(rpc, function(ok, result)
    consumer.requests[id] = nil
    if self.consumers[consumer.device] ~= consumer then
      return
    end
    if not ok then
      reply(result.kind or "rejected")
    elseif message.operation == "prepare" then
      local prepared, invalid = operations.prepared(result, message.entity_id, message.arguments)
      reply(prepared and "prepared" or invalid or "invalid_response", prepared)
    else
      -- HA acceptance is progress. Only pushed/read state can confirm a load.
      reply("accepted")
    end
  end, function(request)
    id = request
    consumer.requests[id] = true
  end, protocol.coordinatorTimeout(message.operation), operations.timingName(rpc))
end

-- A read Home Assistant must answer within.
local DATA_READ_MS = protocol.coordinatorTimeout("data")

-- Why a read failed. A field this Home Assistant does not know yet means the
-- read is unsupported there, as before 2026.12 for the queue's limit.
local function readFailure(failure)
  if type(failure) ~= "table" then
    return "rejected"
  end
  return failure.code == "invalid_format" and "unsupported" or failure.kind or "rejected"
end

-- One Home Assistant request for a child's read: a promise for its reply. It
-- is the child's request and ends with it.
function Hub:_dataCall(consumer, request)
  local result, id = deferred.new(), nil
  self:_request(request, function(ok, value)
    consumer.requests[id] = nil
    if ok then
      result:resolve(value)
    else
      result:reject(value)
    end
  end, function(sent)
    id = sent
    consumer.requests[id] = true
  end, DATA_READ_MS, "data.read")
  return result
end

-- The first event of a subscription for a child's read, which then ends: a
-- promise for the event. It is the child's request and ends with it.
function Hub:_firstEvent(consumer, request)
  local result, id = deferred.new(), nil
  local function settle(ok, value)
    if self.firstEvents[id] ~= settle then
      return
    end
    self.firstEvents[id] = nil
    consumer.requests[id] = nil
    pcall(CancelTimer, self.prefix .. "first." .. id)
    -- Released even before Home Assistant acknowledges it, as when the
    -- child goes away first: Home Assistant handles requests in order, so
    -- one it accepts late still ends, and one it refused answers not_found.
    self:_unsubscribe(id, true)
    if ok then
      result:resolve(value)
    else
      result:reject(value)
    end
  end
  self:_request(request, function(ok, value)
    if not ok then
      settle(false, value)
    end
  end, function(sent)
    id = sent
    consumer.requests[id] = true
    self.firstEvents[id] = settle
    SetTimer(self.prefix .. "first." .. id, DATA_READ_MS, function()
      settle(false, { kind = "timeout" })
    end)
  end, DATA_READ_MS, "data.read")
  return result
end

-- Run a read that returns data and send its result to the child in pages.
function Hub:_readData(consumer, message, reply, read)
  local context = { images = self.images, origin = self.connection.config and self.connection.config.origin }
  function context.credentialEvents()
    self:_credentialEvents()
  end
  -- A read the Coordinator answers itself may ask Home Assistant: `call` for
  -- one reply, `first` for the first event of a subscription.
  function context.call(request)
    return self:_dataCall(consumer, request)
  end
  function context.first(request)
    return self:_firstEvent(consumer, request)
  end
  local function current()
    return self.consumers[consumer.device] == consumer
  end
  local function deliver(value)
    if not current() then
      return
    end
    local pages, problem
    if value == nil then
      problem = "invalid_response"
    else
      pages, problem = dataReads.pages(value)
    end
    if not pages then
      return reply(problem)
    end
    for index, chunk in ipairs(pages) do
      self:_emit(consumer, "result", {
        entity_id = message.entity_id,
        request_id = message.request_id,
        operation = "data",
        status = "data",
        page = { index = index, count = #pages, chunk = chunk },
      })
    end
  end
  local function failed(failure)
    if current() then
      reply(readFailure(failure))
    end
  end
  if read.fetch then
    return read.fetch(context):next(deliver, failed)
  end
  if read.keep then
    return self:_readFolder(consumer, read, context, deliver, reply)
  end
  self:_dataCall(consumer, read.rpc):next(function(result)
    if current() then
      deliver(read.result(result, context))
    end
  end, failed)
end

-- A page of a browsed folder: from the kept folder, or from one Home Assistant
-- read that every child asking for the same folder meanwhile shares.
function Hub:_readFolder(consumer, read, context, deliver, reply)
  local kept = not read.fresh and self.folders.get(read.key)
  if kept then
    return deliver(read.slice(kept, context))
  end
  local function answer(folder, failure)
    if self.consumers[consumer.device] ~= consumer then
      return
    end
    if folder then
      deliver(read.slice(folder, context))
    else
      reply(failure)
    end
  end
  local waiting = self.browsing[read.key]
  if waiting then
    waiting[#waiting + 1] = answer
    return
  end
  waiting = { answer }
  self.browsing[read.key] = waiting
  -- The read is shared, so it belongs to no one child: its own timeout or a
  -- disconnect always settles it, even when the child that asked restarts.
  self:_request(read.rpc, function(ok, result)
    self.browsing[read.key] = nil
    local folder = ok and read.keep(result) or nil
    if folder then
      self.folders.put(read.key, folder)
    end
    local failure = not ok and readFailure(result) or "invalid_response"
    for _, each in ipairs(waiting) do
      each(folder, failure)
    end
  end, nil, DATA_READ_MS, "data.read")
end

-- How the Coordinator runs each operation once protocol-operations accepts it.
-- A data read must also name a read this Coordinator runs.
local RUN = {
  catalog = Hub._browseCatalog,
  resolve = Hub._watchedRequest,
  verify_target = Hub._watchedRequest,
  read_load = Hub._watchedRequest,
  data = Hub._readData,
  service = Hub._callService,
  indicator = Hub._callService,
  prepare = Hub._callService,
}

function Hub:_operation(consumer, message)
  if message.operation == "install_apps" then
    return self:_installApps(consumer, message)
  end
  local operation, entity = message.operation, message.entity_id
  local run = RUN[operation]
  if
    not run
    or not freshRequest(consumer, message)
    or (not protocol.setup(operation) and not consumer.entities[entity])
  then
    return false
  end
  local function reply(status, prepared, catalog, resolved, loadState)
    self:_emit(consumer, "result", {
      entity_id = message.entity_id,
      request_id = message.request_id,
      operation = message.operation,
      status = status,
      prepared = prepared,
      catalog = catalog,
      resolved = resolved,
      load_state = loadState,
    })
  end
  local checked = protocol.check(operation, entity, message.arguments)
  if checked and operation == "data" then
    checked = dataReads.build(entity, message.arguments)
  end
  if not checked then
    -- A read the Coordinator does not run is refused at once, not left to time out.
    if operation == "data" then
      reply("invalid_request")
      return true
    end
    return false
  end
  consumer.lastRequest = message.request_id
  local active = 0
  for _ in pairs(consumer.requests) do
    active = active + 1
  end
  if active >= 32 then
    reply("busy")
  elseif not self.online then
    reply("disconnected")
  else
    run(self, consumer, message, reply, checked)
  end
  return true
end

function Hub:_acknowledge(consumer, arguments)
  local data = operations.acknowledgment(arguments)
  if not self.online or not data or not consumer.entities[data.entity_id] then
    return false
  end
  local entry = self.entities[data.entity_id]
  local attrs = entry and entry.ready and entry.state and entry.state.attributes
  if
    not attrs
    or attrs.bridge_acknowledgment_version ~= 2
    or attrs.bridge_session_id ~= data.bridge_session_id
    or attrs.gesture_session_id ~= data.bridge_session_id
    or type(attrs.gesture_sequence) ~= "number"
    or attrs.gesture_sequence < data.gesture_sequence
  then
    return false
  end
  consumer.acknowledged = consumer.acknowledged or {}
  local prior = consumer.acknowledged[data.entity_id]
  if prior and prior.session == data.bridge_session_id and data.gesture_sequence <= prior.sequence then
    return false
  end
  consumer.acknowledged[data.entity_id] = { session = data.bridge_session_id, sequence = data.gesture_sequence }
  data.receiver = "control4:" .. consumer.device
  self.serial = self.serial + 1
  local ok, sent = pcall(self.connection.send, self.connection, {
    id = self.serial,
    type = "call_service",
    domain = "ha_gesture_bridge",
    service = "acknowledge",
    service_data = data,
  })
  return ok and sent == true
end

-- A selected consumer's binding was verified when it selected and is pruned
-- when it changes; only another device's message needs a Director read.
function Hub:receive(message)
  if self.destroyed or not codec.isObject(message) or message.version ~= ids.api then
    return false
  end
  -- Director runs binding callbacks before its own bindings change, so a known
  -- consumer is checked cheaply on every message and released once unbound.
  local known = self.consumers[message.consumer]
  if known and not contract.stillBound(known.device, known.input, C4:GetDeviceID()) then
    self:_release(known)
    return false
  elseif not known and not self:_owns(message.consumer) then
    return false
  end
  if not integer(message.session) or not integer(message.selection) then
    return false
  end
  local existing = self.consumers[message.consumer]
  if message.op == "release" then
    if existing and existing.session == message.session and existing.selection == message.selection then
      self:_release(existing)
    end
    return true
  end
  if message.op == "commission_claim" or message.op == "commission_ack" then
    if not existing or existing.session ~= message.session or existing.selection ~= message.selection then
      return false
    end
    return self.transfer:receive(existing, message)
  end
  if message.op == "refresh_selected" then
    if
      not self.online
      or not existing
      or existing.session ~= message.session
      or existing.selection ~= message.selection
    then
      return false
    end
    for entity in pairs(existing.entities) do
      local entry = self.entities[entity]
      if entry and entry.members[existing.device] then
        entry.readFailures = 0
        if entry.ready then
          self:_read(entry)
        elseif not entry.subscription then
          entry.subFailures = 0
          self:_start(entry)
        end
      end
    end
    return true
  end
  if message.op == "acknowledge" then
    if not existing or existing.session ~= message.session or existing.selection ~= message.selection then
      return false
    end
    return self:_acknowledge(existing, message.arguments)
  end
  if message.op == "request" then
    if not existing or existing.session ~= message.session or existing.selection ~= message.selection then
      return false
    end
    return self:_operation(existing, message)
  end
  if message.op ~= "select" then
    return false
  end
  local wanted = contract.entities(message.entities)
  local family = contract.family(message.family) and message.family or nil
  if not wanted then
    return false
  end
  if existing and existing.session == message.session and existing.selection == message.selection then
    if existing.family ~= family then
      return false
    end
    -- The consumer can retry a lost reply. Keep leases, pending requests
    -- and subscriptions intact, and send current evidence only to that peer.
    for entity in pairs(wanted) do
      if not existing.entities[entity] then
        return false
      end
    end
    for entity in pairs(existing.entities) do
      if not wanted[entity] then
        return false
      end
    end
    self:_emit(existing, "selected", codec.object({}))
    for entity in pairs(existing.entities) do
      local entry = self.entities[entity]
      if entry then
        if entry.state then
          self:_emit(existing, "snapshot", entry.state)
        end
        self:_readiness(entry, existing)
      end
    end
    return true
  end
  local lease = self.leases[message.consumer]
  if
    lease
    and (message.session < lease.session or (message.session == lease.session and message.selection <= lease.selection))
  then
    -- Retain the watermark after release as well. An older lifetime or delayed
    -- registration cannot resurrect retired ownership.
    return false
  end
  -- Diff memberships before releasing the prior generation, retaining shared
  -- resources for endpoints which stay selected on this consumer.
  if existing then
    self:_retireRequests(existing)
  end
  local consumer = {
    device = message.consumer,
    input = contract.consumerInput(message.consumer),
    session = message.session,
    selection = message.selection,
    entities = wanted,
    family = family,
    requests = {},
  }
  self.leases[consumer.device] = { session = consumer.session, selection = consumer.selection }
  self.consumers[consumer.device] = consumer
  self:_emit(consumer, "selected", codec.object({}))
  for entity in pairs(wanted) do
    local entry = self.entities[entity]
    if not entry then
      entry = { entity = entity, members = {}, revision = 0 }
      self.entities[entity] = entry
    end
    -- A committed selection is an explicit recovery action; ordinary healthy
    -- reports never restart reads or refresh these budgets.
    if not entry.ready and not entry.subscription then
      entry.subFailures, entry.readFailures = 0, 0
    end
    entry.members[consumer.device] = true
    self:_start(entry)
    if entry.ready and not entry.state and not entry.reading then
      entry.readFailures = 0
      self:_read(entry)
    end
    if entry.state then
      self:_emit(consumer, "snapshot", entry.state)
    end
    self:_readiness(entry)
  end
  if existing then
    for entity in pairs(existing.entities) do
      if not wanted[entity] then
        local entry = self.entities[entity]
        entry.members[consumer.device] = nil
        if next(entry.members) == nil and not entry.legacy then
          self:_stop(entry)
        end
      end
    end
  end
  self.transfer:offer(consumer)
  return true
end

function Hub:_publishState(entry, state, snapshot)
  if contract.state(state, entry.entity) then
    local previous = entry.state
    local kind = previous and not snapshot and "state" or "snapshot"
    entry.revision = entry.revision + 1
    entry.state = state
    entry.readFailures = 0
    pcall(CancelTimer, self.prefix .. "read." .. entry.entity)
    self:_members(entry, kind, state, entry.legacy)
    if snapshot or not previous or available(previous) ~= available(state) then
      self:_readiness(entry)
    end
    if not available(state) and self.switchServices[entry.entity] then
      finishWaitingSwitches(self.switchServices[entry.entity], "unavailable")
    end
  elseif state == codec.null then
    entry.revision, entry.state = entry.revision + 1, nil
    self.artwork:forget(entry.entity)
    pcall(CancelTimer, self.prefix .. "read." .. entry.entity)
    self:_members(entry, "failure", { entity_id = entry.entity, boundary = "entity", kind = "removed" })
    self:_readiness(entry)
    if self.switchServices[entry.entity] then
      finishWaitingSwitches(self.switchServices[entry.entity], "unavailable")
    end
  end
end

function Hub:_message(message, bytes)
  if self.destroyed or not self.online or not codec.isObject(message) then
    return
  end
  if message.type == "result" then
    local callback = self.pending[message.id]
    if callback then
      self.pending[message.id] = nil
      pcall(CancelTimer, self.prefix .. message.id)
    elseif message.success ~= false or not self.filtered.groups[message.id] then
      return
    end
    local code = codec.isObject(message.error) and message.error.code
    local reason = codec.isObject(message.error) and message.error.translation_key
    local kind = (code == "unauthorized" or code == "not_allowed") and "permission_denied"
      or code == "not_found" and "not_found"
      or self.filtered.groups[message.id] and code == "unknown_command" and "unsupported"
      or codeRefusals[reason] and "invalid_code"
      or "rejected"
    if callback then
      local said = codec.isObject(message.error) and message.error.message
      callback(
        message.success == true,
        message.success == true and message.result
          or { kind = kind, code = code, message = type(said) == "string" and said:sub(1, 300) or nil }
      )
    else
      self.filtered:reject(message.id, kind)
    end
  elseif message.type == "event" then
    if self.firstEvents[message.id] then
      return self.firstEvents[message.id](true, message.event)
    end
    if message.id == self.credentialSubscription then
      return self:_credentialUsed(message.event)
    end
    if self.filtered:event(message.id, message.event, bytes) then
      return
    end
    for _, entry in pairs(self.entities) do
      if entry.subscription == message.id and entry.ready then
        local state = type(message.event) == "table"
          and type(message.event.variables) == "table"
          and type(message.event.variables.trigger) == "table"
          and message.event.variables.trigger.to_state
        self:_publishState(entry, state)
        break
      end
    end
  end
end

function Hub:_transport(online)
  if not online then
    self.transfer:cancel()
    self.artwork:clear()
    self.folders.clear()
  end
  if self.destroyed or self.online == online then
    return
  end
  self.online = online
  self.epoch = self.epoch + 1
  self.filtered:reset()
  self.snapshotQueue:clear()
  self.snapshotQueue = SnapshotQueue.new()
  local switches = self.switchServices
  self.switchServices = {}
  for _, lane in pairs(switches) do
    finishWaitingSwitches(lane, "disconnected")
  end
  self.catalog:invalidate()
  for _, catalog in pairs(self.scopedCatalogs) do
    catalog:invalidate()
  end
  local pending = self.pending
  self.pending = {}
  for id, callback in pairs(pending) do
    pcall(CancelTimer, self.prefix .. id)
    callback(false, { kind = "disconnected" })
  end
  for _, settle in pairs(self.firstEvents) do
    settle(false, { kind = "disconnected" })
  end
  self.credentialSubscription = nil
  for _, entry in pairs(self.entities) do
    pcall(CancelTimer, self.prefix .. "read." .. entry.entity)
    pcall(CancelTimer, self.prefix .. "subscribe." .. entry.entity)
    entry.subscription, entry.ready, entry.reading, entry.state = nil, false, false, nil
    if online then
      self:_start(entry)
    end
    self:_readiness(entry)
  end
end

-- The explicit Composer action lists selected entity IDs. Normal connection
-- diagnostics below carry counts only and never query other devices.
function Hub:linkedEntityIds(linked)
  for entity, entry in pairs(self.entities) do
    for device in pairs(entry.members) do
      if self:_owns(device) then
        linked[entity] = true
        break
      end
    end
  end
  local names = {}
  for name in pairs(linked) do
    names[#names + 1] = name
  end
  table.sort(names)
  return names
end

function Hub:diagnostics()
  local snapshot = self.catalog.snapshot
  local subscriptions, states, failedReads, failedSubscriptions = 0, 0, 0, 0
  for _, entry in pairs(self.entities) do
    subscriptions = subscriptions + (entry.subscription and 1 or 0)
    states = states + (entry.state and 1 or 0)
    failedReads = failedReads + (entry.readFailures or 0)
    failedSubscriptions = failedSubscriptions + (entry.subFailures or 0)
  end
  subscriptions = subscriptions + GetTableSize(self.filtered.groups)
  return {
    connection = self.connection.state,
    linked_drivers = GetTableSize(self.consumers),
    selected_entities = GetTableSize(self.entities),
    pending_requests = GetTableSize(self.pending),
    active_subscriptions = subscriptions,
    available_snapshots = states,
    current_read_failures = failedReads,
    current_subscription_failures = failedSubscriptions,
    cached_devices = snapshot and #snapshot.rows or 0,
    catalog_refresh_pending = self.catalog.pending ~= nil,
  }
end

function Hub:retry()
  if self.destroyed then
    return
  end
  for _, entry in pairs(self.entities) do
    entry.subFailures, entry.readFailures = 0, 0
    if entry.filteredDenied then
      entry.filteredDenied, entry.exactFallback = nil, nil
    end
    if self.online then
      self:_start(entry)
      if entry.ready and (not entry.state or (entry.legacy and not entry.legacyInitialized)) then
        self:_read(entry)
      end
    end
  end
end

function Hub:prune(outputs)
  outputs = outputs or {}
  for _, consumer in pairs(self.consumers) do
    if not self:_owns(consumer.device, outputs) then
      self:_release(consumer)
      -- Releasing a subscription can call into the transport.
      for provider in pairs(outputs) do
        outputs[provider] = nil
      end
    end
  end
end

function Hub:resetConsumer(device, outputs)
  if not self.destroyed and self:_owns(device, outputs) then
    pcall(self.emit, device, {
      version = ids.api,
      coordinator = C4:GetDeviceID(),
      boot = self.boot,
      epoch = self.epoch,
      kind = "reset",
    })
  end
end

function Hub:announce(missingOnly, outputs, skip)
  if self.destroyed then
    return
  end
  outputs = outputs or {}
  local binding = contract.coordinatorOutput(C4:GetDeviceID(), outputs)
  for _, peer in pairs(binding and binding.boundconsumers or {}) do
    local device = tonumber(peer.deviceid)
    if device ~= skip and (not missingOnly or not self.consumers[device]) then
      self:resetConsumer(device, outputs)
    end
  end
end

-- Director updates its binding cache only after its binding callback returns,
-- so a device it reports unbound is released here and left out of the reset
-- that would otherwise invite it back.
function Hub:reconcileBindings(unbound)
  local consumer = unbound and self.consumers[unbound]
  if consumer and not self.destroyed then
    self:_release(consumer)
  end
  local outputs = {}
  self:prune(outputs)
  self:announce(false, outputs, unbound)
end

function Hub:destroy()
  if self.destroyed then
    return
  end
  if self.switchUpgrade then
    self.switchUpgrade:destroy()
  end
  if self.commissioning then
    self.commissioning:destroy()
  end
  self:_transport(false)
  self.destroyed = true
  self.artwork:destroy()
  self.images:destroy()
  for _, entry in pairs(self.entities) do
    pcall(CancelTimer, self.prefix .. "read." .. entry.entity)
    pcall(CancelTimer, self.prefix .. "subscribe." .. entry.entity)
  end
  for id in pairs(self.pending) do
    pcall(CancelTimer, self.prefix .. id)
  end
  self.pending, self.entities, self.consumers, self.leases = {}, {}, {}, {}
  self.connection.discardMessage = nil
  self.connection:destroy()
end

return Hub
