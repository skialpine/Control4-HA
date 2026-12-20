require("c4_shim")
local Binary = require("extend.binary")
local sent = {}
function C4:SendToProxy(binding, notification, params, kind)
  assert(kind == "NOTIFY" and next(params) == nil)
  sent[#sent + 1] = { binding, notification }
end

for _, binding in ipairs({ 11, 12, 13 }) do
  local channel = Binary.new(binding)
  local endpoint = channel.endpoint
  local session = endpoint:select(binding)
  assert(not channel:transition(session, 1, false))
  assert(channel:snapshot(session, 0, true))
  assert(channel:transition(session, 1, false))
  assert(not channel:transition(session, 1, false))
  assert(channel:transition(session, 2, false))
  assert(channel:transition(session, 3, true))
  assert(endpoint.observation == true)
  endpoint:disconnect()
  assert(not channel:transition(session, 4, false))
  assert(channel:snapshot(endpoint:reconnect(), 3, false))
  assert(endpoint.observation == false)
  local expected = { "STATE_CLOSED", "OPENED", "OPENED", "CLOSED", "STATE_OPENED" }
  assert(#sent == #expected)
  for i, name in ipairs(expected) do
    assert(sent[i][1] == binding and sent[i][2] == name)
  end
  sent = {}
end

-- A consumer can report zero before it has verified state. The initial
-- sequence must still allow its first real event to reach Programming.
local contact = Binary.new(13)
local session = contact.endpoint:select("contact")
assert(contact:snapshot(session, 0, nil))
assert(contact.endpoint.observation == nil and #sent == 0)
assert(contact:transition(session, 1, true))
assert(not contact:transition(session, 1, true))
assert(#sent == 1 and sent[1][2] == "CLOSED")

-- An inactive selection must not send a synthetic baseline.
assert(not Binary.stream(function()
  return nil
end, error))

local output = Binary.new(11)
local live = output.endpoint:select("output")
local seq = 0
require("extend.contracts").relay(function(kind, value)
  if kind == "snapshot" then
    assert(output:snapshot(live, seq, value == "on"))
  else
    seq = seq + 1
    assert(output:transition(live, seq, value == "on"))
  end
end, function()
  return sent[#sent][2]
end)
