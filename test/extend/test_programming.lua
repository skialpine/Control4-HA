require("c4_shim")
local Programming = require("extend.programming")
-- 11 replaces 10, and 21 replaces 20. 50 is a scene agent and 60 another device.
local function act(device, xml, children, enabled)
  return { type = 1, device = device, cmdcond = { xml = xml }, subitems = children, enabled = enabled }
end
local function on(device, event, ...)
  return { deviceid = device, eventid = event, codeitem = { type = 0, device = device, subitems = { ... } } }
end
local function read(replaced, ...)
  return Programming.read(replaced, { event_mgr = { ... } })
end
local function list(rows)
  local parts = {}
  for _, row in ipairs(rows) do
    parts[#parts + 1] = ("%s %d:%d"):format(row.todo, row.device, row.event)
  end
  return table.concat(parts, ", ")
end
local function count(rows)
  local n = 0
  for _ in pairs(rows) do
    n = n + 1
  end
  return n
end

local scene, nested = act(50, "<scene 4>"), act(60, "<if>", { act(20, "<on>") })
local unrelated = on(60, 9, act(60, "<other>"))
local original = { on(10, 5004, scene), on(60, 1, nested), on(10, 7), unrelated }
local before = assert(read({ [10] = true, [20] = true }, unpack(original)))
-- An empty event and an unrelated script are left out. A nested action counts.
assert(count(before) == 2 and before["10:5004"] and not before["10:5004"].uses and before["60:1"].uses)

local both = { [10] = 11, [20] = 21 }
local function remaining(eventFor, ...)
  return list(Programming.remaining(before, assert(read(both, ...)), both, eventFor))
end
assert(remaining(nil, unpack(original)) == "copy 10:5004, action 60:1")
-- The original's own script can stay. Copying it is enough.
local copied, moved = on(11, 5004, scene), on(60, 1, act(60, "<if>", { act(21, "<on>") }))
assert(remaining(nil, on(10, 5004, scene), copied, moved, unrelated) == "")
assert(remaining(nil, copied, on(60, 1, act(60, "<if>", { act(60, "<on>") }))) == "changed 60:1")
assert(remaining(nil, on(11, 5004, act(50, "<scene 5>")), moved) == "changed 10:5004")
assert(remaining(nil, on(11, 5004, act(50, "<scene 4>", nil, false)), moved) == "changed 10:5004")
assert(remaining(nil, copied) == "changed 60:1")
-- A script written meanwhile that acts on an original is found too, once.
assert(remaining(nil, copied, moved, on(60, 2, act(10, "<off>"))) == "action 60:2")

-- So is one added or edited on an original, which would be lost with the device.
assert(remaining(nil, copied, moved, on(20, 3, scene)) == "copy 20:3")
assert(remaining(nil, copied, moved, on(20, 3, scene), on(21, 3, scene)) == "")
assert(remaining(nil, on(10, 5004, act(50, "<scene 6>")), copied, moved) == "changed 10:5004")

-- A replacement can number its events differently, or have no match.
local function renumber(device, event)
  return device == 10 and event == 5004 and 101 or nil
end
assert(remaining(renumber, on(11, 101, scene), moved) == "")
assert(remaining(renumber, copied, moved) == "copy 10:5004")
assert(remaining(function() end, copied, moved) == "event 10:5004")

-- One original's script can act on another. The copy must act on its replacement.
before = assert(read({ [10] = true, [20] = true }, on(10, 1, act(20, "<on>"))))
assert(remaining(nil, on(10, 1, act(20, "<on>"))) == "copy 10:1")
assert(remaining(nil, on(11, 1, act(20, "<on>"))) == "action 10:1")
assert(remaining(nil, on(11, 1, act(21, "<on>"))) == "")

-- Unreadable Programming is never reported as none.
assert(not Programming.read({}, {}) and not read({}, { deviceid = 1, eventid = 1 }))
local loop = act(10, "")
loop.subitems = { loop }
assert(not read({ [10] = true }, on(60, 1, loop)))
function C4:GetAllCodeItems()
  error("busy")
end
assert(not Programming.read({ [10] = true }))
