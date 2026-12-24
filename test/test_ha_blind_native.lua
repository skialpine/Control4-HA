-- What HA Blinds tells Control4 while a cover travels, through the template's
-- blind library and its model of the proxy measured on a controller.
local T = require("testlib")
local fixtures = require("ha_fixtures")
local FakeProxy = require("blind_fake_proxy")
require("drivers-common-public.global.handlers")

function C4:UpdateProperty(name, value)
  Properties[name] = value
end

local PROXY = 792
local proxy, rig
function C4:GetProxyDevices()
  return PROXY
end
local deviceVariable = C4.GetDeviceVariable
function C4:GetDeviceVariable(id, variable)
  if id == PROXY then
    return proxy:variable(variable)
  end
  return deviceVariable(self, id, variable)
end

local clock = require("c4_fixtures").virtualClock()

local function start()
  Properties["Position control"], Properties["Control method"] = "Automatic", "Automatic"
  require("lib.persist"):reset({ "Blind Travel", "Blind No Stop", "Blind Type" })
  proxy = FakeProxy.new(101)
  rig = fixtures.adapter("ha.blinds-adapter", "cover.study_shade")
  rig.read = 0
end

-- What the proxy was told since the last call, in short.
local function told()
  local list = {}
  for index = rig.read + 1, #rig.notes do
    local note = rig.notes[index]
    if note.binding == 5001 then
      list[#list + 1] = FakeProxy.describe(note.command, note.params)
      proxy:take(note.command, note.params)
    end
  end
  rig.read = #rig.notes
  return list
end

-- Open, close, position and stop; `level` nil for a cover that reports none.
local function report(state, level, features)
  rig.send("state", state, { supported_features = features or 15, current_position = level })
end
local function target(level)
  return ReceivedFromProxy(5001, "SET_LEVEL_TARGET", { LEVEL_TARGET = level })
end
-- Answers the newest command, or the one sent `back` commands before it.
local function answer(failure, back)
  local promise = rig.requests[#rig.requests - (back or 0)].promise
  if failure then
    promise:reject({ kind = failure })
  else
    promise:resolve({})
  end
end

T.section("A travel to a position names that position and follows the cover")
start()
report("closed", 0)
T.eq("The first state tells what the cover has and where it is", told(), {
  "can stop true",
  "has level true, discrete true",
  "stopped 0",
})
T.truthy("The slider sends the cover to 50%", target(50))
T.eq("Home Assistant gets that position", rig.lastRequest().service_data, { position = 50 })
T.eq("Control4 is told the real target at once", told(), { "moving 0>50" })
answer()
report("opening", 0)
report("opening", 20)
report("opening", 40)
T.eq("Each reported position shows on the way", told(), { "moving 20>50", "moving 40>50" })
report("open", 50)
T.eq("It stops where it arrives", told(), { "stopped 50" })
T.truthy("Programming moves the same axis", ExecuteCommand("Set Position", { Percent = "30" }))
T.eq("and its target is told too", told(), { "moving 50>30" })
report("closing", 40)
told()
T.truthy("Stop reaches the cover", ReceivedFromProxy(5001, "STOP", {}))
T.eq("as a stop", rig.lastRequest().service, "stop_cover")
report("open", 38)
T.eq("A stopped cover shows where it rests", told(), { "stopped 38" })

T.section("The proxy's open and close commands, by either name")
start()
report("open", 50)
for command, service in pairs({ OPEN = "open_cover", UP = "open_cover", CLOSE = "close_cover", DOWN = "close_cover" }) do
  T.truthy(command .. " is taken", ReceivedFromProxy(5001, command, {}))
  T.eq(command .. " runs " .. service, rig.lastRequest().service, service)
end

T.section("A keypad and a relay move the blind Control4 shows")
start()
report("closed", 0)
told()
T.truthy("The keypad's Open is taken", ReceivedFromProxy(200, "DO_CLICK", {}))
T.eq("and shows the travel", told(), { "moving 0>100" })
report("open", 100)
told()
T.truthy("The relay's Close is taken", ReceivedFromProxy(4, "CLOSE"))
T.eq("and shows the travel", told(), { "moving 100>0" })

T.section("The travel time is learned from the cover")
start()
report("closed", 0)
target(100)
report("opening", 0)
clock.run(5000)
report("opening", 50)
clock.run(5000)
report("open", 100)
target(0)
local first = rig.lastNote("MOVING").RAMP_RATE
report("closing", 50)
report("closed", 0)
target(100)
T.eq("Opening again gives the 10 seconds it took", rig.lastNote("MOVING").RAMP_RATE, 10000)
T.eq("Closing, not yet timed, gives the usual 30", first, 30000)

T.section("A command Home Assistant refuses, or never answers")
start()
report("open", 60)
told()
target(20)
answer("rejected")
T.eq("A refused cover is shown where it was", told(), { "moving 60>20", "stopped 60" })
target(20)
answer("timeout")
T.eq("One with no answer may still be moving", told(), { "moving 60>20" })
clock.run(60000)
T.eq("and is shown where Home Assistant has it once it stays quiet", told(), { "stopped 60" })

T.section("A command refused after another has followed it")
start()
report("open", 60)
target(20)
target(40)
told()
answer("rejected", 1)
T.eq("The first one's refusal leaves the second's travel", told(), {})
answer("rejected")
T.eq("Both refused, the cover is shown where it was", told(), { "stopped 60" })

T.section("A cover moved from a switch or remote")
start()
report("closed", 0)
told()
report("opening", 0)
report("opening", 30)
T.eq("Its movement shows towards the end it heads for", told(), { "moving 0>100", "moving 30>100" })
report("open", 45)
clock.run(3000)
T.eq("and where it was stopped", told(), { "moving 45>100", "stopped 45" })

T.section("A cover that never says it is moving")
start()
report("open", 100)
told()
report("open", 40)
T.eq("A move from a remote shows at rest there, with no invented travel", told(), { "stopped 40" })
target(80)
report("open", 60)
T.eq("Our own travel shows on the way", told(), { "moving 40>80", "moving 60>80" })
report("open", 80)
T.eq("and stops where it arrives", told(), { "stopped 80" })

T.section("A cover without positions")
start()
report("closed", nil, 3)
T.eq("It shows no level, and no stop", told(), {
  "has level false, discrete false",
  "can stop false",
  "stopped 0",
})
T.truthy("The proxy's own name for open is taken", target(2))
T.eq("and opens the cover", rig.lastRequest().service, "open_cover")
report("opening", nil, 3)
report("open", nil, 3)
T.eq("It moves to open and stops there", told(), { "moving 0>2", "stopped 2" })
T.eq("Position reads fully open", Variables.Position, "100")

T.section("Losing Home Assistant, and choosing another cover")
start()
report("closed", 0)
target(50)
report("opening", 20)
told()
report("unavailable")
T.eq("A cover lost on the way is shown stopped where it was last heard", told(), { "stopped 20" })
report("open", 20)
T.eq("Its return tells nothing new", told(), {})
rig.bind("cover.other")
rig.consumer.readiness.view = function()
  return { evidence_ready = true }
end
rig.send("snapshot", "open", { supported_features = 3 }, "cover.other")
T.eq("Another cover tells what it has, and where it is", told(), {
  "has level false, discrete false",
  "can stop false",
  "stopped 2",
})

T.section("The tilt axis")
start()
Properties["Control method"] = "Tilt"
rig.send("snapshot", "open", { supported_features = 255, current_position = 30, current_tilt_position = 70 })
T.eq("A tilt control is typed as a louver", told(), {
  "can stop true",
  "has level true, discrete true",
  "type 3",
  "stopped 70",
})
T.truthy("A lift command still goes out", ExecuteCommand("Set Position", { Percent = "10" }))
T.eq("without moving the tilt shown", told(), {})
target(40)
T.eq("A tilt target shows on the tilt", told(), { "moving 70>40" })
rig.send("state", "open", { supported_features = 255, current_position = 30, current_tilt_position = 40 })
told()
Properties["Control method"] = "Lift"
OnPropertyChanged("Control method")
T.eq("Back on lift it shows the lift, as the type it had", told(), {
  "can stop true",
  "has level true, discrete true",
  "type 0",
  "stopped 30",
})

T.eq("No timer failed", clock.errors, {})
clock.restore()
T.finish()
