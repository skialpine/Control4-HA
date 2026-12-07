-- Focused regressions against the pinned template library plus its narrow corrections.
local T = require("testlib")
local F = require("c4_fixtures")
local P = require("light_proxy_fake")
local Light = require("lib.light")

local function rig(fade)
  require("light_capabilities")({ supports_default_on = "False" })
  local clock = F.virtualClock()
  local proxy = P.install(clock)
  local sent, reads = {}, 0
  local light
  local adapter = {
    send = function(_, command)
      sent[#sent + 1] = command
    end,
    refresh = function()
      reads = reads + 1
    end,
    show = function() end,
  }
  light = Light.new(adapter, {
    api = 2,
    links = { top = 300, toggle = 301, bottom = 302 },
  })
  light:declare({ dims = true, color = false, fade = fade, feedback = { refresh = false } })
  light:start()
  light:report({ kind = "push", on = false, level = 1 })
  return {
    light = light,
    clock = clock,
    proxy = proxy,
    sent = sent,
    adapter = adapter,
    reads = function()
      return reads
    end,
    done = function()
      proxy:restore()
      clock.restore()
    end,
  }
end

T.section("logical On differs from an explicit request for the same numeric level")
local h = rig({ kind = "device" })
h.proxy:send("ON")
T.eq("logical intent", h.sent[#h.sent].intent, "on")
T.eq("numeric full level carried", h.sent[#h.sent].level, 1)
h.proxy:send("SET_LEVEL", { LEVEL = "100" })
T.eq("explicit intent", h.sent[#h.sent].intent, "level")
T.eq("same number does not decide intent", h.sent[#h.sent].level, 1)
h.proxy:send("OFF")
T.eq("off intent", h.sent[#h.sent].intent, "off")
h.light:report({ kind = "push", on = false, level = 1 })
h.proxy:send("TOGGLE")
T.eq("toggle resolves to logical On", h.sent[#h.sent].intent, "on")
h.done()
T.finish()
