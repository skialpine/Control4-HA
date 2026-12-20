-- Keep one selection per endpoint. Capture the returned handle in subscription callbacks.
local Endpoint = {}
Endpoint.__index = Endpoint

function Endpoint.new()
  return setmetatable({}, Endpoint)
end

function Endpoint:select(target)
  self.target = target
  return self:reconnect()
end

function Endpoint:reconnect()
  self.observation = nil
  self.session = {}
  return self.session
end

function Endpoint:disconnect()
  self.session, self.observation = nil, nil
end

-- One ordered stream per subscription. Zero means no occurrences yet.
local function validSequence(value)
  return type(value) == "number" and value >= 0 and value <= 9007199254740991 and value == math.floor(value)
end

function Endpoint:observe(session, value, sequence)
  if not session or session ~= self.session then
    return false
  end
  if sequence ~= nil then
    if not validSequence(sequence) or (session.sequence and sequence < session.sequence) then
      return false
    end
    session.sequence = sequence
  end
  self.observation = value
  return true
end

-- Call only for live occurrences, after a snapshot establishes the sequence.
function Endpoint:acceptOccurrence(session, sequence)
  if
    not session
    or session ~= self.session
    or not session.sequence
    or not validSequence(sequence)
    or sequence <= session.sequence
  then
    return false
  end
  session.sequence = sequence
  return true
end

-- A transport acknowledgement never replaces the last physical observation.
function Endpoint:request(send, change)
  if self.observation == nil then
    return nil, "Waiting for current state"
  end
  return send(self.target, change)
end

return Endpoint
