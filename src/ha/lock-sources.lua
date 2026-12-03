-- Who changed a lock: Home Assistant's changed-by, or the user whose code Lock
-- Code Manager reported using. One rule for the Coordinator's History and the
-- Lock's live source, so both name a change the same way.
local endpointState = require("ha.endpoint-state")

local M = {}

-- Who changed a lock, from its changed_by attribute, as Control4 shows it:
-- capitalized, and nil when the lock does not say (Schlage reports "unknown"
-- once a change is old). The same safe-text rule as other text from Home
-- Assistant, so a link or token is never shown.
function M.changedBy(value)
  value = endpointState.safeText(value)
  value = value and value:match("^%s*(.-)%s*$")
  if not value or value == "" or value:lower() == "unknown" then
    return nil
  end
  return value:sub(1, 1):upper() .. value:sub(2)
end

-- How long after a code use (seconds) a lock change is still taken as its
-- result. Home Assistant may also report the change up to 2 seconds before the
-- use.
M.CODE_USE_WINDOW_S = 15

-- Only a settled state is the change a code use made: History leaves out
-- locking and the like, so a use they took would name no one.
local CODE_USE_RESULTS = { locked = "lock", unlocked = "unlock", open = "unlock" }

-- Did a code use at `useAt` (`operation` lock, unlock or unknown) make the
-- lock change to `state` at `at`?
function M.codeUseMade(operation, useAt, state, at)
  local made = CODE_USE_RESULTS[state]
  local fits = made ~= nil and (operation == made or (operation ~= "lock" and operation ~= "unlock"))
  return fits and at >= useAt - 2 and at - useAt <= M.CODE_USE_WINDOW_S
end

-- Names `changes` (newest first) by `uses` (oldest first): each change by the
-- first use that made it, oldest change first, and each use once.
function M.name(changes, uses)
  local named = {}
  for index = #changes, 1, -1 do
    local change = changes[index]
    for position, use in ipairs(uses) do
      if not named[position] and M.codeUseMade(use.operation, use.at, change.state, change.at) then
        named[position], change.by = true, use.user
        break
      end
    end
  end
  return changes
end

-- The live source for one lock: the last code use reported, until a change
-- takes it, and the last change made outside Control4, which a use may trail.
function M.tracker()
  local lastUse, lastChange
  return {
    -- A code use reported at `now`. One that trails the change it made is
    -- spent on it, so it cannot name a later change.
    used = function(user, operation, now)
      local spent = lastChange and M.codeUseMade(operation, now, lastChange.state, lastChange.at)
      lastUse = not spent and { user = user, operation = operation, at = now } or nil
      if spent then
        lastChange = nil
      end
    end,
    -- Who made the change to `state` at `now`: the user whose code was used
    -- just before, once.
    source = function(state, now)
      local use = lastUse
      lastChange = { state = state, at = now }
      if use and M.codeUseMade(use.operation, use.at, state, now) then
        lastUse, lastChange = nil, nil
        return use.user
      end
    end,
  }
end

return M
