-- Optional ThermostatV2 comfort features: hold modes, native schedule presets,
-- Navigator extras, the mode-selection and clear-hold helpers, a remote
-- temperature sensor and display precision. Ordinary climate control never
-- depends on any of them.
require("drivers-common-public.global.timer")
local codec = require("ha.codec")
local contract = require("ha.contract")
local persist = require("lib.persist")
local log = require("lib.logging")

local M = {}
local HOLD_KEY, PRESETS_KEY, SENSOR_KEY = "HA.Thermostat.Hold", "HA.Thermostat.Presets", "HA.Thermostat.RemoteSensor"
local HOLD_TIMER = "HA.Thermostat.HoldTimer"
-- BP Thermostat 108 offered these names in this order to Programming.
local comfortNames = { "Away", "Home", "Sleep" }
local timedHolds = { ["2 Hours"] = 2, ["4 Hours"] = 4 }
-- Home Assistant's option lists: the service that sets each one, its schedule
-- preset field and, where Navigator extras offer it directly, its extras list.
-- The HVAC mode is chosen like the others but has its own preset handling.
-- A refusal names the list by its noun.
local hvacOption = { field = "hvac_mode", category = "hvac", action = "set_hvac_mode", noun = "mode" }
local options = {
  {
    field = "fan_mode",
    category = "fans",
    current = "fan",
    action = "set_fan_mode",
    label = "Fan Mode",
    noun = "fan mode",
  },
  {
    field = "preset_mode",
    category = "presets",
    current = "preset",
    action = "set_preset_mode",
    label = "Preset Mode",
    noun = "preset",
    section = "Preset Modes",
    id = "presetMode",
    command = "SELECT_HA_PRESET_MODE",
  },
  {
    field = "swing_mode",
    category = "swings",
    current = "swing",
    action = "set_swing_mode",
    label = "Swing Mode",
    noun = "swing mode",
    section = "Swing Modes",
    id = "swingMode",
    command = "SELECT_HA_SWING_MODE",
  },
}
local optionByField = { [hvacOption.field] = hvacOption }
-- Navigator extras commands, by the option field each one sets.
M.extrasCommands = {}
for _, option in ipairs(options) do
  optionByField[option.field] = option
  if option.command then
    M.extrasCommands[option.command] = option.field
  end
end

local function enabled(name)
  return Properties[name] == "True"
end

local function now()
  return C4:GetTime()
end

-- The reported value of one of Home Assistant's option lists, or "" when the
-- thermostat does not offer it.
function M.current(state, category, field)
  local value = state and state[field]
  return value and state[category].allowed[value] and value or ""
end

local function plain(value, limit)
  return type(value) == "string" and #value > 0 and #value <= (limit or 255) and not value:find("%c") and value or nil
end

-- A name that can join one of the native proxy's comma-separated lists.
local function listable(value, limit)
  return plain(value, limit) and not value:find(",", 1, true) and value or nil
end

-- A Home Assistant option name such as "Eco+" or "heat/cool", kept as reported.
function M.optionName(value)
  return listable(value, 64)
end

-- Request one of Home Assistant's option lists by its exact name or, case
-- insensitively, its label. A name the thermostat does not list sends nothing
-- and says why. While Home Assistant is down the request is declined without
-- a reason, as the thermostat's other commands are.
function M.selectOption(adapter, field, raw, onResult)
  local option, state = optionByField[field], adapter:confirmed()
  local list = state and option and state[option.category]
  if not list then
    return false
  end
  local value = type(raw) == "string" and (list.allowed[raw] and raw or list.byLabel[raw:lower()])
  if type(value) == "string" then
    return adapter:command(option.action, { [field] = value }, onResult)
  elseif #list.list == 0 then
    return adapter:refuse("This thermostat has no " .. option.noun .. "s.")
  end
  return adapter:refuse(
    ("%s is not a %s this thermostat offers. Choose one of: %s."):format(
      tostring(raw),
      option.noun,
      table.concat(list.list, ", ")
    )
  )
end

local function stored(key)
  return codec.storedObject(persist:get(key))
end

local function save(key, value)
  persist:set(key, value and codec.encode(value) or nil)
end

-- Helpers ---------------------------------------------------------------------

local function helperEntity(name, domains)
  local value = Properties[name]
  local found = contract.entityDomain(value)
  for _, domain in ipairs(domains) do
    if found == domain then
      return value
    end
  end
end

