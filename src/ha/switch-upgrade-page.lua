local Upgrade = require("ha.switch-upgrade")
local assess = require("ha.migration-assessment")
local legacyProfile = require("ha.legacy-driver-profile")
local deferred = require("deferred")
local deviceData = require("ha.device-data")
local setupPage = require("ha.setup-page")
local page = require("lib.ui.page")
local project = require("ha.commissioning-project")
local log = require("lib.logging")
local states = require("ha.migration-states")
local ORIGIN = states.origin
local PHASE = states.phase
local metrics = require("ha.performance").shared
local M = {}

-- The device lists a migration reads: the lights and switches list, plus the
-- list of each other family with a legacy driver in the project.
local function catalogs(owner)
  if not owner.catalog then
    return {}
  end
  local list, seen = { owner.catalog }, { [owner.catalog] = true }
  local ok, sources = pcall(assess.sources, nil, true)
  for _, source in ipairs(ok and sources or {}) do
    -- Each family the driver can move to, so the scan can tell which one fits.
    for _, family in ipairs(source.origin == ORIGIN.legacy and legacyProfile.families(source) or {}) do
      local catalog = owner:catalogFor(family)
      if catalog and not seen[catalog] then
        seen[catalog] = true
        list[#list + 1] = catalog
      end
    end
  end
  return list
end

local function verified(list)
  for _, catalog in ipairs(list) do
    if not catalog:hasVerifiedSnapshot() then
      return false
    end
  end
  return true
end

function M.install(current)
  -- A legacy Blind's family depends on its Home Assistant device, so every
  -- assessment reads it from the Coordinator's device lists, Quick Setup's
  -- included, whether or not this page has opened.
  assess.setFamilyCheck(function(entity, family)
    local owner = current()
    local catalog = owner and owner:catalogFor(family)
    return catalog ~= nil and catalog:exactLoadChoice(entity, family) ~= nil
  end)
  local register = setupPage.commands(current)
  local function upgrade(owner)
    if not owner.switchUpgrade then
      owner.switchUpgrade = Upgrade.new(owner, function(result)
        page.send("HA_SWITCH_UPGRADE_PROGRESS", result)
      end)
    end
    return owner.switchUpgrade
  end
  register("HA_SWITCH_UPGRADE", "HA_SWITCH_UPGRADE_REPLY", function(owner, params, done)
    local scan = params.action == "scan"
    local read = params.action == "availability" or params.action == "status"
    local wizard = not read and upgrade(owner)
    local function run(evidence)
      if read then
        wizard = upgrade(owner)
      end
      if params.action == "availability" then
        local result = wizard:availability()
        if result.pending and params.includeStatus == true then
          wizard:traceSavedRecovery()
          result.status = wizard:state()
        end
        return result
      elseif params.action == "status" then
        wizard:traceSavedRecovery()
        return wizard:state()
      elseif params.action == "scan" then
        local revision, waiting = wizard:scanReadiness()
        if waiting then
          return { waiting = waiting }
        end
        local rows = wizard:list(evidence, revision)
        return { rows = rows, pending = #rows == 0 and wizard:availability().pending or nil }
      elseif params.action == "review" then
        return wizard:review(params.selected, evidence)
      elseif params.action == "start" then
        return wizard:start(params.token, params.backup, evidence, params.roomPlayers)
      elseif params.action == "resume" then
        return wizard:resume(params.token, params.reviewed)
      elseif params.action == "finish_names" then
        return wizard:finishNames(params.token, params.manual, params.tested, evidence)
      elseif params.action == "move_relays" then
        return wizard:moveManualRelays(params.token, params.manual, params.confirmed)
      elseif params.action == "approve_target" then
        return wizard:approveTarget(params.token, params.manual, params.key, params.accepted)
      elseif params.action == "recheck_connections" then
        return wizard:recheckConnections(params.token, params.manual)
      elseif params.action == "review_removal" then
        return wizard:reviewRemoval(params.tested, params.referencesReviewed, evidence, params.scope)
      end
      return { error = "Refresh the switch driver list to continue." }
    end
    local function respond(evidence)
      local span
      if read then
        span = metrics:start("migration." .. params.action)
        pcall(log.trace, log, "Quick Setup migration %s request received", params.action)
      end
      -- One request is one pass: its checks read each driver's identity once.
      local ok, response = pcall(deviceData.pass, run, evidence)
      if not ok then
        -- The installer sees only the message below; the log keeps the cause.
        pcall(log.warn, log, "Quick Setup migration %s failed: %s", params.action, tostring(response))
      end
      if read then
        metrics:finish(span, ok and "ok" or "failed")
        local result = not ok and "project read failed"
          or (response.pending or response.saved) and "saved migration"
          or "project checked"
        pcall(log.trace, log, "Quick Setup migration %s reply prepared (%s)", params.action, result)
      end
      done(
        ok and response
          or { error = "Control4 could not verify the project. Refresh the switch driver list to try again." }
      )
    end
    local reviewing = scan or params.action == "review" or params.action == "start"
    local scopeRequired = reviewing
    if params.action == "finish_names" or params.action == "review_removal" then
      for _, record in ipairs(wizard.batch and wizard.batch.records or {}) do
        if
          record.source.origin == ORIGIN.legacy and (record.phase == PHASE.naming or record.phase == PHASE.upgraded)
        then
          scopeRequired = true
          break
        end
      end
    end
    local function prepare()
      if owner.online and scopeRequired and owner.installation then
        local ok, work = pcall(function()
          local inventory = project.inventory(true)
          return owner.installation:prepare(inventory):next(function(scope)
            scope.inventory = inventory
            return scope
          end)
        end)
        if ok then
          return work:next(respond, function()
            respond()
          end)
        end
      end
      respond()
    end
    if scan then
      local ok, _, waiting = pcall(wizard.scanReadiness, wizard)
      if not ok then
        done({ error = "Could not read the installed driver versions. Refresh the list to try again." })
        return
      elseif waiting then
        done({ waiting = waiting })
        return
      end
    end
    -- Status and availability reads never refresh a device list.
    local lists = not read and catalogs(owner) or {}
    local refresh = scan and params.refresh == true
    local resume = params.action == "resume"
    local migration = params.action == "start" and wizard.preview or resume and wizard.batch
    for _, record in ipairs(migration and migration.records or {}) do
      if
        record.source.origin == ORIGIN.legacy
        and record.phase ~= PHASE.upgraded
        and record.phase ~= PHASE.recovery
      then
        refresh = not resume or not verified(lists)
        break
      end
    end
    if owner.online and (refresh or (scopeRequired and params.action ~= "start") and not verified(lists)) then
      local reads = {}
      for _, catalog in ipairs(lists) do
        reads[#reads + 1] = catalog:refresh(refresh)
      end
      deferred.all(reads):next(prepare, function(failures)
        local _, problem = next(failures)
        if scan and (not owner.online or type(problem) == "table" and problem.kind == "disconnected") then
          done({ waiting = "home_assistant" })
        else
          done({
            error = "Could not load the Home Assistant device list. Check the connection and try again.",
          })
        end
      end)
    else
      prepare()
    end
  end)
end

return M
