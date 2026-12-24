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

-- A light's proxy fires the events, so the driver's copies go.
local sent = {}
function C4:SendToProxy(binding, command, params, kind)
  sent[#sent + 1] = { binding, command, params.BUTTON_ID, params.ACTION or params.COUNT, kind }
end
local lamp = require("extend.endpoint").new()
session = lamp:select("fixture")
local light = Paddles.new(lamp, 5001)
assert(not (events:getEvents() or {}).Paddles and not next(light.ids))
assert(not light:publish(session, 1, "Top/down") and #sent == 0, "nothing is reported before the baseline")
assert(lamp:observe(session, true, 0))
fired = {}
local expected = {
  { "Top/down", "BUTTON_ACTION", 0, 1 },
  { "Top/up", "BUTTON_ACTION", 0, 0 },
  { "Top/press_1", "CLICK_COUNT", 0, 1 },
  { "Top/press_2", "CLICK_COUNT", 0, 2 },
  { "Top/press_3", "CLICK_COUNT", 0, 3 },
  { "Bottom/down", "BUTTON_ACTION", 1, 1 },
  { "Bottom/up", "BUTTON_ACTION", 1, 0 },
  { "Bottom/press_1", "CLICK_COUNT", 1, 1 },
  { "Bottom/press_2", "CLICK_COUNT", 1, 2 },
  { "Bottom/press_3", "CLICK_COUNT", 1, 3 },
}
for i, row in ipairs(expected) do
  assert(light:publish(session, i, row[1]))
  assert(not light:publish(session, i, row[1]), "an occurrence is reported once")
  local last = sent[#sent]
  assert(#sent == i and last[1] == 5001 and last[2] == row[2] and last[5] == "NOTIFY", row[1])
  assert(last[3] == row[3] and last[4] == row[4], row[1])
end
assert(light:publish(session, 11, "level") and #sent == 10, "the proxy reports its level itself")
assert(not light:publish(session, 12, "unknown") and light:publish(session, 12, "Top/up"))
assert(#fired == 0)

-- A driver with its own parser reports what it validated. Anything else sends nothing.
local toggle = light.native
assert(toggle:publish("toggle", "press", 2) and sent[#sent][3] == 2 and sent[#sent][4] == 2)
local before = #sent
assert(not toggle:publish("bottom", "press", 4) and not toggle:publish("extra", "press", 1))
assert(not toggle:publish("release_hold", "press", 1), "only the names of buttons")
assert(not toggle:publish(nil, "press", 1) and not toggle:publish("top", "other") and #sent == before)
