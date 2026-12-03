-- Native lock commands and state projection.
local contract = require("ha.contract")
local lockSources = require("ha.lock-sources")
local Endpoint = require("ha.endpoint-adapter")
local lockManage = require("ha.lock-manage")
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

-- The status the Lock proxy last showed, kept while the lock moves.
local settled = "unknown"
-- When Control4 last asked for each status, so the change it causes is told
-- apart from one made at the lock. Home Assistant confirms within seconds; a
-- change after this long is the lock's own.
local pending = {}
local PENDING_MS = 30000
-- The Manage Lock screen (ha.lock-manage) for this lock.
local manage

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
    changedBy = lockSources.changedBy(attributes.changed_by),
    toggle = status.toggle,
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
    local before = settled
    if current and current.native then
      settled = current.native
      if settled == "fault" then
        -- A jam ends whatever Control4 asked for.
        pending = {}
      end
    elseif not current then
      settled, pending = "unknown", {}
    end
    local params = {
      LOCK_STATUS = settled,
      LAST_ACTION_DESCRIPTION = current and (current.moving or current.label) or "Unavailable",
    }
    -- The first state after the driver starts or reconnects, and a lost lock,
    -- set the status without firing a lock event.
    local initialize = kind ~= "state" or not previous or not current
    if not initialize and current.relay and current.native == before then
      -- Open settling to unlocked, or a lock that fails back to where it was,
      -- changes no status and is no one's change; what Control4 asked for
      -- meanwhile has ended.
      pending = {}
    elseif not initialize and current.relay then
      -- A locked or unlocked change of status: from a Control4 request when it
      -- matches one still pending, otherwise made elsewhere, which fires
      -- Control4's manual events. A Toggle while the lock moves leaves both of
      -- its requests pending, so each settles as Control4's.
      local at = pending[current.native]
      local commanded = at ~= nil and C4:GetTime() - at <= PENDING_MS
      pending[current.native] = nil
      -- Control4's History reads "Unlocked manually by: <source>": the user
      -- whose code Lock Code Manager just reported, else the lock's own word.
      local by = not commanded and (manage.source(current.native) or current.changedBy)
      params.SOURCE = commanded and "Control4" or by or "Home Assistant"
      params.MANUAL = not commanded
      if by then
        params.LAST_ACTION_DESCRIPTION = current.label .. " by " .. by
      end
    end
    C4:SendToProxy(LOCK, initialize and "LOCK_STATUS_INITIALIZE" or "LOCK_STATUS_CHANGED", params, "NOTIFY")
    if current then
      manage.refresh(initialize)
    end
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

local function control(owner, action)
  local state = owner:confirmed()
  if not state then
    return owner:unready()
  end
  -- The Lock proxy has no per-action PIN field. Use the saved Lock Code, else
  -- let Home Assistant apply the default code configured on that entity.
  local code = savedCode()
  local status = action == "lock" and "locked" or "unlocked"
  -- A lock already where Control4 asks may not change at all, so only a move
  -- is waited for, or one behind another request still moving the lock.
  local at = C4:GetTime()
  local moving = false
  for _, asked in pairs(pending) do
    moving = moving or at - asked <= PENDING_MS
  end
  if state.native ~= status or moving then
    pending[status] = at
  end
  return owner:command(action, { code = code }, function(result, latest)
    -- A refused request is no longer waited for, unless a newer one asked
    -- for the same status.
    if result ~= "accepted" and pending[status] == at then
      pending[status] = nil
    end
    if latest and result == "invalid_code" then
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
  settled, pending = "unknown", {}
  -- History lists where the lock settled, not its moves between.
  manage = lockManage.install(owner, function(state)
    local status = states[state]
    return status and not status.moving and status.label or nil
  end)
  OPC.suppressDebug = OPC.suppressDebug or {}
  OPC.suppressDebug["Lock Code"] = true
  RFP.suppressDebug[LOCK] = RFP.suppressDebug[LOCK] or {}
  for _, command in ipairs({ "ADD_USER", "DELETE_USER", "EDIT_USER", "SET_ADMIN_CODE", "SET_CUSTOM_SETTINGS" }) do
    RFP.suppressDebug[LOCK][command] = true
  end
  local setState
  owner:handle(RFP, LOCK, function(_, command, params)
    if command == "LOCK" or command == "UNLOCK" then
      return control(owner, command:lower())
    elseif command == "TOGGLE" then
      return setState("toggle")
    end
    return manage.handle(command, params)
  end)
  function setState(action)
    if action == "toggle" then
      local state = owner:confirmed()
      if not state then
        return owner:unready()
      end
      return control(owner, state.toggle)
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
      notice = function(_, data)
        if manage then
          manage.notice(data)
        end
      end,
      -- Another lock is chosen: nothing read or reported for the last one
      -- carries over.
      rebound = function()
        if manage then
          manage.reset()
        end
      end,
    })
  end,
}
