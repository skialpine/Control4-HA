local Relay = require("extend.relay")
local calls, feedback = {}, {}
local function send(action, time)
  calls[#calls + 1] = { action, time }
  return true
end
C4 = {}
function C4:SendToProxy(binding, name, _, kind)
  assert(binding == 11 and kind == "NOTIFY")
  feedback[#feedback + 1] = name
end
local run = Relay.handler({ OPEN = "off", CLOSE = "on", TOGGLE = "toggle" }, send)
assert(run(11, "CLOSE") and run(11, "OPEN") and run(11, "TOGGLE"))
assert(not run(11, "TRIGGER") and not run(11, "PULSE"))
assert(calls[1][1] == "on" and calls[2][1] == "off" and calls[3][1] == "toggle")
assert(#feedback == 0 and not Relay.notify(11, nil, true))
local timed = Relay.handler({ TRIGGER = "pulse" }, send)
assert(timed(11, "TRIGGER", { TIME = 500 }) and calls[4][2] == 500)
RFP, OBC = {}, {}
function C4:GetDeviceID()
  return 1
end
function C4:GetBoundConsumerDevices()
  return { [2] = "Sample" }
end
local adapter = {}
function adapter:handle(handlers, key, fn)
  handlers[key] = fn
end
Relay.momentary(adapter, 11, "start", send)
assert(feedback[1] == "STATE_OPENED")
OBC[11](11, nil, false)
OBC[11](11, nil, true)
assert(#feedback == 2 and feedback[2] == "STATE_OPENED")
assert(RFP[11](11, "PULSE") and not RFP[11](11, "OPEN"))
assert(#calls == 5 and calls[5][1] == "start" and #feedback == 2)
