-- Native lock commands and state projection.
local contract = require("ha.contract")
local Endpoint = require("ha.endpoint-adapter")
local values = require("lib.values")

local LOCK = 5001
-- The legacy lock's relay output: a closed relay locks and an open one unlocks.
local RELAY = 10
local relayActions = { CLOSE = "lock", OPEN = "unlock", TOGGLE = "toggle", TRIGGER = "toggle", PULSE = "toggle" }
local states = {
  locked = { label = "Locked", native = "locked", relay = "CLOSED" },
  unlocked = { label = "Unlocked", native = "unlocked", relay = "OPENED" },
  open = { label = "Open", native = "unlocked", relay = "OPENED" },
  opening = { label = "Opening", native = "unknown" },
  locking = { label = "Locking", native = "unknown" },
  unlocking = { label = "Unlocking", native = "unknown" },
  jammed = { label = "Jammed", native = "fault" },
}

local function decode(state, attributes)
  local status = states[state]
  if not status then
    return nil
  end
  local battery = tonumber(attributes.lock_battery) or tonumber(attributes.battery_level)
  local batteryStatus
  if battery and battery >= 0 and battery <= 100 then
    batteryStatus = battery > 50 and "normal" or battery > 25 and "warning" or "critical"
  end
  return {
    state = state,
    label = status.label,
    native = status.native,
    relay = status.relay,
    battery = batteryStatus,
    batteryLevel = batteryStatus and battery or nil,
  }
end

local function same(current, previous)
  return current.state == previous.state
    and current.battery == previous.battery
    and current.batteryLevel == previous.batteryLevel
end

-- The relay output reports the confirmed lock state: closed when locked.
local function notifyRelay(state, transition)
  C4:SendToProxy(RELAY, transition and state.relay or "STATE_" .. state.relay, {}, "NOTIFY")
end

local function publish(current, previous, kind)
  if current and current.relay and (not previous or current.relay ~= previous.relay) then
    notifyRelay(current, kind == "state" and previous ~= nil)
  end
  if not current or not previous or current.state ~= previous.state then
    C4:SendToProxy(LOCK, "LOCK_STATUS_CHANGED", {
      LOCK_STATUS = current and current.native or "unknown",
      LAST_ACTION_DESCRIPTION = current and current.label or "Unavailable",
    }, "NOTIFY")
  end
  if current and current.battery and (not previous or current.battery ~= previous.battery) then
    C4:SendToProxy(LOCK, "BATTERY_STATUS_CHANGED", { BATTERY_STATUS = current.battery }, "NOTIFY")
  end
  if current and previous and kind == "state" and current.state == "jammed" and previous.state ~= "jammed" then
    C4:FireEventByID(1000)
  end
  UpdateProperty("Lock state", current and current.label or "Unavailable")
  if current and current.batteryLevel then
    values:update("Battery Level", current.batteryLevel, "NUMBER")
    UpdateProperty("Battery level", tostring(current.batteryLevel) .. "%")
  else
    UpdateProperty("Battery level", "Unknown")
    -- -1 marks a reading that is gone, as Target humidity does. The Lock proxy
    -- takes only normal, warning or critical, so its badge cannot be cleared.
    if values:getValue("Battery Level") then
      values:update("Battery Level", -1, "NUMBER")
    end
  end
  if kind == "lost" then
    C4:FireEventByID(1002)
  end
end

-- The optional Lock Code from BP Lock 102. It is sent only with this lock's own
-- request and is never logged, shown or exported.
local function savedCode()
  local code = Properties["Lock Code"]
  if type(code) == "string" and #code > 0 and #code <= 64 and not code:find("%c") then
    return code
  end
end

local function control(owner, action)
  local state = owner:confirmed()
  if not state then
    return owner:unready()
  end
  -- The Lock proxy has no per-action PIN field. Use the saved Lock Code, or let
  -- Home Assistant apply the default code configured on that entity.
  local code = savedCode()
  return owner:command(action, { code = code }, function(status, latest)
    if latest and status == "invalid_code" then
      values:update(
        "Last Command Result",
        code and "Home Assistant rejected the lock code. Check Lock Code in Properties."
          or "Enter the Lock Code in Properties, or set a default code for this lock in Home Assistant.",
        "STRING"
      )
    end
  end)
end

local function install(owner)
  OPC.suppressDebug = OPC.suppressDebug or {}
  OPC.suppressDebug["Lock Code"] = true
  RFP.suppressDebug[LOCK] = RFP.suppressDebug[LOCK] or {}
  for _, command in ipairs({ "ADD_USER", "DELETE_USER", "EDIT_USER", "SET_ADMIN_CODE", "SET_CUSTOM_SETTINGS" }) do
    RFP.suppressDebug[LOCK][command] = true
  end
  local setState
  owner:handle(RFP, LOCK, function(_, command)
    if command == "LOCK" or command == "UNLOCK" then
      return control(owner, command:lower())
    elseif command == "TOGGLE" then
      return setState("toggle")
    end
  end)
  function setState(action)
    if action == "toggle" then
      local state = owner:confirmed()
      if state and (state.state == "locked" or state.state == "unlocked" or state.state == "open") then
        return control(owner, state.state == "locked" and "unlock" or "lock")
      end
      return false
    end
    return action and control(owner, action) or false
  end
  owner:handle(RFP, RELAY, function(_, command)
    return setState(relayActions[command])
  end)
  owner:handle(OBC, RELAY, function(_, _, bound)
    local state = bound and owner:confirmed()
    if state and state.relay then
      notifyRelay(state, false)
    end
  end)
  owner:handle(EC, "Set_Lock_State", function(params)
    return setState(({ Lock = "lock", Unlock = "unlock", Toggle = "toggle" })[params.State])
  end)
  owner:handle(TC, "IS_JAMMED", function()
    local state = owner:confirmed()
    return state ~= nil and state.state == "jammed"
  end)
end

return {
  new = function()
    return Endpoint.new({
      family = "lock",
      supports = function(entity)
        return contract.endpointDomain(entity) == "lock"
      end,
      decode = decode,
      same = same,
      publish = publish,
      install = install,
    })
  end,
}
