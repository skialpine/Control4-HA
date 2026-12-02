-- Reads that return data from Home Assistant for a child driver: browsing,
-- the queue and, later, search, lock users and history. The Coordinator runs
-- one named read and sends its result back over the Device Link in pages; the
-- child's consumer reassembles them. Only the reads listed here run, each on
-- its own device's entity, so a child cannot send Home Assistant arbitrary
-- commands. Only the Coordinator loads this module.
local codec = require("ha.codec")
local contract = require("ha.contract")

local M = {}

local function text(value, limit)
  return value == nil or (type(value) == "string" and #value <= limit)
end

-- Each read: the entity domain it serves, the parameters it takes and checks,
-- the Home Assistant request it makes and the part of the reply it returns.
local READS = {
  -- A media player's library, one level at a time.
  browse_media = {
    domain = "media_player",
    keys = { media_content_id = true, media_content_type = true },
    valid = function(p)
      return text(p.media_content_id, 4096) and text(p.media_content_type, 255)
    end,
    request = function(entity, p)
      return {
        type = "media_player/browse_media",
        entity_id = entity,
        media_content_id = p.media_content_id,
        media_content_type = p.media_content_type,
      }
    end,
    result = function(reply)
      return reply
    end,
  },
  -- A Music Assistant player's queue.
  get_queue = {
    domain = "media_player",
    keys = {},
    valid = function()
      return true
    end,
    request = function(entity)
      return {
        type = "call_service",
        domain = "music_assistant",
        service = "get_queue",
        target = { entity_id = entity },
        return_response = true,
      }
    end,
    result = function(reply, entity)
      local response = codec.isObject(reply) and reply.response
      return codec.isObject(response) and response[entity] or nil
    end,
  },
}

-- The read a child asked for, or nil when it is not one this module runs.
function M.build(entity, arguments)
  if not contract.entity(entity) or not codec.isObject(arguments) then
    return nil
  end
  for key in pairs(arguments) do
    if key ~= "read" and key ~= "parameters" then
      return nil
    end
  end
  local read = READS[arguments.read]
  local parameters = arguments.parameters == nil and codec.object({}) or arguments.parameters
  if not read or contract.endpointDomain(entity) ~= read.domain or not codec.isObject(parameters) then
    return nil
  end
  for key in pairs(parameters) do
    if not read.keys[key] then
      return nil
    end
  end
  if not read.valid(parameters) then
    return nil
  end
  return {
    rpc = read.request(entity, parameters),
    result = function(reply)
      return read.result(reply, entity)
    end,
  }
end

-- The pages of an encoded result, split between UTF-8 characters, or nil and
-- "too_large" when it is bigger than a read may return.
function M.pages(value)
  local ok, encoded = pcall(codec.encode, value)
  if not ok then
    return nil, "invalid_response"
  end
  if #encoded > contract.DATA_MAX_BYTES then
    return nil, "too_large"
  end
  local pages, first = {}, 1
  repeat
    local last = math.min(first + contract.DATA_PAGE_BYTES - 1, #encoded)
    -- Never end a page inside a character: step back over continuation bytes.
    while last < #encoded and last > first and encoded:byte(last + 1) >= 0x80 and encoded:byte(last + 1) < 0xC0 do
      last = last - 1
    end
    pages[#pages + 1] = encoded:sub(first, last)
    first = last + 1
  until first > #encoded
  return pages
end

return M
