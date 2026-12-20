-- Passive, bounded local timing. No timers, payloads, IDs, network calls or
-- per-sample logs. Timing results never decide whether control is permitted.
local Metrics = {}
Metrics.__index = Metrics
local WINDOW = 64
local OUTCOMES = {
  ok = true,
  accepted = true,
  rejected = true,
  timeout = true,
  disconnected = true,
  retired = true,
  failed = true,
  unavailable = true,
}
local LOG_MODES = { Off = true, Print = true, Log = true, ["Print and Log"] = true }
local function context()
  local properties = Properties or {}
  local mode, level = properties["Log Mode"], properties["Log Level"]
  mode = LOG_MODES[mode] and mode or "Unknown"
  level = type(level) == "string" and level:match("^([0-6]) %- ") or "Unknown"
  return mode .. "/" .. level
end
local function finite(value)
  return type(value) == "number" and value == value and value >= 0 and value < math.huge
end
local function new(operations, options)
  options = options or {}
  local clock, name = options.clock, options.clock_name
  if not clock then
    if C4 and type(C4.GetTickCount) == "function" then
      clock = function()
        return C4:GetTickCount()
      end
      name = "C4:GetTickCount"
    else
      clock = function()
        return C4:GetTime()
      end
      name = "C4:GetTime (wall clock)"
    end
  end
  return setmetatable({
    operations = operations,
    clock = clock,
    clockName = name or "injected clock",
    enabled = false,
    generation = 0,
    records = {},
    invalid = 0,
  }, Metrics)
end
function Metrics:setEnabled(value)
  self.enabled = value == true
end
function Metrics:reset()
  self.generation = self.generation + 1
  self.records, self.invalid = {}, 0
end
function Metrics:start(operation, parent)
  if
    not self.enabled
    or not self.operations[operation]
    or parent and (parent.owner ~= self or parent.generation ~= self.generation)
  then
    return nil
  end
  local ok, stamp = pcall(self.clock)
  if not ok or not finite(stamp) then
    self.invalid = self.invalid + 1
    return nil
  end
  return { owner = self, generation = self.generation, operation = operation, stamp = stamp, context = context() }
end
function Metrics:finish(span, outcome)
  if not span or span.owner ~= self or span.done or span.generation ~= self.generation then
    return
  end
  span.done = true
  local ok, stamp = pcall(self.clock)
  local elapsed = ok and finite(stamp) and stamp - span.stamp
  if not elapsed or elapsed < 0 then
    self.invalid = self.invalid + 1
    return
  end
  local record = self.records[span.operation]
  if not record then
    record = {
      count = 0,
      total = 0,
      min = elapsed,
      max = elapsed,
      window = {},
      outcomes = {},
      logging = {},
      context_changed = 0,
    }
    self.records[span.operation] = record
  end
  record.count, record.total = record.count + 1, record.total + elapsed
  record.min, record.max = math.min(record.min, elapsed), math.max(record.max, elapsed)
  record.window[(record.count - 1) % WINDOW + 1] = elapsed
  outcome = OUTCOMES[outcome] and outcome or "failed"
  record.outcomes[outcome] = (record.outcomes[outcome] or 0) + 1
  record.logging[span.context] = (record.logging[span.context] or 0) + 1
  if span.context ~= context() then
    record.context_changed = record.context_changed + 1
  end
end
function Metrics:report()
  local report = {
    version = 1,
    enabled = self.enabled,
    clock = self.clockName,
    boundary = "local processing/round-trip intervals; not physical response",
    window_limit = WINDOW,
    excluded_clock_samples = self.invalid,
    logging_at_export = context(),
    operations = {},
  }
  for operation, record in pairs(self.records) do
    local sorted = {}
    for i, value in ipairs(record.window) do
      sorted[i] = value
    end
    table.sort(sorted)
    local contexts, outcomes, contextCount = {}, {}, 0
    for name, count in pairs(record.logging) do
      contexts[name] = count
      contextCount = contextCount + 1
    end
    for name, count in pairs(record.outcomes) do
      outcomes[name] = count
    end
    report.operations[operation] = {
      count = record.count,
      min_ms = record.min,
      max_ms = record.max,
      mean_ms = record.total / record.count,
      window_count = #sorted,
      p50_ms = sorted[math.ceil(#sorted * 0.5)],
      p95_ms = sorted[math.ceil(#sorted * 0.95)],
      outcomes = outcomes,
      logging = contexts,
      mixed_logging = contextCount > 1 or record.context_changed > 0,
      logging_changed_during_operation = record.context_changed,
    }
  end
  return report
end
-- Integrations register fixed operation names. Never use device labels as keys.
return function(operations)
  local function create(options)
    return new(operations, options)
  end
  return { new = create, shared = create() }
end
