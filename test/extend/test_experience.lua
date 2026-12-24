require("c4_shim")
local experience = require("extend.experience")
local ids = { proxy = 5001, relay = 2, links = { top = 300, toggle = 301, bottom = 302 } }
local owner = {}
function owner:command(action)
  return action
end
function owner:confirmed()
  return "off"
end
experience.bind(owner, ids, function(t, key, fn)
  t[key] = fn
end)
assert(RFP[5001](5001, "SELECT") == "toggle")
assert(RFP[300](300, "DO_CLICK") == "on")
assert(RFP[2](2, "OPEN") == "off")
assert(TC.IS_OFF() and not TC.IS_ON() and TC.IS_AVAILABLE())

-- A relay without an app button or Button Links has only its relay binding.
local bound, sent = {}, {}
experience.bind(owner, { relay = 2 }, function(t, key)
  if t == RFP then
    bound[#bound + 1] = key
  end
end)
assert(#bound == 1 and bound[1] == 2)
function C4:SendToProxy(binding, command)
  sent[#sent + 1] = binding .. " " .. command
end
experience.publish({ relay = 2 }, "on")
experience.publish({ relay = 2 }, "unavailable")
assert(table.concat(sent, ",") == "2 STATE_CLOSED")
