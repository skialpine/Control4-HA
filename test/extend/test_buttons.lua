local Button = require("extend.buttons")
local events = {}
local button = Button.new(450, 600, function(kind, count)
  events[#events + 1] = kind .. (count or "")
end)

local function tap(now)
  button:edge(now, true)
  return button:edge(now, false)
end

-- A short press and release can arrive in the same tick.
assert(tap(0) == 450)
button:advance(450)
tap(3074)
assert(tap(3442) == 3892)
assert(table.concat(events) == "press1")
button:advance(3892)
assert(table.concat(events) == "press1press2")

-- The last gap matters even when the total exceeds the window.
tap(4000)
tap(4327)
assert(tap(4717) == nil)
assert(events[3] == "press3")
assert(button:edge(5000, true) == 5600)
button:advance(5600)
button:edge(6200, false)
assert(events[4] == "hold_start" and events[5] == "release")
tap(7000)
button:reset()
button:advance(8000)
assert(#events == 5)

-- A native triple arrived after the raw classifier would have emitted singles.
button:classified(3)
assert(#events == 5)
local native = Button.new("native", 600, button.emit)
for _, now in ipairs({ 0, 1714, 2217 }) do
  native:edge(now, true)
  assert(native:edge(now, false) == nil)
end
native:advance(3884)
assert(#events == 5)
native:classified(3)
assert(events[6] == "press3")
native:edge(4000, true)
native:advance(4600)
native:edge(5000, false)
assert(events[7] == "hold_start" and events[8] == "release" and #events == 8)

-- A 470 ms gap still produced one native double tap.
native:reset()
local function pair(now)
  native:edge(now, true)
  native:edge(now, false)
end
pair(0)
native:advance(1667)
native:classified(1)
pair(6310)
pair(6780)
native:advance(8460)
native:classified(2)
assert(events[9] == "press1" and events[10] == "press2" and #events == 10)

-- A wireless keypad can lose a release or deliver an edge twice.
local seen = {}
local lossy = Button.new("native", 290, function(kind)
  seen[#seen + 1] = kind
end, true)
lossy:edge(0, true)
lossy:edge(4, true)
lossy:edge(100, false)
lossy:edge(104, false)
assert(table.concat(seen, " ") == "down up", "a repeated edge counts once")
seen = {}
lossy:edge(1000, true)
assert(lossy:edge(3000, true) == 3290, "the new press times its own hold")
lossy:edge(3100, false)
assert(table.concat(seen, " ") == "down hold_start up release down up", "a press after a lost release counts")
