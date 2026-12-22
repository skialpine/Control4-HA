-- Split a stream back into its messages. Director can hand over several messages as one chunk
-- when a peer sends them close together, even where the connection names a delimiter.
local Frames = {}

-- One reader per connection. Call the result with each chunk. Every complete message goes to
-- `deliver` with its newline. A message that passes `limit` bytes before it ends is dropped whole.
function Frames.reader(deliver, limit)
  local rest, dropping = "", false
  return function(chunk)
    local data = rest .. chunk
    if dropping then
      local stop = data:find("\n", 1, true)
      if not stop then
        return
      end
      data, dropping = data:sub(stop + 1), false
    end
    rest = data:match("[^\n]*$")
    if #rest > (limit or 65536) then
      rest, dropping = "", true
    end
    for frame in data:gmatch("[^\n]*\n") do
      deliver(frame)
    end
  end
end

return Frames
