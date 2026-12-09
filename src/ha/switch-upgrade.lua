-- One explicitly confirmed operation, shared by every switch in its review.
local assess = require("ha.migration-assessment")
local MODE = require("ha.setup-page").MODE
local codec = require("ha.codec")
local companions = require("ha.selected-companions")
local contract = require("ha.contract")
local deferred = require("deferred")
local families = require("ha.endpoint-families")
local ids = require("ha.identities")
local legacyProfile = require("ha.legacy-driver-profile")
local installed = require("ha.installed-suite")
local lighting = require("ha.migration-lighting")
local log = require("lib.logging")
local migrationSelection = require("ha.migration-selection")
local page = require("lib.ui.page")
local persist = require("lib.persist")
local project = require("ha.commissioning-project")
require("lib.bindings")

local Upgrade = {}
Upgrade.__index = Upgrade
local legacyMigration = require("ha.legacy-migration")
local shared = require("ha.upgrade-shared")
local blankStage = shared.blankStage
local hasProgrammingWork = shared.hasProgrammingWork
local loadRetryMessages = shared.loadRetryMessages
local movedScenesNeedRecheck = shared.movedScenesNeedRecheck
local sameOriginal = shared.sameOriginal
local sceneRecoveryMessage = shared.sceneRecoveryMessage
local recover = shared.recover
local traceLegacy = shared.traceLegacy
local states = require("ha.migration-states")
local PHASE = states.phase
local approvedSceneMoves = shared.approvedSceneMoves
local KEY, LIMIT = "HA.SwitchUpgrade.v1", 16
local PROJECT_CHANGED = "The project changed. Review the drivers again before starting."
local SCENE_REMOVAL_KEY = "HA.SwitchUpgrade.SceneRemoval.v1."
local movedScenesVerified =
  "The lighting scenes already use the new driver. Choose Continue migration to finish moving control."
local metrics = require("ha.performance").shared
-- The migration flow (ha.legacy-migration), attached when it loads.
local legacyFlow
local function flowFor()
  return assert(legacyFlow, "the migration flow is not attached")
end
local function flowOf()
  return flowFor()
end

local function checkpoint(batch)
  persist:set(KEY, codec.encode(batch), true)
end

local function savedBatch()
  local raw = persist:get(KEY, nil, true)
  if raw ~= nil then
    local saved = codec.storedObject(raw)
    assert(saved and type(saved.records) == "table", "Unreadable Switch migration checkpoint")
    return saved
  end
end

local function canStartSceneRemoval(record)
  return record.phase == PHASE.prepared
    or record.phase == PHASE.review
    or record.phase == PHASE.attention
    or record.phase == PHASE.cutover and record.movingScenes == true
end

local function sceneRemovalIntent(batch, record)
  return {
    token = batch.token,
    revision = batch.revision,
    source = record.source.id,
    destination = record.destination,
    attempt = record.sceneRemovalAttempt,
  }
end

local function sceneAttemptIssue(expected, saved)
  if saved == expected then
    return nil
  elseif saved == nil then
    return "saved scene attempt missing"
  elseif not contract.integer(saved) or not contract.integer(expected) then
    return "saved scene attempt invalid"
  elseif saved < expected then
    return "saved scene attempt older than the active attempt"
  end
  return "saved scene attempt newer than the active attempt"
end

local function readDurableObject(key)
  -- The template cache acknowledges writes before Director has stored them.
  local ok, raw = pcall(C4.PersistGetValue, C4, key, true)
  if not ok then
    return nil, false, "storage read failed"
  end
  if raw == nil or raw == "" then
    return nil, true
  end
  local stored = codec.storedObject(raw)
  return stored, stored ~= nil, not stored and "stored value is invalid" or nil
end

-- A durable write is read back every READBACK_INTERVAL_MS, up to READBACK_CHECKS
-- times, before the step that depends on it goes ahead.
local READBACK_CHECKS, READBACK_INTERVAL_MS = 17, 125

-- Calls check(attempt) until it returns true. A second return of false stops
-- the checks early. giveUp(attempt, timerUnavailable) runs when they stop.
local function pollReadback(check, giveUp)
  local function run(attempt)
    local done, retry = check(attempt)
    if done then
      return
    end
    if retry ~= false and attempt < READBACK_CHECKS then
      local scheduled, timer = pcall(C4.SetTimer, C4, READBACK_INTERVAL_MS, function()
        run(attempt + 1)
      end)
      if scheduled and timer then
        return
      end
      return giveUp(attempt, true)
    end
    giveUp(attempt, false)
  end
  run(1)
end

local function restorableBatch()
  local batch = savedBatch()
  for index, record in ipairs(batch and batch.records or {}) do
    if
      canStartSceneRemoval(record)
      and not record.sceneMoveVerified
      and record.source.family == "light"
      and record.destination
    then
      local stored, readable = readDurableObject(SCENE_REMOVAL_KEY .. index)
      if not readable or stored and codec.encode(stored) == codec.encode(sceneRemovalIntent(batch, record)) then
        record.phase = PHASE.scene_transfer
      end
    end
  end
  return batch
end

local function needsReleaseRecheck(record)
  return flowOf(record).needsReleaseRecheck(record)
end

-- A recovery whose moved scenes a check on the same release can reopen.
local function canRecheckSaved(record, revision, savedRevision)
  return revision ~= nil and revision == savedRevision and needsReleaseRecheck(record)
end

local function recoveryRequired(batch, revision)
  for _, record in ipairs(batch and batch.records or {}) do
    if record.phase == PHASE.recovery and not canRecheckSaved(record, revision, batch.revision) then
      return record.message
    elseif record.phase == PHASE.scene_transfer then
      return sceneRecoveryMessage
    end
  end
end

local function hasMovedSceneRecovery(batch)
  for _, record in ipairs(batch.records) do
    if record.phase == PHASE.recovery and movedScenesNeedRecheck(record) then
      return true
    end
  end
  return false
end

