-- Optional ThermostatV2 comfort features: hold modes, native schedule presets,
-- Navigator extras, the mode-selection and clear-hold helpers, a remote
-- temperature sensor and display precision. Ordinary climate control never
-- depends on any of them.
require("drivers-common-public.global.timer")
local codec = require("ha.codec")
local persist = require("lib.persist")
local log = require("lib.logging")

local M = {}
local proxy, remoteBinding = 5001, 1
local HOLD_KEY, PRESETS_KEY, SENSOR_KEY = "HA.Thermostat.Hold", "HA.Thermostat.Presets", "HA.Thermostat.RemoteSensor"
local HOLD_TIMER = "HA.Thermostat.HoldTimer"
-- BP Thermostat 108 offered these names in this order to Programming.
local comfortNames = { "Away", "Home", "Sleep" }
local timedHolds = { ["2 Hours"] = 2, ["4 Hours"] = 4 }
local presetFields = {
  hvac_mode = true,
  fan_mode = true,
  preset_mode = true,
  heat_setpoint_c = true,
  heat_setpoint_f = true,
  cool_setpoint_c = true,
  cool_setpoint_f = true,
  single_setpoint_c = true,
  single_setpoint_f = true,
}
local MAX_PRESETS = 64

local function notify(command, parameters)
  C4:SendToProxy(proxy, command, parameters, "NOTIFY")
end

local function enabled(name)
  return Properties[name] == "True"
end

local function now()
  return C4:GetTime()
end

