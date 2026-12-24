-- Runs a confirmed list of devices in the driver, so it goes on when Composer selects a new device
-- and closes the setup page. The page only starts it and reads its state (batch.js).
require("drivers-common-public.global.timer")
local log = require("lib.logging")

local Batch = {}
Batch.__index = Batch
local TIMER, PAUSE, SECONDS = "Extend.Batch", 50, 10

function Batch.new()
  return setmetatable({}, Batch)
end

-- options:
--   kind      what the page calls this list, such as "add"
--   items     { { id, name, label?, ... } }. The state repeats their id and label, or name.
--   steps     functions(item, done), or { run = function, seconds = how long one item usually takes }.
--             Each runs for every item before the next one starts, so a list creates all devices before
--             it changes anything. done(problem, result, stop): an item with a problem is left out of
--             the later steps and the others go on, unless `stop` is true. `result` is a table that
--             the state shows with the item.
--   active    returns false once the list can't go on, such as after a lost connection
--   lost      the problem to show then
--   changed   gets the state after every item, to push to the page. A page that only asks can fall far
--             behind, since a busy Director delays the answers.
--   finished  runs once when the list ends, if any item got through a step. Refresh the navigators here,
--             as lib.companions does. A refresh for every device keeps Director too busy for Composer.
--   pause     ms between items, 0 for none
-- Returns false when a list is still running.
function Batch:start(options)
  if self:running() then
    return false
  end
  local rows = {}
  for index, item in ipairs(options.items) do
    rows[index] = { id = item.id, name = item.label or item.name }
  end
  local run = { options = options, rows = rows, step = 1, index = 1, running = #rows > 0 }
  run.answers, run.since = 0, os.time()
  self.run = run
  if run.running then
    self:_next(run)
  end
  return true
end

function Batch:_changed(run)
  if self.run == run and run.options.changed then
    run.options.changed(self:state())
  end
end

function Batch:_stop(run, problem)
  run.running, run.problem = false, problem
  local row = problem and run.rows[run.index]
  if row then
    row.problem = row.problem or problem
  end
  if self.run == run then
    CancelTimer(TIMER)
  end
  self:_changed(run)
  for _, item in ipairs(run.rows) do
    if item.steps and run.options.finished then
      return run.options.finished()
    end
  end
end

-- Goes to the next item without a problem, then to the next step. Returns false at the end.
local function advance(run)
  repeat
    run.index = run.index + 1
    if run.index > #run.rows then
      if run.step == #run.options.steps then
        run.index = #run.rows
        return false
      end
      run.step, run.index = run.step + 1, 1
      run.answers, run.since = 0, os.time()
    end
  until not run.rows[run.index].problem
  return true
end

function Batch:_run(run)
  if self.run ~= run or not self:running() then
    return
  end
  local item, answered = run.options.items[run.index], false
  local function done(problem, result, stop)
    if answered or self.run ~= run or not self:running() then
      return
    end
    answered = true
    local row = run.rows[run.index]
    row.result = result or row.result
    run.answers = run.answers + 1
    if problem then
      log:warn("Setup of %s: %s", tostring(row.name), tostring(problem))
      row.problem = problem
      if stop then
        return self:_stop(run, problem)
      end
    else
      row.steps = run.step
    end
    if not advance(run) then
      return self:_stop(run)
    end
    self:_changed(run)
    self:_next(run)
  end
  local step = run.options.steps[run.step]
  local ok, reason = pcall(type(step) == "table" and step.run or step, item, done)
  if not ok then
    log:error("Setup of %s stopped: %s", tostring(item.name), tostring(reason))
    done("Setup stopped unexpectedly. Refresh and check this device.")
  end
end

-- A pause between items lets the driver answer the page.
function Batch:_next(run)
  local pause = run.options.pause or PAUSE
  if pause == 0 then
    return self:_run(run)
  end
  SetTimer(TIMER, pause, function()
    self:_run(run)
  end)
end

function Batch:running()
  local run = self.run
  if run and run.running and run.options.active and not run.options.active() then
    self:_stop(run, run.options.lost or "The connection was interrupted. Refresh and check this device.")
  end
  return run ~= nil and run.running
end

local function seconds(step)
  return type(step) == "table" and step.seconds or SECONDS
end

--- How long a list of `count` devices usually takes, for the page to show before it starts.
function Batch.estimate(steps, count)
  local total = 0
  for _, step in ipairs(steps) do
    total = total + seconds(step) * count
  end
  return total
end

-- The seconds left. The current step goes by its own pace once two items show it.
local function left(run)
  local current, waiting, going = 0, 0, 0
  for index, row in ipairs(run.rows) do
    if not row.problem then
      going = going + 1
      if index >= run.index then
        waiting = waiting + 1
      end
    end
  end
  local steps = run.options.steps
  current = run.answers > 1 and (os.time() - run.since) / run.answers or seconds(steps[run.step])
  local total = current * waiting
  for step = run.step + 1, #steps do
    total = total + seconds(steps[step]) * going
  end
  return math.ceil(total)
end

-- What the page shows, or nil without a list. A finished list stays until it is dismissed, since the
-- page may be closed when it ends. `done` counts the items that finished every step, and `problem` is
-- set only when the list stopped early.
function Batch:state()
  local running, run = self:running(), self.run
  if not run then
    return nil
  end
  local finished, failed = 0, 0
  for _, row in ipairs(run.rows) do
    if row.problem then
      failed = failed + 1
    elseif row.steps == #run.options.steps then
      finished = finished + 1
    end
  end
  return {
    kind = run.options.kind,
    running = running,
    step = run.step,
    steps = #run.options.steps,
    index = run.index,
    total = #run.rows,
    done = finished,
    failed = failed,
    left = running and left(run) or nil,
    problem = run.problem,
    items = run.rows,
  }
end

function Batch:dismiss()
  if self:running() then
    return false
  end
  self.run = nil
  return true
end

return Batch
