-- The HA Lock: Home Assistant's lock entity, fed to the template's lock library (lib.lock), which owns the Lock
-- proxy and its relay, lock and unlock, battery, Programming and the Manage Lock screen. This adapter decodes the
-- entity, sends Control4's commands to Home Assistant, and gives Manage Lock its users and History from Lock Code
-- Manager (from the Home Assistant marketplace) through the Coordinator (see ha.lock-code-manager).
local codec = require("ha.codec")
local constants = require("constants")
local contract = require("ha.contract")
local Endpoint = require("ha.endpoint-adapter")
local events = require("lib.events")
local loadCommand = require("ha.load-command")
local lockRules = require("ha.lock-rules")
local Lock = require("lib.lock")
local programming = require("lib.lock.programming")
local setupPage = require("ha.setup-page")
local values = require("lib.values")

-- The suite's event for a device Home Assistant reports unavailable, in every family.
local UNAVAILABLE_EVENT = 1002

-- What Programming could use before the lock library, whose own items do the same: each stays, under the ID or name
-- it had, so an update costs an installer no Programming. The library's Fault, is jammed and BATTERY_PERCENT are the
-- others' equals; its Code used is the declared event itself.
local JAMMED_EVENT, CODE_USED_EVENT = 1000, 1003
local CODE_USED_KEY = "code_used"
local JAMMED_CONDITION = "IS_JAMMED"
local BATTERY_VARIABLE = "Battery Level"

-- Each lock state Home Assistant reports, with its label, which the suite's State variable and History show,
-- and for a lock on its way, the way it moves: opening moves toward open, which is unlocked. Where a settled
-- state leaves the lock is lockRules.SETTLED.
local STATES = {
  locked = { label = "Locked" },
  unlocked = { label = "Unlocked" },
  open = { label = "Open" },
  jammed = { label = "Jammed" },
  locking = { label = "Locking", moving = "locking" },
  unlocking = { label = "Unlocking", moving = "unlocking" },
  opening = { label = "Opening", moving = "unlocking" },
}

-- The User Codes note's limit, as Manage Lock keeps it.
local NOTE_MAX = 200

local function decode(state, attributes)
  local known = STATES[state]
  if not known then
    return nil
  end
  local battery = tonumber(attributes.lock_battery) or tonumber(attributes.battery_level)
  return {
    state = state,
    label = known.label,
    status = lockRules.SETTLED[state],
    moving = known.moving,
    battery = battery and battery >= 0 and battery <= 100 and battery or nil,
    by = lockRules.source(attributes.changed_by),
  }
end

local function same(current, previous)
  return current.state == previous.state and current.battery == previous.battery
end

local function publish(current, previous, kind, owner)
  if kind == "lost" then
    C4:FireEventByID(UNAVAILABLE_EVENT)
  elseif current and previous and kind == "state" and current.state == "jammed" and previous.state ~= "jammed" then
    C4:FireEventByID(JAMMED_EVENT)
  end
  -- Made once a battery is reported; -1 marks a reading that is gone.
  local battery = current and current.battery
  if battery or values:getValue(BATTERY_VARIABLE) then
    values:update(BATTERY_VARIABLE, battery or -1, "NUMBER")
  end
  if not current then
    return owner.lock:lost()
  end
  -- A moving lock's status counts only as the first report after a start or loss, when where it settled is
  -- not known.
  owner.lock:report({
    status = current.status or "unknown",
    moving = current.moving,
    battery = current.battery,
    by = current.by,
  })
end

-- A lock or unlock to Home Assistant, with the Lock Code when one is set; otherwise Home Assistant applies the
-- default code set for the entity. A result that leaves open whether it was carried out gets no answer: the lock
-- moving, or not, within the library's window decides.
local function send(owner, cmd)
  local sent = owner:command(cmd.op, { code = cmd.code }, function(result)
    if result == "accepted" then
      owner.lock:answered(cmd.id, "accepted")
    elseif result == "invalid_code" then
      owner.lock:answered(
        cmd.id,
        "invalid_code",
        cmd.code and "Home Assistant rejected the Lock Code. Check Lock Code in Properties."
          or "Enter the Lock Code in Properties, or set a default code for this lock in Home Assistant."
      )
    elseif result == "rejected" or not loadCommand.uncertain(result) then
      owner.lock:answered(cmd.id, "refused", setupPage.explainCommand(result))
    end
  end)
  if sent == false then
    owner.lock:answered(cmd.id, "refused", "Home Assistant is not connected")
  end
