require("c4_shim")
require("lib.utils")
local persist = require("lib.persist")
local Lights = require("extend.keypad_lights")
local sent, reads = {}, 0

local function button(number, on, off, current, state, follow)
  return "<ButtonInfo><ButtonNum>"
    .. number
    .. "</ButtonNum><LedOnColor>"
    .. on
    .. "</LedOnColor><LedOffColor>"
    .. off
    .. "</LedOffColor><LedCurColor>"
    .. current
    .. "</LedCurColor><CurState>"
    .. state
    .. "</CurState><FollowBoundColor>"
    .. follow
    .. "</FollowBoundColor></ButtonInfo>"
end
local function item(id, buttons)
  local state = buttons and "<ButtonSaveData><ButtonsInfo>" .. buttons .. "</ButtonsInfo></ButtonSaveData>" or ""
  return "<item><id>" .. id .. "</id><name>Pad</name><state>" .. XMLEncode(state) .. "</state></item>"
end
local project = item(7)
  .. item(
    70,
    button(0, "000058", "000000", "000058", "False", "False") .. button(2, "b00000", "0000b0", "", "False", "True")
  )
  .. item(71, button(0, "00ff00", "000000", "000000", "False", "True"))
function C4:GetProjectItems(kind)
  assert(kind == "PROXIES")
  reads = reads + 1
  return project
end
function C4:SendToDevice(id, command, p)
  sent[#sent + 1] = id .. "/" .. p.BUTTON_ID .. " " .. command:gsub("^SET_", "") .. "=" .. (p.COLOR or p.FOLLOW)
end
function C4:SetDeviceVariable()
  error("the keypad's state variable does not reach its light")
end
local function expect(text)
  local got = table.concat(sent, ", ")
  assert(got == text, got)
  sent = {}
end

-- The first use saves the original settings and stops it following its own link. Both
-- colors are the one to show, since only its own link can switch the real light.
assert(Lights.show(70, 0, { on = "ff0000", off = "001100", lit = false }))
expect("70/0 FOLLOW_BOUND_COLOR=False, 70/0 LED_ON=001100, 70/0 LED_OFF=001100")
assert(Lights.show(70, 0, { on = "ff0000", off = "001100", lit = false }))
expect("")
assert(Lights.show(70, 0, { on = "00ff00", off = "001100", lit = false }))
expect("")
assert(Lights.show(70, 0, { on = "ff0000", off = "001100", lit = true }))
expect("70/0 LED_ON=ff0000, 70/0 LED_OFF=ff0000")
assert(reads == 1)

-- A button or keypad that can't be read is left alone.
assert(not Lights.show(70, 1, { on = "ff0000", off = "001100", lit = true }))
assert(not Lights.show(7, 0, { on = "ff0000", off = "001100", lit = true }))
assert(not Lights.show(99, 0, { on = "ff0000", off = "001100", lit = true }))
expect("")

-- Giving it back follows last.
Lights.restore(70, 0)
expect("70/0 LED_ON=000058, 70/0 LED_OFF=000000, 70/0 FOLLOW_BOUND_COLOR=False")
Lights.restore(70, 0)
expect("")

-- After a disconnection, only a button not shown again is given back.
Lights.show(70, 0, { on = "ff0000", off = "001100", lit = true })
Lights.show(70, 2, { on = "ff0000", off = "001100", lit = true })
Lights.show(71, 0, { on = "ff0000", off = "001100", lit = true })
sent = {}
Lights.release(70, 30000)
Lights.show(70, 0, { on = "ff0000", off = "001100", lit = true })
ShimFireTimers("Extend.KeypadLights.70")
expect("70/2 LED_ON=b00000, 70/2 LED_OFF=0000b0, 70/2 FOLLOW_BOUND_COLOR=True")

-- A disconnection has its own wait. The one from startup must not cut it short.
Lights.release(nil, 120000)
Lights.show(70, 0, { on = "ff0000", off = "001100", lit = true })
Lights.show(71, 0, { on = "ff0000", off = "001100", lit = true })
Lights.release(70, 30000)
ShimFireTimers("Extend.KeypadLights.nil")
expect("")
Lights.show(70, 0, { on = "ff0000", off = "001100", lit = true })
ShimFireTimers("Extend.KeypadLights.70")
expect("")

-- A restart keeps the saved settings. Never save what this driver itself painted.
Lights.stop()
assert(#sent == 6)
sent, project = {}, item(70, button(0, "ff0000", "001100", "ff0000", "True", "False"))
Lights.show(70, 0, { on = "123456", off = "001100", lit = true })
assert(persist:get("KeypadLights")["70/0"].on == "000058")
sent = {}
Lights.release(nil, 120000)
ShimFireTimers("Extend.KeypadLights.nil")
table.sort(sent)
assert(#sent == 6 and not next(persist:get("KeypadLights")))