-- The Programming steps a row lists: each event script to copy, and each
-- action from elsewhere to point at the new driver.
local function worklist(programs, original)
  local details = {}
  for _, reference in ipairs(programs.attached) do
    local item = assess.programReference(reference, original)
    if reference.timerScript then
      item.moveTimer = true
      item.instruction = "Move the Timer Agent action to the same event on the replacement, using the same timer."
    elseif item.target then
      item.instruction = shared.copyScriptStep(item.moveTo, "the new driver", "the old driver")
    else
      item.instruction = "Recreate this event’s programming on the new driver and verify it in Composer."
        .. " Then remove the actions from this event on the old driver."
    end
    details[#details + 1] = item
  end
  for _, reference in ipairs(programs.incoming) do
    local item = assess.programReference(reference)
    local mapped = 0
    for _, action in ipairs(flowFor().programActions) do
      local name = action[1]
      local count = ((reference.commands or {})[name] or 0)
        + (action[2] ~= name and (reference.commands or {})[action[2]] or 0)
      mapped = mapped + count
      if count > 0 then
        details[#details + 1] = {
          location = item.location,
          event = item.event,
          eventId = item.eventId,
          action = name,
          count = count,
          instruction = count == 1 and ("Change the " .. name .. " action to use the new driver.")
            or ("Change all %d %s actions to use the new driver."):format(count, name),
        }
      end
    end
    if mapped == 0 or (reference.actionCount or 0) > mapped then
      item.instruction = "Review the actions that reference the old driver and verify their replacements in Composer."
      details[#details + 1] = item
    end
  end
  return details
end

-- A record's row. context is shared by the rows of one reply, so what every
-- row reads from the project is read once.
local function view(record, preview, context)
  local s = record.source
  local reviewed = preview and record.reviewedLoad
  local row = {
    id = s.id,
    name = s.name,
    noun = families.noun(s.family),
    verb = families.verb(s.family),
    test = families.test(s.family),
    room = s.room,
    device = record.deviceName,
    state = record.phase == PHASE.upgraded and not record.namesVerified and PHASE.naming or record.phase,
    message = record.message,
    replacement = record.name,
    hadProgramming = hasProgrammingWork(s.programs),
    connectionsVerified = s.bindingsVerified == true or s.interfaces == true,
    reviewedLoad = reviewed
        and { entity = reviewed.load, name = reviewed.name, area = reviewed.area, previous = reviewed.previous }
      or nil,
    tested = record.tested == true or nil,
    referencesReviewed = record.referencesReviewed == true or nil,
  }
  flowOf(record).viewDetails(row, record, preview, context or {})
  if record.namesVerified then
    row.replacement, row.oldDriver = s.name, record.retiredName
  elseif record.phase == PHASE.ready then
    row.replacement = nil
    row.finalName = s.name
  end
  if record.phase == PHASE.review then
    local proxy = record.destination and tonumber((C4:GetProxyDevicesById(record.destination)))
    local name = proxy and C4:GetDeviceDisplayName(proxy)
    if type(name) == "string" and name:match("%S") then
      row.replacement = name
    end
  end
  if preview or record.phase == PHASE.review then
    local programs = s.programs
    local details = worklist(programs, s)
    flowOf(record).referenceDetails(record, details)
    row.details = details
    if #details > 0 then
      row.programming = "found"
    elseif not programs.readable or programs.truncated then
      row.programming = "check"
    else
      row.programming = "none"
    end
  end
  return row
end

function Upgrade.new(hub, notify)
  return setmetatable({
    hub = hub,
    notify = notify,
    coordinator = tonumber(C4:GetDeviceID()),
    batch = restorableBatch(),
    serial = 0,
  }, Upgrade)
end

-- Bind testing to the batch and exact driver pairs behind the displayed rows.
local function removalScope(batch)
  local pairs = { batch.token }
  for _, record in ipairs(batch.records) do
    if record.namesVerified then
      pairs[#pairs + 1] = record.source.id .. ":" .. (record.destination or 0)
    end
  end
  return table.concat(pairs, "|")
end

function Upgrade:state()
  local rows = {}
  local batch = self.batch
  local records = batch and batch.records or {}
  local function waitingForSceneReview(record)
    return record.phase == PHASE.review and record.lightingReview and record.sceneAttempted
  end
  local needsNames, canReviewRemoval, interrupted = false, false, false
  local waitingForScenes, waitingForRelease = false, false
  for _, record in ipairs(records) do
    waitingForScenes = waitingForScenes or waitingForSceneReview(record)
    waitingForRelease = waitingForRelease or needsReleaseRecheck(record)
    interrupted = interrupted or record.phase == PHASE.cutover
    if record.phase == PHASE.upgraded or record.phase == PHASE.naming then
      needsNames = needsNames or not record.namesVerified
      canReviewRemoval = canReviewRemoval or record.namesVerified == true
    end
  end
  local revision = not self.running
    and (interrupted or waitingForScenes or waitingForRelease)
    and installed.upgradeRevision(self.coordinator)
  local context = {}
  for _, record in ipairs(records) do
    local row = view(record, nil, context)
    if not self.running and record.phase == PHASE.scene_transfer then
      row.state, row.message = PHASE.recovery, sceneRecoveryMessage
    elseif canRecheckSaved(record, revision, batch.revision) then
      row.state, row.message = "release_recheck", nil
    elseif revision and revision > batch.revision and waitingForSceneReview(record) then
      row.lightingReview = nil
      row.message = "The drivers were updated. Choose Continue migration to recheck the saved scenes."
    end
    shared.resultSteps(row)
    rows[#rows + 1] = row
  end
  return {
    rows = rows,
    running = self.running == true,
    progress = self.running and self.progress or nil,
    saved = batch ~= nil,
    token = batch and batch.token or nil,
    needsNames = needsNames,
    canReviewRemoval = canReviewRemoval,
    removalScope = canReviewRemoval and removalScope(batch) or nil,
    interruptedCutover = interrupted and revision and revision > batch.revision or nil,
  }
end

function Upgrade:showProgress(message)
  if self.running and not self.closed and self.progress ~= message then
    self.progress = message
    self.notify(self:state())
  end
end

function Upgrade:save()
  local saved = savedBatch()
  if saved and saved.token == self.batch.token then
    local receipts = {}
    for _, row in ipairs(saved.records) do
      if row.addReceipt and (row.phase == PHASE.prepared or row.phase == PHASE.pending) then
        receipts[row.source.id] = row
      end
    end
    for _, row in ipairs(self.batch.records) do
      local receipt = receipts[row.source.id]
      if row.phase == PHASE.adding and receipt and receipt.name == row.name then
        row.destination, row.phase, row.addReceipt = receipt.destination, receipt.phase, true
      end
    end
  end
  checkpoint(self.batch)
  self.notify(self:state())
end

function Upgrade:traceSavedRecovery()
  for _, record in ipairs(self.batch and self.batch.records or {}) do
    if record.phase == PHASE.recovery and record.cutoverStep then
      traceLegacy("saved cutover failure: %s", record.cutoverStep)
    end
  end
end

function Upgrade:checkpointSceneRemoval(record)
  local receipt = deferred.new()
  local index
  for position, row in ipairs(self.batch.records) do
    if row == record then
      index = position
      break
    end
  end
  local key = SCENE_REMOVAL_KEY .. assert(index)
  local expected = sceneRemovalIntent(self.batch, record)
  local intent = codec.encode(expected)
  local lightingProof = codec.encode(record.source.lighting)
  local normalizedProof = lighting.checkpointProof(record.source.lighting)
  local reportedNormalization
  local function savedPlanIssue()
    local saved, _, readIssue = readDurableObject(KEY)
    if not saved then
      return readIssue and "saved migration " .. readIssue or "saved migration missing"
    end
    local prior = type(saved.records) == "table" and saved.records[index]
    if type(prior) ~= "table" or type(prior.source) ~= "table" then
      return "saved driver record missing"
    elseif saved.token ~= expected.token or saved.revision ~= expected.revision then
      return "saved migration batch differs"
    elseif
      prior.gateway ~= record.gateway
      or prior.source.id ~= expected.source
      or prior.destination ~= expected.destination
    then
      return "saved scene driver identity differs"
    elseif codec.encode(prior.source.lighting) ~= lightingProof then
      if not normalizedProof or lighting.checkpointProof(prior.source.lighting) ~= normalizedProof then
        return "saved scene settings differ"
      elseif not reportedNormalization then
        pcall(log.trace, log, "Saved scene checkpoint matches after normalizing empty maps")
        reportedNormalization = true
      end
    end
    local attemptIssue = sceneAttemptIssue(expected.attempt, prior.sceneRemovalAttempt)
    if attemptIssue then
      return attemptIssue
    elseif not canStartSceneRemoval(prior) or prior.sceneMoveVerified then
      return "saved migration phase does not permit scene removal"
    end
  end
  local wroteIntent, previousStatus, checkpointStatus = false, nil, nil
  record.phase = PHASE.scene_transfer
  pollReadback(function(attempt)
    checkpointStatus = "operation closed"
    if not self.closed then
      local planIssue = savedPlanIssue()
      if not wroteIntent and not planIssue then
        -- Record the destructive boundary independently of the full batch. A restart
        -- sees the intent even when the last full save is still the prepared record.
        persist:set(key, intent, true)
        persist:flush(key)
        wroteIntent = true
      end
      checkpointStatus = planIssue or "saved removal intent missing"
      if wroteIntent then
        local stored, _, readIssue = readDurableObject(key)
        if not planIssue then
          if stored and codec.encode(stored) == intent then
            pcall(log.trace, log, "Scene migration removal checkpoint verified after %d checks", attempt)
            receipt:resolve()
            return true
          elseif readIssue then
            checkpointStatus = "removal intent " .. readIssue
          elseif stored then
            checkpointStatus = "saved removal intent differs"
          end
        end
      end
    end
    if checkpointStatus ~= previousStatus then
      pcall(log.trace, log, "Scene migration removal checkpoint check %d: %s", attempt, checkpointStatus)
      previousStatus = checkpointStatus
    end
    return false, not self.closed
  end, function(attempt, timerUnavailable)
    if timerUnavailable then
      checkpointStatus = checkpointStatus .. " (readback timer unavailable)"
    end
    pcall(
      log.trace,
      log,
      "Scene migration removal checkpoint unavailable after %d checks: %s",
      attempt,
      checkpointStatus
    )
    receipt:reject({ reason = "scene_checkpoint_unavailable" })
  end)
  return receipt, function()
    if wroteIntent then
      persist:delete(key)
    end
  end
end

function Upgrade:confirmCutover(record, active)
  local receipt = deferred.new()
  local issue
  pollReadback(function()
    if self.closed or not active() then
      receipt:resolve(false)
      return true
    end
    local batch, _, readIssue = readDurableObject(KEY)
    issue = readIssue and "saved migration " .. readIssue or "saved migration missing"
    if batch then
      issue = "saved migration batch differs"
    end
    if
      batch
      and batch.token == self.batch.token
      and batch.revision == self.batch.revision
      and type(batch.records) == "table"
    then
      issue = "saved driver record missing"
      for _, saved in ipairs(batch.records) do
        if type(saved) == "table" and type(saved.source) == "table" and saved.source.id == record.source.id then
          if saved.destination ~= record.destination or saved.gateway ~= record.gateway then
            issue = "saved cutover driver identity differs"
          else
            issue = sceneAttemptIssue(record.sceneRemovalAttempt, saved.sceneRemovalAttempt)
            if not issue then
              if saved.phase == PHASE.cutover and saved.movingScenes == record.movingScenes then
                receipt:resolve(true)
                return true
              end
              issue = "saved migration phase does not match cutover"
            end
          end
        end
      end
    end
    return false
  end, function(attempt)
    traceLegacy("gateway release stopped after %d checkpoint checks: %s", attempt, issue)
    receipt:resolve(false)
  end)
  return receipt
end

-- The record's original and the other old drivers its migration retired, as
-- Director IDs (strings): each keeps the migration open until it is removed.
local function oldDriverIds(record)
  local old = { tostring(record.source.id) }
  for _, retired in ipairs(flowOf(record).retiredDrivers(record)) do
    old[#old + 1] = tostring(retired)
  end
  return old
end

-- The phases before a migration moves any control from its original.
local untouched = {
  [PHASE.pending] = true,
  [PHASE.adding] = true,
  [PHASE.prepared] = true,
  [PHASE.review] = true,
  [PHASE.attention] = true,
}

-- Drops each record whose original was removed in Composer before its
-- migration moved anything, so it no longer holds the batch open. A record
-- that moved control still needs recovery. Leaves the batch as it is when
-- Director cannot list the originals.
function Upgrade:dropRemovedOriginals()
  local batch = self.batch
  if self.running or not batch then
    return
  end
  local function droppable(record)
    return untouched[record.phase] and not record.relayStarted
  end
  local wanted = {}
  for _, record in ipairs(batch.records) do
    if droppable(record) then
      wanted[#wanted + 1] = tostring(record.source.id)
    end
  end
  if #wanted == 0 then
    return
  end
  local devices = C4:GetDevices({ DeviceIds = table.concat(wanted, ",") })
  if type(devices) ~= "table" then
    return
  end
  local kept = {}
  for _, record in ipairs(batch.records) do
    local id = record.source.id
    if droppable(record) and not (devices[id] or devices[tostring(id)]) then
      traceLegacy("original %s was removed before its migration moved control; it leaves the batch", id)
    else
      kept[#kept + 1] = record
    end
  end
  if #kept == #batch.records then
    return
  end
  batch.records = kept
  if #kept == 0 then
    persist:delete(KEY)
    self.batch = nil
  else
    checkpoint(batch)
  end
end

function Upgrade:availability()
  if self.running then
    return { count = 0, pending = true }
  end
  self:dropRemovedOriginals()
  local records = self.batch and self.batch.records or {}
  local originals, sourceIds = {}, {}
  for _, record in ipairs(records) do
    if record.phase ~= PHASE.upgraded then
      return { count = 0, pending = true }
    end
    -- A retired driver counts while it exists; the original only as itself.
    for _, id in ipairs(oldDriverIds(record)) do
      originals[id] = id == tostring(record.source.id) and record.source.file or true
      sourceIds[#sourceIds + 1] = id
    end
  end
  -- Reopening a migration only needs to know whether a saved original still exists.
  -- Assess the whole project only when looking for other migrations.
  if #sourceIds > 0 then
    local devices = C4:GetDevices({ DeviceIds = table.concat(sourceIds, ",") })
    if type(devices) == "table" then
      for key, device in pairs(devices) do
        local file = originals[tostring(key)]
        if file and type(device) == "table" and (file == true or device.driverFileName == file) then
          return { count = 0, pending = true }
        end
      end
    end
  end
  local count = 0
  for _, source in ipairs(assess.sources(nil, true)) do
    if originals[tostring(source.id)] then
      return { count = 0, pending = true }
    end
    if flowFor(source.origin).upgradeable(self, source) then
      count = count + 1
    end
  end
  return { count = count, pending = false }
end

function Upgrade:scanReadiness()
  if not self.hub.online then
    return nil, "home_assistant"
  end
  local revision = installed.upgradeRevision(self.coordinator)
  if not revision then
    return nil, "driver_versions"
  end
  return revision
end

function Upgrade:list(evidence, revision)
  local span = metrics:start("migration.assess")
  revision = revision or installed.upgradeRevision(self.coordinator)
  -- Snapshots read once for the whole list, when first needed.
  local scan = { evidence = evidence, revision = revision, reviewedSelections = {} }
  local rows, records = {}, {}
  self:listAdditional(scan, rows, records)
  local views, context = {}, {}
  for _, record in ipairs(rows) do
    views[#views + 1] = view(record, nil, context)
  end
  metrics:finish(span, "ok")
  return views, records, revision
end

function Upgrade:review(selected, evidence)
  if self.running or type(selected) ~= "table" or #selected < 1 or #selected > LIMIT then
    return { error = "Choose up to 16 drivers to review." }
  end
  self.preview = nil
  local _, records, revision = self:list(evidence)
  local chosen, rows, seen, context = {}, {}, {}, {}
  for _, id in ipairs(selected) do
    local record = contract.integer(id) and records[id]
    if not record or record.phase ~= PHASE.ready or seen[id] then
      return { error = "The selected drivers changed. Refresh the list and review them again." }
    end
    seen[id] = true
    chosen[#chosen + 1], rows[#rows + 1] = record, view(record, true, context)
  end
  self.serial = self.serial + 1
  local token = tostring(C4:GetTime()) .. "-" .. self.serial
  self.preview = { token = token, revision = revision, records = chosen }
  return { token = token, rows = rows }
end

-- The package file a record's replacement runs: a legacy fan's declares its
-- speed count.
local function replacementFile(record)
  local profile = legacyProfile.forSource(record.source)
  return families.packageFile(ids.packages[record.source.family], profile and profile.speeds)
end

local function preparedInRoom(record)
  local matches = {}
  for _, device in ipairs(project.inventory()) do
    if
      device.file == replacementFile(record)
      and device.room_id == record.source.room_id
      and type(device.name) == "string"
      and device.name:lower() == record.name:lower()
    then
      matches[#matches + 1] = device
    end
  end
  return matches
end

-- A replacement deleted in Composer before anything moved to it is forgotten,
-- so a retry adds a new one: a bad add is recovered by deleting it. Returns
-- whether it was forgotten.
function Upgrade:forgetDeletedReplacement(record)
  local id = record.destination
  if
    id
    and not record.relayStarted
    and (record.phase == PHASE.attention or record.phase == PHASE.prepared or record.phase == PHASE.pending)
    and not next(C4:GetDevices({ DeviceIds = tostring(id) }) or {})
    and (C4:GetDeviceData(id, "name") or "") == ""
  then
    flowOf(record).trace("replacement %s is no longer in the project; adding another", id)
    record.destination, record.addReceipt = nil, nil
    self:save()
    return true
  end
  return false
end

function Upgrade:destination(record)
  self:forgetDeletedReplacement(record)
  local id = record.destination
  if id then
    local ready = deferred.new()
    ready:resolve(id)
    return ready
  end
  if record.phase == PHASE.adding then
    local candidates = record.addNameWasFree and preparedInRoom(record) or {}
    local candidate = candidates[1]
    if #candidates == 1 and blankStage(record, candidate, self.coordinator) then
      record.destination, record.phase = candidate.id, PHASE.prepared
      self:save()
      return companions:afterAdd():next(function()
        return record.destination
      end)
    end
    local missing = deferred.new()
    missing:reject("Check the prepared driver in Composer before continuing.")
    return missing
  end
  local flow = flowOf(record)
  local original = assess.assess(record.source.id, { skipPrograms = true })
  if not sameOriginal(record, original) or not flow.originalLinked(self, record, original) then
    local changed = deferred.new()
    changed:reject("original_changed")
    return changed
  end
  record.addAttempt = (record.addAttempt or 0) + 1
  local suffix = " (new driver " .. self.batch.token .. "-" .. record.source.id .. "-" .. record.addAttempt .. ")"
  if flow.shortReplacementName(record) and record.addAttempt == 1 then
    local shortSuffix = " (new driver)"
    record.name = page.cut(record.source.name, 128 - #shortSuffix) .. shortSuffix
    if #preparedInRoom(record) == 0 then
      suffix = shortSuffix
    end
  end
  record.name = page.cut(record.source.name, 128 - #suffix) .. suffix
  assert(#preparedInRoom(record) == 0, "The replacement name is already used in this room.")
  record.addNameWasFree, record.addReceipt = true, nil
  -- Adding starts once the review is done, so its message no longer applies.
  record.phase, record.message = PHASE.adding, nil
  self:save()
  local token, name = self.batch.token, record.name
  local function remember(added)
    if added and not contract.integer(added.id) then
      return
    end
    local saved = self.closed and savedBatch() or self.batch
    if not saved or saved.token ~= token then
      return
    end
    -- A late receipt only records Director's result for this exact attempt.
    for _, prior in ipairs(saved.records) do
      if prior.source.id == record.source.id and prior.phase == PHASE.adding and prior.name == name then
        local destination, phase = added and added.id, added and PHASE.prepared or PHASE.pending
        prior.destination, prior.phase, prior.addReceipt = destination, phase, true
        checkpoint(saved)
        record.destination, record.phase, record.addReceipt = destination, phase, true
        return
      end
    end
  end
  return project
    .addNamed({
      file = replacementFile(record),
      room = record.source.room_id,
      name = record.name,
    }, remember)
    :next(function(added)
      remember(added)
      if not record.destination then
        error({ driverLoad = replacementFile(record) }, 0)
      end
      return companions:afterAdd():next(function()
        return record.destination
      end)
    end)
end

function Upgrade:rollback(record)
  return flowOf(record).rollback(self, record)
end

function Upgrade:restoreControl(record, stagedScenes)
  if record.phase == PHASE.cutover and record.movingScenes then
    local source = record.source
    local proxy, extraProxy = C4:GetProxyDevicesById(record.destination)
    local old = source.proxies[1] and source.proxies[1].id
    local plan = old and lighting.directScenePlan(source.lighting, old, approvedSceneMoves(record, self.batch.records))
    if plan and contract.integer(tonumber(proxy)) and not extraProxy then
      local intact, added = lighting.intactSceneStage(plan, tonumber(proxy))
      if intact then
        stagedScenes = added
      end
    end
    if stagedScenes == nil then
      recover(record, "scene_transfer")
      return false
    end
    record.movingScenes = nil
    record.sceneAttempted = stagedScenes and record.sceneAttempted or nil
  end
  local span = metrics:start("migration.restore")
  local ok, restored = pcall(self.rollback, self, record)
  metrics:finish(span, ok and restored and "ok" or "failed")
  if not ok or not restored then
    recover(record, "unverified_control")
    return false
  end
  flowOf(record).restored(self, record, stagedScenes)
  return true
end

function Upgrade:waitReady(record)
  local pending = deferred.new()
  local attempts = 0
  local probe = flowOf(record).readiness(self, record)
  local feedbackSpan = metrics:start("migration.feedback")
  local function finish(outcome)
    metrics:finish(probe.selectionSpan, outcome)
    metrics:finish(feedbackSpan, outcome)
    metrics:finish(probe.afterSelectionSpan, outcome)
  end
  local function reject(reason)
    probe.rejected(reason, attempts)
    finish(reason == "no_feedback" and "timeout" or reason == "retired" and "retired" or "rejected")
    pending:reject(reason)
  end
  local function check()
    local ok = pcall(function()
      local state = not self.closed and probe.state()
      if self.closed then
        reject("retired")
      elseif state == "project_changed" then
        reject("project_changed")
      elseif state then
        finish("ok")
        pending:resolve(true)
      elseif attempts >= 16 then
        reject("no_feedback")
      else
        attempts = attempts + 1
        local pollSpan = metrics:start("migration.feedback_poll_interval")
        local callback = check
        if pollSpan then
          callback = function()
            metrics:finish(pollSpan, self.closed and "retired" or "ok")
            check()
          end
        end
        if not SetTimer("HA.SwitchUpgrade.Readiness", 500, callback) then
          reject("readback_unavailable")
        end
      end
    end)
    if not ok then
      reject("readback_unavailable")
    end
  end
  check()
  return pending
end

function Upgrade:checkReplacement(record, requireReady, evidence, verifyAllScenes, verifiedProxy)
  return flowOf(record).checkReplacement(self, record, requireReady, evidence, verifyAllScenes, verifiedProxy)
end

function Upgrade:finishRecordNames(record, tested, evidence, verifiedProxy)
  return flowOf(record).finishNames(self, record, tested, evidence, verifiedProxy)
end

-- Names the drivers; a failure leaves the installer a next step.
function Upgrade:finishNaming(record, scope, verifiedProxy)
  local finished, reason = self:finishRecordNames(record, nil, scope, verifiedProxy)
  if not finished then
    record.message = reason
      or record.message
      or "Check the old and new driver names in Composer, then finish naming again."
    self:save()
  end
end

function Upgrade:finishCutover(record)
  record.phase, record.message = PHASE.naming, "The new driver is connected. Finish saving its name."
  self:save()
  self:finishNaming(record)
end

function Upgrade:finishNames(evidence)
  if self.running or not self.batch then
    return self:state()
  end
  local recovery = recoveryRequired(self.batch)
  if recovery then
    return { error = recovery }
  end
  for _, record in ipairs(self.batch.records) do
    if (record.phase == PHASE.upgraded or record.phase == PHASE.naming) and not record.namesVerified then
      local ok, finished, reason = pcall(self.finishRecordNames, self, record, nil, evidence)
      if not ok or not finished then
        record.message = reason or "Check the old and new driver names in Composer, then finish naming again."
      end
    end
  end
  self:save()
  RefreshNavs()
  return self:state()
end

function Upgrade:reviewRemoval(tested, referencesReviewed, evidence, scope)
  if self.running then
    return { error = "Confirm that you tested the new drivers and reviewed their programming." }
  end
  if not self.batch then
    -- No migration is saved, as once the last check found every old driver gone.
    return { error = "This migration is finished. Choose Refresh status." }
  end
  local recovery = recoveryRequired(self.batch)
  if recovery then
    return { error = recovery }
  end
  if scope ~= removalScope(self.batch) then
    return { error = "Choose Refresh status, then continue." }
  end
  self:dropRemovedOriginals()
  for _, record in ipairs(self.batch.records) do
    if
      record.namesVerified
      and ((not record.tested and tested ~= true) or (not record.referencesReviewed and referencesReviewed ~= true))
    then
      return {
        error = "Confirm testing and review scenes and programming before checking old drivers for removal.",
      }
    end
  end
  local changed = false
  for _, record in ipairs(self.batch.records) do
    if record.namesVerified and (not record.tested or not record.referencesReviewed) then
      record.tested, record.referencesReviewed, changed = true, true, true
    end
  end
  if changed then
    self:save()
  end
  local rows = {}
  for _, record in ipairs(self.batch.records) do
    if record.namesVerified then
      local source = record.source
      local row = { id = source.id, name = record.retiredName, room = source.room, state = PHASE.blocked }
      local rowsById = C4:GetDevices({ DeviceIds = tostring(source.id) })
      -- Once the installer has deleted the old driver, its replacement checks no longer decide anything.
      if type(rowsById) == "table" and not (rowsById[source.id] or rowsById[tostring(source.id)]) then
        row.state = "removed"
        row.message = "Removed from Control4."
      else
        local new, proxy, issue = self:checkReplacement(record, true, evidence, true)
        if not new then
          row.message = issue or "Keep this driver until its replacement and project details are verified."
        elseif C4:GetDeviceDisplayName(proxy) ~= source.name then
          row.message = "Rename the new driver back to “"
            .. tostring(source.name)
            .. "” in Composer, then choose Check removal."
        elseif type(rowsById) ~= "table" then
          row.message = "Keep this driver until its replacement and project details are verified."
        else
          row.state, row.message = flowOf(record).removalReview(self, record, source, assess.assess(source.id), new)
        end
      end
      flowOf(record).trace("old driver removal review: %s", row.state)
      rows[#rows + 1] = row
      for _, extra in ipairs(flowOf(record).removalRows(record)) do
        rows[#rows + 1] = extra
      end
    end
  end
  -- Once every driver is moved and every old driver is gone, the migration is
  -- done: it is cleared, so the page no longer offers its results.
  local done = #rows > 0
  for _, row in ipairs(rows) do
    done = done and row.state == "removed"
  end
  for _, record in ipairs(self.batch.records) do
    done = done and record.phase == PHASE.upgraded and record.namesVerified == true
  end
  if done then
    persist:delete(KEY)
    self.batch = nil
    pcall(log.trace, log, "Migration done: every old driver was removed")
  end
  return { rows = rows, done = done or nil }
end

function Upgrade:bindReplacement(device, room, input)
  local need = {
    binding = ids.coordinatorBinding,
    class = ids.coordinatorClass,
    consumer = input,
    room = room,
  }
  assert(
    companions:bindSelected(need, device, function()
      return contract.provider(device) == self.coordinator
    end, true),
    "Could not verify the replacement’s Home Assistant connection."
  )
end

local function checkOwnership(self, record, device, load, buttons, ownerInventory, evidence, reviewedSelections)
  local catalog, loadKeys, loadRegistry = self.hub.catalog
  if load then
    if catalog then
      local original = record.endpoint and record.endpoint.entity and record.source.entity
      loadKeys = catalog:endpointKeys({ load.entity_id, original })
      if not loadKeys then
        return false, nil, nil, "its Home Assistant device is not in the catalog"
      end
    else
      loadKeys = { [load.entity_id] = true }
    end
    loadRegistry = load.registry_id
    if catalog and not loadRegistry then
      local _, _, registry = catalog:loadDetails(load.entity_id, flowOf(record).hiddenLoads)
      loadRegistry = registry
    end
  end
  local unresolvedLegacy
  local peers = ownerInventory or project.inventory(true)
  if self.hub.installation and evidence then
    self.hub.installation:classify(peers, evidence)
  end
  for _, peer in ipairs(peers) do
    local provider = peer.legacy and peer.legacy_provider or peer.provider
    local sameCoordinator = not contract.integer(provider) or provider == self.coordinator
    if
      not peer.other_installation
      and peer.id ~= record.source.id
      and peer.id ~= device
      and provider ~= 0
      and peer.selected ~= ""
    then
      if not peer.selected then
        return false, peer, nil, "its selection cannot be read"
      elseif peer.legacy then
        -- The old bridge exposes its event, but its saved linked load is
        -- private to the driver and need not match current event metadata.
        -- A legacy Event driver's event is the whole of what it controls.
        local ownsLoad = peer.legacy_mode ~= "buttons" and peer.legacy_mode ~= "connected"
        for _, claimed in ipairs(project.claims(peer)) do
          local event = peer.family ~= "event" and claimed:match("^event%.")
          if buttons and claimed == buttons.gesture_entity_id then
            return false, peer, nil, "it uses the same buttons"
          elseif load and ownsLoad then
            if event then
              unresolvedLegacy = unresolvedLegacy or peer
            elseif loadKeys[claimed] then
              return false, peer, nil, "it uses the same Home Assistant device"
            end
          end
        end
      else
        local verified = reviewedSelections and reviewedSelections[peer.id]
        if verified == nil then
          local span = metrics:start("migration.ownership_read")
          verified = migrationSelection.read(peer.id)
          verified = (verified and verified.stable and verified.key == peer.selected) and verified or false
          metrics:finish(span, verified and "ok" or "rejected")
          if reviewedSelections then
            reviewedSelections[peer.id] = verified
          end
        end
        if not verified then
          return false, peer, nil, "its selection is not verified"
        end
        if load and verified.mode == MODE.device and verified.load then
          local comparable = loadRegistry and verified.registry
          if
            (comparable and loadRegistry == verified.registry)
            or ((sameCoordinator or not comparable) and loadKeys[verified.load])
          then
            return false, peer, nil, "it uses the same Home Assistant device"
          end
        end
        if buttons and verified.buttons then
          local comparable = buttons.device_id and buttons.control_id and verified.device and verified.control
          if
            (comparable and buttons.device_id == verified.device and buttons.control_id == verified.control)
            or ((sameCoordinator or not comparable) and verified.gesture == buttons.gesture_entity_id)
          then
            return false, peer, nil, "it uses the same buttons"
          end
        end
      end
    end
  end
  if unresolvedLegacy then
    return false, unresolvedLegacy, true, "it may use a Home Assistant event"
  end
  return true
end

function Upgrade:checkOwnership(record, device, load, buttons, ownerInventory, evidence, reviewedSelections)
  local span = metrics:start("migration.ownership")
  local owned, peer, unresolved, reason =
    checkOwnership(self, record, device, load, buttons, ownerInventory, evidence, reviewedSelections)
  metrics:finish(span, owned and "ok" or "rejected")
  if not owned then
    local refused = peer or {}
    flowOf(record).trace(
      "ownership of %s refused by driver %s (%s, selection %s): %s",
      load and load.entity_id or buttons and buttons.gesture_entity_id or "the target",
      tostring(refused.id),
      tostring(refused.file),
      tostring(refused.selected),
      reason or "unknown"
    )
  end
  return owned, peer, unresolved
end

-- Whether a run adds the record's replacement: it has none yet, nor awaits an
-- add's answer.
local function adds(record)
  return not record.destination and record.phase ~= PHASE.adding
end

-- Director adds only a driver its store has, and nothing installs a family's
-- package before the project's first device of it, so every replacement the
-- run adds is installed before any record starts. A record that already has
-- its replacement, or awaits an add's answer, keeps its own recovery. Resolves
-- the set of files the driver store still lacks.
function Upgrade:installDrivers(records)
  local needed, missing, seen = {}, {}, {}
  for _, record in ipairs(records) do
    local file = adds(record) and replacementFile(record)
    if file and not seen[file] then
      needed[#needed + 1], seen[file] = file, true
    end
  end
  if #needed == 0 then
    return resolve(missing)
  end
  self:showProgress("Installing the new drivers…")
  return project
    .stageFiles(needed)
    :next(nil, function(problem)
      log:warn("Migration could not install the new drivers: %s", tostring(problem))
      return needed
    end)
    :next(function(absent)
      for _, file in ipairs(absent) do
        missing[file] = true
      end
      return missing
    end)
end

-- Adds the record's new drivers, so a failed add moves nothing: its
-- replacement, then any drivers the flow adds beside it. Before anything is
-- added, the flow checks the project has what those need (checkDrivers);
-- waiting for the installer there is a review, not a failed stage. Resolves
-- the replacement device.
function Upgrade:stageRecord(record, missing)
  local file = adds(record) and replacementFile(record)
  if file and missing[file] then
    error({ missingDrivers = { file } }, 0)
  end
  local flow = flowOf(record)
  local needs = flow.checkDrivers(self, record)
  self:showProgress("Adding the new drivers…")
  local span = metrics:start("migration.stage")
  local staged
  return resolve()
    :next(function()
      return self:destination(record)
    end)
    :next(function(device)
      staged = device
      return flow.addDrivers(self, record, device, needs)
    end)
    :next(function()
      metrics:finish(span, "ok")
      return staged
    end, function(problem)
      metrics:finish(span, "failed")
      error(problem, 0)
    end)
end

-- Moves the original to its staged replacement.
function Upgrade:applyStaged(record, device)
  local span = metrics:start("migration.cutover")
  return resolve()
    :next(function()
      return self:applyAdditional(record, device)
    end)
    :next(function()
      local phase = record.phase
      local blocked = phase == PHASE.review or phase == PHASE.attention or phase == PHASE.recovery
      metrics:finish(span, phase == PHASE.upgraded and "ok" or blocked and "rejected" or "accepted")
      if not self.closed then
        flowOf(record).trace("run finished in phase %s", record.phase)
      end
    end, function(problem)
      metrics:finish(span, "failed")
      error(problem, 0)
    end)
end

local function lookFor(name)
  return "Look for “" .. name .. "” in this room in Composer, then return to Quick Setup to continue."
end

-- The phase and message of a record whose new drivers were not all added, so
-- nothing moved: a review step the installer takes in Composer, or what to
-- fix before Retry driver setup. nil for any other problem.
local function stagingProblem(problem)
  if type(problem) ~= "table" then
    return nil
  end
  local files = problem.missingDrivers
  if files then
    return PHASE.attention,
      "Quick Setup could not install "
        .. table.concat(files, " and ")
        .. ", so nothing changed and the old driver remains in place. Import "
        .. (#files > 1 and "them" or "it")
        .. " from the release in Composer, then choose Retry driver setup."
  elseif problem.driverLoad then
    return PHASE.attention,
      "Control4 could not load "
        .. problem.driverLoad
        .. ", so nothing changed and the old driver remains in place. Import it from the release in Composer, then choose Retry driver setup."
  elseif problem.lateAdd then
    return PHASE.attention, lookFor(problem.lateAdd)
  elseif problem.review then
    return PHASE.review, problem.review
  elseif problem.attention then
    return PHASE.attention, problem.attention
  end
end

-- The installer-facing text a failed step carried, such as an assert's
-- message, or nil for a code, a table or an empty message.
local function failureCause(problem)
  if type(problem) ~= "string" then
    return nil
  end
  -- error() puts where it was raised before the message.
  local text = problem:gsub("^[^%s:]+:%d+: ", "")
  return text:find("%s") and text:find("[%.%?]$") and text or nil
end

-- Records why a record stopped and what the installer does next.
function Upgrade:recordFailure(record, problem)
  if self.closed then
    return
  end
  local stagedPhase, staged = stagingProblem(problem)
  local loadRetry = type(problem) == "table" and loadRetryMessages[problem.migrationLoad]
  local cause = failureCause(problem)
  local step = record.cutoverStep and ": " .. record.cutoverStep or ""
  local detail = staged or cause
  if not detail and type(problem) == "table" then
    local encoded, text = pcall(codec.encode, problem)
    detail = encoded and text or nil
  end
  detail = detail or tostring(problem)
  traceLegacy("run failed in phase %s%s: %s", record.phase, step, detail)
  if record.phase == PHASE.cutover then
    local restored = self:restoreControl(record)
    traceLegacy("original gateway recovery: %s", restored and "verified" or "unverified")
  elseif staged then
    record.phase, record.message = stagedPhase, staged
  elseif record.phase == PHASE.scene_transfer then
    record.movingScenes = true
    recover(record, "scene_transfer")
  elseif record.phase == PHASE.naming then
    record.message = "Check the old and new driver names in Composer, then finish naming again."
  elseif record.phase == PHASE.adding then
    record.message = lookFor(record.name)
  elseif problem == "original_changed" then
    record.phase, record.message =
      PHASE.attention, "Check the original driver’s name, room and Home Assistant connection in Composer."
  elseif loadRetry then
    record.phase, record.message = PHASE.attention, loadRetry:format(families.noun(record.source.family))
  elseif cause then
    record.phase, record.message = PHASE.attention, cause .. " The old driver remains in place."
  else
    record.phase, record.message =
      PHASE.attention, "The old driver remains in place. Check the Home Assistant connection and new driver."
  end
  self:save()
end

-- The records a run continues: each one not finished, naming, left to the
-- installer or awaiting a target confirmation.
local function runnableRecords(batch)
  local runnable = {}
  for _, record in ipairs(batch.records) do
    if record.phase ~= PHASE.upgraded and record.phase ~= PHASE.naming then
      runnable[#runnable + 1] = record
    end
  end
  return runnable
end

function Upgrade:run()
  local recovery = recoveryRequired(self.batch)
  if recovery then
    return { error = recovery }
  end
  self.running = true
  self.progress = "Checking the project and Home Assistant connection…"
  if not pcall(self.save, self) then
    self.running, self.progress = false, nil
    return { error = "Could not save migration progress. Check the project, then try again." }
  end
  local runnable = runnableRecords(self.batch)
  local function stopped()
    return self.closed or recoveryRequired(self.batch)
  end
  local missing, staged = {}, {}
  local nextWork = self:installDrivers(runnable):next(function(absent)
    missing = absent
  end)
  -- Every record's new drivers are added before any original moves, so
  -- Composer shows the adds together instead of between migrations.
  for _, record in ipairs(runnable) do
    nextWork = nextWork
      :next(function()
        if not stopped() then
          return self:stageRecord(record, missing):next(function(device)
            staged[record] = device
          end)
        end
      end)
      :next(nil, function(problem)
        self:recordFailure(record, problem)
      end)
  end
  for _, record in ipairs(runnable) do
    nextWork = nextWork
      :next(function()
        if staged[record] and not stopped() then
          return self:applyStaged(record, staged[record])
        end
      end)
      :next(nil, function(problem)
        self:recordFailure(record, problem)
      end)
  end
  local function finish()
    if not self.closed then
      self.running = false
      self.progress = nil
      self:save()
      RefreshNavs()
    end
  end
  nextWork:next(finish, function()
    self.running, self.progress = false, nil
    if not self.closed then
      pcall(self.notify, self:state())
    end
  end)
  return self:state()
end

function Upgrade:start(token, backup, evidence, roomPlayers)
  local preview = self.preview
  if self.running or backup ~= true or not preview or token ~= preview.token then
    return { error = "Review the drivers and confirm your backup before starting." }
  end
  local selected = {}
  for _, record in ipairs(preview.records) do
    selected[record.source.id] = true
  end
  local outstanding = {}
  self:dropRemovedOriginals()
  if self.batch then
    for _, record in ipairs(self.batch.records) do
      if record.phase ~= PHASE.upgraded or not record.namesVerified then
        return { error = "Finish or recover the saved migration before starting another." }
      end
      local id = record.source.id
      local rows = C4:GetDevices({ DeviceIds = table.concat(oldDriverIds(record), ",") })
      if type(rows) ~= "table" then
        return { error = "Check the old driver removal status before starting another migration." }
      end
      if not selected[id] and next(rows) then
        outstanding[#outstanding + 1] = record
      end
    end
  end
  local _, latest, revision = self:list(evidence)
  if revision ~= preview.revision or not revision then
    return { error = "The installed release changed. Review the drivers again." }
  end
  for _, record in ipairs(preview.records) do
    local current = latest[record.source.id]
    local unchanged = current and codec.encode(current) == codec.encode(record)
    if not unchanged and current then
      unchanged = flowOf(record).sameReview(current, record)
    end
    if not unchanged then
      return { error = PROJECT_CHANGED }
    end
  end
  -- A room whose players changed since the review needs its Room Player
  -- chosen again.
  local players = {}
  for index, record in ipairs(preview.records) do
    local player = flowOf(record).roomPlayerChoice(record, roomPlayers)
    if player == false then
      return { error = PROJECT_CHANGED }
    end
    players[index] = player
  end
  for index, record in ipairs(preview.records) do
    record.phase, record.roomPlayer = PHASE.pending, players[index]
  end
  for _, record in ipairs(outstanding) do
    preview.records[#preview.records + 1] = record
  end
  self.batch, self.preview = preview, nil
  return self:run()
end

function Upgrade:stagedReleaseIssue(revision, restoredRecord)
  local batch = self.batch
  if not batch or #batch.records == 0 then
    return "no_saved_migration"
  end
  if not revision or revision < batch.revision or revision == batch.revision and not hasMovedSceneRecovery(batch) then
    return "release_not_newer"
  end
  for _, record in ipairs(batch.records) do
    local source, issue = record.source, nil
    if record == restoredRecord then
      issue = installed.upgradeRevision(self.coordinator, record.destination) ~= revision and "replacement_release"
        or nil
    else
      local check = flowOf(record).stageCheck(self, record)
      if check then
        issue = check(self, record, revision)
      elseif record.phase ~= PHASE.upgraded or not record.namesVerified then
        -- Only a stage the flow can check again continues on a new release.
        issue = "saved_stage"
      end
    end
    if issue then
      return issue, source.id
    end
  end
end

function Upgrade:recheckStagedRelease(revision, restoredRecord)
  local issue = self:stagedReleaseIssue(revision, restoredRecord)
  if issue then
    traceLegacy("saved release recheck rejected: %s", issue)
    return false, issue
  end
  local recovered = false
  for _, record in ipairs(self.batch.records) do
    if canRecheckSaved(record, revision, self.batch.revision) then
      record.sceneMoveVerified = movedScenesNeedRecheck(record) or nil
      record.message = record.sceneMoveVerified and movedScenesVerified
        or "The saved migration checks passed. Choose Continue migration to proceed."
      record.phase, record.lightingReview, record.recovery = PHASE.prepared, nil, nil
      recovered = true
    end
  end
  self.batch.revision = revision
  self:save()
  traceLegacy("saved release recheck accepted")
  return true, recovered
end

function Upgrade:resume(token)
  if self.running or not self.batch then
    return self:state()
  end
  self.batch = restorableBatch() or self.batch
  if token ~= self.batch.token then
    for _, record in ipairs(self.batch.records) do
      if flowOf(record).savedStage then
        return { error = "Choose Refresh status, then continue." }
      end
    end
  end
  local revision = installed.upgradeRevision(self.coordinator)
  local recovery = recoveryRequired(self.batch, revision)
  if recovery then
    return { error = recovery }
  end
  for _, record in ipairs(self.batch.records) do
    if record.phase == PHASE.cutover then
      self:restoreControl(record)
      self:save()
      return self:state()
    end
  end
  local checkingMovedScenes = revision == self.batch.revision and hasMovedSceneRecovery(self.batch)
  if revision ~= self.batch.revision or checkingMovedScenes then
    if revision and revision > self.batch.revision then
      for _, record in ipairs(self.batch.records) do
        if record.phase == PHASE.cutover then
          if token ~= self.batch.token then
            return { error = "Choose Refresh status, then restore the original connections." }
          end
          if self:restoreControl(record) then
            if not flowOf(record).savedStage and self:recheckStagedRelease(revision, record) then
              return self:state()
            end
            recover(record, "updated_during_cutover")
          end
          self:save()
          return self:state()
        end
      end
    end
    if not self.hub.online then
      return { error = "Wait for Home Assistant to reconnect before continuing." }
    end
    local rechecked, result
    if (checkingMovedScenes or revision and revision > self.batch.revision) and token == self.batch.token then
      rechecked, result = self:recheckStagedRelease(revision)
    end
    if not rechecked then
      return {
        error = result == "staged_lighting"
            and "Quick Setup could not verify the saved lighting scenes. In Composer, check the scene members and settings, then check the saved migration again."
          or "The saved migration could not be verified on this suite release. Check the original and replacement in Composer before continuing.",
      }
    end
    if result == true then
      return self:state()
    end
    for _, record in ipairs(self.batch.records) do
      if flowOf(record).savedStage and (record.phase == PHASE.prepared or record.phase == PHASE.review) then
        return self:run()
      end
    end
    return self:state()
  end
  return self:run()
end

function Upgrade:destroy()
  self.closed = true
  pcall(CancelTimer, "HA.SwitchUpgrade.Readiness")
end

legacyFlow = legacyMigration.attach(Upgrade)

return Upgrade
