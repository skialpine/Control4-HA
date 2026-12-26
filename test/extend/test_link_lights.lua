require("c4_shim")
require("lib.utils")
local Lights = require("extend.link_lights")
local sent, told = {}, {}
function C4:SendToProxy(id, command, _, kind)
  assert(kind == "COMMAND")
  sent[#sent + 1] = id .. command
end
function C4:GetBoundProviderDevice(_, id)
  return id == 202 and 40 or 0
end
local lights = Lights.new(function(id, light)
  told[#told + 1] = id .. (light and " " .. light.on .. " " .. light.off .. " " .. tostring(light.lit) or " none")
end)
local function expect(text, asked)
  assert(table.concat(told, ", ") == text, table.concat(told, ", "))
  assert(table.concat(sent, ",") == (asked or ""), table.concat(sent, ","))
  told, sent = {}, {}
end

lights:add(200, { follow = true, on = "0000ff", off = "000000" })
lights:add(202, { follow = false, on = "00ff00", off = "111111" })
lights:start()
expect("", "202REQUEST_BUTTON_COLORS")

-- Colors alone don't say whether the light is on, so the link has no say yet.
OBC[200](200, "BUTTON_LINK", true)
RFP[200](200, "BUTTON_COLORS", { ON_COLOR = "#FF0000", OFF_COLOR = "220000" })
expect("", "200REQUEST_BUTTON_COLORS")
RFP[200](200, "MATCH_LED_STATE", { STATE = true })
expect("200 ff0000 220000 true")
RFP[200](200, "MATCH_LED_STATE", { STATE = "True" })
RFP[200](200, "MATCH_LED_STATE", { STATE = "?" })
RFP[200](200, "DO_CLICK")
expect("")
RFP[200](200, "MATCH_LED_STATE", { STATE = "0" })
expect("200 ff0000 220000 false")

-- Without follow, the chosen colors stay, and the light still follows on and off.
RFP[202](202, "BUTTON_COLORS", { ON_COLOR = "ff0000", OFF_COLOR = "220000" })
RFP[202](202, "MATCH_LED_STATE", { STATE = "1" })
expect("202 00ff00 111111 true")
lights:set(202, "on", "00ff11")
expect("202 00ff11 111111 true")
lights:set(202, "follow", true)
expect("202 ff0000 220000 true", "202REQUEST_BUTTON_COLORS")
lights:set(200, "follow", false)
expect("200 0000ff 000000 false")

-- A device that sends only its state uses the chosen colors, and nothing carries over.
OBC[202](202, "BUTTON_LINK", false)
expect("202 none")
OBC[202](202, "BUTTON_LINK", true)
RFP[202](202, "MATCH_LED_STATE", { STATE = false })
expect("202 00ff11 111111 false", "202REQUEST_BUTTON_COLORS")

assert(Lights.color("0,128,255") == "0080ff" and Lights.color("") == nil and Lights.color("300,0,0") == nil)

-- Without any settings, only the linked device's state is passed on.
local plain, values = nil, {}
plain = Lights.new(function(_, light)
  values[#values + 1] = light or false
end)
plain:add(210, {})
OBC[210](210, "BUTTON_LINK", true)
RFP[210](210, "BUTTON_COLORS", { ON_COLOR = "ff0000", OFF_COLOR = "220000" })
RFP[210](210, "MATCH_LED_STATE", { STATE = true })
RFP[210](210, "MATCH_LED_STATE", { STATE = "1" })
RFP[210](210, "MATCH_LED_STATE", { STATE = "0" })
assert(#values == 2 and values[1].lit == true and values[2].lit == false)
assert(values[1].on == nil and values[1].off == nil)
