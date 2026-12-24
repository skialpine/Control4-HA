-- Which Composer Programming still has to move from replaced devices to their replacements. A
-- driver can read all Programming but can't change it, so an installer moves each script.
-- `replaced` maps each original's ID, or its proxy's, to the ID that replaces it, or to true
-- before there is one.
local Programming = {}
local LIMIT, DEPTH = 25000, 64

local function whole(value)
  local n = tonumber(value)
  return n and n >= 0 and n == math.floor(n) and n or nil
end

function Programming.snapshot()
  local ok, programs = pcall(C4.GetAllCodeItems, C4)
  return ok and type(programs) == "table" and programs or nil
end

-- A script's fingerprint survives copying it in Composer. Item IDs, creators and display text are
-- left out, and an original and its replacement count as the same device.
local function fingerprint(code, roles, originals)
  local remaining, uses = LIMIT, false
  local function text(value)
    value = tostring(value == nil and "" or value)
    return #value .. ":" .. value
  end
  local function normal(node, depth)
    remaining = remaining - 1
    assert(remaining >= 0 and depth <= DEPTH and type(node) == "table", "unsupported program")
    local slots, target = {}, whole(node.device)
    assert(node.subitems == nil or type(node.subitems) == "table", "unsupported program")
    for slot in pairs(node.subitems or {}) do
      slots[#slots + 1] = assert(whole(slot), "unsupported program") and slot
    end
    -- The first level is the event itself, which names its own device.
    uses = uses or depth > 0 and originals[target] == true
    table.sort(slots, function(a, b)
      return tonumber(a) < tonumber(b)
    end)
    local parts = {
      text(node.type),
      text(roles[target] or node.device),
      text(type(node.cmdcond) == "table" and node.cmdcond.xml),
      text(node.enabled ~= false),
    }
    for _, slot in ipairs(slots) do
      parts[#parts + 1] = normal(node.subitems[slot], depth + 1)
    end
    return "(" .. table.concat(parts, "|") .. ")"
  end
  local script = normal(code, 0)
  return C4:Hash("SHA256", script), uses
end

local function involves(node, roles, depth)
  if type(node) ~= "table" or depth > DEPTH then
    return false
  end
  if depth > 0 and roles[whole(node.device)] then
    return true
  end
  for _, child in pairs(type(node.subitems) == "table" and node.subitems or {}) do
    if involves(child, roles, depth + 1) then
      return true
    end
  end
  return false
end

-- Every event with a script that belongs to a listed device or acts on one, keyed by device and
-- event. Returns nil when any of it can't be read, which is never the same as having none.
function Programming.read(replaced, programs)
  programs = programs or Programming.snapshot()
  if type(programs) ~= "table" or type(programs.event_mgr) ~= "table" then
    return nil
  end
  local roles, originals = {}, {}
  for original, replacement in pairs(replaced) do
    roles[original], originals[original] = "replaced " .. original, true
    if type(replacement) == "number" then
      roles[replacement] = roles[original]
    end
  end
  local ok, found = pcall(function()
    local rows = {}
    for _, entry in pairs(programs.event_mgr) do
      local device, event = assert(whole(entry.deviceid)), assert(whole(entry.eventid))
      local code = assert(entry.codeitem)
      local filled = type(code.subitems) == "table" and next(code.subitems) ~= nil
      if filled and (roles[device] or involves(code, roles, 0)) then
        local script, uses = fingerprint(code, roles, originals)
        rows[device .. ":" .. event] = { device = device, event = event, script = script, uses = uses }
      end
    end
    return rows
  end)
  return ok and found or nil
end

-- What is left to do, compared with the scripts read before anything moved, or with an original's
-- own scripts as they are now. `eventFor` gives the
-- replacement's event for an original's, when their numbers differ. Each row has `todo`:
--   "copy"    the original's event script isn't on the replacement yet
--   "action"  a script still acts on an original
--   "changed" the script is there but differs from the saved one
--   "event"   the replacement has no matching event
-- An original's own script needs no removal: it goes with the device.
function Programming.remaining(saved, current, replaced, eventFor)
  local rows, expected = {}, {}
  for key, row in pairs(saved) do
    expected[key] = row
  end
  -- A script added or edited on an original since then would be lost with the device.
  for key, row in pairs(current) do
    if replaced[row.device] then
      expected[key] = row
    end
  end
  for _, row in pairs(expected) do
    local replacement, device, event = replaced[row.device], row.device, row.event
    if replacement then
      device = type(replacement) == "number" and replacement or nil
      if eventFor then
        event = eventFor(row.device, row.event)
      end
    end
    local found = device and event and current[device .. ":" .. event]
    local todo
    if not event then
      todo = "event"
    elseif not found then
      todo = replacement and "copy" or "changed"
    elseif found.uses then
      todo = "action"
    elseif found.script ~= row.script then
      todo = "changed"
    end
    if todo then
      rows[#rows + 1] = { todo = todo, device = row.device, event = row.event, target = device, targetEvent = event }
    end
  end
  -- A script added since the first read can also act on an original.
  for key, row in pairs(current) do
    if row.uses and not saved[key] and not replaced[row.device] then
      local known = false
      for _, listed in ipairs(rows) do
        known = known or listed.target == row.device and listed.targetEvent == row.event
      end
      if not known then
        rows[#rows + 1] =
          { todo = "action", device = row.device, event = row.event, target = row.device, targetEvent = row.event }
      end
    end
  end
  table.sort(rows, function(a, b)
    return a.device == b.device and a.event < b.event or a.device < b.device
  end)
  return rows
end

return Programming
