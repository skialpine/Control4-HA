-- The Lock's Manage Lock screen in Control4 (a long press on the lock). History
-- lists the lock's recent changes from Home Assistant's history. The screen
-- always shows Users and Settings tabs; with no user management they answer
-- empty, so they do not wait. Replies are the XML strings Snap One's lock
-- template sends.
local codec = require("ha.codec")
local xml = require("ha.msp-xml")

local M = {}

local LOCK = 5001
-- How far back History reaches.
local HISTORY_DAYS = 7
-- The most changes History lists.
local HISTORY_ITEMS = 50

-- An element around XML already built, and one around escaped text.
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

-- `label` names a settled Home Assistant lock state as the Lock shows it, and
-- is nil for a lock on its way somewhere.
function M.install(owner, label)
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
    REQUEST_HISTORY = history,
    REQUEST_USERS = function()
      return reply("USERS", "lock_users")
    end,
    REQUEST_SETTINGS = function()
      return reply("SETTINGS", "lock_settings")
    end,
    REQUEST_CUSTOM_SETTINGS = function()
      return reply("CUSTOM_SETTINGS", "lock_custom_settings")
    end,
  }

  return {
    -- Answers a Manage Lock command; nil for any other.
    handle = function(command)
      local handler = handlers[command]
      return handler and handler()
    end,
  }
end

return M
