require("c4_shim")
local Lighting = require("extend.lighting")
local reports, events = {}, {}
local light = {}
function light:declare(device)
  self.device = device
end
function light:report(state)
  reports[#reports + 1] = state
end
function light:lost()
  self.device = nil
end
function C4:FireEventByID(id)
  events[#events + 1] = id
end

local dimmer = Lighting.new(light, true)
local session = dimmer:connect("fixture")
assert(light.device.dims and light.device.levelSteps == 100 and light.device.feedback.shows == "position")
assert(dimmer:feedback(session, 0, nil))
assert(#reports == 0 and #events == 0)
assert(dimmer:feedback(session, 0, 37))
assert(reports[1].on and reports[1].level == 0.37)
assert(dimmer:feedback(session, 0, 0))
assert(not reports[2].on and reports[2].level == nil and #events == 0)
assert(dimmer.publisher:publish(session, 1, "Bottom/press_2"))
dimmer:disconnect()
assert(not light.device and not dimmer:feedback(session, 1, 80))
local fresh = dimmer:connect("fixture")
assert(dimmer:feedback(fresh, 0, 80))
assert(not dimmer.publisher:publish(session, 2, "Top/press_1"))
assert(#events == 1 and #reports == 3)

local switch = Lighting.new(light, false)
session = switch:connect("switch")
assert(not light.device.dims)
assert(not switch:feedback(session, 0, 10))
assert(switch:feedback(session, 0, 100))
assert(reports[4].on and reports[4].level == nil)

local sent
local function send(_, change)
  sent = change
  return true
end
local cmd = { kind = "change", setsLevel = true, on = true, level = 0.375, transitionMs = 750 }
assert(not dimmer:command(session, cmd, send))
assert(dimmer:command(fresh, cmd, send))
assert(sent.percent == 38 and sent.ms == 750 and dimmer.endpoint.observation == 80)
assert(switch:command(session, cmd, send) and sent.percent == 100 and sent.ms == 0)
cmd.on = false
assert(dimmer:command(fresh, cmd, send) and sent.percent == 0)
cmd.kind = "stop"
assert(dimmer:command(fresh, cmd, send) and sent.stop)
assert(not switch:command(session, cmd, send))
dimmer:disconnect()
assert(not dimmer:command(fresh, cmd, send))

assert(Lighting.brightness(0.5, 255) == 128)
assert(Lighting.brightness(0.001, 100) == 1)
assert(not Lighting.report(true, true, nil, 255))
assert(Lighting.report(true, true, 128, 255).level == 128 / 255)

local Contracts = require("extend.contracts")
local P = require("light_proxy_fake")
for _, dims in ipairs({ false, true }) do
  local clock = require("c4_fixtures").virtualClock()
  local caps = { dimmer = dims and "True" or "False", color_rate_behavior = dims and "1" or "0" }
  ShimSetCapabilities(caps)
  local proxy = P.install(clock, { capabilities = caps })
  local requests, transport = {}, {}
  local companion, selected
  local reads = 0
  function transport:readState()
    if selected then
      reads = reads + 1
      assert(companion:feedback(selected, 0, 61, true))
    end
  end
  function transport:send(command)
    assert(companion:command(selected, command, function(_, change)
      requests[#requests + 1] = change
      return true
    end))
  end
  local engine = Lighting.proxy(transport, { links = P.LINKS, known = true })
  companion = Lighting.new(engine, dims)
  engine:start()
  selected = companion:connect("load")
  local function state(value)
    assert(companion:feedback(selected, 0, value == "on" and 100 or 0))
  end
  if dims then
    state("off")
    Contracts.levels(proxy, function(level)
      assert(requests[#requests].percent == level)
    end)
    clock.run(3500)
    assert(reads == 1 and #clock.errors == 0)
    assert(proxy.level == 61)
    proxy:send("RAMP_TO_LEVEL", { LEVEL = 10, TIME = 6000 })
    clock.run(1700)
    proxy:send("SET_BRIGHTNESS_STOP")
    assert(requests[#requests].stop)
    local sentBeforeRead = #requests
    clock.run(3500)
    assert(#requests == sentBeforeRead)
    assert(reads == 2 and proxy.level == 61 and #clock.errors == 0)
  else
    Contracts.switch(proxy, state, function()
      return #requests
    end, function(on)
      local actual = requests[#requests]
      assert(actual.percent == (on and 100 or 0) and actual.ms == 0)
    end)
  end
  companion:disconnect()
  proxy:restore()
  clock.restore()
end

-- With its proxy named, a light fires the proxy's own events.
local native = {}
function C4:SendToProxy(binding, command)
  native[#native + 1] = binding .. command
end
local dimmed = Lighting.new(light, true, 5001)
session = dimmed:connect("native")
assert(dimmed:feedback(session, 0, 0))
local fired = #events
assert(dimmed.publisher:publish(session, 1, "Top/press_1"))
assert(native[#native] == "5001CLICK_COUNT" and #events == fired, native[#native])

-- A driver that controls other lights with its paddles passes them each event, and ends any
-- hold when the source is lost.
local passed = {}
local plain = Lighting.new({ lost = function() end }, true)
plain:buttonAction("Top/down")
plain.links = {
  event = function(_, key)
    passed[#passed + 1] = key
  end,
  release = function()
    passed[#passed + 1] = "release"
  end,
}
plain:buttonAction("Top/down")
plain:disconnect()
assert(table.concat(passed, ",") == "Top/down,release")
