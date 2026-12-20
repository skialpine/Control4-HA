require("c4_shim")
require("lib.utils")
local buttons = require("extend.button_events")
local now, events = 0, {}
function C4:GetTickCount()
  return now
end
local stop = buttons.subscribe(
  33,
  { a = { down = 8, up = 9 }, b = { down = 10, up = 11 } },
  350,
  600,
  function(key, kind, n)
    events[#events + 1] = key .. "/" .. kind .. (n or "")
  end
)
local function edge(time, code)
  now = time
  OnDeviceEvent(33, code)
end
edge(0, 8)
edge(40, 9)
edge(50, 10)
edge(140, 8)
edge(190, 9)
assert(#events == 0)
now = 540
ShimFireTimers("Extend.Button.33.a")
now = 650
ShimFireTimers("Extend.Button.33.b")
edge(700, 11)
assert(table.concat(events, ",") == "a/press2,b/hold_start,b/release")
edge(900, 8)
edge(950, 9)
stop()
now = 1400
ShimFireTimers("Extend.Button.33.a")
edge(1500, 10)
assert(#events == 3)

-- Native taps arrive independently of edges. Raw releases cannot also
-- start a count, and press duration still supplies hold and release.
events = {}
stop = buttons.subscribe(33, { a = { down = 8, up = 9, taps = { 21, 22, 23 } } }, "native", 600, function(_, kind, n)
  events[#events + 1] = kind .. (n or "")
end)
edge(2000, 8)
edge(2050, 9)
edge(2600, 22)
edge(3000, 8)
edge(3700, 9)
stop()
edge(3800, 23)
assert(table.concat(events, ",") == "press2,hold_start,release")

-- Buttons can expose each physical transition alongside the classified event.
for _, window in ipairs({ 350, "native" }) do
  events = {}
  stop = buttons.subscribe(33, { a = { down = 8, up = 9, taps = { 21, 22, 23 } } }, window, 600, function(key, kind, n)
    assert(key == "a")
    events[#events + 1] = kind .. (n or "")
  end, true)
  edge(4000, 8)
  edge(4000, 8)
  edge(4050, 9)
  edge(4100, 8)
  edge(4150, 9)
  edge(4150, 9)
  edge(4200, 22)
  now = 4500
  ShimFireTimers("Extend.Button.33.a")
  edge(5000, 8)
  edge(5700, 9)
  stop()
  edge(5800, 8)
  assert(table.concat(events, ",") == "down,up,down,up,press2,down,hold_start,up,release")
end
