-- One explicitly confirmed operation, shared by every switch in its review.
local assess = require("ha.migration-assessment")
local MODE = require("ha.setup-page").MODE
local codec = require("ha.codec")
local companions = require("ha.selected-companions")
local contract = require("ha.contract")
local gesture = require("ha.gesture-contract")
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
local prototype = require("ha.prototype-selection")
local relays = require("ha.migration-relays")
local selection = require("ha.selection")
require("lib.bindings")

local Upgrade = {}
Upgrade.__index = Upgrade
local legacyMigration = require("ha.legacy-migration")
local shared = require("ha.upgrade-shared")
local blankStage = shared.blankStage
local hasProgrammingWork = shared.hasProgrammingWork
local loadRetryMessages = shared.loadRetryMessages
local movedScenesNeedRecheck = shared.movedScenesNeedRecheck
local oldDriverName = shared.oldDriverName
local ownershipMessage = shared.ownershipMessage
local readMigrationLoad = shared.readMigrationLoad
local replacementDevice = shared.replacementDevice
local reply = shared.reply
local sameOriginal = shared.sameOriginal
local sameSource = shared.sameSource
local sameStage = shared.sameStage
local sceneRecoveryMessage = shared.sceneRecoveryMessage
local recover = shared.recover
local traceLegacy = shared.traceLegacy
local status = shared.status
local states = require("ha.migration-states")
local ORIGIN = states.origin
local PHASE = states.phase
local REPLACEMENT = states.replacement
local approvedSceneMoves = shared.approvedSceneMoves
local KEY, LIMIT = "HA.SwitchUpgrade.v1", 16
local PROJECT_CHANGED = "The project changed. Review the drivers again before starting."
local SCENE_REMOVAL_KEY = "HA.SwitchUpgrade.SceneRemoval.v1."
local movedScenesVerified =
  "The lighting scenes already use the new driver. Choose Continue migration to finish moving control."
local LEGACY_INPUT, LEGACY_CLASS = ids.lightCoordinatorBinding, ids.legacyCoordinatorClass
local powerActions = { { "Turn On", "TurnOn" }, { "Turn Off", "TurnOff" } }
local metrics = require("ha.performance").shared
-- The two migration flows: a Legacy HA driver's migration (ha.legacy-migration),
-- and a BP Switch upgrade. Each source belongs to one, chosen by its origin; every
-- step that differs between them is a field of the flow, never an origin test.
--   savedStage: the flow keeps its staged replacement across suite updates, so
--     resume needs the current token, restores an interrupted cutover first and
--     continues a stage that passed the release recheck.
--   hiddenLoads: the original's load may be hidden in Home Assistant.
--   programActions, commandAliases: the actions the worklist maps, and whether a
--     reference's command ID counts as well as its name.
local legacyFlow
local switchFlow = { savedStage = false, hiddenLoads = false, programActions = powerActions, commandAliases = false }
local function flowFor(origin)
  if origin == ORIGIN.legacy then
    return assert(legacyFlow, "the Legacy HA migration flow is not attached")
  end
  return switchFlow
end
local function flowOf(record)
  return flowFor(record.source.origin)
end
function switchFlow.trace() end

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

function switchFlow.needsReleaseRecheck()
  return false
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

