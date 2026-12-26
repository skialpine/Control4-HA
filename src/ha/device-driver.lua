-- Wiring shared by each consumer family, one Lua environment per installed driver.
local Setup = require("ha.setup")
local foundation = require("ha.foundation")
local codec = require("ha.codec")
local contract = require("ha.contract")
local ids = require("ha.identities")
local events = require("lib.events")
local persist = require("lib.persist")
local values = require("lib.values")
local log = require("lib.logging")
local VALUES_WRITE_BEHIND_MS = 60000
local page = require("lib.ui.page")
local setupPage = require("ha.setup-page")
local properties = require("lib.ui.tab-properties")
local migrationSelection = require("ha.migration-selection")
local metrics = require("ha.performance").shared
local notifications = require("ha.notifications")
local M = {}

local indicatorBehaviorLabels = {
  ["Use Device Setting"] = "Keep current LED setting",
  ["Follow Load"] = "On when the device is on",
  ["Follow Load (Inverted)"] = "On when the device is off",
  ["Always On"] = "Always on",
  ["Always Off"] = "Always off",
  ["Follow Bound Device"] = "Follow the linked light",
}

-- Each function below takes the installed driver's context table:
--   family, makeAdapter  the arguments M.install received
--   adapter              the current family adapter; replaced on init, nil after destroy
--   endpoint             the family's endpoint contract, or nil for a consumer family
--   retainedInput        true when the family keeps the Light Coordinator input
--   connectionName       the Composer connection named in the Coordinator row
--   picker               the Light's native picker, or false for other families
--   programs             the indicator programs module
--   currentSetup         a function returning setup, for modules that read it later
--   setup                the current Setup owner, or nil before late init and after retire
--   visible              true once the setup page has asked for its state
--   previous, previousCapabilities  the setup state and capability text last sent to the page

local function applicableChoices(driver, name)
  if not contract.usesButtons(driver.family) then
    return nil
  end
  local family, setup, programs = driver.family, driver.setup, driver.programs
  if family == "switch" and name == "Button behavior" then
    return setup and setup:switchModes() or {}
  end
  if name == "LED Behavior" then
    return programs.policyChoices(setup)
  end
  if family == "light" and name == "LED Feedback Source" then
    return programs.sourceChoices(setup)
  end
end

local function offered(driver, name)
  local adapter, setup = driver.adapter, driver.setup
  if driver.endpoint and adapter.definition.offersProperty and adapter.definition.offersProperty(adapter, name) then
    return true
  end
  local options = applicableChoices(driver, name)
  if options then
    return #options > 1 or (#options > 0 and Properties[name] ~= options[1])
  end
  if name == "Button behavior" then
    return setup
      and (
        setup.override ~= setupPage.MODE.automatic
        or setup.linked
        or setup.config and setup.config.gesture_entity_id ~= nil
      )
  end
  if name == "App Control Link" then
    return setup and setup:hasAppLinkChoices() and setup:mode() == setupPage.MODE.connected
  end
  if name == "Last Gesture" or name == "Gesture Count" or name == "Last Sequence" then
    return setup and setup:usesButtons()
  end
  return name == "Discovery Catalog Entity ID"
    or name == "Manual entity ID"
    or name == "Driver Version"
    or name == "Log Level"
    or name == "Log Mode"
    or name == "Latency Diagnostics"
end

local function appLinkLabels(choices, devices)
  local labels, counts = { Automatic = "Automatic (when links match)" }, {}
  for _, value in ipairs(choices) do
    local device = devices[value]
    if device then
      local label = setupPage.friendlyName(C4:GetDeviceDisplayName(device)) or ("Light on the " .. value .. " link")
      labels[value], counts[label] = label, (counts[label] or 0) + 1
    elseif value ~= "Automatic" then
      labels[value] = "Unavailable " .. value .. " link"
    end
  end
  for value, label in pairs(labels) do
    if (counts[label] or 0) > 1 then
      labels[value] = label .. " · " .. value
    end
  end
  return labels
end

local function decorateProperty(driver, property)
  local setup = driver.setup
  property.choices = applicableChoices(driver, property.name) or property.choices
  if property.name == "Button behavior" then
    property.choice_labels = setup:buttonBehaviorLabels()
    property.description = nil
  elseif property.name == "App Control Link" then
    local choices, devices = driver.adapter:appLinkChoices()
    property.choices, property.choice_labels = choices, appLinkLabels(choices, devices)
    property.description = "Choose which linked light or group the app controls."
  elseif property.name == "LED Behavior" then
    property.choice_labels = indicatorBehaviorLabels
    property.description = driver.programs.pagePolicy(setup) == "all" and "Applies to every indicator light." or nil
  end
