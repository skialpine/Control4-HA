-- Helpers both migration flows use: the BP Switch upgrade in ha.switch-upgrade
-- and the Legacy HA migration in ha.legacy-migration.
local assess = require("ha.migration-assessment")
local codec = require("ha.codec")
local contract = require("ha.contract")
local deferred = require("deferred")
local families = require("ha.endpoint-families")
local log = require("lib.logging")
local migrationSelection = require("ha.migration-selection")
local project = require("ha.commissioning-project")
local selection = require("ha.selection")
local metrics = require("ha.performance").shared
local states = require("ha.migration-states")
local ORIGIN = states.origin
local REPLACEMENT = states.replacement

local M = {}

local function additionalLoad(record)
  return record.endpoint and record.endpoint.entity or record.source.entity
end

local function additionalIdentity(record, value)
  local target = additionalLoad(record)
  return value
    and value.stable
    and value.mode == "Home Assistant device"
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

local sceneRecoveryMessage =
  "Quick Setup could not finish moving the lighting scenes and switching control to the new driver. Restore the project backup before continuing."
local restoredControlRecovery =
  "The original Home Assistant connection was restored. Restore the project backup to undo any reference changes."

local function movedScenesNeedRecheck(record)
  return (record.sceneMoveVerified or record.sceneAttempted and record.source.family == "light")
    and record.message == restoredControlRecovery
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

-- The device shown in the room carries the project name: its proxy, or the
-- driver itself when the original has no proxy.
local function namedDevice(source)
  return source.proxies[1] and source.proxies[1].id or source.id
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

local function ownershipMessage(peer, originalConnected)
  local label = peer and peer.name and assess.deviceLabel(peer.name, peer.room)
  local instruction = label and ("In Composer, check the Home Assistant device used by " .. label .. ".")
    or "In Composer, check whether another Home Assistant driver uses this device."
  return instruction
    .. " Resolve any duplicate control before continuing."
    .. (originalConnected and " The original stays connected." or "")
end

local function reply(promiseValue)
  local promise = deferred.new()
  promise:resolve(promiseValue)
  return promise
end

local function status(device, source, reservationOnly)
  local ok, reply = pcall(SendUIRequest, device, "HA_SWITCH_UPGRADE_STATUS", {
    SOURCE = tostring(source.id),
    ENTITY = source.entity,
    RESERVATION_ONLY = reservationOnly and "true" or nil,
  })
  return ok and type(reply) == "string" and reply:match("^<upgrade>(%a+)</upgrade>$") or "unknown"
end

local function blankStage(record, device, coordinator)
  if record.source.origin == ORIGIN.legacy then
    local selection = device
      and migrationSelection.read(device.id, record.resumeSelection and record.settings, record.resumeSelection)
    return sameStage(record, device)
      and (device.provider == 0 or device.provider == coordinator)
      and selection
      and selection.stable
      and (
        selection.key == ""
        or record.resumeSelection and device.provider == 0 and additionalIdentity(record, selection)
      )
  end
  return sameStage(record, device)
    and device.selected == ""
    and (device.provider == 0 or device.provider == coordinator)
    and (record.buttonBehavior ~= nil or status(device.id, record.source) == REPLACEMENT.blank)
end

local function oldDriverName(source)
  local suffix = " (old driver " .. source.id .. ")"
  if type(source.name) == "string" and #source.name + #suffix <= 128 then
    return source.name .. suffix
  end
  return "Old " .. families.noun(source.family) .. " driver " .. source.id
end

local function hasProgrammingWork(programs)
  return not programs.readable or programs.truncated == true or #programs.attached + #programs.incoming > 0
end

local function approvedActions(reference)
  local names, total = codec.object({}), 0
  for position, command in pairs(reference.positions or {}) do
    local action = ({ ["Turn On"] = "TurnOn", ["Turn Off"] = "TurnOff" })[command] or command
    names[position], total = action, total + 1
  end
  return total == reference.actionCount and codec.encode(names) or nil
end

local function programmingBlock(programs, source)
  if not programs.readable or programs.truncated then
    return "Quick Setup could not read all saved programming. Refresh the list to check again."
  end
  local timers = {}
  for _, reference in ipairs(programs.attached) do
    if not reference.timerScript or timers[reference.event] then
      local item = assess.programReference(reference, source)
      return "Quick Setup cannot verify how to move the programming on "
        .. item.location
        .. " → "
        .. (item.event or "Event " .. item.eventId)
        .. ". The original stays in place."
    end
    timers[reference.event] = true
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

-- The replacement device and its single proxy, as Director reports them now.
local function replacementDevice(record)
  local device = record.destination
  local new = device and project.device(device)
  local proxy, extraProxy
  if device then
    proxy, extraProxy = C4:GetProxyDevicesById(device)
    proxy = tonumber(proxy)
  end
  return new, proxy, extraProxy
end

M.approvedActions = approvedActions
M.blankStage = blankStage
M.hasProgrammingWork = hasProgrammingWork
M.loadRetryMessages = loadRetryMessages
M.migrationCheck = migrationCheck
M.movedScenesNeedRecheck = movedScenesNeedRecheck
M.namedDevice = namedDevice
M.oldDriverName = oldDriverName
M.ownershipMessage = ownershipMessage
M.programmingBlock = programmingBlock
M.readMigrationLoad = readMigrationLoad
M.replacementDevice = replacementDevice
M.reply = reply
M.restoredControlRecovery = restoredControlRecovery
M.sameOriginal = sameOriginal
M.sameSource = sameSource
M.sameStage = sameStage
M.sceneRecoveryMessage = sceneRecoveryMessage
M.timeEvidence = timeEvidence
M.traceLegacy = traceLegacy
M.status = status
M.additionalLoad = additionalLoad
M.additionalIdentity = additionalIdentity

return M
