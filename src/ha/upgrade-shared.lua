-- Helpers both migration flows use: the BP Switch upgrade in ha.switch-upgrade
-- and the Legacy HA migration in ha.legacy-migration.
local assess = require("ha.migration-assessment")
local MODE = require("ha.setup-page").MODE
local contract = require("ha.contract")
local deferred = require("deferred")
local families = require("ha.endpoint-families")
local log = require("lib.logging")
local migrationSelection = require("ha.migration-selection")
local project = require("ha.commissioning-project")
local lighting = require("ha.migration-lighting")
local states = require("ha.migration-states")
local ORIGIN = states.origin
local PHASE = states.phase
local REPLACEMENT = states.replacement

local M = {}

local function additionalLoad(record)
  return record.endpoint and record.endpoint.entity or record.source.entity
end

local function additionalIdentity(record, value)
  local target = additionalLoad(record)
  return value
    and value.stable
    and value.mode == MODE.device
    and value.key == target
    and value.load == target
    and not value.buttons
    and value.saved == true
    and (not record.settings or value.settings_verified == true)
end

local function traceLegacy(message, ...)
  pcall(log.trace, log, "Legacy migration " .. message, ...)
end

local function migrationCheck(passed, check)
  if not passed then
    traceLegacy("check rejected: %s", check)
  end
  return passed
end

local loadRetryMessages = {
  not_found = "Home Assistant couldn’t find the selected %s. Check that it appears and responds in Home Assistant before retrying.",
  unavailable = "The selected %s is unavailable in Home Assistant. Retry when it becomes available.",
  timeout = "Home Assistant took too long to report the state of the selected %s. Check that it responds in Home Assistant before retrying.",
  permission_denied = "The Home Assistant account couldn’t read the selected %s. Check its access before retrying.",
  disconnected = "Quick Setup couldn’t check the selected %s because Home Assistant was disconnected. Wait for it to reconnect before retrying.",
}

local function readMigrationLoad(connection, entity)
  return connection:readState(entity):next(function(state)
    if contract.state(state, entity) and state.state == "unavailable" then
      error({ migrationLoad = "unavailable" }, 0)
    end
    return state
  end, function(failure)
    if type(failure) == "table" and loadRetryMessages[failure.kind] then
      error({ migrationLoad = failure.kind }, 0)
    end
    error(failure, 0)
  end)
end

