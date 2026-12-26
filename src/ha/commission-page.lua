-- Coordinator tab. List and preview have no project writes; only Apply consumes
-- a current preview. Each response belongs to the tab request that made it.
local codec = require("ha.codec")
local contract = require("ha.contract")
local page = require("ha.setup-page")
local view = require("lib.ui.page")
local Choices = require("ha.choices")
local metrics = require("ha.performance").shared
local M = {}
function M.connectionChanged(online)
  view.send(online and "HA_ADD_CONNECTED" or "HA_ADD_DISCONNECTED", {})
end

-- Every Quick Setup reason reads the same wherever it shows: as a reply's
-- error or on one device's row. The page shows this text and keeps none.
-- Reasons shared with Device Setup, such as a changed device list, use its
-- wording.
local reasons = {
  repair_unconfirmed = "The replacement could not be verified. Cancel and refresh to check the saved source.",
  preview_required = "Review the devices again before adding them.",
  preview_changed = "The project or its devices changed. Review the devices again.",
  review_required = "Review the matching devices before adding anything.",
  room_changed = "The selected room changed. Choose a room and review the devices again.",
  duplicate_selection = "The same device was selected twice. Keep one entry and review the devices again.",
  duplicate_name = "Two selected devices have the same Control4 name and room. Change one name or room and review again.",
  invalid_request = "Choose a device, a room and a name, then review the devices again.",
  name_required = "Enter a Control4 name for the selected device and review again.",
  multiple_receipts = "More than one earlier attempt matches this device. In Composer, check which driver was added before trying again.",
  retired = "The connection restarted. Review the devices again.",
  project_unavailable = "Could not check which devices already have a Control4 driver. Refresh the list to try again.",
  multiple_matches = "More than one project device matches. In Composer, check which driver should control this Home Assistant device, then review again.",
  unresolved_add = "An earlier attempt could not confirm this addition. Check the project and review again.",
  recovered_candidate = "Quick Setup found the driver an earlier attempt added. Confirm to finish its setup.",
  different_device_or_coordinator = "This device matches another setup in the project. Check its existing setup.",
  button_device_match = "The listed Control4 driver already uses this device’s buttons. Check its setup before adding another driver.",
  name_in_use = "The room already has a device with this name. Choose a different name.",
  project_identity_unreadable = "Check the existing devices in the Control4 project before adding another.",
  receipt_limit = "This HA Extend Connector has recorded as many additions as it can. Add this driver in Composer, then choose its device in Device Setup.",
  light_add_unverified = "Quick Setup added an older Light driver. Choose Update Drivers in the Actions of HA Extend Connector, then review again.",
  retained_add_unverified = "Quick Setup added an older driver. Choose Update Drivers in the Actions of HA Extend Connector, then review again.",
  add_unconfirmed = "Check the project before trying again. The device may have been added.",
  driver_not_carried = "This HA Extend Connector doesn’t include the driver for this device. Choose Update Drivers in its Actions, then review again.",
  driver_install_failed = "The controller couldn’t save this driver in its driver store. The Lua output of HA Extend Connector shows the controller’s reason. Fix it, then review again.",
  add_rejected = "The controller declined to add this driver. Choose Update Drivers in the Actions of HA Extend Connector, then review again.",
  bind_unconfirmed = "The device was added. Check its Coordinator connection before finishing setup.",
  configuration_unconfirmed = "The device was added but has not confirmed its setup. Review the devices again to finish setting it up.",
  target_changed = "The new driver did not take this Home Assistant device. Review the devices again to finish its setup.",
  project_changed = "The project changed during setup. Review the devices again.",
  rejected = "Home Assistant declined to prepare this device. Check it in Home Assistant, then review the devices again.",
  invalid_response = "Home Assistant sent an unexpected reply. Check the device in Home Assistant, then review the devices again.",
  timeout = "Home Assistant or the controller took too long to respond. Check their connections and try again.",
  legacy_switch_match = "An older switch driver already controls this device. Review its replacement in Migrate older drivers at the top of Quick Setup.",
  legacy_switch_unconfirmed = "Check the older switch driver’s Home Assistant device in Properties before adding another control.",
  legacy_light_match = "An older light driver already controls this device. Review its settings, scenes and linked controls in Migrate older drivers at the top of Quick Setup.",
  legacy_light_unconfirmed = "Check which Home Assistant device the older light driver controls in Properties. Choose Back to edit, then uncheck this device to continue with the others.",
}
-- An older driver of every other family: what it is called, and what to
-- review on it before adding another driver for its Home Assistant device.
local legacyFamilies = {
  binary_sensor = { "binary sensor", "contact connections and Programming" },
  sensor = { "sensor", "units, temperature or humidity connections, and Programming" },
  fan = { "fan", "speed settings, keypad connections and Programming" },
  blinds = { "blinds", "position mode, keypad connections and Programming" },
  garage = { "garage door", "door relays, limit contacts, keypad connections and Programming" },
  climate = { "thermostat", "setpoints, mode and hold settings, and Programming" },
  lock = { "lock", "lock settings, connections and Programming" },
  alarm_control_panel = { "alarm panel", "room, partition, zone and arming settings" },
  media_player = { "media player", "room routing, sources and remote controls" },
  event = { "event", "event types and Programming" },
  select = { "select", "options and Programming" },
  humidifier = { "humidifier or dehumidifier", "thermostat connection, humidity settings and Programming" },
}
for family, entry in pairs(legacyFamilies) do
  local noun, features = entry[1], entry[2]
  reasons["legacy_" .. family .. "_match"] = "This Home Assistant device already has an older "
    .. noun
    .. " driver. Keep it connected while you review its "
    .. features
    .. " in Composer. Choose Back to edit, then uncheck this device to continue with the others."
  reasons["legacy_" .. family .. "_unconfirmed"] = "In Composer, check which Home Assistant device the older "
    .. noun
    .. " driver uses in Properties. Choose Back to edit, then uncheck this device to continue with the others."
