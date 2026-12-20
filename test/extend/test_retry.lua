require("c4_shim")
local Retry = require("extend.retry")
local attempts = 0
local retry = Retry.new("ExampleRetry", function()
  attempts = attempts + 1
end)

-- A listener may start after the client has exhausted its first connection window.
for i, delay in ipairs({ 1000, 2000, 4000, 8000, 16000, 30000, 30000 }) do
  assert(retry:schedule() == delay)
  assert(attempts == i - 1)
  ShimFireTimers("ExampleRetry")
  assert(attempts == i)
end
retry:schedule()
retry:reset()
ShimFireTimers("ExampleRetry")
assert(attempts == 7)
assert(retry:schedule() == 1000)
ShimFireTimers("ExampleRetry")
assert(attempts == 8)
