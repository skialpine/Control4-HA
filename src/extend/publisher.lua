-- Restore lib.events during late initialization before declaring family events.
local events = require("lib.events")
local Publisher = {}
Publisher.__index = Publisher

function Publisher.new(endpoint, namespace)
  return setmetatable({ endpoint = endpoint, namespace = namespace, ids = {} }, Publisher)
end

function Publisher:declare(key, label)
  local event = events:getOrAddEvent(self.namespace, key, label, "When NAME reports " .. label)
  if event then
    self.ids[key] = event.eventId
  end
end

-- Each live occurrence is independent of the current state and previous key.
function Publisher:publish(session, sequence, key)
  if not self.ids[key] or not self.endpoint:acceptOccurrence(session, sequence) then
    return false
  end
  events:fire(self.namespace, key)
  return true
end

return Publisher
