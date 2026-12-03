-- The Lock's Manage Lock screen in Control4 (a long press on the lock).
--
-- Users come from Lock Code Manager, from the Home Assistant marketplace, when
-- it manages the lock: the Coordinator reads them every time Users opens, and
-- runs each change through Lock Code Manager's actions (see
-- ha.lock-code-manager). A user's Control4 ID is their Lock Code Manager slot.
-- The PIN Lock Code Manager holds for each is read only for Users and for a
-- change that compares or confirms one, used for that reply and dropped:
-- never kept, saved or logged. The read when the lock is first reported asks
-- for no PINs.
-- Without Lock Code Manager, Users answers empty and offers no changes.
--
-- History lists the lock's recent changes from Home Assistant's history, each
-- named by who made it: the Coordinator matches the code uses Lock Code
-- Manager recorded there, else the lock's own changed-by. Settings tabs answer empty, so they do not wait.
-- Replies are the XML strings Snap One's lock template sends.
local codec = require("ha.codec")
local log = require("lib.logging")
local contract = require("ha.contract")
local lockSources = require("ha.lock-sources")
local values = require("lib.values")
local xml = require("ha.msp-xml")

local M = {}

local LOCK = 5001
-- How far back History reaches, and the most changes it lists.
local HISTORY_DAYS = 7
local HISTORY_ITEMS = 50
-- Lock Code Manager places users in slots itself and reports no count, so
-- Control4 is offered a fixed room for users, above any lock's slots.
local USER_LIMIT = 250
-- How many refused user changes History shows, and for how long.
local REFUSALS_KEPT = 10
local REFUSAL_SECONDS = 86400
-- Refusals' History ids, clear of the lock's changes.
local REFUSAL_IDS = 1000000
local CODE_USED_EVENT = 1003
-- A change Home Assistant may have made but no read showed: History says it
-- was not confirmed rather than that it failed.
local UNCONFIRMED = "Home Assistant did not confirm it. Open Users to check."
local NO_ANSWER = "Home Assistant did not answer. Open Users to check."
local UNSURE = { [UNCONFIRMED] = true, [NO_ANSWER] = true }
-- A change asked for when the last Users read failed.
local UNREAD = "Could not read this lock's users from Home Assistant. Open Users again."

local function node(tag, inner)
  return "<" .. tag .. ">" .. inner .. "</" .. tag .. ">"
end
local function text(tag, value)
  return xml.element(tag, value == nil and "" or value)
end
local function reply(command, tag)
  C4:SendToProxy(LOCK, command, node(tag, ""), "NOTIFY")
  return true
end
-- A user notification to the proxy, which may hold a PIN: logged and traced
-- without it.
local function notify(name, params)
  log:debug("Manage Lock sent %s: user %s (%s)", name, tostring(params.USER_ID), tostring(params.USER_NAME))
  SendSecretToProxy(LOCK, name, params, "NOTIFY")
end
-- The app's own request, as its reply: Control4's lock drivers answer a user
-- change with the params the app sent, in the user's slot.
local function echo(params, slot)
  local answer = {}
  for key, value in pairs(params) do
    answer[key] = value
  end
  answer.USER_ID = slot
  return answer
end
local function message(value)
  values:update("Last Command Result", value, "STRING")
end

-- A user as Users and its notifications show it: their PIN, every day, with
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

-- The PIN the app sent, "" for none, or nil and why it cannot be sent.
local function pinOf(params)
  local pin = type(params.PASSCODE) == "string" and params.PASSCODE or ""
  local problem = pin ~= "" and contract.lockPinProblem(pin)
  if problem then
    return nil, problem
  end
  return pin
end

