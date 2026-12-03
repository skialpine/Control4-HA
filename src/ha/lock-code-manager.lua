-- Lock Code Manager (from the Home Assistant marketplace) behind the Lock's
-- Users tab, the names in its History and its Code used event. Home Assistant
-- has no general lock-code action, so the suite manages users only where Lock
-- Code Manager manages the lock; every other lock answers that it is not
-- managed. Only the Coordinator loads this module, and
-- it is the only one that knows Lock Code Manager.
--
-- Only the Users read asks for each user's PIN, which goes to that Lock's
-- Users list and nowhere else; every other read takes Lock Code Manager's
-- masked replies. Each shaper keeps an allowlist of fields. A user change
-- names a slot of the child's own lock: the lock's slots are read first, and a
-- slot Lock Code Manager does not manage on that lock is refused before
-- anything is sent.
local codec = require("ha.codec")
local contract = require("ha.contract")
local deferred = require("deferred")
local endpointState = require("ha.endpoint-state")

local M = {}

M.SLOT_MAX = 10000

-- Text from Lock Code Manager that Control4 shows: one rule with other text
-- from Home Assistant.
local function name(value)
  value = endpointState.safeText(value)
  return value ~= "" and value or nil
end

local function slotNumber(value)
  return type(value) == "number" and value == math.floor(value) and value >= 1 and value <= M.SLOT_MAX and value or nil
end

