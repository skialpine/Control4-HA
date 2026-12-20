require("c4_shim")
local events = require("lib.events")
local Paddles = require("extend.paddles")
local endpoint = require("extend.endpoint").new()
local session = endpoint:select("fixture")
local fired = {}
function C4:FireEventByID(id)
  fired[#fired + 1] = id
end

local saved = events:getOrAddEvent("Paddles", "Top/down", "Top Button Pushed", "When NAME Top Button Pushed")
local savedId = saved.eventId
local first = Paddles.new(endpoint)
assert(first.ids["Top/down"] == savedId)
assert(events:getEvents().Paddles["Top/down"].description == "When NAME reports Top Button Pushed")
events:restoreEvents()
local current = Paddles.new(endpoint)
local count = 0
for key, id in pairs(first.ids) do
  count = count + 1
  assert(current.ids[key] == id)
end
assert(count == 11)
local key = "Top/press_2"
assert(not current:publish(session, 1, key))
assert(endpoint:observe(session, false, 0))
assert(not current:publish(session, 1, "unknown"))
assert(current:publish(session, 1, key))
assert(not current:publish(session, 1, key))
local fresh = endpoint:reconnect()
assert(endpoint:observe(fresh, true, 1))
assert(not current:publish(session, 2, key))
assert(not current:publish(fresh, 1, key))
assert(current:publish(fresh, 2, key))
assert(#fired == 2 and fired[1] == first.ids[key] and fired[2] == fired[1])

local down, up, tap = "Bottom/down", "Bottom/up", "Bottom/press_2"
for i, name in ipairs({ down, up, down, up, tap }) do
  assert(current:publish(fresh, i + 2, name))
  assert(#fired == i + 2 and fired[i + 2] == first.ids[name])
end
