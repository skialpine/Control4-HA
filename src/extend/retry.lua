-- One retry schedule per connection. The transport decides which failures are transient.
require("drivers-common-public.global.timer")

local Retry = {}
Retry.__index = Retry

function Retry.new(timerName, connect)
  return setmetatable({ name = timerName, connect = connect, delay = 1000 }, Retry)
end

function Retry:schedule()
  local delay = self.delay
  self.delay = math.min(2 * delay, 30000)
  SetTimer(self.name, delay, self.connect)
  return delay
end

function Retry:reset()
  CancelTimer(self.name)
  self.delay = 1000
end

return Retry
