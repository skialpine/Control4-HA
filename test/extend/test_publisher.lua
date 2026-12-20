require("c4_shim")
local endpoint = require("extend.endpoint").new()
local publisher = require("extend.publisher").new(endpoint, "Outputs")
local fired = {}
function C4:FireEventByID(id)
  fired[#fired + 1] = id
end

publisher:declare("one", "First output activated")
publisher:declare("two", "Second output activated")
local session = endpoint:select("fixture")
assert(endpoint:observe(session, false, 0))
assert(#fired == 0)
for sequence, key in ipairs({ "one", "one", "two" }) do
  assert(publisher:publish(session, sequence, key))
  assert(not publisher:publish(session, sequence, key))
  assert(#fired == sequence and fired[sequence] == publisher.ids[key])
end
assert(fired[1] == fired[2] and fired[2] ~= fired[3])
assert(endpoint.observation == false)
