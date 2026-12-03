-- The Lock's Manage Lock screen in Control4 (a long press on the lock).
--
-- Users come from Lock Code Manager, from the Home Assistant marketplace, when
-- it manages the lock: the Coordinator reads them with codes masked and runs
-- each change through Lock Code Manager's actions (see ha.lock-code-manager).
-- A user's Control4 ID is their Lock Code Manager slot. No PIN is kept, shown
-- or logged here; one typed in Users goes only to the Coordinator's change.
-- Without Lock Code Manager, Users answers empty and offers no changes.
--
-- History lists the lock's recent changes from Home Assistant's history, each
-- named by who made it: the Coordinator matches the code uses Lock Code
-- Manager recorded there, else the lock's own changed-by. Settings tabs answer empty, so they do not wait.
-- Replies are the XML strings Snap One's lock template sends.
local codec = require("ha.codec")
local contract = require("ha.contract")
local values = require("lib.values")
local xml = require("ha.msp-xml")

local M = {}

local LOCK = 5001
-- How far back History reaches, and the most changes it lists.
local HISTORY_DAYS = 7
local HISTORY_ITEMS = 50
-- Lock Code Manager places users in slots itself, so Control4 is offered
-- room for as many users as a lock's slots hold.
local USER_LIMIT = 250
local CODE_USED_EVENT = 1003

local function node(tag, inner)
  return "<" .. tag .. ">" .. inner .. "</" .. tag .. ">"
end
local function text(tag, value)
  return node(tag, xml.escape(value == nil and "" or value))
end
local function reply(command, tag)
  C4:SendToProxy(LOCK, command, node(tag, ""), "NOTIFY")
  return true
end
local function message(value)
  values:update("Last Command Result", value, "STRING")
end

-- A user as Users and its notifications show it: no code, every day.
local function fields(user)
  return {
    USER_ID = user.slot,
    USER_NAME = user.name,
    PASSCODE = "",
    IS_ACTIVE = tostring(user.active),
    SCHEDULED_DAYS = "true,true,true,true,true,true,true",
    SCHEDULE_TYPE = "daily",
    IS_RESTRICTED_SCHEDULE = "false",
  }
end

local function userXml(user)
  local f = fields(user)
  return node(
    "user",
    text("user_id", f.USER_ID)
      .. text("user_name", f.USER_NAME)
      .. text("passcode", "")
      .. text("is_active", f.IS_ACTIVE)
      .. text("is_restricted_schedule", "false")
      .. text("schedule_type", "daily")
      .. text("scheduled_days", f.SCHEDULED_DAYS)
  )
end

local ACTIONS = { lock = "Locked", unlock = "Unlocked", unknown = "Used" }

