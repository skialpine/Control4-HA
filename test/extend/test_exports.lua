local Exports = require("extend.exports")
local starts, stops, live, state = 0, 0, nil, 37
local function watch(emit)
  starts, live = starts + 1, emit
  return function()
    stops = stops + 1
  end, function()
    return state
  end
end

local applied
local function apply(current, value)
  assert(current == state)
  applied = value
  return true
end
local catalog = Exports.new({
  lamp = { name = "Lamp", origin = "local", watch = watch, command = apply },
  hidden = { name = "Private", origin = "local", watch = watch },
  mirror = { name = "Imported", origin = "remote", watch = watch },
  unknown = { name = "Unknown", watch = watch },
})
local grants = { lamp = true, mirror = true, unknown = true, hidden = false }
local first = catalog:open(grants, grants)
assert(not first.command("lamp", 21) and not applied)
local second = catalog:open({ lamp = true })
local function recorder()
  local log = {}
  return log, function(kind, value)
    log[#log + 1] = kind .. " " .. value
  end
end
local a, recordA = recorder()
local b, recordB = recorder()
local list = first.list()
assert(list.lamp == "Lamp")
for _, key in ipairs({ "mirror", "hidden", "unknown", "missing" }) do
  assert(not list[key] and not first.subscribe(key, recordA))
end
assert(starts == 0)
local stop = assert(first.subscribe("lamp", recordA))
assert(not first.subscribe("lamp", recordA))
live("event", "tap")
assert(first.command("lamp", 21) and applied == 21 and state == 37)
state = nil
assert(not first.command("lamp", 22))
state = 65
assert(second.subscribe("lamp", recordB))
assert(starts == 1 and a[1] == "snapshot 37" and b[1] == "snapshot 65")
assert(not second.command("lamp", 23))
first.close()
assert(not first.command("lamp", 24) and applied == 21)
assert(stops == 0 and not next(first.list()) and not first.subscribe("lamp", recordA))
live("event", "tap")
live("event", "tap")
assert(#a == 2 and a[2] == "event tap")
assert(b[2] == "denied 65" and b[3] == "event tap" and b[4] == "event tap")
second.close()
stop()
live("event", "tap")
assert(stops == 1 and #a == 2 and #b == 4)

-- An indicator needs a grant and a subscription, but no current state.
local lit
local pads = Exports.new({
  pad = {
    name = "Pad",
    origin = "local",
    watch = function()
      return function() end, function() end
    end,
    indicate = function(button, value)
      lit = button .. value
      return button == 1
    end,
  },
})
local viewer, owner = pads:open({ pad = true }), pads:open({ pad = true }, { pad = true })
viewer.subscribe("pad", function() end)
assert(not owner.indicate("pad", 1, "on") and not viewer.indicate("pad", 1, "on") and not lit)
owner.subscribe("pad", function() end)
assert(owner.indicate("pad", 1, "on") and lit == "1on")
assert(not owner.indicate("pad", 9, "on") and not owner.indicate("lamp", 1, "on"))
owner.close()
assert(not owner.indicate("pad", 1, "off") and lit == "9on")
