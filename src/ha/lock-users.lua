-- The Lock's Users and History in Control4's Manage Lock screen (a long press
-- on the lock). Users set and clear codes in the lock's slots through Home
-- Assistant's own actions for Z-Wave JS, ZHA and Matter locks. Home Assistant
-- cannot read codes back, so the Lock keeps each slot's name and whether it is
-- on, never the code: the list shows names, and a user saved without a new code
-- keeps the code the lock has. History lists the lock's recent changes from
-- Home Assistant. Replies are the XML strings Snap One's lock template sends.
local codec = require("ha.codec")
local persist = require("lib.persist")
local values = require("lib.values")
local xml = require("ha.msp-xml")

local M = {}

local LOCK = 5001
local KEY = "LockUsers"
-- How far back History reaches.
local HISTORY_DAYS = 7
-- The most changes History lists.
local HISTORY_ITEMS = 50

local NAMES = { zwave_js = "Z-Wave JS", zha = "ZHA", matter = "Matter" }

-- An element around XML already built, and one around escaped text.
local function node(tag, inner)
  return "<" .. tag .. ">" .. inner .. "</" .. tag .. ">"
end
local function text(tag, value)
  return node(tag, xml.escape(value == nil and "" or value))
end

local function slots()
  local count = tonumber(Properties["User Code Slots"]) or 0
  return count >= 1 and math.min(math.floor(count), 250) or 0
end

local function message(text)
  values:update("Last Command Result", text, "STRING")
end

-- A user as the Users list and its notifications show it: no code, every day.
local function fields(slot, user)
  return {
    USER_ID = slot,
    USER_NAME = user.name,
    PASSCODE = "",
    IS_ACTIVE = tostring(user.active),
    SCHEDULED_DAYS = "true,true,true,true,true,true,true",
    SCHEDULE_TYPE = "daily",
    IS_RESTRICTED_SCHEDULE = "false",
  }
end

local function userXml(slot, user)
  local f = fields(slot, user)
  return node(
    "user",
    text("user_id", slot)
      .. text("user_name", f.USER_NAME)
      .. text("passcode", "")
      .. text("is_active", f.IS_ACTIVE)
      .. text("is_restricted_schedule", "false")
      .. text("schedule_type", "daily")
      .. text("scheduled_days", f.SCHEDULED_DAYS)
  )
end

