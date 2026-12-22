-- After a controller restart a wireless device's state is unknown until it has reported.
require("c4_shim")
require("lib.utils")
local clock = require("c4_fixtures").virtualClock()
local Settle = require("extend.settle")
local status, ended = "offline", 0
function C4:GetNetworkBindingsByDevice(device)
  assert(device == 10)
  return { networkbindings = status and { { deviceid = 10, status = status } } or {} }
end
local function wait(reason)
  ended = 0
  Settle.start(reason)
  Settle.wait(10, 11, function()
    ended = ended + 1
  end)
end
local function expect(ready, count)
  assert(Settle.ready(11) == ready and ended == count, tostring(Settle.ready(11)) .. " " .. ended)
end

-- Offline for as long as it takes, then online without a break.
wait("DIT_STARTUP")
clock.run(300000)
expect(false, 0)
status = "online"
clock.run(20000)
status = "offline"
clock.run(4000)
status = "online"
clock.run(28000)
expect(false, 0)
clock.run(6000)
expect(true, 1)
clock.run(60000)
expect(true, 1)

-- The device's own report ends the wait at once.
wait("DIT_STARTUP")
Settle.reported(11)
clock.run(60000)
expect(true, 0)

-- A cancelled wait never ends by itself.
wait("DIT_STARTUP")
Settle.cancel(11)
clock.run(60000)
expect(false, 0)

-- Only a restart needs a wait. A device with no address just takes the quiet time.
wait("DIT_UPDATING")
clock.run(60000)
expect(true, 0)
status = nil
wait("DIT_STARTUP")
clock.run(34000)
expect(true, 1)
assert(#clock.errors == 0)
clock.restore()
