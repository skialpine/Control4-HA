-- Lock Code Manager (from the Home Assistant marketplace) behind the Lock's
-- Users tab, the names in its History and its Code used event. Home Assistant
-- has no general lock-code action, so the suite manages users only where Lock
-- Code Manager manages the lock; every other lock answers that it is not
-- managed. Only the Coordinator loads this module, and
-- it is the only one that knows Lock Code Manager.
--
-- Reads take Lock Code Manager's masked replies and never ask for revealed
-- codes; each shaper keeps an allowlist of fields, so no PIN leaves here. A
-- user change names a slot of the child's own lock: the lock's slots are read
-- first, and a slot Lock Code Manager does not manage on that lock is refused
-- before anything is sent.
local codec = require("ha.codec")
local deferred = require("deferred")

local M = {}

M.NAME_MAX = 64
M.PIN_MAX = 16
M.SLOT_MAX = 10000

local function name(value)
  return type(value) == "string" and value ~= "" and #value <= 255 and value or nil
end

local function slotNumber(value)
  return type(value) == "number" and value == math.floor(value) and value >= 1 and value <= M.SLOT_MAX and value or nil
end

function M.validPin(value)
  return type(value) == "string" and #value <= M.PIN_MAX and value:match("^%d+$") ~= nil
end

function M.validName(value)
  return type(value) == "string" and #value <= M.NAME_MAX and value:match("%S") ~= nil and not value:find("%c")
end

-- The lock's slots from the first `subscribe_lock_codes` event: the users
-- Lock Code Manager manages on it and the entry they belong to. Slots it does
-- not manage (codes set on the lock some other way) are left out.
function M.lockSlots(event)
  if not codec.isObject(event) or not codec.isArray(event.slots) then
    return nil
  end
  local users, entry, title = {}, nil, nil
  for _, slot in ipairs(event.slots) do
    local number = codec.isObject(slot) and slotNumber(slot.slot)
    if number and slot.managed == true and type(slot.config_entry_id) == "string" then
      entry = entry or slot.config_entry_id
      title = title or name(slot.config_entry_title)
      if slot.config_entry_id == entry then
        users[#users + 1] = {
          slot = number,
          name = name(slot.name) or ("User " .. number),
          enabled = slot.enabled == true,
          active = slot.active == true,
          in_sync = slot.in_sync ~= false,
        }
      end
    end
  end
  table.sort(users, function(a, b)
    return a.slot < b.slot
  end)
  return { entry = entry, title = title, users = users }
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
  said = said:gsub("%c", " "):sub(1, 200)
  return said ~= "" and said or "Home Assistant refused the change."
end

local function slotsOf(entity, context)
  return context.first({ type = "lock_code_manager/subscribe_lock_codes", lock_entity_id = entity }):next(M.lockSlots)
end

-- The entry that manages the lock: the one its users are in, or for a lock
-- with no users yet the first entry that lists it.
local function entryFor(entity, found, context)
  if found and found.entry then
    local result = deferred.new()
    result:resolve(found.entry)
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
        return nil
      end
      return context
        .call({ type = "lock_code_manager/get_config_entry_data", config_entry_id = ids[index] })
        :next(function(reply)
          for _, lock in ipairs(codec.isObject(reply) and codec.isArray(reply.locks) and reply.locks or {}) do
            if codec.isObject(lock) and lock.entity_id == entity then
              return ids[index]
            end
          end
          return look(index + 1)
        end)
    end
    return look(1)
  end)
end