end

-- Read-only rows after the declared properties: connection, feedback and IDs.
local function addStatusRows(driver, result)
  local setup, adapter = driver.setup, driver.adapter
  if setup then
    local target = setup.config and setup.config.controlled_load
    local peer = setup.consumer.provider
    result[#result + 1] = {
      name = "Coordinator connection",
      readonly = true,
      value = peer and (C4:GetDeviceDisplayName(peer) or "Connected") or "Not connected",
      description = not peer and ("In Composer Connections, connect " .. driver.connectionName .. ".") or nil,
    }
    if target and setup:mode() == setupPage.MODE.device then
      local facts = setup.consumer.readiness:view(target.entity_id)
      result[#result + 1] = {
        name = "Device feedback",
        readonly = true,
        value = facts.evidence_ready and not (adapter and adapter.feedbackUnavailable) and "Receiving current state"
          or facts.snapshot and "Device unavailable"
          or facts.subscription and "Waiting for first state"
          or "Waiting for connection",
      }
    end
  end
  local old = {}
  for _, row in ipairs(adapter and adapter.replacedEvents and adapter.replacedEvents:remaining() or {}) do
    old[#old + 1] = row.name .. " → " .. row.native
  end
  if #old > 0 then
    result[#result + 1] = {
      name = "Programming to move",
      readonly = true,
      value = table.concat(old, ", "),
      description = "These events no longer run. In Composer Programming, move each one’s actions to the replacement shown.",
    }
  end
  if setup and setup.config then
    result[#result + 1] = { name = "Selected device ID", readonly = true, value = setup.config.key }
    if setup.config.controlled_load and setup.config.controlled_load.entity_id ~= setup.config.key then
      result[#result + 1] =
        { name = "Controlled device ID", readonly = true, value = setup.config.controlled_load.entity_id }
    end
  end
end

local function listProperties(driver, list, tab)
  local result = {}
  for _, property in ipairs(list(tab)) do
    -- Keep the linked Light selector in the page so it is reachable by Tab
    -- immediately when the new button mode makes it applicable.
    if
      offered(driver, property.name)
      or (property.name == "App Control Link" and driver.setup and driver.setup:hasAppLinkChoices())
    then
      decorateProperty(driver, property)
      result[#result + 1] = property
    end
  end
  addStatusRows(driver, result)
  local adapter = driver.adapter
  if driver.family == "light" and adapter and adapter.compatibilityProperties then
    for _, property in ipairs(adapter:compatibilityProperties()) do
      result[#result + 1] = property
    end
  end
  return result
end

local function setProperty(driver, set, tab, name, value)
  local adapter = driver.adapter
  if driver.family == "light" and adapter and adapter.setCompatibility then
    local handled, failure = adapter:setCompatibility(name, value)
    if handled then
      if not failure then
        UIR._GET_PROPERTIES()
        if driver.setup then
          driver.setup:render()
        end
      end
      return failure
    end
  end
  if not offered(driver, name) then
    return "This setting is unavailable for this device."
  end
  if name == "App Control Link" then
    local choices, devices = adapter:appLinkChoices()
    if choices and (value == "Automatic" or devices[value]) then
      return set(tab, name, value)
    end
    return "Choose a light that is still linked."
  end
  local options = applicableChoices(driver, name)
  if options then
    for _, option in ipairs(options) do
      if value == option then
        return set(tab, name, value)
      end
    end
    return name == "Button behavior" and "Choose a mode available for this device."
      or "Choose an available indicator setting."
  end
  return set(tab, name, value)
end

-- An endpoint family's settings that apply only to some devices or modes.
local function showManaged(driver)
  local adapter = driver.adapter
  for _, name in ipairs(driver.endpoint and adapter and adapter.definition.managedProperties or {}) do
    if Properties[name] ~= nil then
      SetPropertyVisible(name, offered(driver, name) or false)
    end
  end
end

local function publishLight(driver, state, mode)
  local setup, programs = driver.setup, driver.programs
  -- Every Light uses Button behavior. A prototype's saved Operation Mode
  -- only seeds the starting behavior, so its own property stays hidden.
  SetPropertyVisible("Operation Mode", false)
  local hasColors = programs.nativeColors(setup)
  for _, name in ipairs({ "LED Indicator", "LED On Color", "LED Off Color" }) do
    SetPropertyVisible(name, hasColors == true)
  end
  local capabilities = table.concat(state.capabilities or {}, ", ")
  UpdateProperty("Device Setup", state.detail)
  local description = mode == setupPage.MODE.device
      and setup.config
      and setup.config.prototype_mode == "bridge"
      and "Control the Home Assistant device and use its button presses in Control4."
    or state.detail
  UpdateProperty("Mode Description", description)
  UpdateProperty("Connected Light", mode == setupPage.MODE.connected and state.target or "No connected Control4 light")
  local stateValue = Variables.State
  local ready = state.status == "Device connected" and (stateValue == "On" or stateValue == "Off")
  UpdateProperty("Status", ready and stateValue or state.status)
  UpdateProperty("Selected Capabilities", capabilities ~= "" and capabilities or "Waiting for device information")
  UpdateProperty("Button Capabilities", setup.gestures.capabilitySummary or "No button presses available")
end

local function publishVisibility(driver)
  local setup = driver.setup
  for _, name in ipairs({
    "Manual entity ID",
    "Driver Version",
    "Log Level",
    "Log Mode",
    "Latency Diagnostics",
    "Last Gesture",
    "Gesture Count",
    "Last Sequence",
    "Button behavior",
  }) do
    if Properties[name] ~= nil then
      SetPropertyVisible(name, offered(driver, name) or false)
    end
  end
  showManaged(driver)
  if driver.family == "light" then
    SetPropertyVisible("App Control Link", offered(driver, "App Control Link") or false)
  end
  setup.propertyLists = setup.propertyLists or {}
  setup.updatingIndicatorLists = true
  for _, name in ipairs({ "LED Behavior", "LED Feedback Source", "Button behavior" }) do
    local options = applicableChoices(driver, name)
    if options then
      SetPropertyVisible(name, offered(driver, name) or false)
      local joined = table.concat(options, ",")
      if #options > 0 and setup.propertyLists[name] ~= joined then
        setup.propertyLists[name] = joined
        C4:UpdatePropertyList(name, joined, Properties[name])
      end
    end
  end
  setup.updatingIndicatorLists = false
end

-- Setup facts are strings and booleans except the short capability list.
-- Compare only what is shown. Room/device IDs never decide control here.
local function sendSetupState(driver, state)
  local capabilities = table.concat(state.capabilities or {}, ", ")
  local changed = driver.previousCapabilities ~= capabilities
  for _, field in ipairs({
    "title",
    "status",
    "detail",
    "target",
    "selected_id",
    "separate_target",
    "operation",
    "manual_status",
    "manual_failed",
    "rejected_manual",
    "helper",
    "retry",
    "feedback_retry",
    "can_browse",
    "indicator_hint",
    "indicator_lease",
    "indicator_policy",
    "indicator_following",
    "indicator_signature",
    "button_behavior_summary",
    "linked_settings_help",
    "app_link_available",
  }) do
    if not driver.previous or driver.previous[field] ~= state[field] then
      changed = true
      break
    end
  end
  driver.previous, driver.previousCapabilities = state, capabilities
  if changed then
    local response = CopyTable(state)
    response.indicator_signature = nil
    response.buttons_ready = nil
    page.send("HA_SETUP_STATE", response)
  end
end

local function publish(driver, state)
  if driver.picker then
    driver.picker:render()
  end
  local setup, adapter, family = driver.setup, driver.adapter, driver.family
  local mode = setup:mode()
  local connected = mode == setupPage.MODE.connected and adapter and adapter.targetState and adapter:targetState()
  local selected, target = setupPage.basicNames(setup.config, mode, setup.loadName, connected and connected.name)
  UpdateProperty("Selected Device", selected)
  SetPropertyVisible("Selected Device", true)
  UpdateProperty("Controls", target or "")
  SetPropertyVisible("Controls", target ~= nil)
  if family == "light" then
    publishLight(driver, state, mode)
  end
  if contract.usesButtons(family) then
    UpdateProperty("LED Status", driver.programs.summary(setup))
  end
  if family == "switch" then
    SetPropertyVisible("LED Status", state.indicator_lease ~= nil)
  end
  publishVisibility(driver)
  if driver.visible then
    sendSetupState(driver, state)
  end
end

local function retrySetup(owner, params, done)
  local state = owner:view()
  if params.feedback == true then
    if state.feedback_retry then
      owner:refreshFeedback(done)
    else
      done({ error = "Device status changed. Check its current status before retrying." })
    end
    return
  end
  if not state.retry or state.feedback_retry then
    done({ error = "Open the device list to choose a device." })
    return
  end
  if owner.config and owner.config.manual_event and not owner.pending then
    owner.error = nil
    owner:render()
    if owner.consumer:refreshSelected() then
      done({ message = "Checking the saved Home Assistant device." })
    else
      owner.error = "saved_device_unverified"
      owner:render()
      done({ error = Setup.explain("unbound") })
    end
    return
  end
  owner:choose(owner.pending, done)
end

local function setupAction(_, params, done)
  if params.action == "timing_report" then
    done({ report = codec.encode(metrics:report()) })
  elseif params.action == "timing_reset" then
    EC.ResetTiming()
    done({})
  else
    done({ error = "This action is unavailable." })
  end
end

local function registerSetupCommands(driver)
  local currentSetup = driver.currentSetup
  local register = setupPage.commands(currentSetup)
  require("ha.running-version").install(function()
    return driver.setup ~= nil
  end)
  if driver.family == "media_player" then
    require("ha.media-apps-setup").install(register, currentSetup)
  end
  register("HA_SETUP_GET", "HA_SETUP_STATE", function(owner, _, done)
    driver.visible = true
    local state = owner:view()
    state.indicator_signature = nil
    state.buttons_ready = nil
    done(state)
  end)
  register("HA_SETUP_BROWSE", "HA_SETUP_PAGE", function(owner, params, done)
    owner:browse(params, done)
  end)
  register("HA_SETUP_CHOOSE", "HA_SETUP_RESULT", function(owner, params, done)
    owner:choose(params, done)
  end)
  register("HA_SETUP_RETRY", "HA_SETUP_RESULT", retrySetup)
  register("HA_SETUP_INDICATOR", "HA_SETUP_RESULT", function(owner, params, done)
    owner:changeIndicator(params, done)
  end)
  register("HA_SETUP_ACTION", "HA_SETUP_RESULT", setupAction)
end

local function printDiagnostics(driver)
  local setup = driver.setup
  if setup then
    print(
      "Home Assistant device | "
        .. (Properties["Driver Status"] or "Unknown")
        .. " | Button events: "
        .. tostring(setup.gestureCount)
        .. " | Last sequence: "
        .. tostring(setup.gestures.sequence)
    )
    local result = Variables["Last Command Result"]
    if type(result) == "string" and result ~= "" then
      print("Last command result | " .. result)
    end
  end
end

local function installHandlers(driver)
  OPC.Manual_entity_ID = function()
    if driver.setup then
      driver.setup:propertyChanged()
    end
  end
  EC.PrintDiagnostics = function()
    printDiagnostics(driver)
  end
  OPC.Button_behavior = OPC.Manual_entity_ID
  -- A mixed project can leave these receivers on the original broadcast
  -- wire. Ignore both BP payloads before the general handler can debug-log
  -- their parameters. The capability reply lets the Coordinator verify this
  -- behavior even on a fresh, unconfigured driver.
  local coordinatorInput = ids.coordinatorInput(driver.family)
  RFP.suppressDebug[coordinatorInput] = RFP.suppressDebug[coordinatorInput] or {}
  for _, command in ipairs({ "RECEIEVE_STATE", "RECEIEVE_EVENT" }) do
    RFP.suppressDebug[coordinatorInput][command] = true
    RFP[command] = function() end
  end
  UIR.HA_LEGACY_WIRE = function()
    return "<legacy_wire>ignore-v1</legacy_wire>"
  end
  -- A migration matches saved Programming to these events by name.
  UIR.HA_PROGRAMMING_EVENTS = function()
    local adapter = driver.adapter
    local eventIds = adapter and adapter.programmingEvents and adapter.programmingEvents()
    return eventIds and XMLTag("events", C4:Base64Encode(codec.encode(codec.object(eventIds)))) or nil
  end
  UIR.suppressDebug.HA_SELECTION_IDENTITY = true
  UIR.HA_SELECTION_IDENTITY = function(params)
    return migrationSelection.encode(driver.setup, params)
  end
  EC.suppressDebug.HA_SUITE_V1 = true
  EC.HA_SUITE_V1 = function(params)
    local setup = driver.setup
    if setup then
      local ok, problem = pcall(setup.consumer.receive, setup.consumer, params.PAYLOAD)
      if not ok then
        log:warn("Coordinator message not handled: %s", tostring(problem))
      end
    end
  end
end

local function bindingChanged(driver, id, bound)
  local setup = driver.setup
  if setup then
    setup:bindingsChanged(id, bound)
    if
      driver.visible
      and driver.family == "light"
      and id ~= ids.coordinatorBinding
      and id ~= ids.lightCoordinatorBinding
    then
      UIR._GET_PROPERTIES()
    end
  end
end

local function installBindings(driver)
  local function onBinding(id, _, bound)
    bindingChanged(driver, id, bound)
  end
  local function entityChanged()
    if driver.setup then
      driver.setup:propertyChanged(true)
    end
  end
  -- Only this family's Coordinator input: on Climate, Garage and Binary Sensor
  -- binding 1 is a device connection, not the Coordinator.
  OBC[ids.coordinatorInput(driver.family)] = onBinding
  if driver.endpoint and driver.retainedInput then
    OPC.Entity_ID = entityChanged
  end
  if driver.family == "light" then
    OPC.Operation_Mode = function(label)
      if driver.setup then
        driver.setup:originalModeChanged(label)
      end
    end
    OPC.Entity_ID = entityChanged
    -- A new app choice rereads the links, as a link change does.
    OPC.App_Control_Link = function()
      onBinding(ids.targetLinks.top)
    end
    for _, id in pairs(ids.targetLinks) do
      OBC[id] = onBinding
    end
  end
end

local function retireOwner(driver)
  local owner = driver.setup
  driver.setup, driver.visible, driver.previous = nil, false, nil
  if driver.picker then
    driver.picker:reset()
  end
  if owner then
    owner:destroy()
  end
end

local function installLifecycle(driver)
  local function onPublish(state)
    publish(driver, state)
  end
  local function onPropertiesChanged()
    showManaged(driver)
  end
  function OnDriverDestroyed()
    -- A family that tells a proxy stops first, so tearing the transport down below is not reported as a loss.
    local definition = driver.adapter and driver.adapter.definition
    if definition and definition.stopping then
      driver.adapter.definition.stopping(driver.adapter)
    end
    -- Variable values still waiting under write-behind reach storage first.
    persist:flush()
    foundation.destroy()
    retireOwner(driver)
    if driver.adapter then
      driver.adapter:destroy()
    end
    driver.adapter = nil
  end
  function OnDriverInit()
    retireOwner(driver)
    if not driver.adapter and driver.makeAdapter then
      driver.adapter = driver.makeAdapter()
    end
    foundation.init(driver.family, nil, driver.endpoint and driver.adapter.definition.restoreVariables or nil)
    -- Home Assistant resends every value it reports, so variable values reach
    -- storage at most once a minute instead of on every report.
    values:setWriteBehind(VALUES_WRITE_BEHIND_MS)
  end
  function OnDriverLateInit(reason)
    retireOwner(driver)
    if foundation.lateInit() then
      if Properties["Debug Mode"] ~= nil then
        SetPropertyVisible("Debug Mode", false)
      end
      events:restoreEvents()
      driver.setup = Setup.new(driver.family, onPublish, driver.adapter)
      if driver.adapter then
        driver.adapter.propertiesChanged = driver.endpoint and onPropertiesChanged or nil
        driver.adapter:start(reason)
      end
      driver.setup:start()
      notifications.install()
    end
  end
end

function M.install(family, makeAdapter)
  local driver = { family = family, makeAdapter = makeAdapter }
  driver.adapter = makeAdapter and makeAdapter()
  driver.endpoint = contract.endpointFamily(family)
  driver.retainedInput = ids.coordinatorInput(family) == ids.lightCoordinatorBinding
  driver.connectionName = family == "light" and "Home Assistant Connection"
    or driver.retainedInput and "Device Link"
    or "HA Suite Coordinator"
  function driver.currentSetup()
    return driver.setup
  end
  driver.picker = family == "light" and require("ha.native-picker").install(driver.currentSetup)
  driver.programs = require("ha.indicator-programs")
  if contract.usesButtons(family) then
    driver.programs.install(family, driver.currentSetup)
  end
  local list, set = properties.list, properties.set
  function properties:list()
    return listProperties(driver, list, self)
  end
  function properties:set(name, value)
    return setProperty(driver, set, self, name, value)
  end
  properties:serve()
  registerSetupCommands(driver)
  installHandlers(driver)
  installBindings(driver)
  installLifecycle(driver)
end
return M
