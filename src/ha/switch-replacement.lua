-- The replacement side of Quick Setup's switch migration. The Coordinator asks
-- each Switch for its selection status, and asks the blank replacement it added
-- to copy the original's button settings. Nothing here starts a migration.
local MODE = require("ha.setup-page").MODE
local assess = require("ha.migration-assessment")
local contract = require("ha.contract")
local ids = require("ha.identities")
local project = require("ha.commissioning-project")
local prototype = require("ha.prototype-selection")
local REPLACEMENT = require("ha.migration-states").replacement
local M = {}

-- Copies the original's Button behavior and LED Behavior to this blank
-- replacement. Returns why it could not, or nil once both are set.
local function copySettings(owner, id)
  if not owner or owner.pending or owner.working then
    return "The new driver was still starting or choosing a device."
  end
  if owner.config then
    return "The new driver already has a Home Assistant device."
  end
  local source = contract.integer(id) and assess.assess(id, { skipPrograms = true })
  local behavior = source and source.family == "switch" and prototype.switchButtonBehavior(source.mode)
  if not behavior then
    return "The original’s Operation Mode could not be read."
  end
  local coordinator = tonumber(C4:GetBoundProviderDevice(id, ids.lightCoordinatorBinding))
  local replacement = coordinator and coordinator > 0 and project.device(tonumber(C4:GetDeviceID()))
  if not replacement or replacement.provider ~= coordinator then
    return "The new driver is not connected to the original’s Home Assistant Connection."
  end
  if replacement.room_id ~= source.room_id then
    return "The new driver is in a different room from the original."
  end
  local existing, led = Properties["Button behavior"], Properties["LED Behavior"]
  if existing ~= MODE.automatic and existing ~= behavior then
    return "The new driver’s Button behavior was changed to " .. tostring(existing) .. ", so Quick Setup left it."
  end
  if source.ledBehavior and led ~= "Use Device Setting" and led ~= source.ledBehavior then
    return "The new driver’s LED Behavior was changed to " .. tostring(led) .. ", so Quick Setup left it."
  end
  UpdateProperty("Button behavior", behavior, true)
  if source.ledBehavior then
    UpdateProperty("LED Behavior", source.ledBehavior)
  end
  if
    Properties["Button behavior"] ~= behavior
    or (source.ledBehavior and Properties["LED Behavior"] ~= source.ledBehavior)
  then
    return "The new driver did not keep the copied settings."
  end
end

-- What this Switch's own selection means for the original's Home Assistant
-- device.
local function status(owner, entity)
  if not owner or not contract.entity(entity) or owner.pending or owner.working then
    return REPLACEMENT.unknown
  end
  local load = owner.config and owner.config.controlled_load
  if not owner.config then
    return REPLACEMENT.blank
  elseif not load or load.entity_id ~= entity then
    return REPLACEMENT.occupied
  end
  local facts = owner.consumer.readiness:view(entity)
  return facts.evidence_ready and facts.available and owner:mode() == MODE.device and REPLACEMENT.ready
    or REPLACEMENT.matching
end

function M.install(current)
  UIR.suppressDebug.HA_SWITCH_COPY_SETTINGS = true
  UIR.HA_SWITCH_COPY_SETTINGS = function(params)
    local refusal = copySettings(current(), params and tonumber(params.SOURCE))
    return refusal and "<refused>" .. refusal .. "</refused>" or "<upgrade>copied</upgrade>"
  end
  UIR.suppressDebug.HA_SWITCH_UPGRADE_STATUS = true
  UIR.HA_SWITCH_UPGRADE_STATUS = function(params)
    return "<upgrade>" .. status(current(), params and params.ENTITY) .. "</upgrade>"
  end
end

return M