-- Whether Lock Code Manager manages the lock, and its users there. A lock it
-- does not know is not managed; any other failure fails the read.
function M.users(entity, _, context)
  local function unmanaged()
    return codec.object({ managed = false, users = codec.array({}) })
  end
  return slotsOf(entity, context):next(function(found)
    -- Lock Code Manager answers a lock that one of its entries lists, users
    -- or not, so a lock with no users yet is managed too.
    return entryFor(entity, found, context):next(function(entry)
      if not entry then
        return unmanaged()
      end
      context.credentialEvents()
      local function answer(reply)
        local users = {}
        for index, user in ipairs(found and found.users or {}) do
          users[index] = codec.object(user)
        end
        local config = codec.isObject(reply) and codec.isObject(reply.config_entry) and reply.config_entry
        return codec.object({
          managed = true,
          title = found and found.title or config and name(config.title),
          shared = codec.array(reply and M.entryLocks(reply, entity) or {}),
          users = codec.array(users),
        })
      end
      return context
        .call({ type = "lock_code_manager/get_config_entry_data", config_entry_id = entry })
        :next(answer, function()
          return answer(nil)
        end)
    end)
  end, function(failure)
    if type(failure) == "table" and failure.kind == "not_found" then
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
      if not found or not found.entry then
        return {}
      end
      return context
        .call({ type = "search/related", item_type = "config_entry", item_id = found.entry })
        :next(function(related)
          local ids = {}
          local entities = codec.isObject(related) and codec.isArray(related.entity) and related.entity or {}
          for _, id in ipairs(entities) do
            if type(id) == "string" and id:match("^event%.[%w_]+$") then
              ids[#ids + 1] = id
            end
          end
          return ids
        end)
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

-- The lock a code-use event is for, and the notice its children get: who,
-- lock, unlock or unknown, and the kind of credential. Nil for anything else.
function M.used(event)
  local data = codec.isObject(event) and codec.isObject(event.data) and event.data
  local user = data and name(data.name)
  if not user or type(data.target) ~= "string" then
    return nil
  end
  return data.target,
    {
      notice = "credential_used",
      user = user:gsub("%c", " "),
      operation = OPERATIONS[data.operation] and data.operation or "unknown",
      credential_type = type(data.credential_type) == "string" and data.credential_type:sub(1, 32) or nil,
    }
end

local ACTIONS = { add = true, delete = true, enable = true, disable = true, pin = true, rename = true }

-- Whether a user change is one this module runs.
function M.validChange(p)
  if not ACTIONS[p.action] then
    return false
  end
  if p.pin ~= nil and not M.validPin(p.pin) then
    return false
  end
  if p.name ~= nil and not M.validName(p.name) then
    return false
  end
  if p.enabled ~= nil and type(p.enabled) ~= "boolean" then
    return false
  end
  if p.action == "add" then
    return p.name ~= nil and p.slot == nil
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

-- Runs a user change on the child's own lock. Answers `{ done = true }`, with
-- the new user's slot for an add, or `{ refused = reason }`.
function M.change(entity, p, context)
  local function refused(reason)
    return codec.object({ refused = reason })
  end
  local function done(slot)
    return codec.object({ done = true, slot = slot })
  end
  local function failed(failure)
    local kind = type(failure) == "table" and failure.kind
    if kind == "not_found" then
      return refused("Lock Code Manager does not manage this lock.")
    elseif kind == "timeout" or kind == "disconnected" or kind == "retired" then
      -- Not a refusal: the change may still have been made.
      error(failure, 0)
    end
    return refused(M.reason(failure, p.pin))
  end
  return slotsOf(entity, context):next(function(found)
    if p.action == "add" then
      return entryFor(entity, found, context):next(function(entry)
        if not entry then
          return refused("Lock Code Manager does not manage this lock.")
        end
        local user = { name = p.name, enabled = p.enabled ~= false }
        user.pin = p.pin
        return context.call(service(entry, "add_user", { users = codec.array({ codec.object(user) }) })):next(function()
          return slotsOf(entity, context):next(function(after)
            for _, added in ipairs(after and after.users or {}) do
              if added.name == p.name then
                return done(added.slot)
              end
            end
            return done(nil)
          end, function()
            return done(nil)
          end)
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
    end
    local request
    if p.action == "delete" then
      request = service(found.entry, "delete_user", { name = user.name, clear_credentials = true })
    elseif p.action == "enable" or p.action == "disable" then
      request = service(found.entry, p.action .. "_user", { name = user.name })
    elseif p.action == "pin" then
      request = service(found.entry, "set_credential", { name = user.name, credential_type = "pin", value = p.pin })
    else
      return context
        .first({ type = "lock_code_manager/subscribe_code_slot", config_entry_id = found.entry, slot = p.slot })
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
