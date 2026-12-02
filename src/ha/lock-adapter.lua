-- Native lock commands and state projection.
local bit = require("bit")
local contract = require("ha.contract")
local Endpoint = require("ha.endpoint-adapter")
local values = require("lib.values")

local LOCK = 5001
-- The legacy lock's relay output: a closed relay locks and an open one unlocks.
local RELAY = 10
local relayActions = { CLOSE = "lock", OPEN = "unlock", TOGGLE = "toggle", TRIGGER = "toggle", PULSE = "toggle" }
-- The Lock proxy shows only locked, unlocked, fault and unknown. A lock that is
-- moving keeps its last settled status there and names the movement in the
-- last action; toggle says what Toggle does in each state: a moving lock is
-- sent the other way, and a jammed lock is locked, the safe reading. A lock
-- Home Assistant reports unknown takes no commands, like every unknown device.
local states = {
  locked = { label = "Locked", native = "locked", relay = "CLOSED", toggle = "unlock" },
  unlocked = { label = "Unlocked", native = "unlocked", relay = "OPENED", toggle = "lock" },
  open = { label = "Open", native = "unlocked", relay = "OPENED", toggle = "lock" },
  opening = { label = "Opening", moving = "Opening…", toggle = "lock" },
  locking = { label = "Locking", moving = "Locking…", toggle = "unlock" },
  unlocking = { label = "Unlocking", moving = "Unlocking…", toggle = "lock" },
  jammed = { label = "Jammed", native = "fault", toggle = "lock" },
}
-- LockEntityFeature.OPEN: the lock can unlatch.
local OPEN_FEATURE = 1
local SET_LOCK_STATE = { "Lock", "Unlock", "Toggle" }

-- The status the Lock proxy last showed, kept while the lock moves.
local settled = "unknown"
-- The status a Control4 request asked for and when, so the change it causes
-- is told apart from one made at the lock. Home Assistant confirms within
-- seconds; a change after this long is the lock's own.
local pending
local PENDING_MS = 30000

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
    moving = status.moving,
    changedBy = type(attributes.changed_by) == "string" and attributes.changed_by ~= "" and attributes.changed_by
      or nil,
    toggle = status.toggle,
    canOpen = bit.band(tonumber(attributes.supported_features) or 0, OPEN_FEATURE) ~= 0,
    relay = status.relay,
    battery = batteryStatus,
    batteryLevel = batteryStatus and battery or nil,
  }
end

local function same(current, previous)
  return current.state == previous.state
    and current.canOpen == previous.canOpen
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
    local before = settled
    if current and current.native then
      settled = current.native
    elseif not current then
      settled = "unknown"
    end
    local params = {
      LOCK_STATUS = settled,
      LAST_ACTION_DESCRIPTION = current and (current.moving or current.label) or "Unavailable",
    }
    -- The first state after the driver starts or reconnects, and a lost lock,
    -- set the status without firing a lock event.
    local initialize = kind ~= "state" or not previous or not current
    if not initialize and current.relay and current.native ~= before then
      -- A locked or unlocked change of status: from a Control4 request when it
      -- matches one still pending, otherwise made elsewhere, which fires
      -- Control4's manual events. Open settling to unlocked, or a lock that
      -- fails back to unlocked, changes no status and is no one's change.
      local commanded = pending ~= nil and pending.status == current.native and C4:GetTime() - pending.at <= PENDING_MS
      pending = nil
      params.SOURCE = commanded and "Control4" or "Home Assistant"
      params.MANUAL = not commanded
      if not commanded and current.changedBy then
        params.LAST_ACTION_DESCRIPTION = current.label .. " by " .. current.changedBy
      end
    end
    C4:SendToProxy(LOCK, initialize and "LOCK_STATUS_INITIALIZE" or "LOCK_STATUS_CHANGED", params, "NOTIFY")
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
local function validCode(code)
  if type(code) == "string" and #code > 0 and #code <= 64 and not code:find("%c") then
    return code
  end
end

local function savedCode()
  return validCode(Properties["Lock Code"])
end

local function control(owner, action, given)
  local state = owner:confirmed()
  if not state then
    return owner:unready()
  end
  -- The Lock proxy has no per-action PIN field. Use the code Programming gave
  -- for this request, else the saved Lock Code, else let Home Assistant apply
  -- the default code configured on that entity.
  local code = validCode(given) or savedCode()
  pending = { status = action == "lock" and "locked" or "unlocked", at = C4:GetTime() }
  return owner:command(action, { code = code }, function(status, latest)
    if latest and status ~= "accepted" then
      pending = nil
    end
    if latest and status == "invalid_code" then
      values:update(
        "Last Command Result",
        validCode(given) and "Home Assistant rejected the code given with Set Lock State. Check its Code."
          or code and "Home Assistant rejected the lock code. Check Lock Code in Properties."
          or "Enter the Lock Code in Properties, or set a default code for this lock in Home Assistant.",
        "STRING"
      )
    end
  end)
end

local function install(owner)
  settled, pending = "unknown", nil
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
  function setState(action, code)
    if action == "toggle" then
      local state = owner:confirmed()
      if not state then
        return owner:unready()
      end
      return control(owner, state.toggle, code)
    elseif action == "open" then
      local state = owner:confirmed()
      if not state then
        return owner:unready()
      elseif not state.canOpen then
        values:update("Last Command Result", "This lock cannot unlatch, so Open does nothing.", "STRING")
        return false
      end
    end
    return action and control(owner, action, code) or false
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
  -- Open appears only for a lock that can unlatch.
  owner:handle(GCPL, "Set_Lock_State", function(parameter)
    if parameter ~= "State" then
      return {}
    end
    local state = owner:confirmed()
    local choices = { unpack(SET_LOCK_STATE) }
    if state and state.canOpen then
      choices[#choices + 1] = "Open"
    end
    return choices
  end)
  -- Set Lock State may carry a code, so its parameters are never traced. The
  -- handler library looks the name up as Director sends it, with spaces.
  EC.suppressDebug = EC.suppressDebug or {}
  EC.suppressDebug["Set Lock State"] = true
  owner:handle(EC, "Set_Lock_State", function(params)
    local action = ({ Lock = "lock", Unlock = "unlock", Toggle = "toggle", Open = "open" })[params.State]
    return setState(action, params.Code)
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
