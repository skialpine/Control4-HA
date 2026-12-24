require("c4_shim")
local PaddleLinks = require("extend.paddle_links")
local sent = {}
function C4:SendToProxy(id, command, _, kind)
  assert(kind == "COMMAND")
  sent[#sent + 1] = id .. command
end
local links = PaddleLinks.new({ top = 203, bottom = 204 }, 290)
local function expect(text)
  assert(table.concat(sent, ",") == text, table.concat(sent, ","))
  sent = {}
end
local function send(...)
  for _, key in ipairs({ ... }) do
    links:event(key)
  end
end

-- A press clicks at once, whatever its taps turn out to be.
send("Top/down")
expect("203DO_PUSH")
send("Top/up")
expect("203DO_CLICK")
send("Top/press_1", "Top/press_2", "level", "Toggle/down")
expect("")

-- A hold ramps until the release.
send("Bottom/down")
ShimFireTimers("PaddleLink204")
send("Bottom/up")
expect("204DO_PUSH,204DO_RELEASE")
send("Bottom/down", "Bottom/up")
expect("204DO_PUSH,204DO_CLICK")

-- A lost source ends each press once.
send("Top/down")
ShimFireTimers("PaddleLink203")
links:release()
send("Top/up")
expect("203DO_PUSH,203DO_RELEASE")