end

-- The installer-facing text for a Quick Setup reason.
function M.reasonText(kind)
  return reasons[kind] or page.explain(kind)
end

-- Each device in a review or result carries its reason's text.
local function explained(response)
  for _, item in ipairs(response.items) do
    if item.reason then
      item.reason_text = M.reasonText(item.reason)
    end
  end
  return response
end

function M.install(current, register)
  register = register or page.commands(current)
  local function failed(done, err)
    local kind = type(err) == "table" and err.kind
    done({ error = M.reasonText(kind), changed_family = type(err) == "table" and err.family or nil })
  end
  register("HA_ADD_GET", "HA_ADD_STATE", function(owner, _, done)
    done({
      rooms = owner.commissioning:rooms(),
      setups = Choices.setupTypes,
      can_browse = owner.online,
      status = owner.online and "Connected to Home Assistant" or "Check the connection to Home Assistant.",
    })
  end)
  register("HA_ADD_BROWSE", "HA_ADD_PAGE", function(owner, params, done)
    local query = codec.object({ family = params.family, cursor = params.cursor, revision = params.revision })
    -- Older open tabs sent a compatible family filter; new tabs choose a
    -- device type, including the combined lighting list.
    local index = query.family
    if params.setup then
      index = nil
      for _, setup in ipairs(Choices.setupTypes) do
        if params.setup == setup.id then
          index = "quick_" .. setup.id
          break
        end
      end
    end
    if not owner.online or not index or not contract.catalogQuery(query) then
      failed(done, { kind = owner.online and "invalid_request" or "disconnected" })
      return
    end
    local family = params.setup or query.family
    local catalog = contract.endpointFamily(family) and owner:catalogFor(family) or owner.catalog
    local function read(revision)
      local result, err = catalog:read(revision, query.cursor, index)
      if result then
        local response = page.choices(result, true)
        local span = metrics:start("commissioning.catalog_matches")
        owner.commissioning:browseChoices(result, catalog, family):next(function(matches)
          metrics:finish(span, "ok")
          if not catalog:hasVerifiedSnapshot(revision) then
            failed(done, { kind = "revision_changed" })
            return
          end
          for i, choice in ipairs(response.choices) do
            choice.capability = Choices.repairCapability(result.entities[i])
            choice.unavailable = result.entities[i].available == false or nil
            choice.existing = matches.existing[choice.id] or nil
            local pending = matches.staged[choice.id]
            for _, choiceFamily in ipairs(choice.families) do
              if pending and choiceFamily == pending.family then
                choice.resume = pending
              end
            end
          end
          response.missing = matches.missing
          done(response)
        end, function()
          metrics:finish(span, "failed")
          failed(done, { kind = "project_unavailable" })
        end)
      else
        failed(done, { kind = err })
      end
    end
    if query.cursor or (params.setup and query.revision) then
      read(query.revision)
    else
      catalog:refresh(params.refresh == true):next(function(metadata)
        read(metadata.revision)
      end, function(err)
        failed(done, err)
      end)
    end
  end)
  register("HA_REPAIR", "HA_REPAIR_RESULT", function(owner, params, done)
    if not owner.online then
      return failed(done, { kind = "disconnected" })
    end
    owner.commissioning:repair(params):next(done, function(err)
      if err.kind == "project_changed" or err.kind == "revision_changed" then
        done({ error = "The source or its assignment changed. Cancel and refresh the list." })
      else
        done({ error = M.reasonText("repair_unconfirmed") })
      end
    end)
  end)
  register("HA_ADD_PREVIEW", "HA_ADD_PREVIEWED", function(owner, params, done)
    owner.commissioning:preview(params):next(function(result)
      done(explained(result))
    end, function(err)
      failed(done, err)
    end)
  end)
  register("HA_ADD_APPLY", "HA_ADD_RESULT", function(owner, params, done)
    owner.commissioning:execute(params.id):next(function(result)
      done(explained(result))
    end, function(err)
      failed(done, err)
    end)
  end)
end
return M