local function sameRelayPlan(planned, now)
  local function edges(report)
    local found = {}
    for _, edge in ipairs(report.edges) do
      if edge.binding == 1 and edge.direction == "output" then
        found[#found + 1] = edge
      end
    end
    return codec.encode(found)
  end
  return edges(planned) == edges(now)
end

local function connectionPlan(source, peers, reviewedEdges, replacement)
  local mapped, labels, complete = {}, {}, source.bindingsVerified or source.interfaces
  local moved = false
  for _, edge in ipairs(reviewedEdges or source.edges) do
    if edge.binding ~= LEGACY_INPUT or edge.owner ~= source.id then
      local role = assess.destination(edge.binding, source)
      if not peers[edge.device] then
        peers[edge.device] = { assess.connectionPeer(edge.device) }
      end
      local name, installedPeer, reason = unpack(peers[edge.device])
      local movable = role
        and role.provider
        and edge.owner == source.id
        and edge.direction == "output"
        and installedPeer
        and source.bindingsVerified
      if movable then
        local owner, port = relays.provider(edge.device, edge.port, role.class)
        local destination = replacement and relays.target({ proxy = role.onProxy }, replacement)
        local alreadyMoved = destination ~= nil and owner == destination and port == role.new
        movable = (owner == source.id and port == edge.binding) or alreadyMoved
        moved = moved or alreadyMoved
      end
      if movable then
        mapped[#mapped + 1] = {
          from = edge.binding,
          to = role.new,
          device = edge.device,
          port = edge.port,
          class = role.class,
          proxy = role.onProxy,
        }
      else
        complete = false
      end
      labels[#labels + 1] = {
        role = role and role.name or "Connection",
        target = name,
        transfer = movable == true,
        migratePeerFirst = reason == "legacy" or nil,
      }
    else
      if not peers[edge.device] then
        peers[edge.device] = { assess.connectionPeer(edge.device) }
      end
      local name = peers[edge.device][1]
      labels[#labels + 1] = { role = "Home Assistant connection", target = name, transfer = true }
    end
  end
  return mapped, labels, complete == true, moved
end

local function refreshConnectionPlan(record, current)
  if
    not record.connectionLabels
    or record.relayStarted
    or record.phase == PHASE.cutover
    or (record.mappedConnections and #current.edges >= #record.source.edges)
  then
    return
  end
  local reviewed = {}
  for _, edge in ipairs(record.source.edges) do
    reviewed[codec.encode(edge)] = true
  end
  for _, edge in ipairs(current.edges) do
    if not reviewed[codec.encode(edge)] then
      return
    end
  end
  -- A moved connection is absent from the original's live inventory. Re-read
  -- the reviewed consumer to verify either exact end of the planned move.
  local planned, labels, complete, moved = connectionPlan(current, {}, record.source.edges, record.destination)
  record.connectionLabels = labels
  record.mappedConnections = complete and planned or nil
  if complete then
    -- Once cutover begins, restoration must reverse this verified move too.
    record.relayStarted = moved or record.relayStarted
  end
end

local function expectedRelays(record, current)
  if record.relayStarted or record.mappedConnections then
    -- The original's Home Assistant link is not a connection the migration moves.
    local edges = {}
    for _, edge in ipairs(current.edges) do
      if not (edge.owner == current.id and edge.binding == LEGACY_INPUT and edge.direction == "input") then
        edges[#edges + 1] = edge
      end
    end
    return relays.canRestore(record, record.destination, { edges = edges })
  end
  return sameRelayPlan(record.source, current)
end

local function connectionPeerIssue(record)
  for _, edge in ipairs(record.mappedConnections or {}) do
    local name, eligible = assess.connectionPeer(edge.device)
    if not eligible then
      return "Review the connection to " .. name .. " in Composer, then recheck migration."
    end
  end
end

local function legacyLink(source)
  local bound, port = contract.boundProvider(source, LEGACY_INPUT, LEGACY_CLASS)
  if bound == 0 or port == ids.coordinatorBinding then
    return bound
  end
end

local function direct(source)
  return contract.loadDomain(source.entity) and not assess.switchMigrationModeIssue(source)
end

local function manualWork(source, record)
  local modeIssue = assess.switchMigrationModeIssue(source)
  if modeIssue then
    return modeIssue
  end
  if not contract.loadDomain(source.entity) then
    return "Check this switch’s selected device in Composer, then refresh the list."
  end
  local programs = source.programs
  if not programs.readable or programs.truncated then
    return "Review this switch’s programming in Composer, then check again."
  end
  local count = #programs.attached + #programs.incoming
  if count > 0 then
    return "programming"
  end
  if record and record.connectionLabels and not record.mappedConnections then
    return "Check the unresolved connections in Composer. The original driver stays connected."
  end
  for _, edge in ipairs(source.edges) do
    if edge.binding ~= LEGACY_INPUT and (edge.binding ~= 1 or edge.direction ~= "output") then
      local planned = false
      for _, link in ipairs(record and record.mappedConnections or {}) do
        if
          edge.owner == source.id
          and edge.direction == "output"
          and edge.device == link.device
          and edge.binding == link.from
          and edge.port == link.port
        then
          planned = true
          break
        end
      end
      if not planned then
        return "Move the remaining connections to the replacement in Composer, then check again."
      end
    end
  end
end

local function programCounts(programs)
  local counts = {}
  for _, reference in ipairs(programs.incoming) do
    local commands = reference.commands or {}
    local power = {}
    for _, action in ipairs(powerActions) do
      local label, savedCommand = action[1], action[2]
      power[savedCommand] = (commands[label] or 0) + (commands[savedCommand] or 0)
    end
    counts[reference.device .. ":" .. reference.event] = power
  end
  return counts
end

local function planPowerActions(source, destination)
  local counts, plan = programCounts(destination), {}
  for _, reference in ipairs(source.incoming) do
    local key = reference.device .. ":" .. reference.event
    for _, action in ipairs(powerActions) do
      local from, to = action[1], action[2]
      local count = (reference.commands or {})[from] or 0
      if count > 0 then
        plan[#plan + 1] = {
          device = reference.device,
          event = reference.event,
          label = from,
          command = to,
          minimum = ((counts[key] or {})[to] or 0) + count,
        }
      end
    end
  end
  return plan
end

local function havePowerActions(record, destination)
  if not next(record.powerPlan or {}) then
    return true
  end
  local programs = assess.deviceProgramming(destination)
  if not programs.readable or programs.truncated then
    return false
  end
  local counts = programCounts(programs)
  local missing = {}
  for _, required in ipairs(record.powerPlan) do
    local key = required.device .. ":" .. required.event
    local needed = required.minimum - ((counts[key] or {})[required.command] or 0)
    if needed > 0 then
      missing[#missing + 1] =
        { device = required.device, event = required.event, label = required.label, count = needed }
    end
  end
  return #missing == 0, missing
end

local function buttonIdentity(record, config)
  local mode = record.source.mode == "buttons" and MODE.buttons or MODE.device
  return migrationSelection.identity(config, record.buttonBehavior, mode)
end

local function buttonStatus(record, recovery)
  local current = migrationSelection.read(record.destination)
  if not current then
    return REPLACEMENT.unknown
  end
  if not recovery and not current.stable then
    return REPLACEMENT.unknown
  end
  local expected = record.buttonIdentity
  if current.key == "" then
    return (recovery or (expected and current.behavior == expected.behavior and current.mode == expected.mode))
        and REPLACEMENT.blank
      or REPLACEMENT.occupied
  end
  if recovery and expected then
    -- This is still the recorded selection if someone changed only its mode.
    current.behavior, current.mode = expected.behavior, expected.mode
  end
  if not migrationSelection.matches(expected, current) then
    return REPLACEMENT.occupied
  end
  return current.ready and (not expected.gesture or current.buttons) and REPLACEMENT.ready or REPLACEMENT.matching
end

local function replacementStatus(record, recovery)
  if record.buttonBehavior then
    return buttonStatus(record, recovery)
  end
  return status(record.destination, record.source)
end

-- Why another Home Assistant Switch keeps this original from migrating, or
-- nil. A Switch on another Coordinator selects from a different Home Assistant,
-- so only this Coordinator's Switches count.
local function otherReplacementIssue(source, destination)
  for raw in pairs(C4:GetDevicesByC4iName(ids.packages.switch.file) or {}) do
    local id = tonumber(raw)
    if not contract.integer(id) then
      return "An installed replacement could not be verified."
    end
    if id ~= destination then
      if not project.device(id) then
        return "An installed replacement could not be verified."
      end
      local provider = contract.provider(id)
      if not provider or provider == tonumber(C4:GetDeviceID()) then
        local current = status(id, source)
        if current == REPLACEMENT.ready or current == REPLACEMENT.matching then
          return "Another Control4 switch already controls this Home Assistant device."
        end
        if current == REPLACEMENT.unknown then
          return "Check the existing Home Assistant Switch drivers before migrating."
        end
      end
    end
  end
end

local function unverifiedActions(reference)
  local mapped = 0
  for _, action in ipairs(powerActions) do
    mapped = mapped + ((reference.commands or {})[action[1]] or 0)
  end
  return mapped == 0 or (reference.actionCount or 0) > mapped
end

local function requiresProgrammingConfirmation(programs)
  if not programs.readable or programs.truncated or #programs.attached > 0 then
    return true
  end
  for _, reference in ipairs(programs.incoming) do
    if unverifiedActions(reference) then
      return true
    end
  end
  return false
end

local function worklist(programs, original, manualOnly)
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
    if not manualOnly then
      local flow = flowFor(original.origin)
      for _, action in ipairs(flow.programActions) do
        local name = action[1]
        local count = (reference.commands or {})[name] or 0
        if flow.commandAliases and action[2] ~= name then
          count = count + ((reference.commands or {})[action[2]] or 0)
        end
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
    end
    if mapped == 0 or (reference.actionCount or 0) > mapped then
      item.instruction = "Review the actions that reference the old driver and verify their replacements in Composer."
      details[#details + 1] = item
    end
  end
  return details
end

function switchFlow.viewDetails() end
function switchFlow.referenceDetails() end
function switchFlow.roomPlayerChoice() end
function switchFlow.checkDrivers() end
function switchFlow.addDrivers() end
function switchFlow.removalRows()
  return {}
end
function switchFlow.retiredDrivers()
  return {}
end

-- A record's row. context is shared by the rows of one reply, so what every
-- row reads from the project is read once.
local function view(record, preview, context)
  local s = record.source
  local reviewed = preview and record.reviewedLoad
  local row = {
    id = s.id,
    name = s.name or "HA Switch",
    noun = families.noun(s.family),
    verb = families.verb(s.family),
    test = families.test(s.family),
    room = s.room,
    device = record.deviceName,
    state = record.phase == PHASE.upgraded and not record.namesVerified and PHASE.naming or record.phase,
    message = record.message,
    replacement = record.name,
    hadProgramming = hasProgrammingWork(s.programs),
    buttonBehavior = record.buttonBehavior,
    copiedSettings = record.copiedSettings == true or nil,
    ledBehavior = record.buttonBehavior and s.ledBehavior or nil,
    selectedDevice = record.buttonBehavior and s.selectedName or nil,
    relayMigration = record.relayMigration,
    connections = record.connectionLabels,
    connectionsVerified = s.bindingsVerified == true or s.interfaces == true,
    connectedAutomatically = record.connectedAutomatically == true or nil,
    targetToConfirm = record.phase == PHASE.target and record.targetToConfirm or nil,
    reviewedLoad = reviewed
        and { entity = reviewed.load, name = reviewed.name, area = reviewed.area, previous = reviewed.previous }
      or nil,
    tested = record.tested == true or nil,
    referencesReviewed = record.referencesReviewed == true or nil,
    unresolvedConnections = record.connectionLabels ~= nil and record.mappedConnections == nil or nil,
  }
  flowOf(record).viewDetails(row, record, preview, context or {})
  if record.namesVerified then
    row.replacement, row.oldDriver = s.name, record.retiredName
    for _, action in ipairs(record.powerPlan or {}) do
      local item = assess.programReference(action)
      item.command = action.label
      row.verifiedActions = row.verifiedActions or {}
      row.verifiedActions[#row.verifiedActions + 1] = item
    end
  elseif record.phase == PHASE.ready then
    row.replacement = nil
    row.finalName = s.name
  end
  if record.phase == PHASE.review or (record.phase == PHASE.manual and record.stageNames) then
    row.oldDriver = record.stageNames and record.retiredName or nil
    local proxy = record.destination and tonumber((C4:GetProxyDevicesById(record.destination)))
    local name = proxy and C4:GetDeviceDisplayName(proxy)
    if type(name) == "string" and name:match("%S") then
      row.replacement = name
      row.namesPrepared = record.stageNames and name == s.name or nil
    end
  end
  if preview or record.phase == PHASE.review or record.phase == PHASE.manual then
    local confirm = record.manualProgramming == "waiting"
    row.confirmProgramming = confirm or nil
    local programs = confirm and (record.manualReferences or s.programs) or record.remainingPrograms or s.programs
    local details = worklist(programs, s, confirm)
    if record.missingPowerActions then
      details = {}
      for _, action in ipairs(record.missingPowerActions) do
        local item = assess.programReference(action)
        item.action, item.count, item.addOnly = action.label, action.count, true
        item.instruction = action.count == 1 and ("Add " .. action.label .. " on the new driver.")
          or ("Add %d %s actions on the new driver."):format(action.count, action.label)
        details[#details + 1] = item
      end
    end
    flowOf(record).referenceDetails(record, details)
    row.details = details
    if #details > 0 then
      row.programming = "found"
    elseif confirm or record.programmingUnread or not programs.readable or programs.truncated then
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
  local needsNames, canReviewRemoval, waitingForLoad, interrupted = false, false, false, false
  local waitingForScenes, waitingForRelease = false, false
  for _, record in ipairs(records) do
    waitingForLoad = waitingForLoad or record.phase == PHASE.target
    waitingForScenes = waitingForScenes or waitingForSceneReview(record)
    waitingForRelease = waitingForRelease or needsReleaseRecheck(record)
    interrupted = interrupted or record.phase == PHASE.cutover
    if record.phase == PHASE.upgraded or record.phase == PHASE.naming then
      needsNames = needsNames or not record.namesVerified
      canReviewRemoval = canReviewRemoval or record.namesVerified == true
    end
  end
  local revision = not self.running
    and (waitingForLoad or interrupted or waitingForScenes or waitingForRelease)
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
    releaseChanged = not self.running and waitingForLoad and revision ~= batch.revision or nil,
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

-- A BP Switch driver can upgrade while its button feedback uses this coordinator.
function switchFlow.upgradeable(self, source)
  return source.family ~= "light" and legacyLink(source.id) == self.coordinator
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
    if record.phase ~= PHASE.upgraded and record.phase ~= PHASE.manual then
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

-- The older switches on this Coordinator, each ready, blocked or needing review.
function Upgrade:listSwitches(scan, rows, records)
  local seen = {}
  local staged = {}
  for _, record in ipairs(self.batch and self.batch.records or {}) do
    if record.phase == PHASE.manual then
      staged[record.source.id] = true
    end
  end
  local peers = {}
  for _, item in ipairs(assess.sources("switch")) do
    -- Leave devices on other Coordinators to their own upgrade workflow.
    if not staged[item.id] and legacyLink(item.id) == self.coordinator then
      -- A failed read (false) is kept, so the list reads Programming once.
      if scan.programming == nil then
        scan.programming = assess.programmingSnapshot()
      end
      local source = assess.assess(item.id, { programming = scan.programming })
      if source then
        local behavior = prototype.switchButtonBehavior(source.mode)
        local record = { source = source, phase = PHASE.ready, buttonBehavior = behavior }
        local modeIssue = not behavior and assess.switchMigrationModeIssue(source) or nil
        if
          not source.room_id
          or (not behavior and (not source.entity or not source.interfaces))
          or type(source.name) ~= "string"
          or not source.name:match("%S")
        then
          record.phase, record.message =
            PHASE.blocked,
            modeIssue or assess.switchSelectionIssue(source) or "Check this switch’s selected device and connections."
        elseif seen[source.entity] then
          local prior = records[seen[source.entity]]
          prior.phase, prior.message = PHASE.blocked, "More than one older switch uses this Home Assistant device."
          record.phase, record.message = prior.phase, prior.message
        else
          if source.entity then
            seen[source.entity] = item.id
          end
          if modeIssue then
            record.message = modeIssue
          elseif not self.hub.online then
            record.message = "Wait for Home Assistant to connect, then refresh this list."
          elseif not scan.revision then
            record.message = "Check that the Home Assistant drivers are on the same version, then refresh this list."
          elseif not behavior and not contract.loadDomain(source.entity) then
            record.message = "Check this switch’s selected device in Composer, then refresh the list."
          elseif not behavior then
            record.message = otherReplacementIssue(source)
          end
          if record.message then
            record.phase = PHASE.blocked
          end
        end
        if record.phase == PHASE.ready then
          local edges, labels, complete = connectionPlan(source, peers)
          record.connectionLabels = labels
          if complete then
            record.mappedConnections = edges
          end
          if behavior then
            record.message =
              "Uses button events. Quick Setup can add the new driver and guide you through the Composer changes."
          else
            record.message = manualWork(source, record) and "Prepare a replacement for review" or "Ready to migrate"
          end
          record.name = page.cut(source.name, 105) .. " (new driver)"
        end
        records[item.id] = record
        rows[#rows + 1] = record
      end
    end
  end
end

function Upgrade:list(evidence, revision)
  local span = metrics:start("migration.assess")
  revision = revision or installed.upgradeRevision(self.coordinator)
  -- Snapshots read once for the whole list, when first needed.
  local scan = { evidence = evidence, revision = revision, reviewedSelections = {} }
  local rows, records = {}, {}
  self:listSwitches(scan, rows, records)
  self:listAdditional(scan, rows, records)
  local views, context = {}, {}
  for _, record in ipairs(rows) do
    views[#views + 1] = view(record, nil, context)
  end
  metrics:finish(span, "ok")
  return views, records, revision
end

local function migrationLoadPreview(catalog, source)
  local id = catalog and catalog:gestureChoice(source.entity)
  local row = id and catalog:choice(id, "switch")
  local device = row and row.attributes.device_choice
  local load = device and device.source_load
  if load and contract.loadDomain(load.entity_id) and contract.registryId(load.registry_id) then
    local name, area = catalog:loadDetails(load.entity_id)
    return { key = id, load = load.entity_id, registry = load.registry_id, name = name, area = area }
  end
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
    if record.source.mode == "bridge" then
      record.reviewedLoad = migrationLoadPreview(self.hub.catalog, record.source)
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

function switchFlow.originalLinked(self, record)
  return legacyLink(record.source.id) == self.coordinator
end

function switchFlow.shortReplacementName(record)
  return record.buttonBehavior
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

function switchFlow.rollback(self, record)
  local device, source = record.destination, record.source.id
  local new = project.device(device)
  local original = assess.assess(source)
  local old = legacyLink(source)
  if
    not sameOriginal(record, original)
    or not sameStage(record, new)
    or (old ~= 0 and old ~= self.coordinator)
    or (new.provider ~= 0 and new.provider ~= self.coordinator)
  then
    return false
  end
  local replacementState = replacementStatus(record, true)
  if
    (
      replacementState ~= REPLACEMENT.blank
      and replacementState ~= REPLACEMENT.matching
      and replacementState ~= REPLACEMENT.ready
    )
    or not expectedRelays(record, original)
    or (record.relayStarted and relays.destinationIssue(record, device, true))
  then
    return false
  end
  if new.provider == self.coordinator then
    C4:Unbind(device, new.input)
    new = project.device(device)
  end
  -- A late configuration can never control HA after its link is removed.
  if not new or new.provider ~= 0 then
    return false
  end
  if old == 0 then
    Bind(self.coordinator, ids.coordinatorBinding, source, LEGACY_INPUT, LEGACY_CLASS)
  end
  if legacyLink(source) ~= self.coordinator then
    return false
  end
  if record.relayStarted then
    return not relays.move(record, device, true, function()
      self:save()
    end).error
  end
  return true
end

function Upgrade:rollback(record)
  return flowOf(record).rollback(self, record)
end

function switchFlow.restored(self, record)
  record.phase = PHASE.restored
  record.message = (record.buttonBehavior or not self.hub.online)
      and "The original driver’s connections were restored."
    or "The old driver controls the switch again."
  if hasProgrammingWork(record.source.programs) or record.manualProgramming == "confirmed" then
    record.message = record.message
      .. " Any programming you moved still points to the new driver. Restore the project backup to undo those edits."
  end
  record.message = record.message .. " Check the Home Assistant connection before retrying."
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

function switchFlow.readiness(self, record)
  return {
    state = function()
      if
        installed.upgradeRevision(self.coordinator, record.destination) ~= self.batch.revision
        or legacyLink(record.source.id) ~= 0
        or contract.provider(record.destination) ~= self.coordinator
      then
        return "project_changed"
      end
      return replacementStatus(record) == REPLACEMENT.ready
    end,
    rejected = function() end,
  }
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

function switchFlow.checkReplacement(self, record, requireReady)
  local source, device = record.source, record.destination
  local new, proxy = replacementDevice(record)
  if
    new
    and new.family == "switch"
    and new.room_id == source.room_id
    and contract.integer(proxy)
    and installed.upgradeRevision(self.coordinator, device)
    and contract.provider(device) == self.coordinator
  then
    if record.buttonBehavior then
      if
        type(new.selected) == "string"
        and new.selected ~= ""
        and (not record.buttonSelection or record.buttonSelection == new.selected)
        and (
          not requireReady or (replacementStatus(record) == REPLACEMENT.ready and relays.transferred(record, device))
        )
      then
        return new, proxy
      end
    elseif status(device, source) == REPLACEMENT.ready and relays.transferred(record, device) then
      return new, proxy
    end
  end
end

function Upgrade:checkReplacement(record, requireReady, evidence, verifyAllScenes, verifiedProxy)
  return flowOf(record).checkReplacement(self, record, requireReady, evidence, verifyAllScenes, verifiedProxy)
end

local function verifiedManualTarget(record, device)
  local actual = migrationSelection.read(device.id)
  local source = record.source
  local expectedMode = source.mode == "buttons" and MODE.buttons or MODE.device
  if
    actual
    and actual.ready
    and (not actual.gesture or actual.buttons)
    and actual.key == device.selected
    and actual.behavior == record.buttonBehavior
    and actual.mode == expectedMode
    and (not source.entity or (source.entity:match("^event%.") and actual.gesture == source.entity) or (contract.loadDomain(
      source.entity
    ) and actual.load == source.entity))
    and (not record.buttonIdentity or migrationSelection.matches(record.buttonIdentity, actual))
  then
    return actual
  end
end

function switchFlow.finishNames(self, record, tested)
  local source = record.source
  -- The replacement check below verifies live scene membership separately.
  local original = assess.assess(source.id, { skipLighting = true })
  local new, proxy = self:checkReplacement(record, not record.buttonBehavior)
  if
    not sameSource(source, original, record.buttonBehavior)
    or not new
    or legacyLink(source.id) ~= 0
    or type(source.name) ~= "string"
    or not source.name:match("%S")
  then
    return false
  end
  local retiredName = record.retiredName or oldDriverName(source)
  if
    (original.name ~= source.name and original.name ~= retiredName)
    or (new.name ~= record.name and new.name ~= source.name)
  then
    return false
  end
  if
    not (original.bindingsVerified or (not record.buttonBehavior and original.interfaces))
    or #original.edges > 0
    or hasProgrammingWork(original.programs)
    or (not record.buttonBehavior and not havePowerActions(record, new.id))
  then
    return false, "Review the original driver's connections and Programming in Composer, then apply the name again."
  end
  if record.buttonBehavior then
    local identity = verifiedManualTarget(record, new)
    if not identity or not relays.transferred(record, new.id) then
      return false
    end
    local issue = self:manualOwnershipIssue(record, new.id, identity)
    if issue then
      return false, issue
    end
    record.buttonIdentity, record.buttonSelection = identity, identity.key
  else
    record.phase = PHASE.naming
  end
  record.retiredName = retiredName
  record.message = "Saving the original name on the new driver…"
  self:save()
  if original.name ~= retiredName then
    RenameDevice(source.id, retiredName)
  end
  original = assess.assess(source.id)
  if not sameSource(source, original, record.buttonBehavior) or original.name ~= retiredName then
    return false
  end
  if C4:GetDeviceDisplayName(proxy) ~= source.name then
    RenameDevice(proxy, source.name)
  end
  local updated, updatedProxy = self:checkReplacement(record, true)
  if not updated or updatedProxy ~= proxy or C4:GetDeviceDisplayName(proxy) ~= source.name then
    return false
  end
  record.namesVerified = true
  record.tested = tested == true or record.tested
  record.phase = PHASE.upgraded
  record.message = record.tested and "Original name saved on the new driver. Testing confirmed by the installer."
    or "New driver connected and feedback verified."
  self:save()
  return true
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

function Upgrade:finishNames(token, manual, tested, evidence)
  if self.running or not self.batch then
    return self:state()
  end
  local recovery = recoveryRequired(self.batch)
  if recovery then
    return { error = recovery }
  end
  if manual ~= nil then
    if tested ~= true or token ~= self.batch.token or not contract.integer(manual) then
      return { error = "Choose Refresh status, then confirm you tested the new driver before naming it." }
    end
    for _, record in ipairs(self.batch.records) do
      if record.source.id == manual and record.phase == PHASE.manual then
        if record.relayMigration and not relays.transferred(record, record.destination) then
          return {
            error = "Check that the relay connections use the replacement before applying the original name.",
          }
        end
        local ok, finished, reason = pcall(self.finishRecordNames, self, record, tested)
        if not ok or not finished then
          record.message = reason
            or (
              record.retiredName
                and "Check that both drivers are visible in their original room, then try applying the original name again."
              or "Disconnect the old driver from Home Assistant and select the device on the new driver. Then try applying the original name again."
            )
          self:save()
        end
        RefreshNavs()
        return self:state()
      end
    end
    return { error = "Choose Refresh status to see the latest driver names." }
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

function Upgrade:moveManualRelays(token, id, confirmed)
  if self.running or not self.batch or token ~= self.batch.token or not contract.integer(id) then
    return { error = "Choose Refresh status, then move the relay connections." }
  end
  local recovery = recoveryRequired(self.batch)
  if recovery then
    return { error = recovery }
  end
  for _, record in ipairs(self.batch.records) do
    local source = record.source
    if source.id == id and record.phase == PHASE.manual and record.relayMigration == "available" then
      local original, new = assess.assess(id, { skipPrograms = true }), self:checkReplacement(record)
      if
        not sameSource(source, original, true)
        or not original.bindingsVerified
        or (original.name ~= source.name and not (record.stageNames and original.name == record.retiredName))
        or legacyLink(id) ~= 0
        or not sameStage(record, new)
        or not relays.canRestore(record, new.id, original)
      then
        return {
          error = "Disconnect the old driver from Home Assistant and save the device on the replacement. If a relay connects somewhere else, review it in Composer.",
        }
      end
      local actual = confirmed == true and verifiedManualTarget(record, new)
      if not actual then
        return {
          error = "Confirm the replacement uses the original Home Assistant device and is reporting its current state.",
        }
      end
      local issue = self:manualOwnershipIssue(record, new.id, actual) or connectionPeerIssue(record)
      if issue then
        return { error = issue }
      end
      record.buttonIdentity, record.buttonSelection = actual, actual.key
      local result = relays.move(record, new.id, false, function()
        self:save()
      end)
      if result.error or not relays.transferred(record, new.id) then
        return {
          error = result.error
            or "Control4 could not verify the relay connections. Check them in Composer and try again.",
        }
      end
      record.relayMigration = "moved"
      self:save()
      return self:state()
    end
  end
  return { error = "Choose Refresh status to see whether these relay connections still need to move." }
end

function switchFlow.removalReview(_, record, source, original)
  if not record.buttonBehavior and not havePowerActions(record, record.destination) then
    return PHASE.blocked, "Keep this driver. Check the migrated actions on the new driver, then check removal again."
  end
  if
    sameSource(source, original, record.buttonBehavior)
    and (original.interfaces or (record.buttonBehavior and original.bindingsVerified))
    and original.name == record.retiredName
    and legacyLink(source.id) == 0
    and #original.edges == 0
    and (
      (record.buttonBehavior and not hasProgrammingWork(original.programs))
      or (not record.buttonBehavior and not manualWork(original))
    )
  then
    return PHASE.ready, "Ready to remove in Composer."
  end
  return PHASE.blocked,
    record.buttonBehavior
        and "Control4 could not verify this old driver is unused. In Composer, check its Connections, Programming and scenes for references before deleting it."
      or "Keep this driver and check its name, connections and programming."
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
      if record.buttonBehavior and not record.buttonIdentity then
        local new = self:checkReplacement(record)
        local identity = new and verifiedManualTarget(record, new)
        if identity and relays.transferred(record, new.id) then
          record.buttonIdentity, record.buttonSelection = identity, identity.key
        end
      end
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

function Upgrade:stageProgrammingNames(record)
  local source, device = record.source, record.destination
  local original, replacement = assess.assess(source.id), project.device(device)
  local proxy = tonumber((C4:GetProxyDevicesById(device)))
  assert(
    sameOriginal(record, original)
      and sameStage(record, replacement)
      and contract.integer(proxy)
      and legacyLink(source.id) == self.coordinator
      and contract.provider(device) == self.coordinator,
    "Could not verify the old and new drivers before naming them."
  )
  local retired = record.retiredName or oldDriverName(source)
  for _, peer in ipairs(project.inventory()) do
    if
      peer.id ~= source.id
      and peer.id ~= device
      and peer.room_id == source.room_id
      and type(peer.name) == "string"
      and (peer.name:lower() == source.name:lower() or peer.name:lower() == retired:lower())
    then
      assert(not record.stageNames, "Resolve the duplicate driver name in this room, then recheck migration.")
      return
    end
  end
  -- Keep the temporary identity and the intended names in the same checkpoint.
  -- Resume recognizes either side of each rename if Director reloads between them.
  if not record.stageNames then
    record.stageNames, record.retiredName = true, retired
    self:save()
  end
  if original.name ~= retired then
    RenameDevice(source.id, retired)
  end
  local renamed = assess.assess(source.id)
  assert(sameOriginal(record, renamed) and renamed.name == retired, "Could not verify the old driver name.")
  if C4:GetDeviceDisplayName(proxy) ~= source.name then
    RenameDevice(proxy, source.name)
  end
  replacement = project.device(device)
  assert(
    sameStage(record, replacement) and C4:GetDeviceDisplayName(proxy) == source.name,
    "Could not verify the new driver name."
  )
end

-- Checks the project before a switch migration step and binds a blank
-- replacement. Returns the original's current assessment and whether the
-- replacement binds only after the original releases control.
function Upgrade:prepareSwitchStage(record, device)
  local source = record.source
  local new = project.device(device)
  local current = assess.assess(source.id)
  if
    not sameOriginal(record, current)
    or not sameStage(record, new)
    or self.closed
    or installed.upgradeRevision(self.coordinator, device) ~= self.batch.revision
    or (new.provider ~= 0 and new.provider ~= self.coordinator)
  then
    error("The project changed. Check the source and replacement in Composer.")
  end
  refreshConnectionPlan(record, current)
  local bindAfterRelease = false
  if new.provider == 0 then
    local selected = status(device, source)
    local canResume = record.phase == PHASE.restored or (record.phase == PHASE.cutover and legacyLink(source.id) == 0)
    bindAfterRelease = canResume and (selected == REPLACEMENT.matching or selected == REPLACEMENT.ready)
    assert(selected == REPLACEMENT.blank or bindAfterRelease, "The replacement already has a selection.")
    if not bindAfterRelease then
      self:bindReplacement(device, source.room_id, new.input)
    end
  end
  return current, bindAfterRelease
end

-- Holds the migration for Programming the installer must move or confirm.
-- Returns true after recording the review the record needs.
function Upgrade:holdForProgramming(record, device, current, reviewed)
  local source = record.source
  if not record.manualProgramming and requiresProgrammingConfirmation(source.programs) then
    record.manualProgramming = "required"
  end
  if requiresProgrammingConfirmation(current.programs) then
    record.manualProgramming = "required"
    if current.programs.readable and not current.programs.truncated then
      record.manualReferences = current.programs
    end
  end
  if not record.powerPlan then
    local expected = planPowerActions(source.programs, { incoming = {} })
    if #expected == 0 then
      record.powerPlan = expected
      self:save()
    else
      local destination = assess.deviceProgramming(device)
      if destination.readable and not destination.truncated then
        record.powerPlan = planPowerActions(source.programs, destination)
        self:save()
      end
    end
  end
  local manual = manualWork(current, record)
  record.missingPowerActions, record.programmingUnread = nil, nil
  if not manual and not record.powerPlan then
    manual = "Control4 could not check the new driver’s programming. Check the staged driver and try again."
  elseif not manual then
    local matched, missing = havePowerActions(record, device)
    if not matched then
      record.missingPowerActions, record.programmingUnread = missing, not missing or nil
      manual = missing and "Add the missing actions below, then choose Check Composer changes."
        or "Control4 could not read the new driver’s programming. Choose Check Composer changes to read it again."
    end
  end
  if manual and record.manualProgramming == "waiting" then
    record.manualProgramming = "required"
  elseif not manual and record.manualProgramming and record.manualProgramming ~= "confirmed" then
    if reviewed and record.manualProgramming == "waiting" then
      record.manualProgramming, record.manualReferences = "confirmed", nil
      self:save()
    else
      record.manualProgramming = "waiting"
      manual = "Confirm that the programming you reviewed now uses the new driver."
    end
  end
  if manual then
    self:stageProgrammingNames(record)
    record.phase, record.message = PHASE.review, manual ~= "programming" and manual or nil
    record.remainingPrograms = current.programs
    self:save()
    return true
  end
  record.remainingPrograms = nil
  return false
end

-- Everything that must hold before the switch's control moves, with the
-- selected load. Returns what the cutover needs, or nil after recording the
-- connection issue the record needs.
function Upgrade:checkSwitchCutover(record, device, state, bindAfterRelease)
  local source = record.source
  assert(
    contract.state(state, source.entity) and (state.state == "on" or state.state == "off"),
    "Home Assistant could not verify the selected switch."
  )
  local check = assess.assess(source.id)
  assert(
    sameOriginal(record, check)
      and not manualWork(check, record)
      and havePowerActions(record, device)
      and expectedRelays(record, check),
    "Review the original switch’s programming or connections."
  )
  local name = type(state.attributes) == "table" and state.attributes.friendly_name
  if type(name) == "string" and #name <= 1024 and not name:find("%c") then
    record.deviceName = name
  end
  local old, selected = legacyLink(source.id), status(device, source)
  local destination = project.device(device)
  assert(sameStage(record, destination), "The replacement’s name or room changed.")
  local linked = destination.provider == self.coordinator and contract.provider(device) == self.coordinator
  local detached = bindAfterRelease and not linked and destination.provider == 0
  assert(
    not otherReplacementIssue(source, device)
      and (linked or detached)
      and installed.upgradeRevision(self.coordinator, device) == self.batch.revision,
    "The suite changed or another replacement is using this device."
  )
  assert(old == self.coordinator or (old == 0 and record.phase == PHASE.cutover), "The original connection changed.")
  assert(
    selected == REPLACEMENT.blank
      or ((old == 0 or detached) and (selected == REPLACEMENT.matching or selected == REPLACEMENT.ready)),
    "The replacement selection changed."
  )
  local load = { entity_id = source.entity }
  local owns, peer, legacyLoadUnknown = self:checkOwnership(record, device, load)
  local issue
  if legacyLoadUnknown then
    local label = peer.name and assess.deviceLabel(peer.name, peer.room) or "the other switch with button events"
    issue = "Finish migrating " .. label .. " first, then check the connections again."
  elseif not owns then
    issue = ownershipMessage(peer, old == self.coordinator)
  end
  issue = issue or connectionPeerIssue(record) or relays.destinationIssue(record, device, false)
  if issue and record.phase ~= PHASE.cutover then
    record.phase, record.message = PHASE.attention, issue
    self:save()
    return nil
  end
  assert(not issue, issue)
  return { old = old, selected = selected, destination = destination, detached = detached, load = load }
end

-- Moves the switch's control to the replacement, for a load or a button-event
-- switch alike: releases the original, binds a replacement that is not yet
-- connected, lets step.select choose its Home Assistant device, then rechecks
-- the project once feedback arrives and moves the reviewed connections.
-- step.unchanged adds the family's checks of the original's current
-- assessment, and step.ready whether the replacement reports feedback.
function Upgrade:moveControl(record, device, step)
  local source = record.source
  record.phase, record.message = PHASE.cutover, step.message
  self:save()
  if step.old == self.coordinator then
    C4:Unbind(source.id, LEGACY_INPUT)
    assert(legacyLink(source.id) == 0, "Could not verify that the original released control.")
  end
  if step.bindInput then
    self:bindReplacement(device, source.room_id, step.bindInput)
  end
  return step
    .select()
    :next(function()
      return self:waitReady(record)
    end)
    :next(function()
      if self.closed then
        return
      end
      local current = assess.assess(source.id)
      local replacement = project.device(device)
      assert(
        sameOriginal(record, current)
          and expectedRelays(record, current)
          and step.unchanged(current)
          and legacyLink(source.id) == 0
          and sameStage(record, replacement)
          and replacement.provider == self.coordinator
          and installed.upgradeRevision(self.coordinator, device) == self.batch.revision
          and step.ready()
          and self:checkOwnership(record, device, step.load, step.buttons),
        "The project changed while checking feedback."
      )
      local changed = connectionPeerIssue(record)
      assert(not changed, changed)
      local moved = relays.move(record, device, false, function()
        record.relayStarted = true
        self:save()
      end)
      assert(not moved.error, moved.error)
      if step.moved then
        step.moved()
      end
      self:finishCutover(record)
    end)
end

-- Moves a load switch's control: selects the original's load on the
-- replacement unless it already has it.
function Upgrade:cutoverSwitch(record, device, checked)
  local source, selected = record.source, checked.selected
  return self:moveControl(record, device, {
    message = "Connecting the new driver and checking feedback…",
    old = checked.old,
    bindInput = checked.detached and checked.destination.input or nil,
    load = checked.load,
    select = function()
      if selected == REPLACEMENT.matching or selected == REPLACEMENT.ready then
        return reply()
      end
      return self.hub.transfer:directSwitch(device, source.entity, record.deviceName)
    end,
    unchanged = function(current)
      return not manualWork(current, record) and havePowerActions(record, device)
    end,
    ready = function()
      return status(device, source) == REPLACEMENT.ready
    end,
  })
end

function Upgrade:apply(record, device, reviewed)
  local source = record.source
  local current, bindAfterRelease = self:prepareSwitchStage(record, device)
  if record.phase ~= PHASE.cutover and self:holdForProgramming(record, device, current, reviewed) then
    return
  end
  if not direct(source) then
    error("Review the original switch’s button configuration.")
  end
  local catalog = self.hub.catalog
  local verified = catalog and not catalog:hasVerifiedSnapshot() and catalog:refresh(false) or reply()
  return verified
    :next(function()
      if not self.closed then
        return readMigrationLoad(self.hub.connection, source.entity)
      end
    end)
    :next(function(state)
      if self.closed then
        return
      end
      local checked = self:checkSwitchCutover(record, device, state, bindAfterRelease)
      if checked then
        return self:cutoverSwitch(record, device, checked)
      end
    end)
end

function Upgrade:resolveButtonDevice(record)
  local hub, source = self.hub, record.source
  if not (hub.catalog and source.entity and source.entity:match("^event%.")) then
    return reply()
  end
  return hub.connection
    :readState(source.entity)
    :next(function(state)
      if not contract.state(state, source.entity) then
        return
      end
      if state.state == "unavailable" then
        error({ kind = "unavailable" }, 0)
      end
      local attrs = state.attributes
      local physical = attrs and attrs.bridge_source_device_id
      if not contract.registryId(physical) or not gesture.bridgeVersion(attrs.bridge_contract_version) then
        return
      end
      local liveLoad = attrs.bridge_load
      if liveLoad == codec.null then
        liveLoad = nil
      elseif liveLoad ~= nil and (not codec.isObject(liveLoad) or not contract.loadDomain(liveLoad.entity_id)) then
        return
      end
      return hub.catalog:refresh(false):next(function(meta)
        local id = hub.catalog:legacySwitchChoice(physical, source.entity, meta.revision)
        if not id then
          return
        end
        return selection
          .resolve(
            hub.catalog,
            function(...)
              return hub:_request(...)
            end,
            codec.object({ choice_id = id, family = "switch", revision = meta.revision, prepare = true }),
            function()
              local old = legacyLink(source.id)
              return not self.closed
                and hub.online
                and (old == self.coordinator or (record.phase == PHASE.cutover and old == 0))
            end
          )
          :next(function(config)
            if
              config.device_id ~= physical
              or config.gesture_entity_id ~= source.entity
              or config.control_id ~= attrs.bridge_control_id
              or not config.input_ready
            then
              return
            end
            if source.mode == "bridge" then
              local load = config.controlled_load
              if
                not load
                or (liveLoad and liveLoad.entity_id ~= load.entity_id)
                or (not liveLoad and config.controlled_load_origin ~= "selected_endpoint")
              then
                return
              end
            end
            return config
          end)
      end)
    end)
    :next(nil, function(failure)
      local kind = type(failure) == "table" and failure.kind
      if
        not hub.online
        or kind == "timeout"
        or kind == "disconnected"
        or kind == "read_failed"
        or kind == "retired"
        or kind == "unavailable"
      then
        error(failure, 0) -- Leave the row retryable if the Home Assistant read fails.
      end
      return nil
    end)
end

local function loadLabel(hub, entity)
  local function label(value)
    return type(value) == "string" and #value <= 160 and value:match("%S") and not value:find("%c") and value or nil
  end
  local name, area = hub.catalog:loadDetails(entity)
  area = label(area)
  if label(name) then
    return reply({ name = name, area = area })
  end
  return hub.connection:readState(entity):next(function(state)
    local friendly = contract.state(state, entity) and label(state.attributes.friendly_name) or nil
    return { name = friendly, area = area }
  end, function()
    return { area = area }
  end)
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

function Upgrade:manualOwnershipIssue(record, device, actual)
  local load = actual.mode == MODE.device and actual.load and { entity_id = actual.load, registry_id = actual.registry }
    or nil
  local buttons = actual.buttons
      and { gesture_entity_id = actual.gesture, device_id = actual.device, control_id = actual.control }
    or nil
  local owns, peer = self:checkOwnership(record, device, load, buttons)
  if not owns then
    return ownershipMessage(peer)
  end
end

local function matchesReviewedLoad(reviewed, config)
  local load = config.controlled_load
  return reviewed
    and config.controlled_load_origin == "selected_endpoint"
    and config.key == reviewed.key
    and load
    and load.entity_id == reviewed.load
    and load.registry_id == reviewed.registry
end

function Upgrade:transferButtonDevice(record, device, config)
  local original = assess.assess(record.source.id)
  local new = project.device(device)
  local old = legacyLink(record.source.id)
  assert(
    not self.closed
      and sameOriginal(record, original)
      and sameStage(record, new)
      and original.bindingsVerified
      and not hasProgrammingWork(original.programs)
      and expectedRelays(record, original)
      and installed.upgradeRevision(self.coordinator, device) == self.batch.revision
      and (old == self.coordinator or (old == 0 and record.phase == PHASE.cutover))
      and (new.provider == 0 or new.provider == self.coordinator),
    "original_changed"
  )
  if
    old == self.coordinator
    and original.mode == "bridge"
    and not migrationSelection.matches(record.approvedButtonIdentity, record.buttonIdentity)
    and not matchesReviewedLoad(record.reviewedLoad, config)
  then
    local identity = record.buttonIdentity
    return loadLabel(self.hub, identity.load):next(function(labels)
      if self.closed then
        return
      end
      record.phase, record.message = PHASE.target, nil
      record.targetToConfirm = {
        name = labels.name,
        area = labels.area,
        entity = identity.load,
        key = C4:Hash("SHA256", codec.encode(codec.object(identity)), { return_encoding = "HEX" }),
      }
      self:save()
    end)
  end
  local current = buttonStatus(record)
  assert(
    current == REPLACEMENT.blank
      or ((old == 0 or new.provider == 0) and (current == REPLACEMENT.ready or current == REPLACEMENT.matching)),
    "The replacement selection changed."
  )
  local load = record.source.mode ~= "buttons" and config.controlled_load or nil
  local ownerVerified, peer, legacyLoadUnknown = self:checkOwnership(record, device, load, config)
  if not ownerVerified and old == self.coordinator then
    record.phase, record.message = legacyLoadUnknown and PHASE.manual or PHASE.attention, ownershipMessage(peer, true)
    self:save()
    return
  end
  assert(ownerVerified, "Another Control4 driver could be using this Home Assistant device.")
  local issue = connectionPeerIssue(record) or relays.destinationIssue(record, device, false)
  if issue and old == self.coordinator then
    record.phase, record.message = PHASE.attention, issue
    self:save()
    return
  end
  assert(not issue, issue)
  record.targetToConfirm = nil
  return self:moveControl(record, device, {
    message = "Connecting the matching Home Assistant device…",
    old = old,
    bindInput = new.provider == 0 and new.input or nil,
    load = load,
    buttons = config,
    select = function()
      return current == REPLACEMENT.blank and self.hub.transfer:preparedSwitch(device, config) or reply()
    end,
    unchanged = function(confirmed)
      return confirmed.bindingsVerified and not hasProgrammingWork(confirmed.programs)
    end,
    ready = function()
      return buttonStatus(record) == REPLACEMENT.ready
    end,
    moved = function()
      record.connectedAutomatically, record.relayMigration, record.buttonSelection = true, "moved", config.key
      if load then
        local name = self.hub.catalog:loadDetails(load.entity_id)
        record.deviceName = type(name) == "string" and name:match("%S") and not name:find("%c") and page.cut(name, 160)
          or load.entity_id
      end
    end,
  })
end

-- What the installer finishes in Composer when Quick Setup could not copy the
-- original's button settings or map its connections. refusal is the new
-- driver's reason for not copying the settings.
local function manualSetupMessage(record, refusal)
  local text = {}
  if not record.copiedSettings then
    -- The new driver starts at Use Device Setting, so that one needs no step.
    local led = record.source.ledBehavior ~= "Use Device Setting" and record.source.ledBehavior or nil
    text[#text + 1] = led and "Quick Setup could not set Button behavior or LED Behavior on the new driver."
      or "Quick Setup could not set Button behavior on the new driver."
    text[#text + 1] = refusal
    -- The steps below the message say what to set.
  end
  if not record.mappedConnections then
    text[#text + 1] = "Check the connections marked below."
  end
  text[#text + 1] = "The original stays connected."
  return table.concat(text, " ")
end

function Upgrade:applyButtons(record, device, reviewed)
  local source, phase = record.source, record.phase
  local old, new = legacyLink(source.id), project.device(device)
  local original = assess.assess(source.id)
  assert(
    sameOriginal(record, original)
      and sameStage(record, new)
      and installed.upgradeRevision(self.coordinator, device) == self.batch.revision
      and (new.provider == 0 or new.provider == self.coordinator),
    "original_changed"
  )
  if phase == PHASE.cutover then
    return self:resolveButtonDevice(record):next(function(config)
      assert(
        config and migrationSelection.matches(record.buttonIdentity, buttonIdentity(record, config)),
        "The Home Assistant selection changed during migration."
      )
      return self:transferButtonDevice(record, device, config)
    end)
  end
  assert(old == self.coordinator, "original_changed")
  refreshConnectionPlan(record, original)
  record.source.selectedName, record.source.ledBehavior = original.selectedName, original.ledBehavior
  local refusal
  if not record.copiedSettings then
    assert(blankStage(record, new, self.coordinator), "The replacement already has a selection.")
    if new.provider == 0 then
      self:bindReplacement(device, source.room_id, new.input)
    end
    local ok, result = pcall(SendUIRequest, device, "HA_SWITCH_COPY_SETTINGS", { SOURCE = tostring(source.id) })
    record.copiedSettings = ok and result == "<upgrade>copied</upgrade>"
    if not record.copiedSettings then
      log:warn("Switch upgrade: settings were not copied to %s (%s)", tostring(device), tostring(result))
      refusal = ok and type(result) == "string" and result:match("^<refused>(.+)</refused>$")
        or "The new driver did not answer."
    end
  end
  if
    record.mappedConnections
    and original.bindingsVerified
    and expectedRelays(record, original)
    and not relays.transferred(record, device)
  then
    record.relayMigration = "available"
  end
  if hasProgrammingWork(original.programs) then
    self:stageProgrammingNames(record)
    record.phase, record.manualProgramming = PHASE.review, "required"
    record.remainingPrograms = original.programs
    record.message = "Review the programming that uses the original driver. The original stays connected."
    self:save()
    return
  end
  if (record.manualProgramming or hasProgrammingWork(source.programs)) and record.manualProgramming ~= "confirmed" then
    if reviewed and record.manualProgramming == "waiting" then
      record.manualProgramming = "confirmed"
    else
      self:stageProgrammingNames(record)
      record.phase, record.manualProgramming = PHASE.review, "waiting"
      record.manualReferences = source.programs
      record.message = "Confirm the programming uses the replacement. The original stays connected."
      self:save()
      return
    end
  end
  record.remainingPrograms = nil
  if not record.mappedConnections or not record.copiedSettings then
    record.phase, record.message = PHASE.manual, manualSetupMessage(record, refusal)
    self:save()
    return
  end
  return self:resolveButtonDevice(record):next(function(config)
    if self.closed then
      return
    end
    if not config then
      if phase == PHASE.restored then
        record.phase, record.message =
          PHASE.attention, "Quick Setup could not reverify the Home Assistant selection. The original stays connected."
      else
        record.phase, record.message =
          PHASE.manual, "Quick Setup could not verify the Home Assistant selection. The original stays connected."
      end
      self:save()
      return
    end
    local identity = buttonIdentity(record, config)
    if new.selected ~= "" and not migrationSelection.matches(record.buttonIdentity, identity) then
      record.phase, record.message =
        PHASE.attention, "Check the saved Home Assistant device on the replacement. The original stays connected."
      self:save()
      return
    end
    record.buttonIdentity = identity
    return self:transferButtonDevice(record, device, config)
  end)
end

function switchFlow.apply(self, record, device, reviewed)
  if record.buttonBehavior then
    return self:applyButtons(record, device, reviewed)
  end
  return self:apply(record, device, reviewed)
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
function Upgrade:applyStaged(record, device, reviewed)
  local span = metrics:start("migration.cutover")
  return resolve()
    :next(function()
      return flowOf(record).apply(self, record, device, reviewed)
    end)
    :next(function()
      local phase = record.phase
      local blocked = phase == PHASE.review
        or phase == PHASE.attention
        or phase == PHASE.recovery
        or phase == PHASE.restored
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
    if
      record.phase ~= PHASE.upgraded
      and record.phase ~= PHASE.naming
      and record.phase ~= PHASE.manual
      and record.phase ~= PHASE.target
    then
      runnable[#runnable + 1] = record
    end
  end
  return runnable
end

function Upgrade:run(reviewed)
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
          return self:applyStaged(record, staged[record], reviewed and reviewed[record.source.id])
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

function Upgrade:approveTarget(token, id, key, accepted)
  if
    self.running
    or not self.batch
    or token ~= self.batch.token
    or not contract.integer(id)
    or type(key) ~= "string"
    or type(accepted) ~= "boolean"
    or installed.upgradeRevision(self.coordinator) ~= self.batch.revision
  then
    return { error = "Choose Refresh status, then confirm the Home Assistant load." }
  end
  local recovery = recoveryRequired(self.batch)
  if recovery then
    return { error = recovery }
  end
  for _, record in ipairs(self.batch.records) do
    if
      record.source.id == id
      and record.phase == PHASE.target
      and record.buttonIdentity
      and record.targetToConfirm
      and record.targetToConfirm.key == key
    then
      if not accepted then
        record.buttonIdentity, record.approvedButtonIdentity, record.targetToConfirm = nil, nil, nil
        record.phase, record.message =
          PHASE.manual, "Use Device Setup in Composer to choose the device. The original stays connected."
        self:save()
        return self:state()
      end
      record.approvedButtonIdentity, record.phase = record.buttonIdentity, PHASE.prepared
      return self:run()
    end
  end
  return { error = "Choose Refresh status to see the current Home Assistant load." }
end

function Upgrade:recheckConnections(token, id)
  if
    self.running
    or not self.batch
    or token ~= self.batch.token
    or not contract.integer(id)
    or installed.upgradeRevision(self.coordinator) ~= self.batch.revision
  then
    return { error = "Choose Refresh status, then check connections again." }
  end
  local recovery = recoveryRequired(self.batch)
  if recovery then
    return { error = recovery }
  end
  for _, record in ipairs(self.batch.records) do
    if
      record.source.id == id
      and record.phase == PHASE.manual
      and record.connectionLabels
      and not record.mappedConnections
      and legacyLink(id) == self.coordinator
    then
      record.phase = PHASE.prepared
      return self:run()
    end
  end
  return { error = "Check connections while the original driver is still connected." }
end

-- A BP Switch record is unchanged only when it encodes the same as its review.
function switchFlow.sameReview()
  return false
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
      if record.phase ~= PHASE.manual and (record.phase ~= PHASE.upgraded or not record.namesVerified) then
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
    if current and current.source.mode == "bridge" then
      current.reviewedLoad = migrationLoadPreview(self.hub.catalog, current.source)
    end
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

-- What keeps a switch that needed attention from continuing on the updated
-- release, or nil.
function Upgrade:switchStageIssue(record, revision)
  local source, device = record.source, record.destination
  local original, replacement = assess.assess(source.id), device and project.device(device)
  local replacementState = replacement and status(device, source)
  if not sameOriginal(record, original) then
    return "original_identity"
  elseif not original.bindingsVerified or codec.encode(source.edges) ~= codec.encode(original.edges) then
    return "original_connections"
  elseif hasProgrammingWork(original.programs) then
    return "original_programming"
  elseif legacyLink(source.id) ~= self.coordinator then
    return "original_coordinator"
  elseif record.relayStarted or not record.mappedConnections then
    return "saved_connections"
  elseif not sameStage(record, replacement) then
    return "replacement_identity"
  elseif replacement.provider ~= 0 and replacement.provider ~= self.coordinator then
    return "replacement_coordinator"
  elseif replacementState ~= REPLACEMENT.blank then
    return "replacement_selection"
  elseif installed.upgradeRevision(self.coordinator, device) ~= revision then
    return "replacement_release"
  elseif not expectedRelays(record, original) or connectionPeerIssue(record) then
    return "connection_plan"
  elseif relays.destinationIssue(record, device, false) then
    return "replacement_connections"
  end
end

-- What keeps any other saved stage from continuing on the updated release, or
-- nil. Only a button-event switch waiting on its confirmed target continues;
-- every other unfinished record is a saved stage to finish first.
function Upgrade:savedStageIssue(record, revision)
  local source, device = record.source, record.destination
  if
    record.phase ~= PHASE.target
    or not record.buttonBehavior
    or record.copiedSettings ~= true
    or not record.targetToConfirm
    or not record.buttonIdentity
    or record.targetToConfirm.entity ~= record.buttonIdentity.load
    or not device
    or not record.mappedConnections
    or record.relayStarted
    or legacyLink(source.id) ~= self.coordinator
    or installed.upgradeRevision(self.coordinator, device) ~= revision
  then
    return "saved_stage"
  end
  local original, replacement = assess.assess(source.id), project.device(device)
  if
    not sameOriginal(record, original)
    or not original.bindingsVerified
    or codec.encode(source.edges) ~= codec.encode(original.edges)
    or hasProgrammingWork(original.programs)
    or not blankStage(record, replacement, self.coordinator)
    or buttonStatus(record) ~= REPLACEMENT.blank
    or connectionPeerIssue(record)
    or relays.destinationIssue(record, device, false)
  then
    return "staged_project"
  end
end

-- A BP Switch stage needs its own release recheck only while it waits for attention.
function switchFlow.stageCheck(self, record)
  return record.phase == PHASE.attention and not record.buttonBehavior and self.switchStageIssue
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
        issue = self:savedStageIssue(record, revision)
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

function Upgrade:resume(token, confirmed)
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
    if flowOf(record).savedStage and record.phase == PHASE.cutover and confirmed == nil then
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
          if token ~= self.batch.token or confirmed ~= nil then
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
    if
      (checkingMovedScenes or revision and revision > self.batch.revision)
      and token == self.batch.token
      and confirmed == nil
    then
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
  local reviewed = {}
  if confirmed ~= nil then
    if type(confirmed) ~= "table" or #confirmed > LIMIT or token ~= self.batch.token then
      return { error = "Choose Refresh status, then confirm the programming." }
    end
    local waiting = {}
    for _, record in ipairs(self.batch.records) do
      if record.phase == PHASE.review and record.manualProgramming == "waiting" then
        waiting[record.source.id] = true
      end
    end
    for _, id in ipairs(confirmed) do
      if not contract.integer(id) or not waiting[id] or reviewed[id] then
        return { error = "Choose Refresh status, then confirm the programming." }
      end
      reviewed[id] = true
    end
  end
  return self:run(reviewed)
end

function Upgrade:destroy()
  self.closed = true
  pcall(CancelTimer, "HA.SwitchUpgrade.Readiness")
end

legacyFlow = legacyMigration.attach(Upgrade)

return Upgrade
