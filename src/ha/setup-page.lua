-- Shared UI message correlation and user-facing picker projection.
local page = require("lib.ui.page")
local pageParams = require("lib.ui.page-params")
local choices = require("ha.choices")
local contract = require("ha.contract")
local M = {}

-- The setup modes and Button behavior values Composer shows.
M.MODE = {
  automatic = "Automatic",
  device = "Home Assistant device",
  connected = "Connected Control4 light",
  buttons = "Buttons only",
  loadOnly = "Control linked device only",
  loadAndPresses = "Control device and report presses",
}

function M.friendlyName(value)
  if type(value) ~= "string" or #value > 1024 then
    return nil
  end
  local name = value:match("^%s*(.-)%s*$")
  if
    name == ""
    or name:find("%c")
    or name:match("^[%l_]+%.[%l%d_]+$")
    or name:match("^device:")
    or (#name == 32 and name:match("^%x+$"))
  then
    return nil
  end
  return name
end

function M.basicNames(config, mode, loadName, connectedName)
  local selected, target = "Not selected", nil
  if config then
    local ownLoad = config.controlled_load and config.key == config.controlled_load.entity_id
    selected = M.friendlyName(config.name)
      or (ownLoad and M.friendlyName(loadName))
      or (config.manual and "Manually selected device" or "Home Assistant device")
    if mode == M.MODE.device and config.controlled_load and not ownLoad then
      target = M.friendlyName(loadName) or M.friendlyName(config.controlled_load.name)
    end
  end
  if mode == M.MODE.connected then
    target = M.friendlyName(connectedName)
  end
  -- A paddle and the separate light it controls can share a display name.
  local separate = mode == M.MODE.connected or (config and config.controlled_load_origin == "explicit_link")
  return selected, target and (separate or selected:lower() ~= target:lower()) and target or nil
end

local explanations = {
  saved_selection_unreadable = "This driver could not read its saved device selection. Choose the device again in Device Setup.",
  saved_device_unverified = "Choose the device again in Device Setup. Home Assistant could not confirm the saved selection.",
  permission_denied = "Home Assistant denied access. Check the account used by the Home Assistant Connection.",
  revision_changed = "The device list changed. Open the list again and choose your device.",
  catalog_unverified = "Open the device list again to get the current choices.",
  unsupported_endpoint = "This device is no longer available for this driver. Choose another device.",
  unsupported_preparation_version = "Update the driver and HA Gesture Bridge to compatible versions, then try again.",
  unsupported_catalog_version = "Update the driver and HA Gesture Bridge to compatible versions, then reopen the list.",
  not_found = "HA Gesture Bridge could not find the device or its setup service. Check it in Home Assistant.",
  unavailable = "The new device is unavailable. Check it in Home Assistant, then try again.",
  invalid_manual = "Enter a Home Assistant entity ID supported by this driver, or choose a device by name.",
  missing_load = "This device has no light or switch to control. Choose another device or check its settings in Home Assistant.",
  no_buttons = "This device has no buttons. Choose a device with buttons, or change Button behavior in Device Setup.",
  timeout = "Home Assistant took too long to respond. Check its connection and try again.",
  disconnected = "Check the Home Assistant connection, then try again.",
  unbound = "Connect this driver to the Home Assistant Connection.",
  busy = "The Coordinator is handling other requests. Try again in a moment.",
  retired = "Setup changed. Reopen the list to choose a device.",
  indicator_unavailable = "This indicator or setting is no longer available. Check the device and try again.",
  indicator_rejected = "Home Assistant rejected this indicator setting. Check its current settings before trying again.",
  connected_release_failed = "The driver could not send the button release. Check the linked light and its button connection in Composer.",
  connected_sent = "Sent to the linked Control4 light.",
  connected_unreachable = "The linked Control4 light is not reporting. Check it and its button connection in Composer, then try again.",
  connected_level_invalid = "Give the light a brightness from 0 to 100.",
  connected_rate_invalid = "The transition time is longer than the linked Control4 light allows. Use a shorter one.",
  connected_no_fade = "The linked Control4 light can't fade. Send the command without a transition time.",
  connected_color_unsupported = "The linked Control4 light can't show that color. Choose a color it supports.",
  connected_stop_unsupported = "The linked Control4 light can't stop that change.",
  connected_links_changed = "The linked light's connections changed or could not be checked. Check them in Composer, then try again.",
  connected_not_sent = "The driver could not send the command to the linked Control4 light. Check it in Composer, then try again.",
}
function M.explain(kind)
  return explanations[kind] or "Device setup could not finish. Check the device in Home Assistant and try again."
end

local manualExplanations = {
  unsupported_endpoint = "This device does not match the driver type. Enter a compatible Home Assistant entity ID to retry.",
  not_found = "Home Assistant could not find that entity. Enter the entity ID again to retry.",
  unavailable = "This entity is unavailable. Check it in Home Assistant, then enter the entity ID again.",
  timeout = "Home Assistant took too long to respond. Check its connection, then enter the entity ID again.",
  unbound = "Connect this driver to the Home Assistant Connection, then enter the entity ID again.",
}
function M.explainManual(kind)
  return manualExplanations[kind] or M.explain(kind)
end

-- Results of a native command on an already configured device; setup wording would misdirect the installer.
local commandExplanations = {
  rejected = "Home Assistant rejected the command. Check the device in Home Assistant.",
  invalid_response = "Home Assistant sent an unexpected reply. Check the device in Home Assistant, then try again.",
  not_found = "Home Assistant could not find this device. Check it in Home Assistant, or choose it again in Device Setup.",
  unavailable = "This device is unavailable in Home Assistant. Check it there, then try again.",
}
function M.explainCommand(kind)
  return commandExplanations[kind]
    or explanations[kind]
    or "Home Assistant could not complete the command. Check the device in Home Assistant."
end

function M.commands(current)
  local function register(command, answer, handler)
    UIR.suppressDebug[command] = true
    UIR[command] = function(raw)
      local params = pageParams(raw)
      if type(params.request) ~= "string" or #params.request < 1 or #params.request > 96 then
        return
      end
      local owner = current()
      local function done(response)
        if owner ~= current() then
          return
        end
        response.request = params.request
        page.send(answer, response)
      end
      if not owner then
        done({ error = "Setup is unavailable. Check Driver Status and Next step in Properties, then try again." })
        return
      end
      handler(owner, params, done)
    end
  end
  return register
end
function M.choices(catalogPage, includeFamilies, nativePicker)
  local result = {}
  for _, row in ipairs(catalogPage.entities) do
    local choice = row.attributes.device_choice
    local load = choice and choice.source_load
    local description = choice
      and ({ remote = "Button device", dimmer = "Dimmable light", switch = "On and off" })[choice.kind]
    local entityIDs
    if not nativePicker then
      entityIDs = {}
      local seen = { [row.entity_id] = true }
      local function addId(id)
        if contract.entity(id) and not seen[id] then
          seen[id] = true
          entityIDs[#entityIDs + 1] = id
        end
      end
      addId(row.source_entity_id or (type(load) == "table" and load.entity_id))
      addId(choice and choice.gesture_entity_id)
      for _, alias in ipairs(row.entity_aliases or {}) do
        addId(alias)
      end
    end
    local native
    if nativePicker then
      local dims = require("ha.light-capabilities").fromModes(row.attributes.supported_color_modes)
      native = {
        kind = choice and choice.kind or (dims and "dimmer" or "switch"),
        gestures = choice
          and (
            choice.kind == "remote"
            or choice.gesture_entity_id ~= nil
            or choice.gestures ~= nil and choice.gestures ~= "absent"
          ),
        load = choice and type(load) == "table" and load.entity_id or row.source_entity_id,
        event = choice and choice.gesture_entity_id,
      }
    end
    result[#result + 1] = {
      native = native,
      families = includeFamilies and row.families or nil,
      family = includeFamilies and choices.suggestedFamily(row) or nil,
      id = row.entity_id,
      entity_ids = entityIDs and #entityIDs > 0 and entityIDs or nil,
      name = row.picker_name or choice and choice.name or row.name,
      area = row.picker_area or choice and choice.area or (type(row.area_name) == "string" and row.area_name or nil),
      target = not includeFamilies
          and type(load) == "table"
          and type(load.name) == "string"
          and load.name ~= ""
          and load.name
        or nil,
      description = description or (row.is_group and "Group" or nil),
    }
  end
  return {
    choices = result,
    cursor = catalogPage.cursor,
    total = catalogPage.total,
    revision = catalogPage.revision,
    next_cursor = type(catalogPage.next_cursor) == "number" and catalogPage.next_cursor or nil,
    helper = catalogPage.source == "companion",
    catalogWarning = catalogPage.names_unavailable or nil,
  }
end
return M