-- Each helper has one declared role and is used only while its feature is on.
function M.auxiliaries()
  local roles = {}
  if enabled("Mode States Enabled") then
    roles.modeSelector = helperEntity("Mode Selection Entity ID", { "select", "input_select" })
  end
  if enabled("Hold Modes Enabled") then
    roles.clearHold = helperEntity("Clear Hold Entity ID", { "button", "input_button" })
  end
  roles.humidifier = helperEntity("Humidifier Entity ID", { "humidifier" })
  return roles
end

-- Verified Home/Away/Sleep choices from the mode selector, or nil and a reason.
-- Two names mapped to one option cannot be read back, so the mapping is refused.
function M.comfort(adapter)
  if not enabled("Mode States Enabled") then
    return nil, "off"
  end
  local state, entity = adapter:helper("modeSelector")
  if not entity then
    return nil, "missing"
  end
  if not state then
    return nil, "unavailable"
  end
  local offered = {}
  for _, option in ipairs(codec.isArray(state.attributes.options) and state.attributes.options or {}) do
    offered[option] = true
  end
  local choices, byOption, list = {}, {}, {}
  for _, name in ipairs(comfortNames) do
    local option = Properties[name .. " Mode Selection"]
    if plain(option, 255) and offered[option] then
      if byOption[option] then
        return nil, "ambiguous"
      end
      byOption[option], choices[name] = name, option
      list[#list + 1] = name
    end
  end
  if #list == 0 then
    return nil, "unmapped"
  end
  return { choices = choices, byOption = byOption, list = list, current = byOption[state.state] }
end

local comfortStatus = {
  missing = "Enter the mode selection helper's entity ID.",
  unavailable = "The mode selection helper is unavailable. Thermostat control still works.",
  ambiguous = "Two comfort settings use the same helper option. Choose a different option for each.",
  unmapped = "Choose the helper options for Home, Away and Sleep.",
}

function M.status(adapter)
  local _, reason = M.comfort(adapter)
  local notes = { comfortStatus[reason] }
  if enabled("Hold Modes Enabled") then
    local clear, entity = adapter:helper("clearHold")
    if not entity then
      notes[#notes + 1] = "Enter the clear-hold button's entity ID to clear holds in Home Assistant."
    elseif not clear then
      notes[#notes + 1] = "The clear-hold button is unavailable. Holds still apply to Control4 schedules."
    end
  end
  local humidifier, entity = adapter:helper("humidifier")
  if (Properties["Humidifier Entity ID"] or "") ~= "" and not entity then
    notes[#notes + 1] = "Enter a Home Assistant humidifier's entity ID, such as humidifier.ecobee."
  elseif entity and not humidifier then
    notes[#notes + 1] = "The humidifier is unavailable. Thermostat control still works."
  end
  return table.concat(notes, " ")
end

function M.updateComfortLists(adapter)
  local state = adapter:helper("modeSelector")
  local modeOptions = {}
  for _, option in ipairs(state and codec.isArray(state.attributes.options) and state.attributes.options or {}) do
    if listable(option, 255) then
      modeOptions[#modeOptions + 1] = option
    end
  end
  for _, name in ipairs(comfortNames) do
    local property = name .. " Mode Selection"
    local current = Properties[property]
    local list = {}
    for index, option in ipairs(modeOptions) do
      list[index] = option
    end
    local known = false
    for _, option in ipairs(modeOptions) do
      known = known or option == current
    end
    if listable(current, 255) and not known then
      -- Keep a saved choice visible while the helper is offline or renamed.
      list[#list + 1] = current
    end
    local joined = table.concat(list, ",")
    if adapter.comfortLists[property] ~= joined and #list > 0 then
      adapter.comfortLists[property] = joined
      C4:UpdatePropertyList(property, joined, current)
    end
  end
end

-- Why a comfort setting can't be chosen, by M.comfort's reason.
local comfortRefusal = {
  off = "Set Mode States Enabled to True, then choose the helper options for Home, Away and Sleep.",
  missing = comfortStatus.missing,
  unavailable = "The mode selection helper is unavailable. Check it in Home Assistant, then try again.",
  ambiguous = comfortStatus.ambiguous,
  unmapped = comfortStatus.unmapped,
}

-- A comfort setting that can't be chosen sends nothing and says why. While
-- Home Assistant is down the request is declined without a reason, as the
-- thermostat's other commands are.
function M.selectComfort(adapter, raw)
  if not adapter:confirmed() then
    return false
  end
  local comfort, reason = M.comfort(adapter)
  if not comfort then
    return adapter:refuse(comfortRefusal[reason])
  end
  local option = comfort.choices[raw]
  if not option and type(raw) == "string" then
    for name, value in pairs(comfort.choices) do
      if name:lower() == raw:lower() or value == raw then
        option = value
      end
    end
  end
  if not option then
    return adapter:refuse(
      ("%s is not a comfort setting this thermostat offers. Choose one of: %s."):format(
        tostring(raw),
        table.concat(comfort.list, ", ")
      )
    )
  end
  return adapter:helperCommand("modeSelector", "select_option", { option = option })
end

-- Hold modes --------------------------------------------------------------------

function M.holdModes()
  if enabled("Hold Modes Enabled") or enabled("Scheduling Enabled") then
    return { "Off", "Permanent", "2 Hours", "4 Hours" }
  end
  -- The thermostat library always offers Off; without scheduling it means no hold.
  return { "Off", "Permanent" }
end

local function allowedHold(mode)
  for _, value in ipairs(M.holdModes()) do
    if value == mode then
      return true
    end
  end
end

local function pressClear(adapter)
  if not enabled("Hold Modes Enabled") then
    return
  end
  if not adapter:helperCommand("clearHold", "press", {}, false) then
    -- Retry once the configured button reports again.
    adapter.pendingClear = select(2, adapter:helper("clearHold")) ~= nil
  else
    adapter.pendingClear = nil
  end
end

local function holdActive(hold)
  return hold.expires ~= nil and hold.expires > now()
end

local function applyHold(adapter, hold, clear)
  CancelTimer(HOLD_TIMER)
  adapter.hold = hold
  if hold.expires then
    local remaining = hold.expires - now()
    if remaining <= 0 then
      return applyHold(adapter, { mode = "Off" }, true)
    end
    SetTimer(HOLD_TIMER, math.min(remaining, 2147483647), function()
      if adapter.hold == hold then
        applyHold(adapter, { mode = "Off" }, true)
      end
    end)
  end
  if clear then
    pressClear(adapter)
  end
  save(HOLD_KEY, hold)
  adapter.refreshComfort()
  return true
end

function M.setHold(adapter, mode)
  if type(mode) ~= "string" or not allowedHold(mode) then
    return false
  end
  local hours = timedHolds[mode]
  return applyHold(adapter, { mode = mode, expires = hours and now() + hours * 3600000 or nil }, mode == "Off")
end

-- A manual setpoint without scheduling is a permanent change. With scheduling
-- it lasts until the next scheduled event unless a hold is in effect.
function M.manualChange(adapter)
  local hold = adapter.hold
  if not enabled("Scheduling Enabled") and not holdActive(hold) and hold.mode ~= "Permanent" then
    applyHold(adapter, { mode = "Permanent" }, false)
  end
end

function M.held(adapter)
  local hold = adapter.hold
  return holdActive(hold) or (enabled("Scheduling Enabled") and hold.mode ~= "Off")
end

function M.publishHoldModes(adapter)
  if not allowedHold(adapter.hold.mode) then
    applyHold(adapter, { mode = M.holdModes()[1] }, false)
  end
end

-- Earlier revisions kept the schedule presets and the remote sensor choice
-- under keys of their own. Move them once to the keys the thermostat library
-- reads, before it first loads; a preset's HVAC mode becomes its native label.
function M.adoptStores(modeLabels)
  local presets = stored(PRESETS_KEY)
  if presets then
    local list = {}
    for name, fields in pairs(presets) do
      if type(fields) == "table" then
        local copy = {}
        for id, value in pairs(fields) do
          copy[id] = value
        end
        copy.hvac_mode = modeLabels[copy.hvac_mode] or copy.hvac_mode
        list[name] = copy
      end
    end
    persist:set("Presets", list)
    save(PRESETS_KEY, nil)
  end
  local remote = stored(SENSOR_KEY)
  if remote then
    persist:set("RemoteSensorInUse", remote.inUse == true)
    save(SENSOR_KEY, nil)
  end
end

-- The thermostat's own schedule preset fields: its HA presets and swing modes.
function M.presetFields(state)
  local fields = {}
  for _, option in ipairs(options) do
    local keys = option.section and state[option.category].keys or {}
    if #keys > 0 then
      fields[#fields + 1] = { id = option.field, label = option.label, items = keys }
    end
  end
  return fields
end

-- Apply a schedule preset's command as one exact temperature and mode request,
-- then its fan mode, HA preset and swing mode, in turn. Nothing is sent while
-- a hold applies.
function M.applyPreset(adapter, core, command, onResult)
  local state = adapter:confirmed()
  if not state then
    return false
  end
  if M.held(adapter) then
    log:info("Thermostat preset %s skipped during a hold", command.preset)
    return false
  end
  local sets, fields = command.sets, command.fields or {}
  local mode = sets.hvacMode and state.hvac.byLabel[command.hvacMode:lower()] or nil
  local parameters = core.presetTemperature(state, mode or state.mode, command)
  local steps = {}
  if parameters then
    parameters.hvac_mode = mode
    adapter.rangeIntent = nil
    steps[1] = { "set_temperature", parameters }
  elseif mode then
    steps[1] = { "set_hvac_mode", { hvac_mode = mode } }
  end
  local chosen = {
    fan_mode = sets.fanMode and command.fanMode or nil,
    preset_mode = fields.preset_mode,
    swing_mode = fields.swing_mode,
  }
  for _, option in ipairs(options) do
    local value = chosen[option.field]
    if value and state[option.category].allowed[value] then
      steps[#steps + 1] = { option.action, { [option.field] = value } }
    end
  end
  -- Each request waits for Home Assistant to accept the one before, so Last
  -- Command Result keeps the first refusal. A newer command ends the preset.
  local function run(index)
    local step = steps[index]
    return step ~= nil
      and adapter:command(step[1], step[2], function(result, latest)
        if result ~= "accepted" then
          onResult(result)
        elseif latest then
          run(index + 1)
        end
      end)
  end
  -- The humidity part goes on its own: it may belong to a linked humidifier.
  local humid = (sets.humidify or sets.dehumidify or sets.humidityMode)
    and core.humidity(adapter, state, command, onResult)
  return run(1) or humid and true or false
end

-- Navigator extras ----------------------------------------------------------------

function M.extras(adapter, state)
  local sections, shown = {}, {}
  local comfort = M.comfort(adapter)
  if comfort then
    sections[#sections + 1] = {
      label = "Comfort Setting Select",
      objects = {
        { type = "list", id = "comfortSwitch", label = "Comfort Setting", items = comfort.list },
      },
    }
    shown.comfortSwitch = comfort.current
  end
  for _, option in ipairs(options) do
    local keys = option.section and state and state[option.category].keys or {}
    if #keys > 0 then
      sections[#sections + 1] = {
        label = option.section,
        objects = {
          { type = "list", id = option.id, label = option.label, items = keys },
        },
      }
      shown[option.id] = M.current(state, option.category, option.current)
    end
  end
  return sections, shown
end

function M.install(adapter, refresh)
  adapter.comfortLists, adapter.refreshComfort = {}, refresh
  local hold = stored(HOLD_KEY) or {}
  hold = { mode = plain(hold.mode, 16) or "Permanent", expires = tonumber(hold.expires) }
  adapter.hold = hold

  for _, name in ipairs({ "Scheduling_Enabled", "Hold_Modes_Enabled" }) do
    adapter:handle(OPC, name, function()
      M.publishHoldModes(adapter)
      adapter:helpersChanged()
      refresh(true)
    end)
  end
  for _, name in ipairs({
    "Mode_States_Enabled",
    "Mode_Selection_Entity_ID",
    "Clear_Hold_Entity_ID",
    "Humidifier_Entity_ID",
  }) do
    adapter:handle(OPC, name, function()
      adapter:helpersChanged()
      refresh(true)
    end)
  end
  for _, name in ipairs(comfortNames) do
    adapter:handle(OPC, name .. "_Mode_Selection", function()
      refresh(true)
    end)
  end
  for _, name in ipairs({ "Display_Precision", "Setpoint_Precision" }) do
    adapter:handle(OPC, name, function()
      refresh(true)
    end)
  end
  -- Resume a timed hold across reloads; one that expired while stopped clears.
  applyHold(adapter, allowedHold(hold.mode) and hold or { mode = "Off" }, false)
end

function M.helperChanged(adapter, role)
  if role == "clearHold" and adapter.pendingClear and adapter:helper("clearHold") then
    pressClear(adapter)
  end
end

function M.destroy()
  CancelTimer(HOLD_TIMER)
end

return M
