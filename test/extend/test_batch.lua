require("c4_shim")
local log = require("lib.logging")
local Batch = require("extend.batch")
log.error = function() end

local active, calls, waiting = true, {}, nil
local function step(name)
  return function(item, done)
    calls[#calls + 1] = name .. item.id
    waiting = done
  end
end
local function options(steps)
  return {
    kind = "replace",
    items = { { id = "a", name = "A", room = 1 }, { id = "b", name = "B", room = 2 } },
    steps = steps or { step("add "), step("move ") },
    active = function()
      return active
    end,
    lost = "Lost.",
  }
end
local function finish(...)
  ShimFireTimers("Extend.Batch")
  local done = assert(waiting)
  waiting = nil
  done(...)
  return done
end

local batch = Batch.new()
assert(batch:state() == nil and not batch:running())
assert(batch:start(options()) and #calls == 0, "the page gets its answer first")
assert(not batch:start(options()) and not batch:dismiss())

-- Every device is created before anything moves.
finish(nil, { added = true })
local state = batch:state()
assert(state.running and state.step == 1 and state.index == 2 and state.total == 2 and state.done == 0)
assert(state.items[1].result.added and state.items[1].room == nil)
local late = finish()
-- A second answer for the same item counts once.
late()
assert(batch:state().step == 2 and batch:state().index == 1)
finish()
assert(batch:state().done == 1)
finish()
state = batch:state()
assert(table.concat(calls, ",") == "add a,add b,move a,move b")
assert(not state.running and state.done == 2 and not state.problem)
-- The result waits for the page.
assert(batch:state().kind == "replace" and batch:dismiss() and batch:state() == nil)

-- A device with a problem is left out of the next step. The others go on.
calls = {}
batch:start(options())
finish("No room.")
state = batch:state()
assert(state.running and state.failed == 1 and state.items[1].problem == "No room." and not state.problem)
finish()
assert(batch:state().step == 2 and batch:state().index == 2)
finish()
state = batch:state()
assert(table.concat(calls, ",") == "add a,add b,move b")
assert(not state.running and state.done == 1 and state.failed == 1 and not state.problem and not state.left)
-- With a problem on the last one too, nothing is left to move.
batch:start(options())
finish("No.")
finish("No.")
assert(not batch:running() and batch:state().failed == 2 and batch:state().step == 2)

-- A problem that makes it unsafe to go on stops the list.
calls = {}
batch:start(options())
finish("Check them.", nil, true)
state = batch:state()
assert(not state.running and state.problem == "Check them." and state.items[1].problem == "Check them.")
assert(state.done == 0 and not state.items[2].problem)
ShimFireTimers("Extend.Batch")
assert(#calls == 1)

-- An error counts as a problem. A lost connection stops the list, and its late answer changes nothing.
batch:start(options({
  function()
    error("broken")
  end,
}))
ShimFireTimers("Extend.Batch")
assert(batch:state().items[1].problem:find("unexpectedly") and batch:running())
ShimFireTimers("Extend.Batch")
assert(not batch:running() and batch:state().failed == 2)
batch:start(options())
ShimFireTimers("Extend.Batch")
active = false
assert(batch:state().problem == "Lost." and not batch:running())
active = true
waiting()
assert(not batch:state().running and batch:state().step == 1 and batch:state().index == 1)

-- It stops in the pause between two devices too.
calls = {}
batch:start(options())
finish()
active = false
ShimFireTimers("Extend.Batch")
assert(table.concat(calls, ",") == "add a" and batch:state().problem == "Lost.")
active = true

-- An answer from a list that was dismissed doesn't touch the next one.
batch:start(options())
ShimFireTimers("Extend.Batch")
local old = waiting
active = false
assert(not batch:running())
active = true
assert(batch:dismiss() and batch:start(options()))
old("Late.")
assert(batch:state().index == 1 and batch:state().failed == 0)
finish()
assert(batch:state().index == 2 and batch:state().items[1].problem == nil)
active = false
assert(not batch:running())
active = true

-- The time left starts from what a step usually takes and then follows this list's own pace.
local steps = { { run = step("add "), seconds = 15 }, { run = step("move "), seconds = 5 } }
assert(Batch.estimate(steps, 26) == 520 and Batch.estimate({ step("add ") }, 2) == 20)
local clock, now = os.time, 1000
os.time = function()
  return now
end
local timed = options(steps)
timed.items[3], timed.items[4] = { id = "c", name = "C" }, { id = "d", name = "D" }
batch:start(timed)
assert(batch:state().left == 4 * 20)
now = 1008
finish()
assert(batch:state().left == 3 * 15 + 4 * 5)
now = 1016
finish("No room.")
assert(batch:state().left == 2 * 8 + 3 * 5)
finish()
finish()
assert(batch:state().step == 2 and batch:state().left == 3 * 5)
os.time = clock
active = false
assert(not batch:running())
active = true

-- Without a pause, a caller whose steps answer at once is done when start returns.
calls = {}
local direct = options({
  function(item, done)
    calls[#calls + 1] = item.id
    done()
  end,
})
direct.pause = 0
batch:start(direct)
assert(table.concat(calls) == "ab" and not batch:running() and batch:state().done == 2)

-- The end is announced once, and only when something was done.
local ended = 0
local announced = options()
announced.finished = function()
  ended = ended + 1
end
batch:start(announced)
finish("No.")
finish()
assert(ended == 0)
finish()
assert(not batch:running() and ended == 1)
batch:start(announced)
finish("No.")
finish("No.")
assert(not batch:running() and ended == 1)

-- The page is sent the state after every item, and the last one before the end is announced.
local pushed = {}
local watched = options()
watched.changed = function(value)
  pushed[#pushed + 1] = value.step .. value.index .. tostring(value.running)
end
watched.finished = function()
  pushed[#pushed + 1] = "end"
end
batch:start(watched)
for _ = 1, 4 do
  finish()
end
assert(table.concat(pushed, ",") == "12true,21true,22true,22false,end")

-- A list that stops partway keeps what it did and is announced too.
pushed = {}
batch:start(watched)
finish()
finish("Check.", { added = 2 }, true)
assert(table.concat(pushed, ",") == "12true,12false,end", table.concat(pushed, ","))
assert(batch:state().problem == "Check." and batch:state().items[2].result.added == 2)

-- An empty list ends at once.
local empty = options()
empty.items = {}
assert(batch:start(empty) and not batch:running() and batch:state().total == 0)
