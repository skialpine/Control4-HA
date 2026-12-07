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

function M.escape(text)
  return (tostring(text):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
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
function M.selectOption(adapter, field, raw)
  local option, state = optionByField[field], adapter:confirmed()
  local list = state and option and state[option.category]
  if not list then
    return false
  end
  local value = type(raw) == "string" and (list.allowed[raw] and raw or list.byLabel[raw:lower()])
  if type(value) == "string" then
    return adapter:command(option.action, { [field] = value })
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
  return { "Permanent" }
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
  adapter.thermostat:holdStatus(hold.mode, M.holdModes())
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
  local modes = M.holdModes()
  if not allowedHold(adapter.hold.mode) then
    applyHold(adapter, { mode = modes[1] }, false)
  else
    adapter.thermostat:holdStatus(adapter.hold.mode, modes)
  end
end

local setpointFields = {
  heat_setpoint_c = true,
  heat_setpoint_f = true,
  cool_setpoint_c = true,
  cool_setpoint_f = true,
  single_setpoint_c = true,
  single_setpoint_f = true,
}

function M.acceptPresetField(_, key, value)
  return (optionByField[key] ~= nil or setpointFields[key] == true) and M.optionName(value) ~= nil
end

M.presetStore = {
  read = function()
    return stored(PRESETS_KEY)
  end,
  write = function(presets)
    save(PRESETS_KEY, codec.object(presets))
  end,
}

M.remoteStore = {
  read = function()
    local remote = stored(SENSOR_KEY)
    return remote ~= nil and remote.inUse == true
  end,
  write = function(inUse)
    save(SENSOR_KEY, { inUse = inUse })
  end,
}

-- Apply a stored preset as one exact temperature and mode request, then its
-- fan mode, HA preset and swing mode, in turn. A schedule event is skipped
-- while a hold applies.
function M.applyPreset(adapter, core, name, preset)
  local state = adapter:confirmed()
  if not preset or not state then
    return false
  end
  if M.held(adapter) then
    log:info("Thermostat schedule event %s skipped during a hold", name)
    return false
  end
  local mode = preset.hvac_mode
  if mode and not state.hvac.allowed[mode] then
    mode = state.hvac.byLabel[mode:lower()]
    if not mode then
      return false
    end
  end
  local parameters = core.presetTemperature(state, mode or state.mode, preset)
  local steps = {}
  if parameters then
    parameters.hvac_mode = mode
    adapter.rangeIntent = nil
    steps[1] = { "set_temperature", parameters }
  elseif mode then
    steps[1] = { "set_hvac_mode", { hvac_mode = mode } }
  end
  for _, option in ipairs(options) do
    local value = preset[option.field]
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
        if result == "accepted" and latest then
          run(index + 1)
        end
      end)
  end
  return run(1)
end

local function listField(id, label, keys, labels)
  local items = {}
  for _, key in ipairs(keys) do
    items[#items + 1] = '<item text="'
      .. M.escape(labels and labels[key] or key)
      .. '" value="'
      .. M.escape(key)
      .. '" />'
  end
  return '<field id="'
    .. id
    .. '" type="list" label="'
    .. label
    .. '"><list>'
    .. table.concat(items)
    .. "</list></field>"
end

function M.presetFieldsXml(state, core)
  if not state.unit or not state.minimum or not state.maximum then
    return nil
  end
  local parts = { "<preset_fields>", listField("hvac_mode", "HVAC Mode", state.hvac.keys, core.modeLabels) }
  local function setpoint(role, label, exclude)
    for _, unit in ipairs({ "C", "F" }) do
      local low, high = core.convert(state.minimum, state.unit, unit), core.convert(state.maximum, state.unit, unit)
      local resolution = core.resolution(state, unit)
      parts[#parts + 1] = string.format(
        '<field id="%s_setpoint_%s" type="number" label="%s" min="%s" max="%s" res="%s" exclude_if="hvac_mode=%s" />',
        role,
        unit:lower(),
        label,
        -- Inside the limits, so the field never offers a value the thermostat rejects.
        math.ceil(low - 1e-9),
        math.floor(high + 1e-9),
        resolution,
        exclude
      )
    end
  end
  if state.canRange then
    setpoint("heat", "Heat Setpoint", "cool,off,fan_only,dry")
    setpoint("cool", "Cool Setpoint", "heat,off,fan_only,dry")
  end
  if state.canSingle then
    setpoint("single", "Setpoint", state.canRange and "heat_cool,off,fan_only" or "off,fan_only")
  end
  for _, option in ipairs(options) do
    local keys = state[option.category].keys
    if #keys > 0 then
      parts[#parts + 1] = listField(option.field, option.label, keys)
    end
  end
  parts[#parts + 1] = "</preset_fields>"
  return table.concat(parts)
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
  adapter.comfortLists = {}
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
  applyHold(
    adapter,
    allowedHold(hold.mode) and hold or { mode = M.holdModes()[1] == "Off" and "Off" or "Permanent" },
    false
  )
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
