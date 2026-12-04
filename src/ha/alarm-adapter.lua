-- One Home Assistant alarm entity drives one native security partition.
local bit = require("bit")
local contract = require("ha.contract")
local Endpoint = require("ha.endpoint-adapter")
local values = require("lib.values")
local notifications = require("ha.notifications")
local zones = require("ha.alarm-zones")
local partitionCommands = require("ha.endpoint-families").alarm_control_panel.proxyCommands["security.c4i"]

local PANEL, PARTITION = 5001, 5002
local states = {
  disarmed = { "Disarmed", "DISARMED_READY" },
  arming = { "Arming", "EXIT_DELAY" },
  pending = { "Entry delay", "ENTRY_DELAY" },
  disarming = { "Disarming", "ARMED" },
  triggered = { "Alarm triggered", "ALARM" },
}
local modes = {
  { "Home", "home", 1 },
  { "Away", "away", 2 },
  { "Night", "night", 4 },
  { "Vacation", "vacation", 32 },
  { "Custom Bypass", "custom_bypass", 16 },
}
local modeByLabel = {}
for _, mode in ipairs(modes) do
  local label, name = mode[1], mode[2]
  modeByLabel[label] = mode
  states["armed_" .. name] = { "Armed " .. label:lower(), "ARMED", label }
end

-- The legacy alarm let the installer turn arm modes off; these never add a
-- mode Home Assistant does not support. The security proxy takes its arm
-- modes only from the driver's fixed capabilities, so an Off mode stays on
-- the keypad and is refused when chosen.
local function offered(label)
  return Properties["Offer arm " .. label:lower()] ~= "Off"
end

local function armCodeRequired(attributes)
  local choice = Properties["Require code to arm"]
  if choice == "On" then
    return true
  elseif choice == "Off" then
    return false
  end
  return attributes.code_arm_required == true
end

local function delaySeconds(name)
  local seconds = tonumber(Properties[name])
  if seconds and seconds >= 0 and seconds <= 600 and seconds == math.floor(seconds) then
    return seconds
  end
end

