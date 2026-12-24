local Publisher = require("extend.publisher")
local Buttons = require("lib.light.buttons")
local events = require("lib.events")
local Paddles = {}

-- Both native Control4 taps and validated HA occurrences supply a completed
-- count. A hold is a separate gesture, never another counted press.
local sides = { top = "Top", bottom = "Bottom" }
function Paddles.tap(role, count)
  if sides[role] and (count == 1 or count == 2 or count == 3) then
    return sides[role] .. "/press_" .. count
  end
end

-- Reports physical button use to one light proxy, which fires its own Programming events, as
-- Control4-HA does. CLICK_COUNT reports a tap: the proxy answers a single tap sent as BUTTON_ACTION
-- with its release event. The proxy operates nothing for either. A driver that sends taps declares
-- multi_click, without which Composer doesn't offer them.
local Native = {}
Native.__index = Native
local buttons = { top = Buttons.TOP, bottom = Buttons.BOTTOM, toggle = Buttons.TOGGLE }

function Paddles.native(proxy)
  return setmetatable({ proxy = proxy }, Native)
end

function Native:publish(role, kind, count)
  local button = buttons[role or ""]
  if not button then
    return false
  elseif kind == "press" and (count == 1 or count == 2 or count == 3) then
    C4:SendToProxy(self.proxy, "CLICK_COUNT", { BUTTON_ID = button, COUNT = count }, "NOTIFY")
  elseif kind == "hold_start" or kind == "release" then
    local action = kind == "release" and Buttons.RELEASE_HOLD or Buttons.PRESS
    C4:SendToProxy(self.proxy, "BUTTON_ACTION", { BUTTON_ID = button, ACTION = action }, "NOTIFY")
  else
    return false
  end
  return true
end

-- Every key a source can report, in the order the driver's events got their IDs.
local keys, reports = {}, {}
local function add(key, label, ...)
  keys[#keys + 1] = { key, label }
  reports[key] = { ... }
end
local order = { "top", "bottom" }
for _, role in ipairs(order) do
  add(sides[role] .. "/down", sides[role] .. " Button Pushed", role, "hold_start")
  add(sides[role] .. "/up", sides[role] .. " Button Released", role, "release")
end
add("level", "Level Changes")
for _, role in ipairs(order) do
  for count, gesture in ipairs({ "Single", "Double", "Triple" }) do
    add(Paddles.tap(role, count), sides[role] .. " " .. gesture .. " Tap", role, "press", count)
  end
end

-- Name the light proxy and it fires the events, level changes included. A driver without one, such
-- as a switch, has events of its own.
function Paddles.new(endpoint, proxy)
  local publisher = Publisher.new(endpoint, "Paddles")
  for _, key in ipairs(keys) do
    if proxy then
      -- Earlier versions gave a light its own copy of the proxy's events.
      events:deleteEvent("Paddles", key[1])
    else
      publisher:declare(key[1], key[2])
    end
  end
  if proxy then
    publisher.native = Paddles.native(proxy)
    function publisher:publish(session, sequence, key)
      local report = reports[key]
      if not report or not self.endpoint:acceptOccurrence(session, sequence) then
        return false
      end
      if report[1] then
        self.native:publish(report[1], report[2], report[3])
      end
      return true
    end
  end
  return publisher
end

return Paddles