-- `label` names a Home Assistant lock state as the Lock shows it.
function M.install(owner, label)
  -- What the last Users read found: whether Lock Code Manager manages the
  -- lock, its users by slot, and the other locks that share them.
  local managed, users, shared = false, {}, {}
  -- Whether a Users read has answered yet, and the last one failed.
  local known, unread = false, false
  local limit
  -- The last code use Lock Code Manager reported, until a change takes it.
  local lastUse

  local function status()
    if unread then
      UpdateProperty("User codes", "Could not read users from Home Assistant; open Users to try again")
      return
    elseif not known then
      UpdateProperty("User codes", "Checking with Home Assistant")
      return
    elseif not managed then
      UpdateProperty(
        "User codes",
        "Not managed: install Lock Code Manager from the Home Assistant marketplace to manage users"
      )
      return
    end
    local waiting = {}
    for _, user in ipairs(users) do
      if not user.in_sync then
        waiting[#waiting + 1] = tostring(user.slot)
      end
    end
    local parts = { "Managed by Lock Code Manager" }
    parts[#parts + 1] = #waiting == 0 and "all users in step with the lock"
      or ("waiting for the lock: user " .. table.concat(waiting, ", "))
    if #shared > 0 then
      parts[#parts + 1] = "changes here also apply to " .. table.concat(shared, ", ")
    end
    UpdateProperty("User codes", table.concat(parts, "; "))
  end

  local function capabilities()
    local count = managed and USER_LIMIT or 0
    if count ~= limit then
      limit = count
      C4:SendToProxy(LOCK, "CAPABILITY_CHANGED", { NAME = "max_users", VALUE = tostring(count) }, "NOTIFY")
    end
  end

  local function sendUsers()
    local list = {}
    for _, user in ipairs(users) do
      list[#list + 1] = userXml(user)
    end
    C4:SendToProxy(LOCK, "USERS", node("lock_users", table.concat(list)), "NOTIFY")
  end

  local function find(slot)
    for _, user in ipairs(users) do
      if user.slot == slot then
        return user
      end
    end
  end

  -- Reads the lock's users; `done(ok)` once they are in.
  local function refresh(done)
    owner:read("lock_users"):next(function(found)
      managed = codec.isObject(found) and found.managed == true
      known, unread = true, false
      users, shared = {}, {}
      if managed then
        for _, user in ipairs(codec.isArray(found.users) and found.users or {}) do
          if codec.isObject(user) and type(user.slot) == "number" and type(user.name) == "string" then
            users[#users + 1] = {
              slot = user.slot,
              name = user.name,
              enabled = user.enabled == true,
              active = user.active == true,
              in_sync = user.in_sync ~= false,
            }
          end
        end
        for _, name in ipairs(codec.isArray(found.shared) and found.shared or {}) do
          if type(name) == "string" then
            shared[#shared + 1] = name
          end
        end
      end
      capabilities()
      status()
      if done then
        done(true)
      end
    end, function()
      unread = true
      status()
      if done then
        done(false)
      end
    end)
  end

  -- Runs user changes one after another; `finish(nil, slot)` when all are
  -- done, `finish(reason)` at the first refused.
  local function changes(list, finish)
    local index, slot = 0, nil
    local function step()
      index = index + 1
      local change = list[index]
      if not change then
        return finish(nil, slot)
      end
      owner:read("lock_user_change", change):next(function(result)
        if codec.isObject(result) and result.done then
          slot = type(result.slot) == "number" and result.slot or slot
          return step()
        end
        finish(
          codec.isObject(result) and type(result.refused) == "string" and result.refused
            or "Home Assistant refused the change."
        )
      end, function()
        finish("Home Assistant did not answer. Check the lock in Home Assistant.")
      end)
    end
    step()
  end

  local function refused(reason)
    message(reason)
    -- The list shows the lock's users as Home Assistant has them.
    refresh(function()
      sendUsers()
    end)
    return true
  end

  local function pinOf(params)
    local pin = type(params.PASSCODE) == "string" and params.PASSCODE or ""
    if pin ~= "" and not pin:match("^%d+$") then
      return nil, "A PIN is digits only."
    elseif #pin > 16 then
      return nil, "A PIN is up to 16 digits."
    end
    return pin
  end

  local function nameOf(params)
    local name = type(params.USER_NAME) == "string" and params.USER_NAME:gsub("^%s+", ""):gsub("%s+$", "") or ""
    if name == "" or #name > 64 or name:find("%c") then
      return nil
    end
    return name
  end

  local function addUser(params)
    if not managed then
      return refused("Users are managed by Lock Code Manager, which does not manage this lock.")
    end
    local name = nameOf(params)
    if not name then
      return refused("Enter a name for the user, up to 64 characters.")
    end
    local pin, problem = pinOf(params)
    if not pin then
      return refused(problem)
    end
    local active = tostring(params.IS_ACTIVE):lower() ~= "false"
    changes(
      { { action = "add", name = name, pin = pin ~= "" and pin or nil, enabled = active } },
      function(reason, slot)
        if reason then
          return refused(reason)
        end
        refresh(function()
          local user = slot and find(slot)
          message("Added user " .. name)
          if user then
            C4:SendToProxy(LOCK, "USER_ADDED", fields(user), "NOTIFY")
          else
            sendUsers()
          end
        end)
      end
    )
    return true
  end

  local function editUser(params)
    local slot = tonumber(params.USER_ID)
    local user = slot and find(slot)
    if not managed or not user then
      return refused("User " .. tostring(params.USER_ID) .. " was not found on this lock.")
    end
    local name = nameOf(params)
    if not name then
      return refused("Enter a name for the user, up to 64 characters.")
    end
    local pin, problem = pinOf(params)
    if not pin then
      return refused(problem)
    end
    local enable = tostring(params.IS_ACTIVE):lower() ~= "false"
    local list = {}
    if name ~= user.name then
      list[#list + 1] = { action = "rename", slot = slot, name = name }
    end
    if pin ~= "" then
      list[#list + 1] = { action = "pin", slot = slot, pin = pin }
    end
    -- Against what Users showed: a user on but outside their schedule shows
    -- as off, and saving them unchanged must not turn them off.
    if enable ~= user.active then
      list[#list + 1] = { action = enable and "enable" or "disable", slot = slot }
    end
    changes(list, function(reason)
      if reason then
        return refused(reason)
      end
      refresh(function()
        local now = find(slot)
        message("Saved user " .. slot .. " (" .. name .. ")")
        if now then
          C4:SendToProxy(LOCK, "USER_CHANGED", fields(now), "NOTIFY")
        else
          sendUsers()
        end
      end)
    end)
    return true
  end

  local function deleteUser(params)
    local slot = tonumber(params.USER_ID)
    local user = slot and find(slot)
    if not managed or not user then
      return refused("User " .. tostring(params.USER_ID) .. " was not found on this lock.")
    end
    changes({ { action = "delete", slot = slot } }, function(reason)
      if reason then
        return refused(reason)
      end
      refresh(function()
        message("Deleted user " .. slot .. " (" .. user.name .. ")")
        C4:SendToProxy(LOCK, "USER_DELETED", { USER_ID = slot, USER_NAME = user.name }, "NOTIFY")
      end)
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
      reply("HISTORY", "lock_history")
    end)
    return true
  end

  local handlers = {
    REQUEST_USERS = function()
      refresh(function()
        sendUsers()
      end)
      return true
    end,
    ADD_USER = addUser,
    EDIT_USER = editUser,
    DELETE_USER = deleteUser,
    REQUEST_HISTORY = history,
    REQUEST_SETTINGS = function()
      return reply("SETTINGS", "lock_settings")
    end,
    REQUEST_CUSTOM_SETTINGS = function()
      return reply("CUSTOM_SETTINGS", "lock_custom_settings")
    end,
  }

  status()
  return {
    handle = function(command, params)
      local handler = handlers[command]
      return handler and handler(type(params) == "table" and params or {})
    end,
    -- Reads the users when the lock is first reported, so Control4 knows
    -- whether to offer them before Manage Lock opens.
    refresh = function()
      refresh()
    end,
    -- Lock Code Manager reported a code use on this lock.
    notice = function(data)
      if data.notice ~= "credential_used" or type(data.user) ~= "string" then
        return
      end
      local operation = ACTIONS[data.operation] and data.operation or "unknown"
      lastUse = { user = data.user, operation = operation, at = os.time() }
      values:update("LAST_CODE_USER", data.user, "STRING")
      values:update("LAST_CODE_ACTION", ACTIONS[operation], "STRING")
      C4:FireEventByID(CODE_USED_EVENT)
    end,
    -- Who made a lock change now to `state`: the user whose code was used just
    -- before, once.
    source = function(state)
      local use = lastUse
      if use and contract.codeUseMade(use.operation, use.at, state, os.time()) then
        lastUse = nil
        return use.user
      end
    end,
  }
end

return M