-- The lock's slots from the first `subscribe_lock_codes` event: the users
-- Lock Code Manager manages on it, each with its entry (a lock may be in more
-- than one) and, in a revealed reply, the PIN it holds for them; and those
-- entries in order. Slots it does not manage (codes set on the lock some other
-- way), and any without a name to act on, are left out. A slot number is a
-- user's Control4 ID, so of two entries' users in the same slot only the
-- first is listed and changed.
function M.lockSlots(event)
  if not codec.isObject(event) or not codec.isArray(event.slots) then
    return nil
  end
  local users, entries, seen, taken = {}, {}, {}, {}
  for _, slot in ipairs(event.slots) do
    local number = codec.isObject(slot) and slotNumber(slot.slot)
    local user = number and not taken[number] and name(slot.name)
    if user and slot.managed == true and type(slot.config_entry_id) == "string" then
      taken[number] = true
      if not seen[slot.config_entry_id] then
        seen[slot.config_entry_id] = true
        entries[#entries + 1] = slot.config_entry_id
      end
      users[#users + 1] = {
        slot = number,
        name = user,
        entry = slot.config_entry_id,
        pin = type(slot.configured_code) == "string" and slot.configured_code:match("^%d+$") or nil,
        active = slot.active == true,
        in_sync = slot.in_sync ~= false,
      }
    end
  end
  table.sort(users, function(a, b)
    return a.slot < b.slot
  end)
  return { entries = entries, users = users }
end

-- The other locks of an entry, by name, from `get_config_entry_data`.
function M.entryLocks(reply, entity)
  local names = {}
  local locks = codec.isObject(reply) and codec.isArray(reply.locks) and reply.locks or {}
  for _, lock in ipairs(locks) do
    if codec.isObject(lock) and lock.entity_id ~= entity then
      names[#names + 1] = name(lock.name) or name(lock.entity_id)
    end
  end
  return names
end

-- The slot's name entity, from the first `subscribe_code_slot` event.
function M.nameEntity(event)
  local entities = codec.isObject(event) and codec.isObject(event.entities) and event.entities
  local entity = entities and entities.name
  return type(entity) == "string" and entity:match("^text%.[%w_]+$") and entity or nil
end

-- Home Assistant's reason for a refusal, for Last Command Result, without
-- the PIN that was sent.
function M.reason(failure, pin)
  local said = type(failure) == "table" and type(failure.message) == "string" and failure.message or ""
  if pin and pin ~= "" then
    said = said:gsub(pin, "****")
  end
  -- The same rule as other text from Home Assistant: a link or token is not
  -- shown.
  said = endpointState.safeText(said:gsub("%c", " "):sub(1, 200)) or ""
  return said ~= "" and said or "Home Assistant refused the change."
end

-- The lock's slots; with `reveal`, each user's PIN too. A reply without a
-- list of slots fails the read: it says nothing of the lock's users, and must
-- not read as a lock without any.
local function slotsOf(entity, context, reveal)
  return context
    .first({ type = "lock_code_manager/subscribe_lock_codes", lock_entity_id = entity, reveal = reveal or nil })
    :next(function(event)
      local found = M.lockSlots(event)
      if not found then
        error(
          { kind = "malformed", message = "Lock Code Manager sent the lock's users in a form it does not read." },
          0
        )
      end
      return found
    end)
end

-- The entries that manage the lock: those its users are in, or for a lock
-- with no users yet the first entry that lists it, with its data in `data`.
local function entriesFor(entity, found, context)
  if found and #found.entries > 0 then
    local result = deferred.new()
    result:resolve(found.entries)
    return result
  end
  return context.call({ type = "config_entries/get", domain = "lock_code_manager" }):next(function(entries)
    local ids = {}
    for _, entry in ipairs(codec.isArray(entries) and entries or {}) do
      if codec.isObject(entry) and entry.state == "loaded" and type(entry.entry_id) == "string" then
        ids[#ids + 1] = entry.entry_id
      end
    end
    local function look(index)
      if not ids[index] then
        return {}
      end
      return context
        .call({ type = "lock_code_manager/get_config_entry_data", config_entry_id = ids[index] })
        :next(function(reply)
          for _, lock in ipairs(codec.isObject(reply) and codec.isArray(reply.locks) and reply.locks or {}) do
            if codec.isObject(lock) and lock.entity_id == entity then
              return { ids[index], data = { [ids[index]] = reply } }
            end
          end
          return look(index + 1)
        end)
    end
    return look(1)
  end)
end

-- Whether Home Assistant's refusal says Lock Code Manager does not manage the
-- lock: it does not know the lock (not_found), or is not installed at all
-- (unknown_command).
local function notManaged(failure)
  return type(failure) == "table" and (failure.kind == "not_found" or failure.code == "unknown_command")
end

-- Whether Lock Code Manager manages the lock, and its users there, read fresh
-- every time; with `p.pins`, the PIN Lock Code Manager holds for each. A lock
-- it does not know, or a Home Assistant without it, is not managed; any other
-- failure fails the read.
function M.users(entity, p, context)
  local function unmanaged()
    return codec.object({ managed = false, users = codec.array({}) })
  end
  local reveal = type(p) == "table" and p.pins == true
  return slotsOf(entity, context, reveal):next(function(found)
    -- Lock Code Manager answers a lock that one of its entries lists, users
    -- or not, so a lock with no users yet is managed too.
    return entriesFor(entity, found, context):next(function(entries)
      if #entries == 0 then
        return unmanaged()
      end
      -- Also restarts the code-use subscription after a reconnect, when each
      -- Lock reads its users again.
      context.credentialEvents()
      local users = {}
      for index, user in ipairs(found and found.users or {}) do
        users[index] = codec.object({
          slot = user.slot,
          name = user.name,
          pin = reveal and user.pin or nil,
          active = user.active,
          in_sync = user.in_sync,
        })
      end
      -- The other locks that share these users, from each entry; an entry
      -- that cannot be read adds none.
      local shared, seen = {}, {}
      return deferred
        .map(entries, function(entry)
          local data = entries.data and entries.data[entry]
          if data then
            local result = deferred.new()
            return result:resolve(data)
          end
          return context
            .call({ type = "lock_code_manager/get_config_entry_data", config_entry_id = entry })
            :next(nil, function()
              return nil
            end)
        end)
        :next(function(replies)
          for _, reply in ipairs(replies) do
            for _, lock in ipairs(reply and M.entryLocks(reply, entity) or {}) do
              if not seen[lock] then
                seen[lock], shared[#shared + 1] = true, lock
              end
            end
          end
          return codec.object({ managed = true, shared = codec.array(shared), users = codec.array(users) })
        end)
    end)
  end, function(failure)
    if notManaged(failure) then
      return unmanaged()
    end
    error(failure, 0)
  end)
end

-- The event entities that record each user's code uses (one per slot) of the
-- entry managing the lock, for History. A lock it does not manage, or any
-- failure, gives none, so History still lists the lock's changes.
function M.useEntities(entity, context)
  return slotsOf(entity, context)
    :next(function(found)
      return deferred.map(found and found.entries or {}, function(entry)
        return context.call({ type = "search/related", item_type = "config_entry", item_id = entry })
      end)
    end)
    :next(function(replies)
      local ids = {}
      for _, related in ipairs(replies) do
        for _, id in ipairs(codec.isObject(related) and codec.isArray(related.entity) and related.entity or {}) do
          if type(id) == "string" and id:match("^event%.[%w_]+$") then
            ids[#ids + 1] = id
          end
        end
      end
      return ids
    end)
    :next(nil, function()
      return {}
    end)
end

-- The code uses on the lock in a history reply for those entities, oldest
-- first: who, when (seconds) and lock, unlock or unknown.
function M.uses(reply, ids, entity)
  local uses = {}
  for _, id in ipairs(ids) do
    local rows = codec.isObject(reply) and reply[id]
    for _, row in ipairs(codec.isArray(rows) and rows or {}) do
      local a = codec.isObject(row) and codec.isObject(row.a) and row.a
      local at = a and (tonumber(row.lc) or tonumber(row.lu))
      local user = a and name(a.name)
      if at and user and a.target == entity and row.s ~= "unknown" and row.s ~= "unavailable" then
        local operation = (a.operation == "lock" or a.operation == "unlock") and a.operation or "unknown"
        uses[#uses + 1] = { user = user, at = at, operation = operation }
      end
    end
  end
  table.sort(uses, function(a, b)
    return a.at < b.at
  end)
  return uses
end

-- The bus event Lock Code Manager fires when a user's code is used.
M.USED_EVENT = "lock_code_manager_credential_used"

local OPERATIONS = { lock = true, unlock = true }

-- The lock a code-use event is for, and the notice its children get: who, and
-- lock, unlock or unknown. Nil for anything else.
function M.used(event)
  local data = codec.isObject(event) and codec.isObject(event.data) and event.data
  local user = data and name(data.name)
  if not user or type(data.target) ~= "string" then
    return nil
  end
  return data.target,
    {
      notice = "credential_used",
      user = user,
      operation = OPERATIONS[data.operation] and data.operation or "unknown",
    }
end

local ACTIONS = { add = true, delete = true, enable = true, disable = true, pin = true, rename = true }

-- Whether a user change is one this module runs.
function M.validChange(p)
  if not ACTIONS[p.action] then
    return false
  end
  if p.pin ~= nil and (type(p.pin) ~= "string" or p.pin == "" or contract.lockPinProblem(p.pin)) then
    return false
  end
  if p.name ~= nil and contract.lockName(p.name) ~= p.name then
    return false
  end
  if p.enabled ~= nil and type(p.enabled) ~= "boolean" then
    return false
  end
  if p.action == "add" then
    -- A new user always has a PIN: Lock Code Manager would add one without.
    return p.name ~= nil and p.pin ~= nil and p.slot == nil
  end
  -- A change to a user names who Control4 showed in the slot.
  if not slotNumber(p.slot) or type(p.shown) ~= "string" then
    return false
  end
  if p.action == "pin" then
    return p.pin ~= nil
  end
  if p.action == "rename" then
    return p.name ~= nil
  end
  return true
end

local function service(entry, action, data)
  data.config_entry_id = entry
  return { type = "call_service", domain = "lock_code_manager", service = action, service_data = data }
end

-- Runs a user change on the child's own lock. Answers `{ done = true }`, with
-- the user's slot except for an add (the Lock finds the new user by name when
-- it reads Users again), or `{ refused = reason }`.
function M.change(entity, p, context)
  local function refused(reason)
    return codec.object({ refused = reason })
  end
  local function done(slot)
    return codec.object({ done = true, slot = slot })
  end
  local function failed(failure)
    local kind = type(failure) == "table" and failure.kind
    if notManaged(failure) then
      return refused("Lock Code Manager does not manage this lock.")
    elseif kind == "timeout" or kind == "disconnected" or kind == "retired" then
      -- Not a refusal: the change may still have been made.
      error(failure, 0)
    end
    return refused(M.reason(failure, p.pin))
  end
  return slotsOf(entity, context):next(function(found)
    if p.action == "add" then
      -- A new user goes to the lock's first entry.
      return entriesFor(entity, found, context):next(function(entries)
        if #entries == 0 then
          return refused("Lock Code Manager does not manage this lock.")
        end
        local user = { name = p.name, enabled = p.enabled ~= false, pin = p.pin }
        return context
          .call(service(entries[1], "add_user", { users = codec.array({ codec.object(user) }) }))
          :next(function()
            return done(nil)
          end, failed)
      end, failed)
    end
    local user
    for _, candidate in ipairs(found and found.users or {}) do
      if candidate.slot == p.slot then
        user = candidate
      end
    end
    if not user then
      return refused("User " .. p.slot .. " was not found on this lock.")
    elseif user.name ~= p.shown then
      -- The slot changed in Home Assistant since Users was read: the change
      -- was meant for someone else.
      return refused(p.shown .. " is no longer user " .. p.slot .. " in Home Assistant. Open Users again.")
    end
    local request
    if p.action == "delete" then
      request = service(user.entry, "delete_user", { name = user.name, clear_credentials = true })
    elseif p.action == "enable" or p.action == "disable" then
      request = service(user.entry, p.action .. "_user", { name = user.name })
    elseif p.action == "pin" then
      request = service(user.entry, "set_credential", { name = user.name, credential_type = "pin", value = p.pin })
    else
      return context
        .first({ type = "lock_code_manager/subscribe_code_slot", config_entry_id = user.entry, slot = p.slot })
        :next(function(event)
          local target = M.nameEntity(event)
          if not target then
            return refused("Lock Code Manager did not name user " .. p.slot .. "'s name entity.")
          end
          return context
            .call({
              type = "call_service",
              domain = "text",
              service = "set_value",
              service_data = { value = p.name },
              target = { entity_id = target },
            })
            :next(function()
              return done(p.slot)
            end, failed)
        end, failed)
    end
    return context.call(request):next(function()
      return done(p.slot)
    end, failed)
  end, failed)
end

return M