-- `label` names a Home Assistant lock state as the Lock shows it.
function M.install(owner, label)
  -- The integration whose actions hold this lock's codes, once Home Assistant
  -- has said; false when it is none of them.
  local integration
  -- The users of the lock `usersFor`, by slot. Another lock starts with none,
  -- so its slots are never changed for the last lock's users.
  local users, usersFor = {}, nil
  local saved = codec.storedObject(persist:get(KEY))
  if codec.isObject(saved) and type(saved.entity) == "string" and codec.isObject(saved.users) then
    usersFor = saved.entity
    for slot, user in pairs(saved.users) do
      local n = tonumber(slot)
      if n and codec.isObject(user) and type(user.name) == "string" then
        users[n] = { name = user.name, active = user.active ~= false }
      end
    end
  end
  local function save()
    local out = {}
    for slot, user in pairs(users) do
      out[tostring(slot)] = codec.object({ name = user.name, active = user.active })
    end
    persist:set(KEY, codec.encode(codec.object({ entity = usersFor, users = codec.object(out) })))
  end
  local function selected()
    if owner.entity ~= usersFor then
      users, usersFor = {}, owner.entity
    end
  end

  local function status()
    local text = slots() == 0 and "Off"
      or integration == nil and "Waiting for Home Assistant"
      or integration == false and "Not offered: Home Assistant has no code actions for this lock's integration"
      or "On (" .. NAMES[integration] .. ")"
    UpdateProperty("User codes", text)
  end

  local function capabilities()
    local count = integration and slots() or 0
    C4:SendToProxy(LOCK, "CAPABILITY_CHANGED", { NAME = "max_users", VALUE = tostring(count) }, "NOTIFY")
    status()
  end

  -- Learns the lock's integration while user codes are on, again when Device
  -- Setup chooses another lock.
  local asking, learnedFor
  local function detect()
    if learnedFor ~= owner.entity then
      integration = nil
    end
    if slots() == 0 or integration ~= nil or asking then
      return capabilities()
    end
    asking = true
    status()
    local entity = owner.entity
    owner:read("lock_integration"):next(function(found)
      asking = false
      learnedFor = entity
      integration = codec.isObject(found) and found.integration or false
      capabilities()
    end, function()
      -- Asked again when the lock next reports or the setting changes.
      asking = false
      status()
    end)
  end

  local function sendUsers()
    local list = {}
    local ordered = {}
    -- Slots beyond User Code Slots are left to whatever else manages them.
    for slot in pairs(users) do
      if slot <= slots() then
        ordered[#ordered + 1] = slot
      end
    end
    table.sort(ordered)
    for _, slot in ipairs(ordered) do
      list[#list + 1] = userXml(slot, users[slot])
    end
    C4:SendToProxy(LOCK, "USERS", node("lock_users", table.concat(list)), "NOTIFY")
  end

  -- Runs Home Assistant requests one after another; `done(true)` when all
  -- succeed, `done(false, index)` at the first that fails.
  local function steps(list, done)
    local index = 0
    local function step()
      index = index + 1
      local request = list[index]
      if not request then
        return done(true)
      end
      owner:read(request[1], request[2]):next(step, function()
        done(false, index)
      end)
    end
    step()
  end

  -- The requests that put `code` in `slot` for `name`.
  local function setting(slot, code, name)
    if integration == "matter" then
      return {
        { "lock_clear_code", { integration = "matter", slot = slot } },
        { "lock_set_user", { slot = slot, name = name } },
        { "lock_set_code", { integration = "matter", slot = slot, code = code } },
      }
    end
    return { { "lock_set_code", { integration = integration, slot = slot, code = code } } }
  end

  local function refused(text)
    message(text)
    -- The list shows the lock's users as they are.
    sendUsers()
    return true
  end

  local function saveUser(command, params)
    local slot = tonumber(params.USER_ID)
    local name = type(params.USER_NAME) == "string" and params.USER_NAME:sub(1, 64) or ""
    local code = type(params.PASSCODE) == "string" and params.PASSCODE or ""
    local active = tostring(params.IS_ACTIVE):lower() ~= "false"
    local known = slot and users[slot]
    if not integration or slots() == 0 then
      return refused("User codes are off for this lock. Turn them on with User Code Slots in Properties.")
    end
    if not slot or slot < 1 or slot > slots() or slot ~= math.floor(slot) then
      return refused("Use a user number from 1 to " .. slots() .. ", the User Code Slots in Properties.")
    end
    if name == "" then
      return refused("Enter a name for the user.")
    end
    if code ~= "" and not (code:match("^%d+$") and #code >= 4 and #code <= 10) then
      return refused("A code is 4 to 10 digits.")
    end
    if code == "" and (command == "ADD_USER" or (active and known and not known.active and integration ~= "zha")) then
      -- Home Assistant cannot read a code back, so a new or reactivated user needs one.
      return refused("Enter a code for " .. name .. ".")
    end
    local requests = {}
    if code ~= "" and active then
      requests = setting(slot, code, name)
    elseif not active then
      if integration == "zha" then
        if code ~= "" then
          requests = setting(slot, code, name)
        end
        requests[#requests + 1] = { "lock_enable_code", { slot = slot, enabled = false } }
      elseif not known or known.active then
        requests = { { "lock_clear_code", { integration = integration, slot = slot } } }
      end
    elseif known and not known.active and integration == "zha" then
      requests = { { "lock_enable_code", { slot = slot, enabled = true } } }
    elseif integration == "matter" and known and known.name ~= name then
      requests = { { "lock_set_user", { slot = slot, name = name } } }
    end
    steps(requests, function(ok, failed)
      if not ok and failed > 1 and known and requests[1][1] == "lock_clear_code" then
        -- A Matter user is cleared before its new code is set: the old code
        -- is gone, so the user is shown off until a code is entered again.
        users[slot] = { name = known.name, active = false }
        save()
        C4:SendToProxy(LOCK, "USER_CHANGED", fields(slot, users[slot]), "NOTIFY")
        message(
          "Home Assistant cleared user "
            .. slot
            .. "'s code but did not set the new one. Enter a code to turn the user on again."
        )
        return
      end
      if not ok then
        return refused("Home Assistant did not change user " .. slot .. ". Check the lock in Home Assistant.")
      end
      users[slot] = { name = name, active = active }
      save()
      message((command == "ADD_USER" and "Added user " or "Saved user ") .. slot .. " (" .. name .. ")")
      C4:SendToProxy(
        LOCK,
        command == "ADD_USER" and "USER_ADDED" or "USER_CHANGED",
        fields(slot, users[slot]),
        "NOTIFY"
      )
    end)
    return true
  end

  local function delete(params)
    local slot = tonumber(params.USER_ID)
    local user = slot and slot <= slots() and users[slot]
    if not user or not integration then
      return refused("No user " .. tostring(params.USER_ID) .. " to delete.")
    end
    steps({ { "lock_clear_code", { integration = integration, slot = slot } } }, function(ok)
      if not ok then
        return refused("Home Assistant did not clear user " .. slot .. ". Check the lock in Home Assistant.")
      end
      users[slot] = nil
      save()
      message("Deleted user " .. slot .. " (" .. user.name .. ")")
      C4:SendToProxy(LOCK, "USER_DELETED", { USER_ID = slot, USER_NAME = user.name }, "NOTIFY")
    end)
    return true
  end

  local function history()
    local since = os.time() - HISTORY_DAYS * 86400
    owner:read("lock_history", { since = since }):next(function(found)
      local items, last = {}, nil
      local changes = codec.isObject(found) and codec.isArray(found.changes) and found.changes or {}
      for index, change in ipairs(changes) do
        local shown = type(change.state) == "string" and label(change.state)
        if shown then
          local item = node(
            "history_item",
            text("history_id", index)
              .. text("date", os.date("%m/%d/%Y", change.at))
              .. text("time", os.date("%I:%M:%S %p", change.at))
              .. text("message", shown)
              .. text("source", change.by or "Home Assistant")
          )
          -- Newest first: of a run of the same state, as after the lock was
          -- unavailable, keep the earliest, when the lock got there.
          if shown ~= last and #items == HISTORY_ITEMS then
            break
          end
          items[shown == last and #items or #items + 1] = item
          last = shown
        end
      end
      C4:SendToProxy(LOCK, "HISTORY", node("lock_history", table.concat(items)), "NOTIFY")
    end, function()
      -- An empty list ends the screen's wait.
      C4:SendToProxy(LOCK, "HISTORY", node("lock_history", ""), "NOTIFY")
    end)
    return true
  end

  local handlers = {
    REQUEST_USERS = function()
      sendUsers()
      return true
    end,
    ADD_USER = function(params)
      return saveUser("ADD_USER", params)
    end,
    EDIT_USER = function(params)
      return saveUser("EDIT_USER", params)
    end,
    DELETE_USER = delete,
    REQUEST_HISTORY = history,
    -- The screen shows a Settings tab whatever the capabilities say; an empty
    -- reply, with every has_ setting False, ends its wait.
    REQUEST_SETTINGS = function()
      C4:SendToProxy(LOCK, "SETTINGS", node("lock_settings", ""), "NOTIFY")
      return true
    end,
    REQUEST_CUSTOM_SETTINGS = function()
      C4:SendToProxy(LOCK, "CUSTOM_SETTINGS", node("lock_custom_settings", ""), "NOTIFY")
      return true
    end,
  }

  return {
    -- Answers a Manage Lock command; nil for any other.
    handle = function(command, params)
      local handler = handlers[command]
      if handler then
        selected()
      end
      return handler and handler(params or {})
    end,
    detect = detect,
    changed = detect,
  }
end

return M
