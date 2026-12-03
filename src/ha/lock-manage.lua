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
local log = require("lib.logging")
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
-- How long Users shows back the code the app just set (see `held`).
local HOLD_SECONDS = 60
-- How many refused user changes History shows, and for how long.
local REFUSALS_KEPT = 10
local REFUSAL_SECONDS = 86400
-- Refusals' History ids, clear of the lock's changes.
local REFUSAL_IDS = 1000000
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
-- A user notification to the proxy, logged without the code.
local function notify(name, params)
  log:debug("Manage Lock sent %s: user %s (%s)", name, tostring(params.USER_ID), tostring(params.USER_NAME))
  C4:SendToProxy(LOCK, name, params, "NOTIFY")
end
-- The app's own request, as its reply: Control4's lock drivers answer a user
-- change with the params the app sent, in the user's slot.
local function echo(params, slot)
  local reply = {}
  for key, value in pairs(params) do
    reply[key] = value
  end
  reply.USER_ID = slot
  return reply
end
local function message(value)
  values:update("Last Command Result", value, "STRING")
end

-- A user as Users and its notifications show it: no code unless given, every day, with
-- every field Snap One's lock template sends and its defaults (from 1 January
-- of year 0 to 31 December 9999, all day). The app waits for USER_CHANGED
-- with all of them after an add or edit.
local function fields(user, pin)
  return {
    USER_ID = user.slot,
    USER_NAME = user.name,
    PASSCODE = pin or "",
    IS_ACTIVE = tostring(user.active),
    SCHEDULED_DAYS = "true,true,true,true,true,true,true",
    START_DAY = 1,
    START_MONTH = 1,
    START_YEAR = 0,
    END_DAY = 31,
    END_MONTH = 12,
    END_YEAR = 9999,
    START_TIME = 0,
    END_TIME = 24 * 60 - 1,
    SCHEDULE_TYPE = "daily",
    IS_RESTRICTED_SCHEDULE = "false",
  }
end

local function userXml(user, pin)
  local f = fields(user, pin)
  return node(
    "user",
    text("user_id", f.USER_ID)
      .. text("user_name", f.USER_NAME)
      .. text("passcode", f.PASSCODE)
      .. text("is_active", f.IS_ACTIVE)
      .. text("is_restricted_schedule", f.IS_RESTRICTED_SCHEDULE)
      .. text("start_time", f.START_TIME)
      .. text("end_time", f.END_TIME)
      .. text("schedule_type", f.SCHEDULE_TYPE)
      .. text("start_day", f.START_DAY)
      .. text("start_month", f.START_MONTH)
      .. text("start_year", f.START_YEAR)
      .. text("end_day", f.END_DAY)
      .. text("end_month", f.END_MONTH)
      .. text("end_year", f.END_YEAR)
      .. text("scheduled_days", f.SCHEDULED_DAYS)
  )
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