end

-- What User Codes says beyond the count, for a lock Lock Code Manager manages: which other locks share its
-- users, and which users still wait for the lock, named while the note has room and counted when it has not.
local function usersNote(shared, waiting)
  local parts = { "managed by Lock Code Manager" }
  if #shared > 0 then
    parts[#parts + 1] = "changes here also apply to " .. table.concat(shared, ", ")
  end
  local note = table.concat(parts, "; ")
  if #waiting == 0 then
    return note .. "; all users are on the lock"
  end
  local named = note .. "; not yet on the lock: " .. table.concat(waiting, ", ")
  if #named <= NOTE_MAX then
    return named
  end
  return note .. "; " .. #waiting .. (#waiting == 1 and " user is" or " users are") .. " not yet on the lock"
end

-- The lock's users, as Lock Code Manager has them: a user's Control4 ID is their slot. PINs only for withPins.
local function readUsers(owner, withPins, done)
  if not owner.consumer then
    return done(nil, "Home Assistant is not connected")
  end
  owner:read("lock_users", withPins and { pins = true } or nil):next(function(found)
    found = codec.isObject(found) and found or {}
    if found.managed ~= true then
      return done({ available = false, writable = false, users = {}, note = lockRules.NOT_MANAGED })
    end
    local users, waiting, shared = {}, {}, {}
    for _, user in ipairs(codec.isArray(found.users) and found.users or {}) do
      if codec.isObject(user) and type(user.slot) == "number" and type(user.name) == "string" then
        -- On or off is the user's switch: a user turned on whose schedule keeps them off now is still on, so
        -- turning one on confirms.
        local on = user.enabled
        if on == nil then
          on = user.active
        end
        users[#users + 1] = {
          key = user.slot,
          name = user.name,
          active = on == true,
          pin = withPins and type(user.pin) == "string" and user.pin or nil,
        }
        if user.in_sync == false then
          waiting[#waiting + 1] = user.name .. " (user " .. user.slot .. ")"
        end
      end
    end
    for _, name in ipairs(codec.isArray(found.shared) and found.shared or {}) do
      if type(name) == "string" then
        shared[#shared + 1] = name
      end
    end
    done({ available = true, writable = true, users = users, note = usersNote(shared, waiting) })
  end, function(failure)
    done(nil, setupPage.explainCommand(failure and failure.kind))
  end)
end

-- A user change as Lock Code Manager's steps: an add, a delete, or an edit's rename, PIN, then on or off.
local function steps(change)
  if change.action == "add" then
    local d = change.desired
    return { { action = "add", name = d.name, pin = d.pin, enabled = d.active } }
  elseif change.action == "delete" then
    return { { action = "delete", slot = change.key } }
  end
  local diff, list = change.diff, {}
  if diff.name then
    list[#list + 1] = { action = "rename", slot = change.key, name = diff.name }
  end
  if diff.pin then
    list[#list + 1] = { action = "pin", slot = change.key, pin = diff.pin }
  end
  if diff.active ~= nil then
    list[#list + 1] = { action = diff.active and "enable" or "disable", slot = change.key }
  end
  return list
end

-- Runs the change's steps one after another. Done when all are, which the library confirms by reading the users
-- again; refused at the first refusal, saying whether an earlier step was made. A step Home Assistant did not
-- answer may have been made, so the read decides that too. A name the Coordinator would not take is refused
-- before any step.
local function changeUser(owner, change, done)
  if not owner.consumer then
    return done({ refused = "Home Assistant is not connected" })
  end
  -- A name it sets: an add's, or an edit's new one.
  local name = change.action == "add" and change.desired.name or change.diff and change.diff.name
  if name and lockRules.name(name) ~= name then
    return done({ refused = "Home Assistant cannot show that name: leave out web addresses and links." })
  end
  local list, index = steps(change), 0
  local function refused(reason)
    done({ refused = index > 1 and reason .. " Some changes were saved; open Users to check." or reason })
  end
  local function step()
    index = index + 1
    if not list[index] then
      return done({ done = true })
    end
    owner:read("lock_user_change", list[index]):next(function(result)
      if codec.isObject(result) and result.done then
        return step()
      end
      refused(
        codec.isObject(result) and type(result.refused) == "string" and result.refused
          or "Home Assistant refused the change."
      )
    end, function(failure)
      local kind = failure and failure.kind
      if loadCommand.uncertain(kind) then
        return done({ done = true })
      end
      refused(setupPage.explainCommand(kind))
    end)
  end
  step()
end

-- The lock's changes in the last week, from Home Assistant's history: newest first, each named by who made it,
-- where the lock settled rather than its moves between, and of a run of the same state the earliest, when the
-- lock got there.
local function readHistory(owner, since, done)
  if not owner.consumer then
    return done(nil, "Home Assistant is not connected")
  end
  owner:read("lock_history", { since = since }):next(function(found)
    local changes = codec.isObject(found) and codec.isArray(found.changes) and found.changes or {}
    local entries, last = {}, nil
    for _, change in ipairs(changes) do
      local known = codec.isObject(change) and STATES[change.state]
      local status = known and lockRules.SETTLED[change.state]
      if status and tonumber(change.at) then
        if known.label ~= last and #entries == lockRules.HISTORY_ITEMS then
          break
        end
        entries[known.label == last and #entries or #entries + 1] = {
          at = tonumber(change.at),
          message = known.label,
          source = type(change.by) == "string" and change.by or nil,
          status = status,
        }
        last = known.label
      end
    end
    done(entries)
  end, function(failure)
    done(nil, setupPage.explainCommand(failure and failure.kind))
  end)
end

-- The properties the Lock had before the lock library, which renamed them. Director can keep a removed
-- property's row across an in-place update, so a row still there is hidden.
local RETIRED_PROPERTIES = { "Lock state", "Battery level", "User codes" }

-- The library's Code used is the event driver.xml declares, and always has: saved here under its ID, which lib.events
-- then fires. One the library made would need the declared one deleted, as Director refuses two of a name, and
-- deleting it deletes the Programming under it (both seen on OS 3.4.3).
local function keepCodeUsed()
  local saved = events:getEvents()
  if Select(saved, programming.NAMESPACE, CODE_USED_KEY) ~= nil then
    return
  end
  for _, event in ipairs(programming.EVENTS) do
    if event.key == CODE_USED_KEY then
      saved[programming.NAMESPACE] = saved[programming.NAMESPACE] or {}
      saved[programming.NAMESPACE][event.key] =
        { eventId = CODE_USED_EVENT, name = event.name, description = event.description }
      events:_saveEvents(saved)
    end
  end
end

local function install(owner)
  for _, name in ipairs(RETIRED_PROPERTIES) do
    if Properties[name] ~= nil then
      C4:SetPropertyAttribs(name, constants.HIDE_PROPERTY)
    end
  end
  owner:handle(TC, JAMMED_CONDITION, function()
    local state = owner:confirmed()
    return state ~= nil and state.state == "jammed"
  end)
  keepCodeUsed()
  owner.lock:start()
end

return {
  new = function()
    local owner = Endpoint.new({
      family = "lock",
      supports = function(entity)
        return contract.endpointDomain(entity) == "lock"
      end,
      decode = decode,
      same = same,
      publish = publish,
      install = install,
      -- Another entity: nothing the last one showed, its users and History included, is this one's.
      bound = function(owner)
        if owner.entity and owner.lastEntity and owner.lastEntity ~= owner.entity then
          owner.lock:rebound()
        end
        owner.lastEntity = owner.entity or owner.lastEntity
      end,
      -- A driver update leaves the Lock showing its status; a loss told now would cost a History entry.
      stopping = function(owner)
        owner.lock:stop()
      end,
      notice = function(owner, data)
        if data.notice == "credential_used" then
          owner.lock:used(data.user, data.operation)
        end
      end,
    })
    owner.lock = Lock.new({
      send = function(_, cmd)
        send(owner, cmd)
      end,
      refresh = function()
        if owner.consumer then
          owner.consumer:refreshSelected()
        end
      end,
      users = {
        read = function(withPins, done)
          readUsers(owner, withPins, done)
        end,
        change = function(change, done)
          changeUser(owner, change, done)
        end,
      },
      history = function(since, done)
        readHistory(owner, since, done)
      end,
    }, {
      api = Lock.API,
      backend = "Home Assistant",
      relay = 10,
      commandCode = true,
      users = { pin = { min = 1, max = lockRules.PIN_MAX }, nameMax = lockRules.NAME_MAX },
    })
    return owner
  end,
}
