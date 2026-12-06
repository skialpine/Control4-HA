-- A device's model, manufacturer and version, read from Director once within a
-- pass. C4:GetDeviceData has Director gather the device's whole driver data: on
-- a controller a call took about 5 ms, and 17 ms for a Media Player. Home
-- Assistant Connection's start read every suite driver's model and version
-- about 20 times and its own model before each message to a driver, about 560
-- calls in all, which held Director for 5.7 s. A pass is one call into the
-- driver, such as its start or one message from Home Assistant: none of these
-- values changes during it, since a driver update reloads devices later.
local M = {}

local KEYS = { model = true, manufacturer = true, version = true }
local NONE = {}
local depth, cache = 0, {}

-- The device's value for key, as C4:GetDeviceData answers. Inside a pass a
-- model, manufacturer or version is read once; anything else, such as a name a
-- rename changes, and anything outside a pass is read each time.
function M.get(device, key)
  local id = tonumber(device)
  if depth == 0 or not KEYS[key] or not id then
    return C4:GetDeviceData(device, key)
  end
  local row = cache[id]
  local saved = row and row[key]
  if saved == NONE then
    return nil
  elseif saved ~= nil then
    return saved
  end
  local value = C4:GetDeviceData(id, key)
  row = row or {}
  cache[id] = row
  if value == nil then
    row[key] = NONE
  else
    row[key] = value
  end
  return value
end

local function leave(ok, ...)
  depth = depth - 1
  if depth == 0 then
    cache = {}
  end
  if not ok then
    error((...), 0)
  end
  return ...
end

-- Adds the stack to an error raised inside a pass, unless it has one, as
-- lib.persist's defer does.
local function withTraceback(err)
  if type(err) == "string" and not err:find("\nstack traceback:\n", 1, true) then
    return debug.traceback(err, 2)
  end
  return err
end

-- Runs fn(...) as a pass, and returns what it returns. A pass inside a pass
-- shares the outer one's values. An error is rethrown after the pass ends,
-- with the stack where it was raised.
function M.pass(fn, ...)
  depth = depth + 1
  local args = { n = select("#", ...), ... }
  return leave(xpcall(function()
    return fn(unpack(args, 1, args.n))
  end, withTraceback))
end

-- fn, made to run as a pass each time it is called.
function M.wrap(fn)
  return function(...)
    return M.pass(fn, ...)
  end
end

return M
