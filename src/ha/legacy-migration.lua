-- The Legacy HA driver migration flow of the switch upgrade wizard. Its
-- Upgrade methods and flow functions join ha.switch-upgrade through attach.
local assess = require("ha.migration-assessment")
local codec = require("ha.codec")
local companion = require("ha.migration-companion")
local contract = require("ha.contract")
local deferred = require("deferred")
local installed = require("ha.installed-suite")
local legacyProfile = require("ha.legacy-driver-profile")
local compatibility = require("ha.light-compatibility")
local lighting = require("ha.migration-lighting")
local log = require("lib.logging")
local migrationSelection = require("ha.migration-selection")
local miniApps = require("ha.migration-mini-apps")
local project = require("ha.commissioning-project")
local relays = require("ha.migration-relays")
local topology = require("ha.media-topology")
local states = require("ha.migration-states")
local PHASE = states.phase
local metrics = require("ha.performance").shared
require("lib.bindings")
local shared = require("ha.upgrade-shared")
local blankStage = shared.blankStage
local hasProgrammingWork = shared.hasProgrammingWork
local loadRetryMessages = shared.loadRetryMessages
local migrationCheck = shared.migrationCheck
local movedScenesNeedRecheck = shared.movedScenesNeedRecheck
local oldDriverName = shared.oldDriverName
local ownershipMessage = shared.ownershipMessage
local readMigrationLoad = shared.readMigrationLoad
local replacementDevice = shared.replacementDevice
local replacementProxies = shared.replacementProxies
local reply = shared.reply
local recover = shared.recover
local sameOriginal = shared.sameOriginal
local sameSource = shared.sameSource
local sameStage = shared.sameStage
local settingsTransferIssue = shared.settingsTransferIssue
local traceLegacy = shared.traceLegacy
local additionalLoad = shared.additionalLoad
local additionalIdentity = shared.additionalIdentity
local approvedSceneMoves = shared.approvedSceneMoves

local M = {}
local Upgrade = {}
-- The fields ha.switch-upgrade describes beside flowFor.
local legacyFlow = {
  savedStage = true,
  hiddenLoads = true,
  programActions = { { "Turn On", "TurnOn" }, { "Turn Off", "TurnOff" }, { "Toggle", "Toggle" } },
  trace = traceLegacy,
}
local additionalStatus, additionalLighting

-- The device shown in the room carries the project name: its first proxy, or
-- the driver itself when the original has none. Director reports an original
-- with several proxies by its first proxy's name, as on a legacy player.
local function namedDevice(source)
  return source.proxies[1] and source.proxies[1].id or source.id
end

-- Whether the original is a legacy player that only launches apps, whose
-- replacement gets HA Media Apps and an app for each legacy mini-app.
local function launcher(source)
  local profile = legacyProfile.forSource(source)
  return profile ~= nil and profile.companion ~= nil
end

-- The HA Media Apps the record's replacement feeds, or nil.
local function appsOf(record)
  local proxy = record.destination and replacementProxies(record.destination, record.source.family)
  return proxy and companion.find(proxy)
end

local function timeEvidence(operation, read)
  local span = metrics:start(operation)
  local work = read()
  if not span then
    return work
  end
  return work:next(function(value)
    metrics:finish(span, value == false and "rejected" or "ok")
    return value
  end, function(problem)
    local reason = type(problem) == "table" and (problem.migrationLoad or problem.kind)
    local outcome = (reason == "timeout" or reason == "disconnected" or reason == "retired") and reason or "rejected"
    metrics:finish(span, outcome)
    error(problem, 0)
  end)
end

local function approvedActions(reference)
  local names, total = codec.object({}), 0
  for position, command in pairs(reference.positions or {}) do
    local action = ({ ["Turn On"] = "TurnOn", ["Turn Off"] = "TurnOff" })[command] or command
    names[position], total = action, total + 1
  end
  return total == reference.actionCount and codec.encode(names) or nil
end

local function targetKey(target)
  if target.name then
    return "name:" .. target.name
  end
  return (target.onProxy and "proxy:" .. tostring(target.onProxy) .. ":" or "driver:") .. target.event
end

-- Why the saved programming cannot move with this migration, or nil. Each of
-- the original's events with programming needs its own equivalent event.
local function programmingBlock(programs, source)
  if not programs.readable or programs.truncated then
    return "Quick Setup could not read all saved programming. Refresh the list to check again."
  end
  local targets = {}
  for _, reference in ipairs(programs.attached) do
    local item = assess.programReference(reference, source)
    local key = item.target and targetKey(item.target)
    if not key or targets[key] then
      return "Quick Setup cannot verify how to move the programming on "
        .. item.location
        .. " → "
        .. (item.event or "Event " .. item.eventId)
        .. ". The original stays in place."
    end
    targets[key] = true
  end
  for _, reference in ipairs(programs.incoming) do
    if not approvedActions(reference) then
      local item = assess.programReference(reference)
      return "Quick Setup cannot verify an action that targets this driver from "
        .. item.location
        .. " → "
        .. (item.event or "Event " .. item.eventId)
        .. ". The original stays in place."
    end
  end
end

-- The profile's role for an original connection: either direction of a
-- reviewed port on the original or one of its proxies, by the bound class.
local function profileRole(edge, source)
  local role = relays.member(source, edge.owner) and assess.destination(edge.binding, source, edge.owner)
  return role and legacyProfile.resolve(role, edge)
end