-- History as the proxy shows it: the lock's `changes`, newest first, each
-- state named by `label`, and the `refusals` of the last day in among them.
local function historyXml(changes, refusals, label, now)
  local entries, last = {}, nil
  for index, change in ipairs(changes) do
    local shown = type(change.state) == "string" and label(change.state)
    if shown then
      -- Newest first: of a run of the same state, as after the lock was
      -- unavailable, keep the earliest, when the lock got there.
      if shown ~= last and #entries == HISTORY_ITEMS then
        break
      end
      entries[shown == last and #entries or #entries + 1] =
        { id = index, at = change.at, message = shown, source = change.by or "Home Assistant" }
      last = shown
    end
  end
  -- Each refusal goes in before the first change older than it.
  for _, refusal in ipairs(refusals) do
    if now - refusal.at <= REFUSAL_SECONDS then
      local at = #entries + 1
      for position, entry in ipairs(entries) do
        if entry.at < refusal.at then
          at = position
          break
        end
      end
      table.insert(entries, at, {
        id = REFUSAL_IDS + refusal.id,
        at = refusal.at,
        message = refusal.message,
        source = "Control4 app",
      })
    end
  end
  local items = {}
  for index, entry in ipairs(entries) do
    items[index] = node(
      "history_item",
      text("history_id", entry.id)
        .. text("date", os.date("%m/%d/%Y", entry.at))
        .. text("time", os.date("%I:%M:%S %p", entry.at))
        .. text("message", entry.message)
        .. text("source", entry.source)
    )
  end
  return node("lock_history", table.concat(items))
end

-- The User codes property: whether Lock Code Manager manages the lock, and
-- which users still wait for the lock.
local function statusText(known, unread, managed, users, shared)
  if unread then
    return "Could not read users from Home Assistant; open Users to try again"
  elseif not known then
    return "Checking with Home Assistant"
  elseif not managed then
    return "Not managed: install Lock Code Manager from the Home Assistant marketplace to manage users"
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
  return table.concat(parts, "; ")
end

-- A Users read: whether Lock Code Manager manages the lock, its users and
-- the other locks that share them.
local function usersOf(found)
  local managed = codec.isObject(found) and found.managed == true
  local users, shared = {}, {}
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
  return managed, users, shared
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
  -- The last code use Lock Code Manager reported, until a change takes it,
  -- and the last change made outside Control4, which a use may trail.
  local lastUse, lastChange
  -- The code the app just set for one user, shown back in Users for
  -- HOLD_SECONDS: the app reports an add or PIN change as failed unless Users
  -- shows the code it sent. Held in memory only, never logged or saved.
  local held
  -- User changes Home Assistant or the Lock refused, oldest first: the app
  -- shows only "Failed", so History says why.
  local refusals, refusalCount = {}, 0

  local function heldPin(slot)
    if held and os.time() - held.at > HOLD_SECONDS then
      held = nil
    end
    return held and held.slot == slot and held.pin or nil
  end

  local function status()
    UpdateProperty("User codes", statusText(known, unread, managed, users, shared))
  end

  local function capabilities()
    local count = managed and USER_LIMIT or 0
    if count ~= limit then
      limit = count
      C4:SendToProxy(LOCK, "CAPABILITY_CHANGED", { NAME = "max_users", VALUE = tostring(count) }, "NOTIFY")
      -- As Control4's own lock drivers declare: users can be added, edited
      -- and given a PIN wherever the lock has users.
      for _, name in ipairs({ "can_add_remove_user", "can_edit_user", "can_edit_user_pin" }) do
        C4:SendToProxy(LOCK, "CAPABILITY_CHANGED", { NAME = name, VALUE = tostring(managed) }, "NOTIFY")
      end
    end
  end

  local function sendUsers()
    local list = {}
    for _, user in ipairs(users) do
      list[#list + 1] = userXml(user, heldPin(user.slot))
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
      managed, users, shared = usersOf(found)
      known, unread = true, false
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

  local history
  -- `what` names the change for History, as "Adding Frank".
  local function refused(reason, what)
    message(reason)
    refusalCount = refusalCount + 1
    refusals[#refusals + 1] = {
      id = refusalCount,
      at = os.time(),
      message = what .. " failed: " .. reason:gsub("^Validation error: ", ""),
    }
    if #refusals > REFUSALS_KEPT then
      table.remove(refusals, 1)
    end
    -- The list shows the lock's users as Home Assistant has them, and
    -- History why: the app reads History only when Manage Lock opens.
    refresh(function()
      sendUsers()
    end)
    history()
    return true
  end

  local function addUser(params)
    if not managed then
      return refused("Users are managed by Lock Code Manager, which does not manage this lock.", "Adding a user")
    end
    local name = nameOf(params)
    if not name then
      return refused("Enter a name for the user, up to 64 characters.", "Adding a user")
    end
    local what = "Adding " .. name
    local pin, problem = pinOf(params)
    if pin == "" then
      pin, problem = nil, "Enter a PIN of digits only."
    end
    if not pin then
      return refused(problem, what)
    end
    local active = tostring(params.IS_ACTIVE):lower() ~= "false"
    changes({ { action = "add", name = name, pin = pin, enabled = active } }, function(reason, slot)
      if reason then
        return refused(reason, what)
      end
      refresh(function()
        local user = slot and find(slot)
        if not user then
          -- The last slot with that name, when the Coordinator could not
          -- read back which slot it took.
          for _, candidate in ipairs(users) do
            if candidate.name == name then
              user = candidate
            end
          end
        end
        message("Added user " .. name)
        held = user and { slot = user.slot, pin = pin, at = os.time() } or nil
        if user then
          -- As the template does: the new user arrives as a change.
          notify("USER_ADDED", echo(params, user.slot))
        else
          sendUsers()
        end
      end)
    end)
    return true
  end

  local function editUser(params)
    local slot = tonumber(params.USER_ID)
    local user = slot and find(slot)
    if not managed or not user then
      return refused("User " .. tostring(params.USER_ID) .. " was not found on this lock.", "Saving a user")
    end
    local name = nameOf(params)
    if not name then
      return refused("Enter a name for the user, up to 64 characters.", "Saving " .. user.name)
    end
    local what = "Saving " .. name
    local pin, problem = pinOf(params)
    if not pin then
      return refused(problem, what)
    end
    local enable = tostring(params.IS_ACTIVE):lower() ~= "false"
    local list = {}
    if name ~= user.name then
      list[#list + 1] = { action = "rename", slot = slot, name = name }
    end
    -- The code Users still shows the user is theirs already: an edit that
    -- leaves it as it was keeps it.
    if pin ~= "" and pin ~= heldPin(slot) then
      list[#list + 1] = { action = "pin", slot = slot, pin = pin }
    end
    -- Against what Users showed: a user on but outside their schedule shows
    -- as off, and saving them unchanged must not turn them off.
    if enable ~= user.active then
      list[#list + 1] = { action = enable and "enable" or "disable", slot = slot }
    end
    changes(list, function(reason)
      if reason then
        return refused(reason, what)
      end
      refresh(function()
        local now = find(slot)
        message("Saved user " .. slot .. " (" .. name .. ")")
        if pin ~= "" and pin ~= heldPin(slot) then
          held = { slot = slot, pin = pin, at = os.time() }
        end
        if now then
          notify("USER_CHANGED", echo(params, slot))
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
      return refused("User " .. tostring(params.USER_ID) .. " was not found on this lock.", "Deleting a user")
    end
    changes({ { action = "delete", slot = slot } }, function(reason)
      if reason then
        return refused(reason, "Deleting " .. user.name)
      end
      refresh(function()
        message("Deleted user " .. slot .. " (" .. user.name .. ")")
        if held and held.slot == slot then
          held = nil
        end
        notify("USER_DELETED", echo(params, slot))
      end)
    end)
    return true
  end

  local function sendHistory(changes)
    C4:SendToProxy(LOCK, "HISTORY", historyXml(changes, refusals, label, os.time()), "NOTIFY")
  end

  history = function()
    local since = os.time() - HISTORY_DAYS * 86400
    owner:read("lock_history", { since = since }):next(function(found)
      sendHistory(codec.isObject(found) and codec.isArray(found.changes) and found.changes or {})
    end, function()
      -- Ends the screen's wait, still saying why a change was refused, as
      -- when Home Assistant did not answer it.
      sendHistory({})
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
      params = type(params) == "table" and params or {}
      -- Which command and user Control4 named, never the PIN.
      log:debug(
        "Manage Lock %s%s: user %s (%s)",
        tostring(command),
        handler and "" or " (unhandled)",
        tostring(params.USER_ID),
        tostring(params.USER_NAME)
      )
      return handler and handler(params)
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
      local now = os.time()
      -- Home Assistant may report the change first; that use is spent, so
      -- it cannot name a later change.
      local spent = lastChange and contract.codeUseMade(operation, now, lastChange.state, lastChange.at)
      lastUse = not spent and { user = data.user, operation = operation, at = now } or nil
      values:update("LAST_CODE_USER", data.user, "STRING")
      values:update("LAST_CODE_ACTION", ACTIONS[operation], "STRING")
      C4:FireEventByID(CODE_USED_EVENT)
    end,
    -- Who made a lock change now to `state`: the user whose code was used just
    -- before, once.
    source = function(state)
      local use, now = lastUse, os.time()
      lastChange = { state = state, at = now }
      if use and contract.codeUseMade(use.operation, use.at, state, now) then
        lastUse, lastChange = nil, nil
        return use.user
      end
    end,
  }
end

return M
