require("c4_shim")
require("lib.utils")
local page = require("lib.ui.page")
local owner, reply, finish = {}, nil, nil
function page.send(_, result)
  reply = result
end
local register = require("extend.setup").commands(function()
  return owner
end)
register("LIST", "RESULT", function(_, _, done)
  finish = done
end)
function C4:Base64Decode()
  return '{"request":"first"}'
end
UIR.LIST({})
finish({ count = 1 })
assert(reply.request == "first" and reply.count == 1)
owner = {}
finish({ count = 2 })
assert(reply.count == 1)

local reviewed = require("extend.setup").reviewedRepair
local missing = { { device = 7, old = "old", family = "light" } }
local request = { device = 7, old = "old", family = "light", id = "new", revision = "first" }
assert(not reviewed(request, "first", missing))
request.confirmed = true
assert(reviewed(request, "first", missing) == missing[1])
assert(not reviewed(request, "next", missing))
assert(not reviewed(request, "first", {}))
for _, field in ipairs({ "device", "old", "family" }) do
  local saved = request[field]
  request[field] = "changed"
  assert(not reviewed(request, "first", missing))
  request[field] = saved
end
