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
local deferred = require("deferred")
local endpointState = require("ha.endpoint-state")
local lockRules = require("ha.lock-rules")
local Sources = require("lib.lock.sources")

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
-- way), and any without a name to act on, are left out.
function M.lockSlots(event)
  if not codec.isObject(event) or not codec.isArray(event.slots) then
    return nil
  end
  local users, entries, seen = {}, {}, {}
  for _, slot in ipairs(event.slots) do
    local number = codec.isObject(slot) and slotNumber(slot.slot)
    local user = number and name(slot.name)
    if user and slot.managed == true and type(slot.config_entry_id) == "string" then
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
        -- Turned on, whether or not its conditions (such as a schedule) let
        -- it work now; a Lock Code Manager without the field gives active.
        enabled = slot.enabled == true or (slot.enabled == nil and slot.active == true),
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
  if #found.entries > 0 then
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
      for index, user in ipairs(found.users) do
        users[index] = codec.object({
          slot = user.slot,
          name = user.name,
          pin = reveal and user.pin or nil,
          active = user.active,
          enabled = user.enabled,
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
local function useEntities(entity, context)
  return slotsOf(entity, context)
    :next(function(found)
      return entriesFor(entity, found, context)
    end)
    :next(function(entries)
      return deferred.map(entries, function(entry)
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
local function codeUses(reply, ids, entity)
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

-- The most changes a lock's history returns, newest first: enough for the
-- Lock's settled changes with the moves between them.
local HISTORY_MAX = 4 * lockRules.HISTORY_ITEMS

-- The lock's changes since `p.since`, newest first, each named by who made it:
-- the user whose code Lock Code Manager recorded just before, else the lock's
-- own changed-by. Uses come from Home Assistant's history, so the names reach
-- back as far as History does.
function M.history(entity, p, context)
  return useEntities(entity, context):next(function(events)
    local ids = { entity }
    for _, id in ipairs(events) do
      ids[#ids + 1] = id
    end
    return context
      .call({
        type = "history/history_during_period",
        start_time = os.date("!%Y-%m-%dT%H:%M:%SZ", p.since),
        entity_ids = codec.array(ids),
        minimal_response = false,
        no_attributes = false,
        significant_changes_only = false,
        -- Only changes in the window, not the state it started in.
        include_start_time_state = false,
      })
      :next(function(reply)
        local rows = codec.isObject(reply) and reply[entity]
        -- Oldest first. An attribute update (battery, a later changed-by)
        -- repeats its change with the same time; it adds that change's
        -- changed-by when it had none, and takes no place in the list.
        local found = {}
        for _, row in ipairs(codec.isArray(rows) and rows or {}) do
          local at = codec.isObject(row) and (tonumber(row.lc) or tonumber(row.lu))
          if at and type(row.s) == "string" and row.s ~= "" then
            local by = lockRules.source(codec.isObject(row.a) and row.a.changed_by)
            local last = found[#found]
            if last and last.state == row.s and last.at == at then
              last.by = last.by or by
            else
              found[#found + 1] = { state = row.s, at = at, by = by }
            end
          end
        end
        -- The newest HISTORY_MAX, newest first.
        local newest = {}
        for index = #found, math.max(1, #found - HISTORY_MAX + 1), -1 do
          newest[#newest + 1] = found[index]
        end
        -- A code use names the change it made before the lock's own changed-by does.
        local entries, uses = {}, {}
        for index, change in ipairs(newest) do
          entries[index] = { at = change.at, status = lockRules.SETTLED[change.state] }
        end
        for index, use in ipairs(codeUses(reply, events, entity)) do
          uses[index] = { user = use.user, operation = use.operation, at = use.at * 1000 }
        end
        Sources.name(entries, uses)
        local changes = {}
        for index, change in ipairs(newest) do
          local by = entries[index].source or change.by
          changes[index] = codec.object({ state = change.state, at = math.floor(change.at), by = by })
        end
        return codec.object({ changes = codec.array(changes) })
      end)
  end)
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
  if p.pin ~= nil and (type(p.pin) ~= "string" or p.pin == "" or lockRules.pinProblem(p.pin)) then
    return false
  end
  if p.name ~= nil and lockRules.name(p.name) ~= p.name then
    return false
  end
  if p.enabled ~= nil and type(p.enabled) ~= "boolean" then
    return false
  end
  if p.action == "add" then
    -- A new user always has a PIN: Lock Code Manager would add one without.
    return p.name ~= nil and p.pin ~= nil and p.slot == nil
  end
  if not slotNumber(p.slot) then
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

local function refused(reason)
  return codec.object({ refused = reason })
end
local function done()
  return codec.object({ done = true })
end

-- Renames `user` to `p.name` through the name entity of their slot, which
-- Lock Code Manager keeps for each user; `failed` turns a failure into the
-- answer.
local function rename(user, p, context, failed)
  return context
    .first({ type = "lock_code_manager/subscribe_code_slot", config_entry_id = user.entry, slot = p.slot })
    :next(function(event)
      local target = M.nameEntity(event)
      if not target then
        return refused("Lock Code Manager would not rename user " .. p.slot .. ". Rename them in Home Assistant.")
      end
      return context
        .call({
          type = "call_service",
          domain = "text",
          service = "set_value",
          service_data = { value = p.name },
          target = { entity_id = target },
        })
        :next(done, failed)
    end, failed)
end

-- Runs a user change on the child's own lock. Answers `{ done = true }` (the
-- Lock confirms it by reading Users again) or `{ refused = reason }`.
function M.change(entity, p, context)
  local function failed(failure)
    local kind = type(failure) == "table" and failure.kind
    if notManaged(failure) then
      return refused(lockRules.NOT_MANAGED)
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
          return refused(lockRules.NOT_MANAGED)
        end
        local user = { name = p.name, enabled = p.enabled ~= false, pin = p.pin }
        return context
          .call(service(entries[1], "add_user", { users = codec.array({ codec.object(user) }) }))
          :next(function()
            return done()
          end, failed)
      end, failed)
    end
    local user
    for _, candidate in ipairs(found.users) do
      if candidate.slot == p.slot then
        user = candidate
      end
    end
    if not user then
      return refused("User " .. p.slot .. " was not found on this lock.")
    end
    local request
    if p.action == "delete" then
      request = service(user.entry, "delete_user", { name = user.name, clear_credentials = true })
    elseif p.action == "enable" or p.action == "disable" then
      request = service(user.entry, p.action .. "_user", { name = user.name })
    elseif p.action == "pin" then
      request = service(user.entry, "set_credential", { name = user.name, credential_type = "pin", value = p.pin })
    else
      return rename(user, p, context, failed)
    end
    return context.call(request):next(function()
      return done()
    end, failed)
  end, failed)
end

return M