-- Why a new driver did not take the old driver's settings, naming the cause and
-- the settings involved so the installer knows what to check before `button`.
local function settingsTransferIssue(failure, settings, button)
  failure = type(failure) == "table" and failure or {}
  local function describe(names)
    local parts = {}
    for _, name in ipairs(names) do
      parts[#parts + 1] = name == contract.programmingEvents and "the original’s event names"
        or ("%s (%s)"):format(name, tostring(settings[name]))
    end
    return table.concat(parts, ", ")
  end
  local retry = " The original stays connected. Then choose " .. button .. "."
  local checkConnected =
    " In Composer, check that it shows Connected and that its Home Assistant input is connected to the Coordinator."
  if failure.reason == "settings_unsupported" then
    local all = {}
    for name in pairs(type(settings) == "table" and settings or {}) do
      all[#all + 1] = tostring(name)
    end
    table.sort(all)
    return "The new driver’s release cannot take settings from an older driver ("
      .. describe(all)
      .. "). Update the new driver to this suite’s release in Composer."
      .. retry
  elseif failure.reason == "target_refused" then
    return "The new driver already has a Home Assistant device or Entity ID, or is still applying one."
      .. " Clear its Entity ID in Composer Properties."
      .. retry
  elseif failure.kind == "timeout" then
    return "The new driver did not answer within 45 seconds." .. checkConnected .. retry
  elseif failure.step == "offline" then
    return "Home Assistant was disconnected. Wait for the Coordinator to show Connected." .. retry
  elseif failure.step == "unverified_binding" then
    return "The new driver is not connected to this Coordinator."
      .. " In Composer Connections, connect its Home Assistant input to the Coordinator."
      .. retry
  elseif failure.step == "busy" then
    return "Quick Setup was still setting up another driver. Wait a moment." .. retry
  elseif type(failure.rejected) == "table" and #failure.rejected > 0 then
    return "The new driver did not keep "
      .. describe(failure.rejected)
      .. ". Check these in its Composer Properties."
      .. retry
  end
  -- No setting was named, so none can be blamed.
  return "The new driver did not confirm the original’s settings." .. checkConnected .. retry
end

local sceneRecoveryMessage =
  "Quick Setup could not finish moving the lighting scenes and switching control to the new driver. Restore the project backup before continuing."
local restoredControlRecovery =
  "The original Home Assistant connection was restored. Restore the project backup to undo any reference changes."

-- Why a record needs the project backup restored, by the reason saved with it.
local recoveryMessages = {
  scene_transfer = sceneRecoveryMessage,
  restored_control = restoredControlRecovery,
  unverified_control = "Control could not be verified. Restore the project backup before continuing.",
  saved_programming = "Quick Setup cannot verify the saved programming for this replacement."
    .. " Restore the project backup to undo staging and any Composer edits.",
  saved_lighting = "Quick Setup cannot verify all saved lighting references for this replacement."
    .. " Restore the project backup before trying again.",
  updated_during_cutover = "The original driver’s connections were restored."
    .. " Restore the project backup before starting a new migration on the updated drivers.",
}

-- Puts the record in recovery for reason, one of recoveryMessages.
local function recover(record, reason)
  record.phase, record.recovery = PHASE.recovery, reason
  record.message = assert(recoveryMessages[reason], "unknown recovery reason")
end

-- A recovery whose scenes may already have moved, which a same-release check
-- can reopen.
local function movedScenesNeedRecheck(record)
  return record.phase == PHASE.recovery
    and record.recovery == "restored_control"
    and (record.sceneMoveVerified or record.sceneAttempted and record.source.family == "light")
end

local function sameProxies(a, b)
  if #a.proxies ~= #b.proxies then
    return false
  end
  for index, proxy in ipairs(a.proxies) do
    if proxy.id ~= b.proxies[index].id then
      return false
    end
  end
  return true
end

-- Reviewed settings are flat name-to-value tables.
local function sameSettings(a, b)
  if a == nil or b == nil then
    return a == b
  end
  for name, value in pairs(a) do
    if b[name] ~= value then
      return false
    end
  end
  for name in pairs(b) do
    if a[name] == nil then
      return false
    end
  end
  return true
end

local function sameSource(planned, now, buttonMigration)
  return now
    and now.family == planned.family
    and (buttonMigration or now.interfaces)
    and now.file == planned.file
    and now.version == planned.version
    and now.room_id == planned.room_id
    and (buttonMigration or now.entity == planned.entity)
    and now.mode == planned.mode
    and (
      planned.origin ~= ORIGIN.legacy
      or (
        now.origin == planned.origin
        and sameProxies(now, planned)
        and sameSettings(now.settings, planned.settings)
        and now.settingsMapped == planned.settingsMapped
      )
    )
end

local function sameStage(record, device)
  return device
    and device.family == record.source.family
    and device.room_id == record.source.room_id
    and (device.name == record.name or (record.stageNames and device.name == record.source.name))
end

local function sameOriginal(record, current)
  return sameSource(record.source, current, record.buttonBehavior)
    and (current.name == record.source.name or (record.stageNames and current.name == record.retiredName))
    and current.entity == record.source.entity
end

-- A peer whose selection could not be read might use any device, so it blocks
-- every migration until checked; its message says so rather than naming a
-- duplicate.
local function ownershipMessage(peer, originalConnected)
  local label = peer and peer.name and assess.deviceLabel(peer.name, peer.room)
  local instruction
  if label and peer.selected == nil then
    instruction = "Quick Setup could not read which Home Assistant device "
      .. label
      .. " uses. In Composer, check its connections and its selected device, then refresh the list."
  else
    instruction = (
      label and ("In Composer, check the Home Assistant device used by " .. label .. ".")
      or "In Composer, check whether another Home Assistant driver uses this device."
    ) .. " Resolve any duplicate control before continuing."
  end
  return instruction .. (originalConnected and " The original stays connected." or "")
end

-- How to move one event's script to its equivalent on the replacement. An
-- action in it that uses the original must use the replacement instead.
local function copyScriptStep(moveTo, replacement, original)
  return "Copy this event’s script to "
    .. (moveTo and ("the " .. moveTo .. " event") or "the matching event")
    .. " on "
    .. replacement
    .. ". Change any action in it that uses "
    .. original
    .. " to use "
    .. replacement
    .. " and keep everything else unchanged, then remove the actions from this event on "
    .. original
    .. "."
end

-- In the migration result, a review row's programming steps name the exact
-- drivers to edit in Composer.
local function resultStep(row, entry)
  local replacement = assess.deviceLabel(row.replacement, row.room)
  local original = assess.deviceLabel(row.oldDriver or row.name, row.room)
  local count = entry.count or 0
  if entry.moveTimer then
    return "Copy the Timer Agent action to the "
      .. tostring(entry.event or ("Event " .. tostring(entry.eventId)))
      .. " event on "
      .. replacement
      .. ". Keep the same timer, then remove the action from the old driver."
  elseif entry.target then
    return copyScriptStep(entry.moveTo, replacement, original)
  elseif entry.action and row.family then
    return "Under Commands, choose Device Specific Command → "
      .. entry.action
      .. ". In Script Actions, keep "
      .. (count > 1 and ("exactly " .. count .. " copies") or "one copy")
      .. " for "
      .. replacement
      .. " in the original position in the script. Remove any matching actions for "
      .. original
      .. "."
  elseif entry.action then
    return "Under Commands, select Device Specific Command → "
      .. entry.action
      .. ". Drag "
      .. (count > 1 and (count .. " copies of the action") or "the action")
      .. " into Script Actions"
      .. (entry.addOnly and "" or (", then remove the matching action for " .. original))
      .. "."
  end
  return entry.instruction
end

local function resultSteps(row)
  if row.state ~= "review" or not row.replacement or row.replacement == "" then
    return
  end
  for _, entry in ipairs(row.details or {}) do
    entry.instruction = resultStep(row, entry)
  end
end

local function reply(promiseValue)
  local promise = deferred.new()
  promise:resolve(promiseValue)
  return promise
end

-- What a Switch's own selection means for the original's Home Assistant device.
local function status(device, source)
  local ok, statusReply = pcall(SendUIRequest, device, "HA_SWITCH_UPGRADE_STATUS", { ENTITY = source.entity })
  return ok and type(statusReply) == "string" and statusReply:match("^<upgrade>(%a+)</upgrade>$") or REPLACEMENT.unknown
end

local function blankStage(record, device, coordinator)
  if record.source.origin == ORIGIN.legacy then
    local selection = device
      and migrationSelection.read(device.id, record.resumeSelection and record.settings, record.resumeSelection)
    local passed = sameStage(record, device)
      and (device.provider == 0 or device.provider == coordinator)
      and selection
      and selection.stable
      and (
        selection.key == ""
        or record.resumeSelection and device.provider == 0 and additionalIdentity(record, selection)
      )
    if not passed then
      -- Which part failed, without names or selections.
      traceLegacy(
        "staged identity: found %s, family %s, room %s, name %s, provider %s, selection %s, stable %s, blank %s",
        device ~= nil,
        device ~= nil and device.family == record.source.family,
        device ~= nil and device.room_id == record.source.room_id,
        device ~= nil and device.name == record.name,
        device ~= nil and (device.provider == 0 or device.provider == coordinator),
        selection ~= nil,
        selection ~= nil and selection.stable,
        selection ~= nil and selection.key == ""
      )
    end
    return passed
  end
  return sameStage(record, device)
    and device.selected == ""
    and (device.provider == 0 or device.provider == coordinator)
    and (record.buttonBehavior ~= nil or status(device.id, record.source) == REPLACEMENT.blank)
end

local function oldDriverSuffix(id)
  return " (old driver " .. id .. ")"
end

local function oldDriverName(source)
  local suffix = oldDriverSuffix(source.id)
  if type(source.name) == "string" and #source.name + #suffix <= 128 then
    return source.name .. suffix
  end
  return "Old " .. families.noun(source.family) .. " driver " .. source.id
end

-- Whether source.name is already the old driver's name oldDriverName gives
-- it, so naming it again would add a second suffix.
local function isOldDriverName(source)
  local suffix = oldDriverSuffix(source.id)
  return type(source.name) == "string"
    and (
      source.name:sub(-#suffix) == suffix or source.name == oldDriverName({ id = source.id, family = source.family })
    )
end

local function hasProgrammingWork(programs)
  return not programs.readable or programs.truncated == true or #programs.attached + #programs.incoming > 0
end

-- The sibling Legacy HA lights in this batch whose staged replacements a scene
-- may already use, by original driver and proxy ID.
local function approvedSceneMoves(record, records)
  local approved = {}
  for _, peer in ipairs(records or {}) do
    local sibling = peer.source
    if
      peer ~= record
      and peer.destination
      and sibling.origin == ORIGIN.legacy
      and sibling.family == "light"
      and lighting.complete(sibling.lighting)
      and #sibling.proxies == 1
    then
      local destination = project.device(peer.destination)
      if
        destination
        and (
          sameStage(peer, destination)
          or peer.namesVerified
            and destination.name == sibling.name
            and destination.family == sibling.family
            and destination.room_id == sibling.room_id
        )
      then
        local peerProxy, extra = C4:GetProxyDevicesById(peer.destination)
        peerProxy = tonumber(peerProxy)
        if contract.integer(peerProxy) and not extra then
          approved[sibling.id], approved[sibling.proxies[1].id] = peer.destination, peerProxy
        end
      end
    end
  end
  return approved
end

-- A replacement's first proxy, as Director reports it now, and whether its
-- proxies differ in number from those its family declares.
local function replacementProxies(device, family)
  local proxies = { C4:GetProxyDevicesById(device) }
  return tonumber(proxies[1]), #proxies ~= assess.proxyCount(family)
end

-- The replacement device, its first proxy and whether its proxy count is wrong.
local function replacementDevice(record)
  local device = record.destination
  local new = device and project.device(device)
  local proxy, wrongCount
  if device then
    proxy, wrongCount = replacementProxies(device, record.source.family)
  end
  return new, proxy, wrongCount
end

M.blankStage = blankStage
M.copyScriptStep = copyScriptStep
M.hasProgrammingWork = hasProgrammingWork
M.loadRetryMessages = loadRetryMessages
M.settingsTransferIssue = settingsTransferIssue
M.migrationCheck = migrationCheck
M.movedScenesNeedRecheck = movedScenesNeedRecheck
M.recover = recover
M.oldDriverName = oldDriverName
M.isOldDriverName = isOldDriverName
M.ownershipMessage = ownershipMessage
M.readMigrationLoad = readMigrationLoad
M.replacementDevice = replacementDevice
M.replacementProxies = replacementProxies
M.reply = reply
M.restoredControlRecovery = restoredControlRecovery
M.resultSteps = resultSteps
M.sameOriginal = sameOriginal
M.sameSource = sameSource
M.sameStage = sameStage
M.sceneRecoveryMessage = sceneRecoveryMessage
M.traceLegacy = traceLegacy
M.status = status
M.additionalLoad = additionalLoad
M.approvedSceneMoves = approvedSceneMoves
M.additionalIdentity = additionalIdentity

return M
