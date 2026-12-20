local Publisher = require("extend.publisher")
local Paddles = {}

-- Both native Control4 taps and validated HA occurrences supply a completed
-- count. A hold is a separate gesture, never another counted press.
local sides = { top = "Top", bottom = "Bottom" }
function Paddles.tap(role, count)
  if sides[role] and (count == 1 or count == 2 or count == 3) then
    return sides[role] .. "/press_" .. count
  end
end

function Paddles.new(endpoint)
  local publisher = Publisher.new(endpoint, "Paddles")
  for _, side in ipairs({ "Top", "Bottom" }) do
    publisher:declare(side .. "/down", side .. " Button Pushed")
    publisher:declare(side .. "/up", side .. " Button Released")
  end
  publisher:declare("level", "Level Changes")
  for _, side in ipairs({ "Top", "Bottom" }) do
    for count, gesture in ipairs({ "Single", "Double", "Triple" }) do
      publisher:declare(Paddles.tap(side:lower(), count), side .. " " .. gesture .. " Tap")
    end
  end
  return publisher
end

return Paddles