local function decode(state, attributes)
  local native = states[state]
  if not native then
    return nil
  end
  local features = attributes.supported_features
  if not contract.integer(features) then
    features = 0
  end
  local supported = {}
  for _, mode in ipairs(modes) do
    if bit.band(features, mode[3]) ~= 0 then
      if offered(mode[1]) then
        supported[#supported + 1] = mode[1]
      else
        features = features - mode[3]
      end
    end
  end
  local codeFormat = attributes.code_format
  local disarmCode = codeFormat == "number" or codeFormat == "text"
  return {
    label = native[1],
    native = native[2],
    nativeType = native[3] or "",
    state = state,
    features = features,
    -- What Home Assistant supports before the Offer arm settings remove modes.
    reported = contract.integer(attributes.supported_features) and attributes.supported_features or 0,
    modes = table.concat(supported, ", "),
    armCode = armCodeRequired(attributes),
    disarmCode = disarmCode,
    numericCode = codeFormat == "number",
  }
end

local function same(current, previous)
  return current.state == previous.state
    and current.features == previous.features
    and current.reported == previous.reported
    and current.armCode == previous.armCode
    and current.disarmCode == previous.disarmCode
    and current.numericCode == previous.numericCode
end

local delayEvents = {
  arming = { started = 1010, ended = 1011 },
  pending = { started = 1012, ended = 1013 },
}

local function armed(state)
  return state:match("^armed_") ~= nil
end

-- The setting and message for a change of partition state, if one notifies:
-- armed once the arming delay has ended, disarmed from any other state, and the
-- alarm going off. A panel that re-arms itself after going off is not newly
-- armed.
local function notification(current, previous, name)
  if armed(current.state) and not armed(previous.state) and previous.state ~= "triggered" then
    return "Notify when armed", name .. " is " .. current.label:lower() .. "."
  elseif current.state == "disarmed" then
    return "Notify when disarmed", name .. " is disarmed."
  elseif current.state == "triggered" then
    return "Notify when the alarm goes off", "The alarm on " .. name .. " went off."
  end
end

local function publish(current, previous, kind, adapter)
  if kind == "state" and current and previous and current.state ~= previous.state then
    local ended, started = delayEvents[previous.state], delayEvents[current.state]
    if ended then
      C4:FireEventByID(ended.ended)
    end
    if started then
      C4:FireEventByID(started.started)
    end
    local name = notifications.deviceName()
    local setting, message = notification(current, previous, name)
    if setting then
      notifications.notify(setting, name .. ": " .. current.label, message)
    end
  end
  if kind == "lost" then
    C4:FireEventByID(1002)
    if adapter.reportedUnavailable then
      notifications.unavailable()
    end
  end
  values:update("Supported arm modes", current and current.modes or "", "STRING")
  if not previous or not current or current.armCode ~= previous.armCode then
    C4:SendToProxy(
      PARTITION,
      "CODE_REQUIRED",
      { CODE_REQUIRED_TO_ARM = current and current.armCode or false },
      "NOTIFY"
    )
  end
  if not current or not previous or current.state ~= previous.state or current.disarmCode ~= previous.disarmCode then
    local command = kind == "state" and previous and "PARTITION_STATE" or "PARTITION_STATE_INIT"
    local state = current and current.native or "OFFLINE"
    local detail = current and current.nativeType or ""
    local params = { STATE = state, TYPE = detail, CODE_REQUIRED_TO_CLEAR = current and current.disarmCode or false }
    -- Home Assistant reports no delay length; the installer's setting drives the countdown.
    local delay = state == "EXIT_DELAY" and delaySeconds("Exit delay (seconds)")
      or state == "ENTRY_DELAY" and delaySeconds("Entry delay (seconds)")
      or nil
    if delay then
      params.DELAY_TIME_TOTAL, params.DELAY_TIME_REMAINING = delay, delay
    end
    C4:SendToProxy(PARTITION, command, params, "NOTIFY")
    C4:SendToProxy(PANEL, "PANEL_PARTITION_STATE", { PARTITION_ID = 1, STATE = state, TYPE = detail }, "NOTIFY")
  end
end

local function alarmCommand(owner, disarm, params)
  local id = params.InterfaceID
  local origin = type(id) == "string" and #id <= 128 and not id:find("[%c]") and id or nil
  local function failed(needsCode)
    if disarm then
      C4:SendToProxy(PARTITION, "DISARM_FAILED", { INTERFACE_ID = origin }, "NOTIFY")
    else
      C4:SendToProxy(PARTITION, "ARM_FAILED", {
        INTERFACE_ID = origin,
        ACTION = needsCode and "keypad" or nil,
      }, "NOTIFY")
    end
  end
  local state = owner:confirmed()
  if not state then
    -- The keypad hears that the request failed rather than waiting for a state.
    failed(false)
    return owner:unready()
  end
  local action = "alarm_disarm"
  if not disarm then
    local mode = modeByLabel[params.ArmType]
    if not mode or bit.band(state.features, mode[3]) == 0 then
      local reason = mode
          and bit.band(state.reported, mode[3]) ~= 0
          and string.format("Arm %s is turned off in Offer arm %s.", mode[1]:lower(), mode[1]:lower())
        or "Choose an arm mode supported by this alarm in Home Assistant."
      values:update("Last Command Result", reason, "STRING")
      failed(false)
      return false
    end
    action = "alarm_arm_" .. mode[2]
  end
  local code = params.UserCode
  -- A saved Alarm Code stands in when the keypad sends none, as the Lock Code does.
  local saved = Properties["Alarm Code"]
  if (code == nil or code == "") and type(saved) == "string" and saved ~= "" then
    code = saved
  end
  local requiresCode = (disarm and state.disarmCode) or (not disarm and state.armCode)
  local hasCode = type(code) == "string"
    and #code > 0
    and #code <= 64
    and not code:find("%c")
    and (not state.numericCode or code:match("^%d+$") ~= nil)
  if (requiresCode or (code ~= nil and code ~= "")) and not hasCode then
    values:update("Last Command Result", "Enter the alarm code in Control4 and try again.", "STRING")
    failed(true)
    return false
  end
  return owner:command(action, { code = hasCode and code or nil }, function(status, latest)
    if latest and status ~= "accepted" then
      -- Home Assistant refused the code: ask the keypad for it again.
      local badCode = status == "invalid_code"
      if badCode then
        values:update("Last Command Result", "Home Assistant rejected the alarm code. Enter the code again.", "STRING")
      end
      failed(badCode)
    end
  end)
end

local function install(owner)
  -- Reread the panel so a changed arm-mode or code option applies at once.
  for _, name in ipairs({
    "Require code to arm",
    "Offer arm home",
    "Offer arm away",
    "Offer arm night",
    "Offer arm vacation",
    "Offer arm custom bypass",
  }) do
    owner:handle(OPC, (name:gsub("%W+", "_")), function()
      return owner.consumer ~= nil and owner.entity ~= nil and owner.consumer:refreshSelected()
    end)
  end
  -- The native handler traces parameters before checking where a message belongs.
  for _, binding in ipairs({ PANEL, PARTITION }) do
    RFP.suppressDebug[binding] = RFP.suppressDebug[binding] or {}
    for _, command in ipairs({
      "PARTITION_ARM",
      "PARTITION_DISARM",
      "SET_DEFAULT_USER_CODE",
      "KEY_PRESS",
      "ADDITIONAL_INFO",
    }) do
      RFP.suppressDebug[binding][command] = true
    end
  end
  owner:handle(RFP, PARTITION, function(_, command, params)
    if partitionCommands[command] then
      return alarmCommand(owner, command == "PARTITION_DISARM", params)
    elseif command == "EXECUTE_EMERGENCY" then
      -- Like the original BP driver, accept emergency buttons without acting:
      -- triggering a real alarm is not an allowed Home Assistant action.
      return true
    end
  end)
  OPC.suppressDebug = OPC.suppressDebug or {}
  OPC.suppressDebug["Alarm Code"] = true
  C4:SendToProxy(PARTITION, "PARTITION_ENABLED", { ENABLED = "true" }, "NOTIFY")
  C4:SendToProxy(PANEL, "PANEL_INITIALIZED", {}, "NOTIFY")
  owner.stopZones = zones.install(owner, PANEL, PARTITION)
end

local function destroy(owner)
  if owner.stopZones then
    owner.stopZones()
    owner.stopZones = nil
  end
end

local function delaySetting(value)
  return type(value) == "string" and value:match("^%d+$") ~= nil and tonumber(value) <= 600
end

-- A comma list of suite Binary Sensor drivers, as Alarm zones keeps them.
local function zoneSetting(value)
  if
    type(value) ~= "string"
    or #value > 1024
    or not value:match("^%d[%d,]*$")
    or value:find(",,", 1, true)
    or value:sub(-1) == ","
  then
    return false
  end
  local sensors = C4:GetDevicesByC4iName("HA.Binary.Sensor.c4z") or {}
  for id in value:gmatch("%d+") do
    if not (sensors[tonumber(id)] or sensors[id]) then
      return false
    end
  end
  return true
end

-- A legacy Alarm's arm, delay, zone and notification settings carry over
-- during migration. Its own PIN check has no equivalent and stays behind.
local migrationProperties = notifications.migrationProperties({
  "Notify when armed",
  "Notify when disarmed",
  "Notify when the alarm goes off",
  "Notify when unavailable",
})
migrationProperties["Require code to arm"] = { Automatic = true, On = true, Off = true }
for _, mode in ipairs(modes) do
  migrationProperties["Offer arm " .. mode[1]:lower()] = { On = true, Off = true }
end
migrationProperties["Entry delay (seconds)"] = delaySetting
migrationProperties["Exit delay (seconds)"] = delaySetting
migrationProperties["Alarm zones"] = zoneSetting

return {
  new = function()
    return Endpoint.new({
      family = "alarm_control_panel",
      migrationSettings = {
        domain = "alarm_control_panel",
        properties = migrationProperties,
        -- The driver's own write of Alarm zones does not reach its handler.
        staged = function()
          if OPC.Alarm_zones then
            OPC.Alarm_zones()
          end
        end,
      },
      supports = function(entity)
        return contract.endpointDomain(entity) == "alarm_control_panel"
      end,
      decode = decode,
      same = same,
      publish = publish,
      install = install,
      destroy = destroy,
    })
  end,
}