function M.escape(text)
  return (tostring(text):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function unescape(text)
  return (text:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&apos;", "'"):gsub("&amp;", "&"))
end

local function plain(value, limit)
  return type(value) == "string" and #value > 0 and #value <= (limit or 255) and not value:find("%c") and value or nil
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
  if type(value) ~= "string" or #value > 255 then
    return nil
  end
  for _, domain in ipairs(domains) do
    if value:match("^" .. domain .. "%.[a-z0-9_]+$") then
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
  return table.concat(notes, " ")
end

function M.updateComfortLists(adapter)
  local state = adapter:helper("modeSelector")
  local options = {}
  for _, option in ipairs(state and codec.isArray(state.attributes.options) and state.attributes.options or {}) do
    if plain(option, 255) and not option:find(",", 1, true) then
      options[#options + 1] = option
    end
  end
  for _, name in ipairs(comfortNames) do
    local property = name .. " Mode Selection"
    local current = Properties[property]
    local list = {}
    for index, option in ipairs(options) do
      list[index] = option
    end
    local known = false
    for _, option in ipairs(options) do
      known = known or option == current
    end
    if plain(current, 255) and not known and not current:find(",", 1, true) then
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

function M.selectComfort(adapter, raw)
  local comfort = M.comfort(adapter)
  if not comfort or type(raw) ~= "string" then
    return false
  end
  local option = comfort.choices[raw]
  if not option then
    for name, value in pairs(comfort.choices) do
      if name:lower() == raw:lower() or value == raw then
        option = value
      end
    end
  end
  return option ~= nil and adapter:helperCommand("modeSelector", "select_option", { option = option })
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
  if not adapter:helperCommand("clearHold", "press", {}) then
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
  notify("HOLD_MODE_CHANGED", { MODE = hold.mode })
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
  local modes = table.concat(M.holdModes(), ",")
  if adapter.holdModes ~= modes then
    adapter.holdModes = modes
    notify("ALLOWED_HOLD_MODES_CHANGED", { MODES = modes })
  end
  if not allowedHold(adapter.hold.mode) then
    applyHold(adapter, { mode = M.holdModes()[1] == "Off" and "Off" or "Permanent" }, false)
  else
    notify("HOLD_MODE_CHANGED", { MODE = adapter.hold.mode })
  end
end

-- Schedule presets ----------------------------------------------------------------

function M.storePresets(adapter, raw)
  if type(raw) ~= "string" or #raw > 262144 then
    return false
  end
  local presets, count = {}, 0
  for name, encoded in raw:gmatch('<preset name="([^"]+)" preset_fields="([^"]+)"') do
    count = count + 1
    if count > MAX_PRESETS then
      break
    end
    local fields = {}
    for id, value in unescape(encoded):gmatch('<field id="([^"]+)" value="([^"]*)"') do
      if presetFields[id] and plain(value, 64) then
        fields[id] = value
      end
    end
    local label = plain(unescape(name), 128)
    if label then
      presets[label] = fields
    end
  end
  adapter.presets = presets
  save(PRESETS_KEY, presets)
  return true
end

-- Apply a stored preset as one exact temperature and mode request, then its
-- fan mode and HA preset. A schedule event is skipped while a hold applies.
function M.applyPreset(adapter, core, name)
  local preset = type(name) == "string" and adapter.presets[name]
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
  local sent = false
  if parameters then
    parameters.hvac_mode = mode
    adapter.rangeIntent = nil
    sent = adapter:command("set_temperature", parameters)
  elseif mode then
    sent = adapter:command("set_hvac_mode", { hvac_mode = mode })
  end
  if preset.fan_mode and state.fans.allowed[preset.fan_mode] then
    sent = adapter:command("set_fan_mode", { fan_mode = preset.fan_mode }) or sent
  end
  if preset.preset_mode and state.presets.allowed[preset.preset_mode] then
    sent = adapter:command("set_preset_mode", { preset_mode = preset.preset_mode }) or sent
  end
  if sent then
    notify("PRESET_CHANGED", { NAME = name })
  end
  return sent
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
        math.floor(low),
        math.ceil(high),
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
  if #state.fans.keys > 0 then
    parts[#parts + 1] = listField("fan_mode", "Fan Mode", state.fans.keys)
  end
  if #state.presets.keys > 0 then
    parts[#parts + 1] = listField("preset_mode", "Preset Mode", state.presets.keys)
  end
  parts[#parts + 1] = "</preset_fields>"
  return table.concat(parts)
end

-- Navigator extras ----------------------------------------------------------------

function M.extrasXml(adapter, state)
  local sections = {}
  local comfort = M.comfort(adapter)
  if comfort then
    local items = {}
    for _, name in ipairs(comfort.list) do
      items[#items + 1] = '<item text="' .. name .. '" value="' .. name .. '"/>'
    end
    sections[#sections + 1] = '<section label="Comfort Setting Select">'
      .. '<object type="list" id="comfortSwitch" label="Comfort Setting" command="EXTRAS_CHANGE_COMFORT">'
      .. '<list maxselections="1" minselections="1">'
      .. table.concat(items)
      .. "</list></object></section>"
  end
  if state and #state.presets.keys > 0 then
    local items = {}
    for _, key in ipairs(state.presets.keys) do
      items[#items + 1] = '<item text="' .. M.escape(key) .. '" value="' .. M.escape(key) .. '"/>'
    end
    sections[#sections + 1] = '<section label="Preset Modes">'
      .. '<object type="list" id="presetMode" label="Preset Mode" command="SELECT_HA_PRESET_MODE">'
      .. '<list maxselections="1" minselections="1">'
      .. table.concat(items)
      .. "</list></object></section>"
  end
  return "<extras_setup><extra>" .. table.concat(sections) .. "</extra></extras_setup>"
end

function M.extrasStateXml(adapter, state)
  local comfort = M.comfort(adapter)
  local preset = state and state.preset and state.presets.allowed[state.preset] and state.preset or ""
  return '<extras_state><extra><object id="comfortSwitch" value="'
    .. M.escape(comfort and comfort.current or "")
    .. '"></object><object id="presetMode" value="'
    .. M.escape(preset)
    .. '"></object></extra></extras_state>'
end

function M.publishExtras(adapter, state)
  local setup = M.extrasXml(adapter, state)
  if adapter.extrasSetup ~= setup then
    adapter.extrasSetup = setup
    notify("EXTRAS_SETUP_CHANGED", { XML = setup })
  end
  local current = M.extrasStateXml(adapter, state)
  if adapter.extrasState ~= current then
    adapter.extrasState = current
    notify("EXTRAS_STATE_CHANGED", { XML = current })
  end
end

-- Remote temperature sensor ------------------------------------------------------

local function sensorReading(parameters)
  local celsius, fahrenheit = tonumber(parameters.CELSIUS), tonumber(parameters.FAHRENHEIT)
  local valid = function(value)
    return value and value == value and value > -200 and value < 500
  end
  if valid(celsius) or valid(fahrenheit) then
    return { C = valid(celsius) and celsius or nil, F = valid(fahrenheit) and fahrenheit or nil }
  end
end

function M.remoteTemperature(adapter, unit, core)
  local reading = adapter.remote.inUse and adapter.remote.reading
  if not reading or not unit then
    return nil
  end
  return reading[unit] or core.convert(reading[unit == "C" and "F" or "C"], unit == "C" and "F" or "C", unit)
end

function M.install(adapter, refresh)
  adapter.comfortLists = {}
  adapter.presets = stored(PRESETS_KEY) or {}
  local hold = stored(HOLD_KEY) or {}
  hold = { mode = plain(hold.mode, 16) or "Permanent", expires = tonumber(hold.expires) }
  local remote = stored(SENSOR_KEY) or {}
  adapter.remote = { inUse = remote.inUse == true }
  adapter.hold = hold

  adapter:handle(RFP, remoteBinding, function(_, command, parameters)
    if command == "VALUE_INITIALIZE" or command == "VALUE_INITIALIZED" or command == "VALUE_CHANGED" then
      local reading = sensorReading(parameters or {})
      if reading then
        adapter.remote.reading = reading
        refresh()
      end
      return reading ~= nil
    elseif command == "VALUE_UNAVAILABLE" then
      adapter.remote.reading = nil
      refresh()
      return true
    end
    return false
  end)
  adapter:handle(OBC, remoteBinding, function(_, _, bound)
    adapter.remote.reading = nil
    if bound then
      C4:SendToProxy(remoteBinding, "GET_SENSOR_VALUE", {})
    end
    refresh()
  end)
  for _, name in ipairs({ "Scheduling_Enabled", "Hold_Modes_Enabled" }) do
    adapter:handle(OPC, name, function()
      M.publishHoldModes(adapter)
      notify("DYNAMIC_CAPABILITIES_CHANGED", { CAN_PRESET_SCHEDULE = enabled("Scheduling Enabled") })
      adapter:helpersChanged()
      refresh(true)
    end)
  end
  for _, name in ipairs({ "Mode_States_Enabled", "Mode_Selection_Entity_ID", "Clear_Hold_Entity_ID" }) do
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
  adapter.holdModes = nil
  M.publishHoldModes(adapter)
  notify("DYNAMIC_CAPABILITIES_CHANGED", { CAN_PRESET_SCHEDULE = enabled("Scheduling Enabled") })
  notify("REMOTE_SENSOR_CHANGED", { IN_USE = tostring(adapter.remote.inUse) })
end

function M.setRemoteSensor(adapter, raw)
  local inUse = raw == true or raw == "True" or raw == "true"
  adapter.remote.inUse = inUse
  save(SENSOR_KEY, { inUse = inUse })
  notify("REMOTE_SENSOR_CHANGED", { IN_USE = tostring(inUse) })
  if inUse then
    C4:SendToProxy(remoteBinding, "GET_SENSOR_VALUE", {})
  end
  return true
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
