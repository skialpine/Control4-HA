require("c4_shim")
require("lib.utils")
local subscription = require("extend.subscription")
local received = {}
local function emit(value)
  received[#received + 1] = value
end
local keys = { [1] = false, [2] = true }
local stop = subscription.subscribe(41, keys, emit)
OnDeviceEvent(41, 1)
OnDeviceEvent(41, 1)
OnDeviceEvent(41, 2)
OnDeviceEvent(42, 2)
stop()
OnDeviceEvent(41, 2)
assert(#received == 3 and received[1] == false and received[2] == false and received[3] == true)