-- The user changes Home Assistant or the Lock refused, or that were not
-- confirmed, oldest first, for History: the app shows only "Failed". The
-- last REFUSALS_KEPT, in memory.
local function refusalLog()
  local list, count = {}, 0
  return {
    list = list,
    -- `what` names the change, as "Adding Frank".
    add = function(reason, what, now)
      count = count + 1
      local verdict = UNSURE[reason] and " not confirmed: " or " failed: "
      list[#list + 1] = { id = count, at = now, message = what .. verdict .. reason:gsub("^Validation error: ", "") }
      if #list > REFUSALS_KEPT then
        table.remove(list, 1)
      end
    end,
  }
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
    return "Could not read users from Home Assistant; trying again when the lock next changes"
  elseif not known then
    return "Checking with Home Assistant"
  elseif not managed then
    return "Not managed: install Lock Code Manager from the Home Assistant marketplace and set it up with this lock to manage users"
  end
  local waiting = {}
  for _, user in ipairs(users) do
    if not user.in_sync then
      waiting[#waiting + 1] = user.name .. " (user " .. user.slot .. ")"
    end
  end
  local parts = { "Managed by Lock Code Manager" }
  parts[#parts + 1] = #waiting == 0 and "all users are on the lock"
    or ("not yet on the lock: " .. table.concat(waiting, ", "))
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
          pin = type(user.pin) == "string" and user.pin:match("^%d+$") or nil,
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
-- Whether the read shows Lock Code Manager holding `pin` for the user in
-- `slot`: only the PIN itself confirms it.
local function pinHeld(pins, slot, pin)
  return pins ~= nil and pins[slot] == pin
end
-- Why a name was refused: contract.lockName's rule, as the installer reads it.
local NAME_RULE = "Enter a name of up to " .. contract.LOCK_NAME_MAX .. " characters, without a link or web address."

-- `label` names a Home Assistant lock state as the Lock shows it.
function M.install(owner, label)
  -- What the last Users read found: whether Lock Code Manager manages the
  -- lock, its users by slot, and the other locks that share them.
  local managed, users, shared = false, {}, {}
  -- Whether a Users read has answered yet, and the last one failed.
  local known, unread = false, false
  local limit
  -- Who used a code, for the live source.
  local codeUses = lockSources.tracker()
  local refusals = refusalLog()
  -- The lock's changes from the last History read, so a refusal can be shown
  -- without reading the week's history again.
  local lastChanges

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

  -- Users, with each user's PIN from `pins` (by slot), when a read gave them.
  local function sendUsers(pins)
    local list = {}
    for _, user in ipairs(users) do
      list[#list + 1] = userXml(user, pins and pins[user.slot])
    end
    SendSecretToProxy(LOCK, "USERS", node("lock_users", table.concat(list)), "NOTIFY")
  end

  local function find(slot)
    for _, user in ipairs(users) do
      if user.slot == slot then
        return user
      end
    end
  end

  -- The Users read in flight: its number, whether it asked for PINs, and
  -- who waits for it. Only the newest read's answer counts: an older one
  -- answering late would put back users a later read replaced.
  local reads, reading = 0, nil

  local function answered(read, ok, found)
    if reading ~= read then
      return
    end
    reading = nil
    local pins
    if ok then
      managed, users, shared = usersOf(found)
      pins = {}
      for _, user in ipairs(users) do
        pins[user.slot], user.pin = user.pin, nil
      end
      known, unread = true, false
    else
      -- Nothing from an earlier read stands in for the lock's users now.
      managed, users, shared = false, {}, {}
      unread = true
    end
    capabilities()
    status()
    for _, done in ipairs(read.waiting) do
      done(ok, pins)
    end
  end

  -- Reads the lock's users and, with `pins`, the PIN of each; `done(ok, pins)`
  -- once they are in, `pins` by slot. A read without PINs joins one already
  -- under way; any other starts afresh, and the reads it replaces wait for it.
  local function refresh(done, pins)
    if reading and not pins then
      reading.waiting[#reading.waiting + 1] = done
      return
    end
    reads = reads + 1
    local read = { number = reads, waiting = reading and reading.waiting or {} }
    read.waiting[#read.waiting + 1] = done
    reading = read
    owner:read("lock_users", pins and { pins = true } or nil):next(function(found)
      answered(read, true, found)
    end, function()
      answered(read, false)
    end)
  end

  -- Runs user changes one after another; `finish(nil, slot)` when all are
  -- done, `finish(reason, nil, saved)` at the first refused, `saved` when an
  -- earlier one was made.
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
            or "Home Assistant refused the change.",
          nil,
          index > 1
        )
      end, function()
        finish(NO_ANSWER, nil, index > 1)
      end)
    end
    step()
  end

  local history, sendHistory
  -- `what` names the change for History, as "Adding Frank".
  local function refused(reason, what)
    message(reason)
    refusals.add(reason, what, os.time())
    -- The list shows the lock's users as Home Assistant has them, and
    -- History why: the app reads History only when Manage Lock opens.
    refresh(function(_, pins)
      sendUsers(pins)
    end, true)
    if lastChanges then
      sendHistory(lastChanges)
    else
      history()
    end
    return true
  end

  local function addUser(params)
    if not managed then
      return refused(unread and UNREAD or contract.LOCK_NOT_MANAGED, "Adding a user")
    end
    local name = contract.lockName(params.USER_NAME)
    if not name then
      return refused(NAME_RULE, "Adding a user")
    end
    local what = "Adding " .. name
    local pin, problem = pinOf(params)
    if pin == "" then
      pin, problem = nil, "A new user needs a PIN of 1 to " .. contract.LOCK_PIN_MAX .. " digits."
    end
    if not pin then
      return refused(problem, what)
    end
    local active = tostring(params.IS_ACTIVE):lower() ~= "false"
    -- The slots in use before the add: the new user is in none of them.
    local taken = {}
    for _, user in ipairs(users) do
      taken[user.slot] = true
    end
    changes({ { action = "add", name = name, pin = pin, enabled = active } }, function(reason)
      if reason then
        return refused(reason, what)
      end
      refresh(function(ok, pins)
        -- The new user has that name in a slot that was free: Lock Code
        -- Manager keeps names unique in an entry, not across entries.
        local user
        for _, candidate in ipairs(ok and users or {}) do
          if candidate.name == name and not taken[candidate.slot] then
            user = candidate
          end
        end
        -- Added as asked: an add turned off must read back off (one turned on
        -- may still be off for a schedule).
        if not user or not pinHeld(pins, user.slot, pin) or (not active and user.active) then
          return refused(UNCONFIRMED, what)
        end
        message("Added user " .. user.slot .. " (" .. name .. ")")
        -- As the template does: the new user arrives as a change.
        notify("USER_ADDED", echo(params, user.slot))
      end, true)
    end)
    return true
  end

  local function editUser(params)
    local slot = tonumber(params.USER_ID)
    local user = slot and find(slot)
    if not managed or not user then
      return refused(
        unread and UNREAD or ("User " .. tostring(params.USER_ID) .. " was not found on this lock."),
        "Saving a user"
      )
    end
    local name = contract.lockName(params.USER_NAME)
    if not name then
      return refused(NAME_RULE, "Saving " .. user.name)
    end
    local what = "Saving " .. user.name
    local pin, problem = pinOf(params)
    if not pin then
      return refused(problem, what)
    end
    local enable = tostring(params.IS_ACTIVE):lower() ~= "false"
    local active = user.active
    -- `held`: the PIN Lock Code Manager holds for the user, read for this edit.
    local function save(held)
      local list = {}
      -- Each step names who the user is by then, so it changes no one else.
      local shown = user.name
      if name ~= user.name then
        list[#list + 1] = { action = "rename", slot = slot, name = name, shown = shown }
        shown = name
      end
      -- The app sends a PIN with every edit: the one Users shows is theirs
      -- already, so an edit that leaves it as it was keeps it.
      local newPin = pin ~= "" and pin ~= held and pin or nil
      if newPin then
        list[#list + 1] = { action = "pin", slot = slot, pin = pin, shown = shown }
      end
      -- Against what Users showed: a user on but outside their schedule shows
      -- as off, and saving them unchanged must not turn them off.
      if enable ~= active then
        list[#list + 1] = { action = enable and "enable" or "disable", slot = slot, shown = shown }
      end
      changes(list, function(reason, _, saved)
        if reason then
          -- Each step is its own action: one before the refused one was made.
          return refused(saved and reason .. " Some changes were saved; open Users to check." or reason, what)
        end
        refresh(function(ok, pins)
          local now = ok and find(slot)
          local confirmed = now
            and now.name == name
            and (not newPin or pinHeld(pins, slot, newPin))
            and (enable or not now.active)
          if not confirmed then
            return refused(UNCONFIRMED, what)
          end
          message("Saved user " .. slot .. " (" .. name .. ")")
          notify("USER_CHANGED", echo(params, slot))
        end, newPin ~= nil)
      end)
    end
    if pin == "" then
      save(nil)
      return true
    end
    -- Whether the PIN sent is the one the user has: read fresh, never kept.
    refresh(function(ok, pins)
      local now = ok and find(slot)
      if not ok then
        return refused(UNREAD, what)
      elseif not now or now.name ~= user.name then
        return refused(user.name .. " is no longer user " .. slot .. " in Home Assistant. Open Users again.", what)
      end
      active = now.active
      save(pins[slot])
    end, true)
    return true
  end

  local function deleteUser(params)
    local slot = tonumber(params.USER_ID)
    local user = slot and find(slot)
    if not managed or not user then
      return refused(
        unread and UNREAD or ("User " .. tostring(params.USER_ID) .. " was not found on this lock."),
        "Deleting a user"
      )
    end
    changes({ { action = "delete", slot = slot, shown = user.name } }, function(reason)
      if reason then
        return refused(reason, "Deleting " .. user.name)
      end
      refresh(function(ok)
        local now = find(slot)
        if not ok or (now and now.name == user.name) then
          return refused(UNCONFIRMED, "Deleting " .. user.name)
        end
        message("Deleted user " .. slot .. " (" .. user.name .. ")")
        notify("USER_DELETED", echo(params, slot))
      end)
    end)
    return true
  end

  sendHistory = function(changes)
    C4:SendToProxy(LOCK, "HISTORY", historyXml(changes, refusals.list, label, os.time()), "NOTIFY")
  end

  history = function()
    local since = os.time() - HISTORY_DAYS * 86400
    owner:read("lock_history", { since = since }):next(function(found)
      lastChanges = codec.isObject(found) and codec.isArray(found.changes) and found.changes or {}
      sendHistory(lastChanges)
    end, function()
      -- Ends the screen's wait, still saying why a change was refused, as
      -- when Home Assistant did not answer it.
      sendHistory({})
    end)
    return true
  end

  local handlers = {
    REQUEST_USERS = function()
      refresh(function(_, pins)
        sendUsers(pins)
      end, true)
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
  -- Code used's variables exist from the start, so Programming can test them
  -- before anyone has used a code.
  for _, name in ipairs({ "LAST_CODE_USER", "LAST_CODE_ACTION" }) do
    if not values:getValue(name) then
      values:update(name, "", "STRING")
    end
  end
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
    -- whether to offer them before Manage Lock opens, and at any report after
    -- a read that failed: Users stays hidden until one answers.
    refresh = function(first)
      if first or unread then
        refresh(function() end)
      end
    end,
    -- Another lock is chosen: nothing read or reported for the last one
    -- carries over.
    reset = function()
      -- A read still under way was for the last lock.
      reading = nil
      managed, users, shared = false, {}, {}
      known, unread = false, false
      codeUses, refusals, lastChanges = lockSources.tracker(), refusalLog(), nil
      capabilities()
      status()
    end,
    -- Lock Code Manager reported a code use on this lock.
    notice = function(data)
      if data.notice ~= "credential_used" or type(data.user) ~= "string" then
        return
      end
      local operation = ACTIONS[data.operation] and data.operation or "unknown"
      codeUses.used(data.user, operation, os.time())
      values:update("LAST_CODE_USER", data.user, "STRING")
      values:update("LAST_CODE_ACTION", ACTIONS[operation], "STRING")
      C4:FireEventByID(CODE_USED_EVENT)
    end,
    -- Who made a lock change now to `state`: the user whose code was used just
    -- before, once.
    source = function(state)
      return codeUses.source(state, os.time())
    end,
  }
end

return M
