-- What HA Lock and the Coordinator agree on about a lock: its user limits, its
-- settled states and who changed it. Only those two load it, so the other
-- drivers don't carry the lock library; AGPL-3.0.
local endpointState = require("ha.endpoint-state")
local Sources = require("lib.lock.sources")

local M = {}

-- A lock user's PIN and name limits: the Lock gives them to Manage Lock, and
-- the Coordinator checks a change against them and M.name before acting.
-- Lock Code Manager reports the configured code's length, not the lock's
-- limits, so the lock's own limits are Home Assistant's.
M.PIN_MAX = 16
-- What the Lock and Coordinator say when Lock Code Manager does not manage a
-- lock.
M.NOT_MANAGED =
  "Lock Code Manager does not manage this lock. Install it from the Home Assistant marketplace and set it up with this lock."
M.NAME_MAX = 64
-- The most changes a Lock's History lists.
M.HISTORY_ITEMS = 50
-- Where a lock state Home Assistant reports leaves the lock, in the lock
-- library's terms: open counts as unlocked. A moving state has none.
M.SETTLED = { locked = "locked", unlocked = "unlocked", open = "unlocked", jammed = "jammed" }

-- Who changed a lock, from Home Assistant's text: the rule for any text from
-- it, so a link or token is never shown, then the lock library's.
function M.source(value)
  return Sources.clean(endpointState.safeText(value))
end

-- Why a PIN (a non-empty string) cannot be sent, or nil when it can.
function M.pinProblem(pin)
  if not pin:match("^%d+$") then
    return "A PIN can only contain digits."
  elseif #pin > M.PIN_MAX then
    return "A PIN is up to " .. M.PIN_MAX .. " digits."
  end
end

-- A user's name without surrounding spaces, or nil when it is not one.
function M.name(value)
  local name = type(value) == "string" and value:match("^%s*(.-)%s*$")
  local shown = name and name ~= "" and #name <= M.NAME_MAX
  -- Users shows a name only if it passes the safe-text rule, so a name it
  -- would hide is refused here.
  return shown and endpointState.safeText(name) == name and name or nil
end

return M