-- The original's connections a migration moves. Links between the original
-- driver and its own proxies stay with it, and so do each legacy mini-app,
-- which a replacement app takes over (ha.migration-mini-apps), and a link the
-- suite driver has no equivalent for, which goes when the original is removed.
local function additionalEdges(source)
  local gateway = legacyProfile.gatewayLink(source).input
  local result = {}
  for _, edge in ipairs(source.edges) do
    local internal = relays.member(source, edge.owner) and relays.member(source, edge.device)
    local role = edge.direction == "input" and assess.destination(edge.binding, source, edge.owner)
    local resolved = profileRole(edge, source)
    if
      not internal
      and not (role and role.miniApp)
      and not (resolved and resolved.stays)
      and not (edge.owner == source.id and edge.binding == gateway and edge.direction == "input")
    then
      result[#result + 1] = edge
    end
  end
  return result
end

-- The suite role an original connection moves to, or nil when it cannot move.
local function movableRole(edge, source)
  local role = profileRole(edge, source)
  if role and role.new then
    return role
  end
end

local function additionalPlan(source)
  local plan = {}
  for _, edge in ipairs(additionalEdges(source)) do
    local role = movableRole(edge, source)
    local input = edge.direction == "input"
    if not role then
      return nil
    end
    plan[#plan + 1] = {
      from = edge.binding,
      to = role.new,
      device = edge.device,
      port = edge.port,
      class = role.class,
      proxy = role.onProxy,
      companion = role.companion,
      autobind = role.autobind,
      owner = edge.owner ~= source.id and edge.owner or nil,
      input = input or nil,
    }
  end
  return plan
end

-- The script each of the replacement's events must hold, by device and event,
-- or nil when an equivalent event is missing or shared.
local function movedScripts(source, destination)
  local names, expected = nil, {}
  for _, reference in ipairs(source.programs.attached) do
    local target = assess.programReference(reference, source).target
    local device = target and (target.onProxy and relays.replacementProxy(destination, target.onProxy) or destination)
    local event = target and target.event
    if target and target.name then
      if not names then
        names = assess.replacementEvents(destination)
        if not names then
          traceLegacy("check rejected: the replacement did not report its events")
          return nil
        end
      end
      event = names[target.name]
    end
    local key = device and event and device .. ":" .. event
    if not key or expected[key] then
      return nil
    end
    expected[key] = reference.script
  end
  return expected
end

-- Whether every saved program moved unchanged: the original has none left, each
-- of its event scripts is on the equivalent replacement event, and each action
-- from elsewhere targets the replacement in the same position.
local function additionalProgramming(source, original, destination)
  local expected = source.programs
  -- Each failure traces which comparison failed, without the scripts
  -- themselves, and returns what the installer should check.
  local check = " Check it in Composer Programming, then choose Check removal."
  local function differs(advice, what, ...)
    traceLegacy("programming differs: " .. what, ...)
    return false, advice
  end
  local function eventLabel(reference)
    local item = assess.programReference(reference)
    return item.location .. " → " .. (item.event or ("event " .. tostring(reference.event)))
  end
  if original and hasProgrammingWork(original.programs) then
    return differs(
      "Programming still uses the old driver. Move it to the new driver, then choose Check removal.",
      "the original still has programming"
    )
  end
  local blocked = programmingBlock(expected, source)
  if blocked then
    return differs(blocked, "the saved programming cannot move")
  end
  local current = assess.deviceProgramming(destination, source.family)
  if not current.readable or current.truncated then
    return differs(
      "Quick Setup could not read the new driver’s programming. Choose Check removal to try again.",
      "the replacement's programming could not be read"
    )
  elseif #current.attached ~= #expected.attached or #current.incoming ~= #expected.incoming then
    return differs(
      string.format(
        "The new driver has programming on %d of its events and %d actions from other devices; the old driver had %d and %d."
          .. check,
        #current.attached,
        #current.incoming,
        #expected.attached,
        #expected.incoming
      ),
      "%d event scripts and %d actions found, %d and %d saved",
      #current.attached,
      #current.incoming,
      #expected.attached,
      #expected.incoming
    )
  end
  local scripts = #expected.attached > 0 and movedScripts(source, destination) or {}
  if not scripts then
    return differs(
      "The new driver’s events do not match the old driver’s." .. check,
      "the replacement's events do not match the original's"
    )
  end
  for _, found in ipairs(current.attached) do
    local script = scripts[found.device .. ":" .. found.event]
    if not script then
      return differs(
        "Programming on " .. eventLabel(found) .. " was not on the old driver." .. check,
        "event %s has a script with no saved equivalent",
        found.event
      )
    elseif found.script ~= script then
      return differs(
        "Programming on " .. eventLabel(found) .. " changed after it moved." .. check,
        "event %s script changed (%d bytes, %d saved)",
        found.event,
        #found.script,
        #script
      )
    end
  end
  for i, reference in ipairs(expected.incoming) do
    local found = current.incoming[i]
    if found.device ~= reference.device or found.event ~= reference.event then
      return differs(
        "An action that uses the new driver now runs from "
          .. eventLabel(found)
          .. " instead of "
          .. eventLabel(reference)
          .. "."
          .. check,
        "action %d comes from a different event",
        i
      )
    elseif approvedActions(found) ~= approvedActions(reference) then
      return differs(
        "The action in " .. eventLabel(found) .. " that uses the new driver changed after it moved." .. check,
        "action %d commands changed",
        i
      )
    end
  end
  return true
end

-- Adds what a Legacy HA migration's row shows beyond a BP Switch upgrade's.
-- view is shared by the rows of one state, so the project is read once.
function legacyFlow.viewDetails(row, record, preview, view)
  local s = record.source
  row.family = s.family
  row.lightType = preview and s.family == "light" and s.settingsOriginal and s.settingsOriginal.kind or nil
  local profile = legacyProfile.forSource(s)
  if preview and record.settings then
    local replacement = profile and profile.describe and profile.describe(record.settings) or record.settings
    row.settings = { original = s.settingsOriginal, replacement = replacement }
  end
  if preview and launcher(s) then
    -- The players rooms could switch to from the apps; the installer picks one
    -- when there are several.
    row.roomPlayers = companion.roomPlayers(s)
    row.ownsRoom = companion.ownsRoom(s) or nil
  end
  if launcher(s) and record.namesVerified then
    -- What the migration set: the app on each App input of HA Media Apps.
    row.miniApps = miniApps.connected(s, appsOf(record), record.retiredApps)
  elseif launcher(s) and (preview or record.phase == PHASE.review) then
    -- Each mini-app with what replaces it; one with no Universal Minidriver in
    -- the project waits for the installer to add one in Composer.
    view.projectApps = view.projectApps or topology.projectApps()
    local plan = miniApps.plan(s, view.projectApps)
    row.miniApps = {}
    for _, entry in ipairs(plan) do
      row.miniApps[#row.miniApps + 1] = {
        input = entry.input,
        name = entry.name,
        app = entry.appName,
        replacement = miniApps.label(entry),
        missing = not entry.file or nil,
      }
    end
    -- Until something is added, the review's only message is what to add in
    -- Composer, which the list shows from the project now: a saved one would
    -- go stale after a driver update or a refresh.
    if not preview and not record.destination then
      row.message = nil
    end
  end
  row.lighting = {}
  row.lightingReview = record.phase == PHASE.review and record.lightingReview or nil
  row.automaticScenes = preview
      and s.family == "light"
      and s.proxies[1]
      and lighting.directScenePlan(s.lighting, s.proxies[1].id) ~= nil
    or nil
  for _, kind in ipairs({ "scenes", "groups" }) do
    local seen = {}
    for _, references in pairs(s.lighting and s.lighting[kind] or {}) do
      for id, reference in pairs(references) do
        if not seen[id] then
          row.lighting[#row.lighting + 1] = { kind = kind, name = reference.name }
          seen[id] = true
        end
      end
    end
  end
  table.sort(row.lighting, function(a, b)
    return a.kind == b.kind and a.name < b.name or a.kind < b.kind
  end)
  row.connections = {}
  for _, edge in ipairs(additionalEdges(s)) do
    local role = movableRole(edge, s) or assess.destination(edge.binding, s, edge.owner)
    local transferable = record.mappedConnections and movableRole(edge, s)
    row.connections[#row.connections + 1] = {
      role = role and role.name or "Connection",
      target = assess.deviceLocation(edge.device),
      transfer = transferable and true or nil,
    }
    row.unresolvedConnections = row.unresolvedConnections or not transferable
  end
  if launcher(s) then
    row.test = "Open each app from the room, and check that play, pause and volume still work."
  end
  if record.namesVerified and not row.tested then
    for _, reference in ipairs(s.programs.incoming) do
      local item = assess.programReference(reference)
      row.testEvents = row.testEvents or {}
      row.testEvents[#row.testEvents + 1] = item
    end
    -- The Programming moved from the legacy mini-apps to their replacements.
    for _, item in ipairs(launcher(s) and miniApps.testEvents(s, appsOf(record)) or {}) do
      row.testEvents = row.testEvents or {}
      row.testEvents[#row.testEvents + 1] = item
    end
  end
end

-- The review's programming steps beyond the original's own: those that move
-- the Programming using each legacy mini-app to the app that replaces it.
function legacyFlow.referenceDetails(record, details)
  for _, step in ipairs(launcher(record.source) and miniApps.programmingSteps(record.source) or {}) do
    details[#details + 1] = step
  end
end

-- The legacy drivers other than switches, each ready for review or blocked.
function Upgrade:listAdditional(scan, rows, records)
  local inProgress = {}
  for _, record in ipairs(self.batch and self.batch.records or {}) do
    inProgress[record.source.id] = true
  end
  for _, item in ipairs(assess.sources()) do
    local profile = legacyProfile.forSource(item)
    -- A driver that reaches Home Assistant through a Coordinator is listed
    -- only by the Coordinator it uses.
    local elsewhere = profile.gateway.self and legacyProfile.gatewayAt(item.id, profile.gateway) ~= self.coordinator
    if not inProgress[item.id] and not elsewhere then
      -- A failed read (false) is kept, so the list reads Programming once.
      if scan.programming == nil then
        scan.programming = assess.programmingSnapshot()
      end
      scan.lightingSnapshot = scan.lightingSnapshot or lighting.snapshot()
      local source =
        assess.assess(item.id, { programming = scan.programming, lightingSnapshot = scan.lightingSnapshot })
      if source then
        local record = self:additionalRecord(scan, source)
        records[item.id] = record
        rows[#rows + 1] = record
      end
    end
  end
end

-- What to change when the original's selected device has no replacement.
-- The catalog's load for the original's entity, as exactLoadChoice returns
-- it, trying each family the profile's replacement can control. Only the
-- family's own may stand in a visible wrapper for the entity.
local function sourceLoad(catalog, source)
  local profile = legacyProfile.forSource(source)
  for index, family in ipairs(profile and profile.loadFamilies or { source.family }) do
    local load, target, registry = catalog:exactLoadChoice(source.entity, family)
    if load and (index == 1 or not target) then
      return load, target, registry
    end
  end
end

local function selectionIssue(source)
  local profile = legacyProfile.forSource(source)
  if source.selection_disagrees and profile and profile.selectionVariable then
    return "The original's Entity ID property and its ENTITY_ID variable name different devices."
      .. " Re-enter the Entity ID in its Properties in Composer, then refresh the list."
  elseif source.selection_disagrees then
    return "The original's Entity ID and Entity ID Selected name different devices."
      .. " Re-enter the one it should use in its Properties in Composer, then refresh the list."
  elseif not source.entity then
    if not source.claims then
      return "Quick Setup could not read which Home Assistant device the original uses."
        .. " Check its Properties in Composer, then refresh the list."
    elseif #source.claims == 0 then
      return "The original has no Home Assistant device selected. Choose one in its Properties,"
        .. " or remove the original in Composer if it is no longer used, then refresh the list."
    end
    return "The original's selected device is not one this kind of driver can show."
      .. " Choose a device of the right kind in its Properties in Composer, then refresh the list."
  end
  local device = source.selectedName and ('"' .. source.selectedName .. '"') or "the original's selected device"
  return "Home Assistant does not offer "
    .. device
    .. " right now. Check that it exists and is enabled in Home Assistant, then refresh the list."
end

-- One legacy driver's migration record: ready for review with its reviewed
-- load, or blocked with what the installer needs to check.
function Upgrade:additionalRecord(scan, source)
  local gateway = legacyProfile.gateway(source)
  local catalog = self.hub:catalogFor(source.family)
  local load, target, targetRegistry
  if source.entity and catalog then
    load, target, targetRegistry = sourceLoad(catalog, source)
  end
  local record = { source = source, phase = PHASE.ready, gateway = gateway, mappedConnections = additionalPlan(source) }
  record.settings = source.settings
  local endpointIssue
  if gateway and gateway ~= 0 and load then
    scan.networkAddresses = scan.networkAddresses or legacyProfile.networkAddresses()
    record.endpoint, endpointIssue =
      self:additionalEndpoint(record, scan.networkAddresses, scan.evidence, target, targetRegistry)
  end
  local owned, peer
  if load then
    scan.ownerInventory = scan.ownerInventory or scan.evidence and scan.evidence.inventory or project.inventory(true)
    owned, peer = self:checkOwnership(
      record,
      nil,
      { entity_id = target or source.entity },
      nil,
      scan.ownerInventory,
      scan.evidence,
      scan.reviewedSelections
    )
  end
  local blockedProgramming = programmingBlock(source.programs, source)
  if not self.hub.online then
    record.message = "Wait for Home Assistant to connect, then refresh this list."
  elseif not scan.revision then
    record.message = "Check that the Home Assistant drivers are on the same version, then refresh this list."
  elseif gateway == 0 then
    record.message = "Connect the original to the Home Assistant Gateway in Composer, then refresh the list."
  elseif not gateway then
    record.message = "Check the original's connection to the Home Assistant Gateway in Composer, then refresh the list."
  elseif not source.interfaces then
    record.message = "The original has a connection Quick Setup does not recognize."
      .. " Check its Connections in Composer, then refresh the list."
  elseif not record.mappedConnections then
    record.message = "The original has a connection Quick Setup cannot move to the new driver."
      .. " Remove it in Composer, then refresh the list."
  elseif not source.room_id or not source.name then
    record.message = "Check the original driver's name and room in Composer, then refresh the list."
  elseif not load then
    record.message = selectionIssue(source)
  elseif not record.endpoint then
    record.message = endpointIssue == "device"
        and "Quick Setup could not verify the selected device in Home Assistant. Check the device and refresh the list."
      or (
        endpointIssue == "separate"
          and "The original driver uses a different Home Assistant installation. Open Quick Setup on the Coordinator for that installation."
        or "Quick Setup could not verify that both connections reach the same Home Assistant. Use the same address, port and HTTPS setting, or update HA Gesture Bridge and refresh the list."
      )
  elseif not lighting.complete(source.lighting) then
    record.message = "The saved lighting references could not be read. Refresh the list to check them again."
  elseif blockedProgramming then
    record.message = blockedProgramming
  elseif not owned then
    record.message = ownershipMessage(peer, true)
  elseif source.settingsMapped == false then
    record.message = source.settingsIssue
      or "A saved setting on the original driver has no verified equivalent."
        .. " Check its Properties in Composer, then refresh the list."
  else
    record.reviewedLoad = {
      load = target or source.entity,
      name = load.name,
      area = load.area_name,
      previous = target and catalog:loadDetails(source.entity, true) or nil,
    }
    record.deviceName = load.name
    record.message = #source.programs.attached > 0 and "Review the programming to move before switching drivers."
      or "Prepare a replacement for review"
  end
  if not record.reviewedLoad then
    record.phase = PHASE.blocked
  end
  return record
end

-- Whether the original is still connected the way the review found it.
function legacyFlow.originalLinked(_, record, original)
  return legacyProfile.gateway(original) == record.gateway
end

-- Whether the first replacement tries the plain "(new driver)" name.
function legacyFlow.shortReplacementName()
  return true
end

function legacyFlow.rollback(self, record)
  local device, source = record.destination, record.source.id
  local new = project.device(device)
  local original = assess.assess(source)
  local old = legacyProfile.gateway(original)
  if
    not sameOriginal(record, original)
    or not sameStage(record, new)
    or (old ~= 0 and old ~= record.gateway)
    or (new.provider ~= 0 and new.provider ~= self.coordinator)
  then
    return false
  end
  if new.provider == self.coordinator then
    C4:Unbind(device, new.input)
  end
  new = project.device(device)
  if not new or new.provider ~= 0 then
    return false
  end
  if old == 0 then
    local link = legacyProfile.gatewayLink(original)
    Bind(record.gateway, link.port, source, link.input, link.class)
  end
  if legacyProfile.gateway(original) ~= record.gateway then
    return false
  end
  if record.relayStarted then
    if
      not relays.canRestore(record, device, { edges = additionalEdges(original) })
      or relays.move(record, device, true, function()
        self:save()
      end).error
    then
      return false
    end
  end
  return true
end

-- Records where a migration stands once the original controls the device again.
function legacyFlow.restored(_, record, stagedScenes)
  local selection = migrationSelection.read(record.destination, record.settings, true)
  record.resumeSelection = additionalIdentity(record, selection) or nil
  if
    (not record.sceneAttempted or stagedScenes)
    and not record.sceneMoveVerified
    and not record.relayStarted
    and selection
    and selection.stable
    and (selection.key == "" or record.resumeSelection)
  then
    record.phase, record.message = PHASE.attention, "The original is connected. Retry driver setup to continue."
  else
    recover(record, "restored_control")
  end
end

-- How a replacement's readiness is read while waiting for it. state() returns
-- true when it is ready, "project_changed" when the project moved under it,
-- and false to keep waiting.
function legacyFlow.readiness(self, record)
  local probe = { selectionSpan = metrics:start("migration.selection_readback") }
  function probe.state()
    if legacyProfile.gateway(record.source) ~= 0 or contract.provider(record.destination) ~= self.coordinator then
      return "project_changed"
    end
    local selection = migrationSelection.read(record.destination, record.settings, true)
    if not additionalIdentity(record, selection) then
      return false
    end
    if probe.selectionSpan and not probe.afterSelectionSpan then
      metrics:finish(probe.selectionSpan, "ok")
      probe.selectionSpan = nil
      probe.afterSelectionSpan = metrics:start("migration.feedback_after_selection")
    end
    if not selection.ready then
      return false
    end
    metrics:finish(probe.afterSelectionSpan, "ok")
    if installed.upgradeRevision(self.coordinator, record.destination, record.source.family) ~= self.batch.revision then
      return "project_changed"
    end
    return true
  end
  function probe.rejected(reason, attempts)
    record.cutoverStep = "replacement feedback: " .. reason
    traceLegacy("replacement feedback failed: %s after %d checks", reason, attempts + 1)
  end
  return probe
end

-- The replacement when every check passes; otherwise nil, nil and what the
-- installer should check, for the first check that failed.
function legacyFlow.checkReplacement(self, record, _, evidence, verifyAllScenes, verifiedProxy)
  local source, device = record.source, record.destination
  local new, proxy, wrongCount = replacementDevice(record)
  local referencesVerified = not verifyAllScenes and verifiedProxy ~= nil and proxy == verifiedProxy
  local recheck = ", then choose Check removal."
  local checks = {
    {
      "replacement family and room",
      function()
        return new and new.family == source.family and new.room_id == source.room_id
      end,
      "Keep the new driver in " .. tostring(source.room) .. recheck,
    },
    {
      "replacement proxy",
      function()
        return contract.integer(proxy) and not wrongCount
      end,
      "Quick Setup could not read the new driver in Composer. Refresh the project" .. recheck,
    },
    {
      "replacement release",
      function()
        return installed.upgradeRevision(self.coordinator, device, source.family)
      end,
      "Update the new driver to the same release as Home Assistant Connection" .. recheck,
    },
    {
      "replacement Coordinator binding",
      function()
        return contract.provider(device) == self.coordinator
      end,
      "In Composer Connections, connect the new driver’s Home Assistant connection to Home Assistant Connection"
        .. recheck,
    },
    {
      "replacement target and feedback",
      function()
        return additionalStatus(record)
      end,
      "Open the new driver’s Device Setup and check that it shows its Home Assistant device" .. recheck,
    },
    {
      "replacement lighting references",
      function()
        return referencesVerified or additionalLighting(record, proxy, self.batch.records, verifyAllScenes)
      end,
      "Check the Advanced Lighting scenes that use this light in Composer" .. recheck,
    },
    {
      "replacement programming references",
      function()
        return additionalProgramming(source, nil, device)
      end,
    },
    {
      "replacement target ownership",
      function()
        return referencesVerified
          or self:checkOwnership(record, device, { entity_id = additionalLoad(record) }, nil, nil, evidence)
      end,
      "Another driver also controls this Home Assistant device. Remove the duplicate in Composer" .. recheck,
    },
    {
      "replacement HA Media Apps",
      function()
        return not launcher(source) or companion.connected(proxy)
      end,
      "In Composer Connections, connect the new driver’s Video output and Audio output to HA Media Apps’ Player Video In and Player Audio In"
        .. recheck,
    },
    {
      "replacement mini-apps",
      function()
        local switcher = launcher(source) and companion.find(proxy)
        local missing = launcher(source) and miniApps.unconnected(source, switcher, record.retiredApps)
        if missing then
          return false,
            ("In Composer Connections, connect the app that replaces %s to %s%s"):format(
              missing.name,
              miniApps.inputName(missing, switcher),
              recheck
            )
        end
        return true
      end,
    },
    {
      "replacement connection transfer",
      function()
        local missing = record.mappedConnections and relays.missing(record, device)
        if not record.mappedConnections then
          return false
        elseif missing then
          local role = assess.destination(missing.from, source, missing.owner)
          role = role and legacyProfile.resolve(role, { class = missing.class }) or role
          return false,
            "In Composer Connections, connect "
              .. (role and role.name or "the moved connection")
              .. (role and role.companion and " to " or " on the new driver to ")
              .. assess.deviceLocation(missing.device)
              .. recheck
        end
        return true
      end,
      "Quick Setup could not read the connections it moved" .. recheck,
    },
    {
      "replacement connections verified",
      function()
        local issue = relays.destinationIssue(record, device, false)
        return not issue, issue
      end,
    },
  }
  for _, check in ipairs(checks) do
    local passed, advice = check[2]()
    if not migrationCheck(passed, check[1]) then
      return nil, nil, advice or check[3]
    end
  end
  return new, proxy
end

-- Saves the original's name on the replacement once both are verified.
function legacyFlow.finishNames(self, record, _, evidence, verifiedProxy)
  local source = record.source
  -- The replacement check below verifies live scene membership separately.
  local original = assess.assess(source.id, { skipLighting = true })
  local new, proxy = self:checkReplacement(record, nil, evidence, nil, verifiedProxy)
  if
    not migrationCheck(new, "replacement before naming")
    or not migrationCheck(sameSource(source, original), "original identity before naming")
    or not migrationCheck(legacyProfile.gateway(original) == 0, "original gateway released before naming")
    or not migrationCheck(not hasProgrammingWork(original.programs), "original programming before naming")
    or not migrationCheck(#additionalEdges(original) == 0, "original connections moved before naming")
  then
    return false
  end
  if original.name == source.name then
    RenameDevice(namedDevice(source), record.retiredName)
  end
  -- A legacy mini-app takes an old driver's name too, beside its replacement.
  if
    not migrationCheck(
      C4:GetDeviceDisplayName(namedDevice(source)) == record.retiredName,
      "retired driver name readback"
    )
  then
    return false
  end
  if launcher(source) then
    record.retiredApps = record.retiredApps or codec.object({})
    local named = miniApps.retire(source, record.retiredApps)
    self:save()
    if not migrationCheck(named, "legacy mini-app names") then
      return false
    end
  end
  -- A replacement with one proxy takes the original's name. One with several,
  -- as the Alarm Panel has, names each proxy as the original's proxy of the
  -- same type, such as its partition shown in Navigator. A player whose apps
  -- move to HA Media Apps gives the Media Player only the name rooms show;
  -- HA Media Apps keeps its own, and the original's other proxy names stay.
  local names = { [proxy] = source.name }
  if #source.proxies > 1 and not launcher(source) then
    names = {}
    for _, old in ipairs(source.proxies) do
      local other = type(old.name) == "string" and relays.replacementProxy(record.destination, old.file)
      if not migrationCheck(other, "replacement proxy of the original's type") then
        return false
      end
      names[other] = old.name
    end
  end
  for device, name in pairs(names) do
    if C4:GetDeviceDisplayName(device) ~= name then
      RenameDevice(device, name)
    end
    if not migrationCheck(C4:GetDeviceDisplayName(device) == name, "replacement driver name readback") then
      return false
    end
  end
  if
    not migrationCheck(contract.provider(record.destination) == self.coordinator, "replacement binding after naming")
    or not migrationCheck(additionalStatus(record), "replacement feedback after naming")
  then
    return false
  end
  record.phase, record.namesVerified = PHASE.upgraded, true
  record.message = "New driver connected and feedback verified."
  if launcher(source) then
    -- HA Media Apps shows the Media Player under the name it had when connected.
    companion.refresh(proxy)
    -- Says which player rooms use for the apps, as HA Media Apps has it.
    local roomPlayer = companion.roomPlayerResult(proxy, companion.ownsRoom(source))
    if roomPlayer then
      record.message = record.message .. " " .. roomPlayer
    end
  end
  self:save()
  traceLegacy("verified: names, replacement connection and confirmed feedback. Ready for testing.")
  return true
end

function additionalStatus(record, requireReady)
  local value = migrationSelection.read(record.destination, record.settings, true)
  return additionalIdentity(record, value) and (requireReady == false or value.ready)
end

function additionalLighting(record, proxy, records, verifyAllScenes)
  local source, replacement = record.source, record.destination
  local profile = legacyProfile.forSource(source)
  if not (profile and profile.scenes) then
    -- Only Lights take part in Advanced Lighting scenes.
    return true, nil, {}, nil
  end
  local old = source.proxies[1].id
  local savedScenes = lighting.complete(source.lighting) and source.lighting.members.scenes or nil
  local full = verifyAllScenes and source.family == "light"
  local span = metrics:start(full and "migration.scene_verify_all" or "migration.scene_verify")
  local current =
    lighting.read({ [source.id] = true, [old] = true, [replacement] = true, [proxy] = true }, nil, savedScenes, full)
  local approved = approvedSceneMoves(record, records)
  local verified, issue = lighting.compare(source.lighting, current, old, proxy, source.id, replacement, approved)
  metrics:finish(span, verified and "ok" or "rejected")
  return verified, issue, approved, current
end

function Upgrade:additionalEndpoint(record, addresses, evidence, target, targetRegistry)
  local connection = self.hub.connection
  local current = connection and connection.config and legacyProfile.canonicalOrigin(connection.config.origin)
  local legacy
  if self.hub.installation then
    local relation
    relation, legacy, current = self.hub.installation:relation(record.gateway, evidence, addresses)
    if relation ~= "same" then
      return nil, relation == "separate" and "separate" or "connection"
    end
  elseif
    not current
    or not self.hub.online
    or record.gateway ~= self.coordinator
      and legacyProfile.gatewayOrigin(record.gateway, addresses or legacyProfile.networkAddresses()) ~= current
  then
    return nil, "connection"
  end
  local catalog = self.hub:catalogFor(record.source.family)
  if not catalog then
    return nil, "device"
  end
  local _, _, registry, known = catalog:loadDetails(record.source.entity, true)
  if not known then
    return nil, "device"
  end
  if record.endpoint and record.endpoint.entity then
    local _
    _, target, targetRegistry = sourceLoad(catalog, record.source)
    if target ~= record.endpoint.entity then
      return nil, "device"
    end
  end
  if target and (not registry or not targetRegistry) then
    return nil, "device"
  end
  return codec.object({
    origin = current,
    source_origin = legacy ~= current and legacy or nil,
    entity = target,
    source_registry = target and registry or nil,
    registry = targetRegistry or registry,
    unregistered = not registry or nil,
  })
end

local function sameEndpoint(expected, current)
  return expected
    and current
    and expected.origin == current.origin
    and expected.source_origin == current.source_origin
    and expected.entity == current.entity
    and expected.source_registry == current.source_registry
    and expected.registry == current.registry
    and expected.unregistered == current.unregistered
end

-- The direct scene plan an interrupted or new light migration can still run:
-- nil unless the staged scenes are intact and match this attempt.
local function resumableScenePlan(record, proxy, approvedMoves, currentLighting, revision)
  local source = record.source
  local scenePlan = source.family == "light"
    and lighting.directScenePlan(source.lighting, source.proxies[1].id, approvedMoves)
  if scenePlan then
    local intact, hasAddition, compatible = lighting.intactSceneStage(scenePlan, proxy, currentLighting)
    local eligible = intact
      and compatible
      and (
        not record.sceneAttempted and not hasAddition
        or record.sceneAttempted and (hasAddition or record.sceneAttempted ~= revision)
      )
    pcall(
      log.trace,
      log,
      "Scene migration resume: %s. Original members verified: %s. Staged addition: %s. Staged settings eligible: %s.",
      eligible and "eligible" or "manual review",
      tostring(intact == true),
      tostring(hasAddition == true),
      tostring(compatible == true)
    )
    scenePlan = eligible and scenePlan
  end
  return scenePlan
end

-- Why the reviewed connections cannot move yet, or nil.
local function additionalConnectionIssue(record, device, live)
  local source = record.source
  if not record.mappedConnections or not relays.canRestore(record, device, { edges = additionalEdges(live) }) then
    traceLegacy("check rejected: saved connections cannot be restored")
    return "Review the old and new driver connections in Composer before moving control."
  end
  for _, edge in ipairs(additionalEdges(live)) do
    if not movableRole(edge, source) then
      traceLegacy("check rejected: unreviewed original connection")
      return "An unreviewed connection is still present on the original driver."
    end
  end
  local problem = relays.destinationIssue(record, device, false)
  migrationCheck(not problem, "replacement connection layout")
  return problem
end

-- A lighting problem, with how to fix it in Composer.
local function lightingReviewMessage(record, message)
  local source = record.source
  return message
    .. " In Composer, open Agents → Advanced Lighting or the listed load group. Replace "
    .. source.name
    .. " with "
    .. record.name
    .. " and keep the saved settings, then return to Quick Setup to check your changes."
end

-- What must hold before an additional migration starts. Returns false after
-- recording on the record why it stops.
function Upgrade:additionalPreflight(plan, evidence, original, new, wrongCount)
  local record, device, proxy = plan.record, plan.device, plan.proxy
  local source = record.source
  if record.phase == PHASE.cutover then
    traceLegacy("stopped: interrupted cutover")
    error("Interrupted legacy cutover")
  end
  record.cutoverStep = nil
  if programmingBlock(source.programs, source) then
    traceLegacy("check rejected: saved programming")
    recover(record, "saved_programming")
    self:save()
    return false
  end
  if not lighting.complete(source.lighting) then
    traceLegacy("check rejected: saved lighting snapshot incomplete")
    recover(record, "saved_lighting")
    self:save()
    return false
  end
  if not sameEndpoint(record.endpoint, self:additionalEndpoint(record, nil, evidence)) then
    traceLegacy("check rejected: approved Home Assistant endpoint")
    record.phase, record.message =
      PHASE.attention,
      "Quick Setup could not verify the original Home Assistant connection and device. Check the connection and retry driver setup."
    self:save()
    return false
  end
  assert(
    migrationCheck(sameOriginal(record, original), "original before migration")
      and migrationCheck(blankStage(record, new, self.coordinator), "staged replacement identity")
      and migrationCheck(contract.integer(proxy) and not wrongCount, "replacement has its family's proxies")
      and migrationCheck(legacyProfile.gateway(original) == record.gateway, "original gateway still connected")
      and migrationCheck(
        installed.upgradeRevision(self.coordinator, device, source.family) == self.batch.revision,
        "staged driver release"
      ),
    "Review the staged legacy driver again."
  )
  return true
end

-- Moves the saved scenes to the replacement after cutover. Resolves true once
-- the moved scenes verify; otherwise records review or recovery and resolves
-- false.
function Upgrade:moveAdditionalScenes(plan)
  local record, device, proxy, scenePlan = plan.record, plan.device, plan.proxy, plan.scenePlan
  local previousSceneAttempt = plan.previousSceneAttempt
  local source = record.source
  self:showProgress("Moving the saved scenes to the new driver…")
  local span = metrics:start("migration.scene_move")
  local clearRemovalIntent
  local function readyForRemoval()
    return not self.closed
      and legacyProfile.gateway(source) == 0
      and contract.provider(device) == self.coordinator
      and additionalStatus(record)
  end
  return lighting
    .moveDirectScenes(
      scenePlan,
      source.proxies[1].id,
      proxy,
      function()
        return not self.closed
      end,
      previousSceneAttempt,
      function()
        if not readyForRemoval() then
          local rejected = deferred.new()
          rejected:reject({ reason = "replacement_feedback_lost" })
          return rejected
        end
        local receipt
        receipt, clearRemovalIntent = self:checkpointSceneRemoval(record)
        return receipt
      end,
      readyForRemoval
    )
    :next(function(result)
      metrics:finish(span, result.moved and "ok" or "rejected")
      if self.closed then
        return false
      end
      record.movingScenes = nil
      if result.moved then
        record.phase = PHASE.scene_transfer
        assert(additionalLighting(record, proxy, self.batch.records), "The moved scenes could not be verified.")
        assert(additionalStatus(record), "Replacement feedback was lost after the scene transfer.")
        record.sceneMoveVerified = true
        return true
      end
      pcall(
        log.warn,
        log,
        "Advanced Lighting migration stopped. Check: %s. Differing fields: %s.",
        result.reason,
        result.fields or "none identified"
      )
      if result.originalScenesVerified then
        if clearRemovalIntent then
          clearRemovalIntent()
        end
        record.sceneAttempted = result.stagedAddition and record.sceneAttempted or nil
        if self:restoreControl(record, result.stagedAddition) then
          if result.reason ~= "scene_checkpoint_unavailable" and result.reason ~= "replacement_feedback_lost" then
            record.lightingReview = true
            record.phase, record.message =
              PHASE.review,
              lightingReviewMessage(
                record,
                result.scene and ("Check " .. result.scene .. " in Composer.")
                  or "Quick Setup could not verify an automatic scene move."
              )
          end
        end
      else
        record.movingScenes = true
        recover(record, "scene_transfer")
      end
      self:save()
      return false
    end)
end

-- Releases the original's gateway once the cutover checkpoint is confirmed and
-- the lighting still verifies. Resolves whether it was released.
function Upgrade:releaseAdditionalGateway(plan, active)
  local record, proxy, scenePlan = plan.record, plan.proxy, plan.scenePlan
  local source = record.source
  record.cutoverStep = "release original gateway"
  return self:confirmCutover(record, active):next(function(confirmed)
    if
      not confirmed
      or not active()
      or self.closed
      or not migrationCheck(legacyProfile.gateway(source) == record.gateway, "original gateway before release")
    then
      return false
    end
    local verified, _, _, evidence = additionalLighting(record, proxy, self.batch.records, true)
    if scenePlan then
      local intact, _, compatible = lighting.intactSceneStage(scenePlan, proxy, evidence)
      verified = intact and compatible
    end
    if not migrationCheck(verified, "lighting before gateway release") then
      return false
    end
    traceLegacy("cutover checkpoint saved. Releasing the original gateway.")
    C4:Unbind(source.id, legacyProfile.gatewayLink(source).input)
    return migrationCheck(legacyProfile.gateway(source) == 0, "original gateway released")
  end)
end

-- Everything that must hold once control has moved to the replacement. Names
-- the first check that failed on the record before raising.
function Upgrade:verifyAdditionalCutover(plan, proof)
  local record, device, proxy, scenePlan = plan.record, plan.device, plan.proxy, plan.scenePlan
  local source, target = record.source, additionalLoad(record)
  local function verify(passed, check)
    if not passed then
      record.cutoverStep = check
    end
    return migrationCheck(passed, check)
  end
  record.cutoverStep = "verify project references after cutover"
  local current = assess.assess(source.id, { skipLighting = true })
  local liveProxy, wrongCount = replacementProxies(device, source.family)
  assert(
    verify(proof[1], "Home Assistant registry after cutover")
      and verify(liveProxy == proxy and not wrongCount, "replacement proxy after cutover")
      and verify(sameOriginal(record, current), "original identity after cutover")
      and verify(legacyProfile.gateway(current) == 0, "original gateway after cutover")
      and verify(contract.provider(device) == self.coordinator, "replacement provider after cutover")
      and verify(
        installed.upgradeRevision(self.coordinator, device, source.family) == self.batch.revision,
        "driver release after cutover"
      )
      and verify(additionalStatus(record), "replacement state after cutover")
      and verify(
        sameEndpoint(record.endpoint, self:additionalEndpoint(record, nil, proof[2])),
        "Home Assistant endpoint after cutover"
      )
      and verify(scenePlan or additionalLighting(record, proxy, self.batch.records), "lighting after cutover")
      and verify(additionalProgramming(source, current, device), "programming after cutover")
      and verify(
        self:checkOwnership(record, device, { entity_id = target }, nil, nil, proof[2]),
        "target ownership after cutover"
      )
      and verify(not additionalConnectionIssue(record, device, current), "connection layout after cutover"),
    "The replacement or its project references changed during cutover."
  )
end

-- The saved scenes, Programming and connections an additional migration
-- depends on. Notes on the plan the scene plan and whether references already
-- moved; returns false after recording the review or recovery the record needs.
function Upgrade:additionalDependencies(plan, original)
  local record, device, proxy = plan.record, plan.device, plan.proxy
  local source = record.source
  local verification = metrics:start("migration.dependencies")
  self:showProgress("Checking saved scenes and project references…")
  local ok, issue, approvedMoves, currentLighting = additionalLighting(record, proxy, self.batch.records)
  if record.sceneMoveVerified and not ok then
    metrics:finish(verification, "rejected")
    recover(record, "restored_control")
    self:save()
    return false
  end
  local references = source.lighting and source.lighting.members
  local referencesMoved = ok and references and (next(references.scenes) or next(references.groups))
  local scenePlan = not ok and resumableScenePlan(record, proxy, approvedMoves, currentLighting, self.batch.revision)
  record.lightingReview = nil
  if not additionalProgramming(source, original, device) then
    traceLegacy("check rejected: current programming references")
    issue = "In Composer Programming, move the listed actions to the new driver, then recheck."
  elseif launcher(source) and #miniApps.programmingSteps(source) > 0 then
    traceLegacy("check rejected: programming still uses a legacy mini-app")
    issue =
      "In Composer Programming, move the listed actions to the apps that replace the legacy mini-apps, then recheck."
  elseif not ok and not scenePlan then
    traceLegacy("stopped for scene review: automatic scene transfer unavailable")
    record.lightingReview = true
    issue = lightingReviewMessage(record, issue)
  else
    issue = additionalConnectionIssue(record, device, original)
  end
  metrics:finish(verification, issue and "rejected" or "ok")
  if issue then
    record.phase, record.message = PHASE.review, issue
    self:save()
    return false
  end
  record.message = nil
  traceLegacy("initial checks passed. Scene transfer: %s", scenePlan and "required" or "complete")
  plan.scenePlan, plan.referencesMoved = scenePlan or nil, referencesMoved
  return true
end

-- Selects the load on the replacement: the saved selection after releasing
-- the original, or a new selection that releases it just before applying.
function Upgrade:sendAdditionalSelection(plan, staged)
  local record, device = plan.record, plan.device
  local source, target = record.source, additionalLoad(record)
  local function releaseGateway(active)
    return self:releaseAdditionalGateway(plan, active)
  end
  local work
  if record.resumeSelection then
    work = releaseGateway(function()
      local live = project.device(device)
      return live
        and live.provider == 0
        and additionalIdentity(record, migrationSelection.read(device, record.settings, true))
    end):next(function(released)
      assert(released and not self.closed, "The original gateway could not be released for the saved selection.")
      self:bindReplacement(device, source.room_id, staged.input)
    end)
  else
    if staged.provider == 0 then
      self:bindReplacement(device, source.room_id, staged.input)
    end
    traceLegacy("replacement Coordinator binding verified")
    record.cutoverStep = "send replacement selection"
    work = self.hub.transfer:directLoad(device, source.family, target, record.deviceName, record.settings, {
      beforeApply = releaseGateway,
      applied = function()
        return not self.closed and legacyProfile.gateway(source) == 0 and additionalStatus(record, false)
      end,
    })
  end
  return work
end

-- Moves the remaining reviewed connections, then names both drivers.
function Upgrade:finishAdditionalTransfer(plan, scope)
  local record, device, proxy, scenePlan = plan.record, plan.device, plan.proxy, plan.scenePlan
  local source = record.source
  if next(record.mappedConnections) then
    record.cutoverStep = "transfer remaining connections"
    local moved = relays.move(record, device, false, function()
      record.relayStarted = true
      self:save()
    end)
    assert(migrationCheck(not moved.error, "connection transfer"), moved.error)
  end
  traceLegacy("cutover verified. Applying driver names.")
  self:showProgress("Applying driver names…")
  record.cutoverStep = nil
  record.phase = PHASE.naming
  record.retiredName = oldDriverName(source)
  self:save()
  -- Reuse the cutover proof only when no scene or connection writes
  -- intervened. Independently resumed naming always reads it again.
  local verifiedProxy = not scenePlan and not next(record.mappedConnections) and proxy or nil
  self:finishNaming(record, scope, verifiedProxy)
end

-- Moves control to the replacement: binds and selects it, releases the
-- original, verifies the result, moves scenes and connections, then names the
-- drivers.
function Upgrade:additionalCutover(plan, staged)
  local record, scenePlan = plan.record, plan.scenePlan
  local referencesMoved = plan.referencesMoved
  self:showProgress("Moving control to the new driver…")
  if referencesMoved then
    record.sceneMoveVerified = true
  end
  if scenePlan then
    -- Make the scene attempt durable with the gateway checkpoint. Director can
    -- still return this batch when the later removal intent must be checked.
    record.sceneAttempted, record.movingScenes = self.batch.revision, true
    record.sceneRemovalAttempt = (record.sceneRemovalAttempt or 0) + 1
  end
  record.phase = PHASE.cutover
  record.cutoverStep = "bind replacement to Coordinator"
  self:save()
  return self
    :sendAdditionalSelection(plan, staged)
    :next(function()
      self:showProgress("Waiting for the new driver to report its state…")
      traceLegacy("replacement selection accepted. Waiting for feedback.")
      record.cutoverStep = "read replacement feedback"
      return self:waitReady(record)
    end, function(problem)
      local reason = type(problem) == "table" and problem.kind
      if
        type(problem) == "table"
        and problem.step ~= "releasing"
        and (reason == "timeout" or reason == "configuration_unconfirmed" or reason == "target_changed")
      then
        local step = problem.step
        record.cutoverStep = "send replacement selection: " .. reason .. (step and " (" .. step .. ")" or "")
      end
      traceLegacy("check rejected: %s", record.cutoverStep)
      error(problem, 0)
    end)
    :next(function()
      if not self.closed then
        self:showProgress("Verifying the new driver and its project references…")
        traceLegacy("replacement feedback verified")
        record.cutoverStep = "read Home Assistant evidence after cutover"
        return deferred
          .all({
            self:verifyAdditionalRegistry(plan, "migration.post_cutover_registry"),
            self:additionalScope(plan, "migration.post_cutover_installation"),
          })
          :next(nil, function(failures)
            local failed = failures[1] and "registry lookup" or "installation identity"
            record.cutoverStep = "read Home Assistant evidence after cutover: " .. failed
            traceLegacy("post-cutover evidence read failed: %s", failed)
            error(failures, 0)
          end)
      end
    end)
    :next(function(proof)
      if self.closed then
        return
      end
      self:verifyAdditionalCutover(plan, proof)
      local sceneWork = scenePlan and self:moveAdditionalScenes(plan) or reply(true)
      return sceneWork:next(function(scenesVerified)
        if scenesVerified and not self.closed then
          return proof[2]
        end
      end)
    end)
    :next(function(scope)
      if scope and not self.closed then
        self:finishAdditionalTransfer(plan, scope)
      end
    end)
end

-- Reads the approved Home Assistant load's state, its registry identity and
-- the installation scope together, retrying one timed-out state read.
function Upgrade:readApprovedLoad(plan, scope, retried)
  local target = additionalLoad(plan.record)
  local checkedScope = scope and reply(scope) or self:additionalScope(plan, "migration.preflight_installation")
  local state = timeEvidence("migration.preflight_state", function()
    return readMigrationLoad(self.hub.connection, target)
  end)
  local registry = self:verifyAdditionalRegistry(plan, "migration.preflight_registry"):next(function(matches)
    assert(
      migrationCheck(matches, "Home Assistant registry identity"),
      "The reviewed Home Assistant device could not be verified."
    )
  end)
  return deferred.all({ state, registry, checkedScope }):next(function(results)
    traceLegacy("Home Assistant state and registry reads completed")
    return { state = results[1], evidence = results[3] }
  end, function(failures)
    local failure = failures[1]
    local kind = type(failure) == "table" and failure.migrationLoad
    if kind == "timeout" and not retried and not self.closed and not failures[2] and not failures[3] then
      traceLegacy("Home Assistant state read timed out before cutover. Checking state and identity again.")
      return self:readApprovedLoad(plan, nil, true)
    end
    traceLegacy(
      "Home Assistant evidence read failed: %s",
      loadRetryMessages[kind] and kind
        or failures[1] and "load state"
        or failures[2] and "registry lookup"
        or failures[3] and "installation identity"
        or "request rejected"
    )
    error(failures[1] or failures, 0)
  end)
end

-- Everything that must still hold just before control moves. Returns the
-- staged replacement.
function Upgrade:verifyAdditionalStage(plan, state, scope)
  local record, device = plan.record, plan.device
  local source, target = record.source, additionalLoad(record)
  local live, staged = assess.assess(source.id, { skipLighting = true }), project.device(device)
  assert(
    migrationCheck(
      -- Covers, sensors and the other families report their own states.
      contract.state(state, target) and state.state ~= "unavailable",
      "live Home Assistant load state"
    )
      and migrationCheck(sameOriginal(record, live), "original identity before cutover")
      and migrationCheck(blankStage(record, staged, self.coordinator), "replacement identity before cutover")
      and migrationCheck(legacyProfile.gateway(live) == record.gateway, "original gateway before cutover")
      and migrationCheck(
        sameEndpoint(record.endpoint, self:additionalEndpoint(record, nil, scope)),
        "Home Assistant endpoint before cutover"
      )
      and migrationCheck(
        installed.upgradeRevision(self.coordinator, device, source.family) == self.batch.revision,
        "driver release before cutover"
      )
      and migrationCheck(additionalProgramming(source, live, device), "programming before cutover")
      and not additionalConnectionIssue(record, device, live)
      and migrationCheck(
        self:checkOwnership(record, device, { entity_id = target }, nil, nil, scope),
        "target ownership before cutover"
      ),
    "The project or Home Assistant target changed."
  )
  traceLegacy("project preflight verified before gateway release")
  return staged
end

-- The scope and registry reads an additional migration repeats.
function Upgrade:additionalScope(plan, operation)
  local installation = self.hub.installation
  if installation then
    return timeEvidence(operation, function()
      local sources = {}
      for _, source in ipairs(assess.sources()) do
        sources[#sources + 1] = { file = source.file, legacy_provider = legacyProfile.gateway(source) }
      end
      return installation:prepare(sources, plan.record.gateway)
    end)
  end
  return reply({})
end

function Upgrade:verifyAdditionalRegistry(plan, operation)
  local record = plan.record
  local endpoint, source = record.endpoint, record.source
  return timeEvidence(operation, function()
    return self.hub:catalogFor(source.family):verifyEndpointRegistry(
      additionalLoad(record),
      endpoint.registry,
      endpoint.unregistered,
      endpoint.entity and source.entity,
      endpoint.source_registry
    )
  end)
end

-- A replacement Event or Select adds the original's event names before the
-- programming review, so Composer offers them to move the programming to. The
-- original stays connected throughout.
function Upgrade:declareProgrammingEvents(plan, staged, evidence)
  local record, device = plan.record, plan.device
  local source = record.source
  self:showProgress("Adding the original driver’s events to the new driver…")
  if staged.provider == 0 then
    self:bindReplacement(device, source.room_id, staged.input)
  end
  return self.hub.transfer:stageSettings(device, source.family, additionalLoad(record), record.settings):next(function()
    if self.closed then
      return
    end
    record.eventsDeclared = device
    self:save()
    return self:applyAdditional(record, device, evidence)
  end, function(failure)
    traceLegacy("check rejected: replacement events readback: %s", codec.encode(failure))
    if not self.closed then
      record.phase, record.message = PHASE.review, settingsTransferIssue(failure, record.settings, "Retry driver setup")
      self:save()
    end
  end)
end

-- Before anything is added for a player whose apps move to HA Media Apps,
-- the project must have a Universal Minidriver for each legacy mini-app's
-- app; until then the review names what to add in Composer. Returns the plan
-- addDrivers adds.
function legacyFlow.checkDrivers(_, record)
  if not launcher(record.source) then
    return nil
  end
  local plan = miniApps.plan(record.source)
  local steps = miniApps.composerSteps(plan)
  if steps then
    error({ review = steps }, 0)
  end
  return plan
end

-- After its replacement, such a player gets HA Media Apps, fed by the
-- replacement at once so it is this player's, and the app that replaces each
-- legacy mini-app on the same-numbered App input: all with the run's other new
-- drivers, before any original moves. An add that fails adds nothing more.
-- Room Player and Passthrough Mode are set when the player migrates.
function legacyFlow.addDrivers(self, record, device, plan)
  if not plan then
    return
  end
  self:showProgress("Adding HA Media Apps and the apps for the new driver…")
  return companion.ensure(record.source, replacementProxies(device, record.source.family)):next(function(switcher)
    return miniApps.add(plan, switcher)
  end)
end

-- A legacy player that only launches apps gets HA Media Apps beside its
-- replacement, with the original's Passthrough Mode and the room's other
-- player, before its apps and room output can move. The original stays
-- connected throughout.
function Upgrade:prepareCompanion(plan, evidence)
  local record, device = plan.record, plan.device
  self:showProgress("Setting up HA Media Apps for the new driver…")
  return companion.prepare(record.source, plan.proxy, record.roomPlayer):next(function()
    if not self.closed then
      return self:applyAdditional(record, device, evidence, true)
    end
  end, function(problem)
    traceLegacy("check rejected: HA Media Apps beside the replacement")
    if not self.closed then
      record.phase, record.message = PHASE.review, type(problem) == "string" and problem or tostring(problem)
      self:save()
    end
  end)
end

function Upgrade:applyAdditional(record, device, evidence, companionReady)
  self:showProgress("Checking the project and Home Assistant connection…")
  local plan = { record = record, device = device }
  if self.hub.installation and not evidence then
    return self:additionalScope(plan, "migration.preflight_installation"):next(function(result)
      if not self.closed then
        return self:applyAdditional(record, device, result, companionReady)
      end
    end)
  end
  local source, target = record.source, additionalLoad(record)
  -- Read the original topology before using the saved scene and connection plans.
  local original, new = assess.assess(source.id, { skipLighting = true }), project.device(device)
  local wrongCount
  plan.proxy, wrongCount = replacementProxies(device, source.family)
  if not self:additionalPreflight(plan, evidence, original, new, wrongCount) then
    return
  end
  local profile = legacyProfile.forSource(source)
  if
    not record.relayStarted and not relays.releaseAutobound(record, device, legacyProfile.autobindOutputs(profile))
  then
    traceLegacy("check rejected: automatic room connections remain")
    record.phase, record.message =
      PHASE.attention, "Review the extra connections on the replacement in Composer, then recheck migration."
    self:save()
    return
  end
  if profile and profile.eventVariable and record.settings and record.eventsDeclared ~= device then
    return self:declareProgrammingEvents(plan, new, evidence)
  end
  if launcher(source) and not companionReady then
    return self:prepareCompanion(plan, evidence)
  end
  if not self:additionalDependencies(plan, original) then
    return
  end
  plan.previousSceneAttempt = not not record.sceneAttempted
  local function reviewSettings(message)
    if not self.closed then
      record.phase, record.message = PHASE.review, message
      self:save()
    end
  end
  local feedbackMessage = "In Home Assistant, check that the light is available and supports the settings you reviewed."
    .. " The original stays connected. Return to Quick Setup to check your changes."
  local observed = self:readApprovedLoad(plan, evidence)
  return observed:next(function(proof)
    if self.closed then
      return
    end
    local state = proof.state
    if not record.settings then
      return self:additionalCutover(plan, self:verifyAdditionalStage(plan, state, proof.evidence))
    end
    local staged = self:verifyAdditionalStage(plan, state, proof.evidence)
    -- Light settings change how HA reports the load; other families' settings
    -- are driver-side only.
    local isLight = source.family == "light"
    if isLight and not compatibility.migrationFeedback(target, record.settings, state) then
      traceLegacy("check rejected: Home Assistant feedback for reviewed light settings")
      return reviewSettings(feedbackMessage)
    end
    if record.resumeSelection then
      return self:additionalCutover(plan, staged)
    end
    if staged.provider == 0 then
      -- A blank child needs the Coordinator link to save settings. Its load
      -- remains unselected until the original has released control.
      self:bindReplacement(device, source.room_id, staged.input)
    end
    return self.hub.transfer:stageSettings(device, source.family, target, record.settings):next(function()
      if self.closed then
        return
      end
      return self:readApprovedLoad(plan):next(function(current)
        if self.closed then
          return
        end
        if isLight and not compatibility.migrationFeedback(target, record.settings, current.state) then
          traceLegacy("check rejected: Home Assistant feedback after staging light settings")
          return reviewSettings(feedbackMessage)
        end
        return self:additionalCutover(plan, self:verifyAdditionalStage(plan, current.state, current.evidence))
      end)
    end, function(failure)
      traceLegacy("check rejected: replacement settings readback: %s", codec.encode(failure))
      return reviewSettings(settingsTransferIssue(failure, record.settings, "Continue migration"))
    end)
  end)
end

-- What keeps a staged legacy driver from continuing on the updated release,
-- or nil when its saved stage still verifies.
function Upgrade:legacyStageIssue(record, revision)
  -- A deleted replacement leaves no stage to verify; the retry adds a new one.
  if self:forgetDeletedReplacement(record) then
    return nil
  end
  -- Nothing was added for this driver yet, such as a player whose review
  -- waits for Universal Minidrivers: there is no stage to verify, and the run
  -- checks the project again from the start.
  if not record.destination then
    return nil
  end
  local source, device, batch = record.source, record.destination, self.batch
  local original = assess.assess(source.id, { skipPrograms = true })
  local replacement = device and project.device(device)
  if
    not migrationCheck(device, "saved replacement exists")
    or not migrationCheck(record.endpoint, "saved Home Assistant endpoint exists")
    or not migrationCheck(record.mappedConnections, "saved connections exist")
    or not migrationCheck(not record.relayStarted, "saved stage has not begun moving connections")
    or not migrationCheck(lighting.complete(source.lighting), "saved lighting snapshot")
    or not migrationCheck(not programmingBlock(source.programs, source), "saved programming after release update")
    or not migrationCheck(sameOriginal(record, original), "original identity after release update")
    or not migrationCheck(original.bindingsVerified, "original bindings after release update")
    or not migrationCheck(legacyProfile.gateway(original) == record.gateway, "original gateway after release update")
    or not migrationCheck(
      blankStage(record, replacement, self.coordinator),
      "replacement identity after release update"
    )
    or not migrationCheck(
      installed.upgradeRevision(self.coordinator, device, source.family) == revision,
      "replacement release after update"
    )
    or not migrationCheck(
      relays.canRestore(record, device, { edges = additionalEdges(original) }),
      "recoverable connections after release update"
    )
    or not migrationCheck(
      not relays.destinationIssue(record, device, false),
      "replacement connections after release update"
    )
  then
    return "staged_project"
  end
  if record.sceneMoveVerified or movedScenesNeedRecheck(record) then
    local proxy, other = C4:GetProxyDevicesById(device)
    if
      not migrationCheck(
        contract.integer(tonumber(proxy)) and not other,
        "replacement scene proxy after release update"
      )
      or not migrationCheck(
        additionalLighting(record, tonumber(proxy), batch.records),
        "saved scene membership after release update"
      )
    then
      return "staged_lighting"
    end
  elseif record.sceneAttempted then
    local proxy, other = C4:GetProxyDevicesById(device)
    proxy = tonumber(proxy)
    local plan = source.proxies[1]
      and lighting.directScenePlan(source.lighting, source.proxies[1].id, approvedSceneMoves(record, batch.records))
    if
      not migrationCheck(plan, "saved scene transfer plan")
      or not migrationCheck(contract.integer(proxy) and not other, "replacement scene proxy after release update")
    then
      return "staged_lighting"
    end
    if not migrationCheck(lighting.intactSceneStage(plan, proxy), "saved scene membership after release update") then
      return "staged_lighting"
    end
  end
  traceLegacy("saved stage verified on the updated release")
end

function legacyFlow.needsReleaseRecheck(record)
  return movedScenesNeedRecheck(record)
end

-- Every Legacy HA driver in the project can migrate.
function legacyFlow.upgradeable()
  return true
end

function legacyFlow.removalReview(_, record, source, original, new)
  if
    migrationCheck(sameSource(source, original), "original identity during removal review")
    and migrationCheck(original.name == record.retiredName, "retired name during removal review")
    and migrationCheck(legacyProfile.gateway(original) == 0, "original gateway released during removal review")
    and migrationCheck(#additionalEdges(original) == 0, "original connections clear during removal review")
    and migrationCheck(additionalProgramming(source, original, new.id), "programming verified during removal review")
  then
    return PHASE.ready, "Ready to remove in Composer."
  end
  return PHASE.blocked, "Keep this driver until its connections and programming are verified."
end

-- The legacy mini-apps listed for removal with their player (see
-- ha.migration-mini-apps).
function legacyFlow.removalRows(record)
  return launcher(record.source) and miniApps.removalRows(record.source, appsOf(record), record.retiredApps) or {}
end

-- The legacy mini-apps a launcher's migration retired, which keep it open
-- until the installer removes them too.
function legacyFlow.retiredDrivers(record)
  local retired = {}
  for _, entry in ipairs(launcher(record.source) and miniApps.originals(record.source, nil, record.retiredApps) or {}) do
    retired[#retired + 1] = entry.driver
  end
  return retired
end

local function reviewedPlan(record)
  local plan = {}
  for key, value in pairs(record) do
    if key == "source" then
      plan.source = {}
      for field, fact in pairs(value) do
        if field ~= "lighting" then
          plan.source[field] = fact
        end
      end
    else
      plan[key] = value
    end
  end
  return plan
end

-- The Room Player for a player whose apps move to HA Media Apps, from the
-- installer's choices (see companion.choose): a player, nil for none, or false
-- when the room has several and none of them was chosen.
function legacyFlow.roomPlayerChoice(record, chosen)
  if launcher(record.source) then
    return companion.choose(record.source, chosen)
  end
end

-- A Legacy HA record is unchanged when its plan, apart from the lighting
-- references, matches and those references still compare equal.
function legacyFlow.sameReview(current, record)
  return codec.encode(reviewedPlan(current)) == codec.encode(reviewedPlan(record))
    and lighting.compare(record.source.lighting, current.source.lighting)
end

-- A saved Legacy HA stage is rechecked on a new release until it is upgraded.
function legacyFlow.stageCheck(self, record)
  local phase = record.phase
  return (
    phase == PHASE.prepared
    or phase == PHASE.review
    or phase == PHASE.attention
    or legacyFlow.needsReleaseRecheck(record)
  ) and self.legacyStageIssue
end

-- Adds the Legacy HA methods to Upgrade and returns the Legacy HA flow functions.
function M.attach(target)
  for name, method in pairs(Upgrade) do
    assert(target[name] == nil, "duplicate Upgrade method " .. name)
    target[name] = method
  end
  return legacyFlow
end

return M
