require("c4_shim")
local Links = require("extend.button_links")
local added, sent = {}, {}
function C4:AddDynamicBinding(id, kind, provider, name, class)
  assert(kind == "CONTROL" and provider == false and class == "BUTTON_LINK")
  added[#added + 1] = id .. name
end
function C4:SendToProxy(id, command, _, kind)
  assert(kind == "COMMAND")
  sent[#sent + 1] = id .. command
end
local links = Links.new()
local function expect(text)
  assert(table.concat(sent, ",") == text, table.concat(sent, ","))
  sent = {}
end

links:add(200, "Top")
links:add(202, "Bottom")
links:add(200, "Top")
assert(table.concat(added, ",") == "200Top,202Bottom")

-- A tap clicks and a hold releases. Classified events add nothing.
links:event(200, "down")
links:event(200, "up")
links:event(200, "press")
expect("200DO_PUSH,200DO_CLICK")
links:event(202, "down")
links:event(202, "hold_start")
links:event(202, "up")
links:event(202, "release")
expect("202DO_PUSH,202DO_RELEASE")

-- Without a push there is nothing to finish.
links:event(200, "hold_start")
links:event(200, "up")
expect("")

-- A lost source releases each held link once. A late release is ignored.
links:event(200, "down")
links:release()
links:event(200, "up")
links:release()
expect("200DO_PUSH,200DO_RELEASE")
