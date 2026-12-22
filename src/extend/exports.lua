-- The adapter owns discovery and authentication. Channels come from the local
-- catalog. A remote request may select a key but never supplies a descriptor.
local Exports = {}
Exports.__index = Exports

function Exports.new(channels)
  return setmetatable({ channels = channels, sources = {} }, Exports)
end

-- Call once per authenticated link with its locally approved channel keys.
-- Close before changing permissions, replacing the catalog or retiring a link.
function Exports:open(approved, controls)
  local selected, stops, commands, indicators = {}, {}, {}, {}
  for key, allowed in pairs(approved) do
    local channel = self.channels[key]
    if allowed == true and channel and channel.origin == "local" then
      selected[key] = channel
      if controls and controls[key] == true then
        commands[key], indicators[key] = channel.command, channel.indicate
      end
    end
  end

  local session = {}
  function session.list()
    local result = {}
    for key, channel in pairs(selected) do
      result[key] = channel.name
    end
    return result
  end

  function session.subscribe(key, deliver)
    local channel = selected[key]
    if not channel or stops[key] then
      return nil
    end
    -- One native listener per source. Each peer reads its own fresh baseline.
    local source = self.sources[key]
    if not source then
      source = { listeners = {} }
      source.stop, source.read = channel.watch(function(...)
        for _, listener in pairs(source.listeners) do
          listener(...)
        end
      end)
      if not source.stop then
        return nil
      end
      self.sources[key] = source
    end
    local function stop()
      if stops[key] ~= stop then
        return
      end
      stops[key], source.listeners[session] = nil, nil
      if not next(source.listeners) then
        self.sources[key] = nil
        source.stop()
      end
    end
    stops[key], source.listeners[session] = stop, deliver
    deliver("snapshot", source.read())
    return stop
  end

  function session.refresh(key)
    if not stops[key] then
      return false
    end
    local source = self.sources[key]
    local value = source.read()
    if value == nil then
      return false
    end
    source.listeners[session]("readback", value)
    return true
  end

  function session.describe(key)
    local channel = selected[key]
    return channel and channel.labels
  end

  -- Never let a peer address a device directly. Read permissions alone
  -- do not allow writes. A retired or unobserved channel cannot be driven.
  function session.command(key, ...)
    if not stops[key] then
      return false
    end
    local source, command = self.sources[key], commands[key]
    local current = source.read()
    if current == nil then
      return false
    end
    if command and command(current, ...) then
      return true
    end
    -- Correct an optimistic display only on the requesting subscription.
    source.listeners[session]("denied", current)
    return false
  end

  -- Set an indicator on the source, such as a button's light. Unlike a command it
  -- needs no current state, since a keypad has none to read.
  function session.indicate(key, ...)
    local indicate = stops[key] and indicators[key]
    return indicate ~= nil and indicate ~= false and indicate(...) == true
  end

  function session.close()
    selected = {}
    for _, stop in pairs(stops) do
      stop()
    end
  end
  return session
end

return Exports
