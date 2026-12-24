-- Pure checks of a migration's saved programming: whether it can move, and
-- whether it moved unchanged. Nothing here writes to the project.
local assess = require("ha.migration-assessment")
local codec = require("ha.codec")
local relays = require("ha.migration-relays")
local shared = require("ha.upgrade-shared")
local hasProgrammingWork = shared.hasProgrammingWork
local traceLegacy = shared.traceLegacy
local M = {}

function M.approvedActions(reference)
  local names, total = codec.object({}), 0
  for position, command in pairs(reference.positions or {}) do
    local action = ({ ["Turn On"] = "TurnOn", ["Turn Off"] = "TurnOff" })[command] or command
    names[position], total = action, total + 1
  end
  return total == reference.actionCount and codec.encode(names) or nil
end

local function targetKey(target)
  if target.name then
    return "name:" .. target.name
  end
  return (target.onProxy and "proxy:" .. tostring(target.onProxy) .. ":" or "driver:") .. target.event
end

-- Why the saved programming cannot move with this migration, or nil. Each of
-- the original's events with programming needs its own equivalent event.
function M.programmingBlock(programs, source)
  if not programs.readable or programs.truncated then
    return "Quick Setup could not read all saved programming. Refresh the list to check again."
  end
  local targets = {}
  for _, reference in ipairs(programs.attached) do
    local item = assess.programReference(reference, source)
    local key = item.target and targetKey(item.target)
    if not key or targets[key] then
      return "Quick Setup cannot verify how to move the programming on "
        .. item.location
        .. " → "
        .. (item.event or "Event " .. item.eventId)
        .. ". The original stays in place."
        .. (key and "" or " Remove its actions in Composer, then refresh the list.")
    end
    targets[key] = true
  end
  for _, reference in ipairs(programs.incoming) do
    if not M.approvedActions(reference) then
      local item = assess.programReference(reference)
      return "Quick Setup cannot verify an action that targets this driver from "
        .. item.location
        .. " → "
        .. (item.event or "Event " .. item.eventId)
        .. ". The original stays in place."
    end
  end
end

-- The script each of the replacement's events must hold, by device and event,
-- or nil when an equivalent event is missing or shared.
function M.movedScripts(source, destination)
  local names, expected = nil, {}
  for _, reference in ipairs(source.programs.attached) do
    local target = assess.programReference(reference, source).target
    local device = target and (target.onProxy and relays.replacementProxy(destination, target.onProxy) or destination)
    local event = target and target.event
    if target and target.name then
      if not names then
        names = assess.replacementEvents(destination)
        if not names then
          traceLegacy("check rejected: the replacement did not report its events")
          return nil
        end
      end
      event = names[target.name]
    end
    local key = device and event and device .. ":" .. event
    if not key or expected[key] then
      return nil
    end
    expected[key] = reference.script
  end
  return expected
end

-- Whether every saved program moved unchanged: the original has none left, each
-- of its event scripts is on the equivalent replacement event, and each action
-- from elsewhere targets the replacement in the same position.
function M.additionalProgramming(source, original, destination)
  local expected = source.programs
  -- Each failure traces which comparison failed, without the scripts
  -- themselves, and returns what the installer should check.
  local check = " Check it in Composer Programming, then choose Check removal."
  local function differs(advice, what, ...)
    traceLegacy("programming differs: " .. what, ...)
    return false, advice
  end
  local function eventLabel(reference)
    local item = assess.programReference(reference)
    return item.location .. " → " .. (item.event or ("event " .. tostring(reference.event)))
  end
  if original and hasProgrammingWork(original.programs) then
    return differs(
      "Programming still uses the old driver. Move it to the new driver, then choose Check removal.",
      "the original still has programming"
    )
  end
  local blocked = M.programmingBlock(expected, source)
  if blocked then
    return differs(blocked, "the saved programming cannot move")
  end
  local current = assess.deviceProgramming(destination, source.family)
  if not current.readable or current.truncated then
    return differs(
      "Quick Setup could not read the new driver’s programming. Choose Check removal to try again.",
      "the replacement's programming could not be read"
    )
  elseif #current.attached ~= #expected.attached or #current.incoming ~= #expected.incoming then
    return differs(
      string.format(
        "The new driver has programming on %d of its events and %d actions from other devices; the old driver had %d and %d."
          .. check,
        #current.attached,
        #current.incoming,
        #expected.attached,
        #expected.incoming
      ),
      "%d event scripts and %d actions found, %d and %d saved",
      #current.attached,
      #current.incoming,
      #expected.attached,
      #expected.incoming
    )
  end
  local scripts = #expected.attached > 0 and M.movedScripts(source, destination) or {}
  if not scripts then
    return differs(
      "The new driver’s events do not match the old driver’s." .. check,
      "the replacement's events do not match the original's"
    )
  end
  for _, found in ipairs(current.attached) do
    local script = scripts[found.device .. ":" .. found.event]
    if not script then
      return differs(
        "Programming on " .. eventLabel(found) .. " was not on the old driver." .. check,
        "event %s has a script with no saved equivalent",
        found.event
      )
    elseif found.script ~= script then
      return differs(
        "Programming on " .. eventLabel(found) .. " changed after it moved." .. check,
        "event %s script changed (%d bytes, %d saved)",
        found.event,
        #found.script,
        #script
      )
    end
  end
  for i, reference in ipairs(expected.incoming) do
    local found = current.incoming[i]
    if found.device ~= reference.device or found.event ~= reference.event then
      return differs(
        "An action that uses the new driver now runs from "
          .. eventLabel(found)
          .. " instead of "
          .. eventLabel(reference)
          .. "."
          .. check,
        "action %d comes from a different event",
        i
      )
    elseif M.approvedActions(found) ~= M.approvedActions(reference) then
      return differs(
        "The action in " .. eventLabel(found) .. " that uses the new driver changed after it moved." .. check,
        "action %d commands changed",
        i
      )
    end
  end
  return true
end

return M
