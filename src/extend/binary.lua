-- One ordered source stream per relay or contact binding.
local Endpoint = require("extend.endpoint")
local Relay = require("extend.relay")
local Binary = {}
Binary.__index = Binary

-- Subscribe once per selected channel and connection. The adapter returns a
-- stop function and a synchronous state reader. An unbound channel returns nil.
function Binary.stream(subscribe, send)
  local sequence = 0
  local stop, read = subscribe(function(closed)
    sequence = sequence + 1
    send("transition", sequence, closed)
  end)
  if stop then
    local closed = read()
    send("snapshot", sequence, closed)
  end
  return stop
end

function Binary.new(binding)
  return setmetatable({ binding = binding, endpoint = Endpoint.new() }, Binary)
end

-- A snapshot supplies the stream baseline. It never fires a transition.
function Binary:snapshot(session, sequence, closed)
  if sequence == nil or (closed ~= nil and type(closed) ~= "boolean") then
    return false
  end
  if not self.endpoint:observe(session, closed, sequence) then
    return false
  end
  -- An unknown value establishes ordering only. Leave feedback unverified.
  if closed == nil then
    return true
  end
  Relay.notify(self.binding, closed, false)
  return true
end

function Binary:transition(session, sequence, closed)
  if type(closed) ~= "boolean" or not self.endpoint:acceptOccurrence(session, sequence) then
    return false
  end
  self.endpoint:observe(session, closed)
  Relay.notify(self.binding, closed, true)
  return true
end

return Binary
