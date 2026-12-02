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

-- Words in a picture address's query that mark a login or a signature.
local PRIVATE_QUERY = { "token", "sig", "auth", "key", "pass", "secret", "session", "credential" }

-- How the room may show a browsed item's thumbnail: a public address as it
-- is, or Home Assistant's own address as an ID only the Coordinator can read.
-- An address that carries a login or a signature is not shown at all.
local function thumbnail(value, entity, context)
  if type(value) ~= "string" or value == "" or #value > 4096 or value:find("[%c%s]") then
    return nil
  end
  local origin = context.origin
  if origin and value:sub(1, #origin + 1):lower() == origin:lower() .. "/" then
    value = value:sub(#origin + 1)
  end
  if value:match("^/[^/]") then
    return nil, context.images and context.images:register(entity, value) or nil
  end
  local authority = value:match("^[Hh][Tt][Tt][Pp][Ss]?://([^/?#]*)")
  if not authority or authority == "" or authority:find("@", 1, true) then
    return nil
  end
  local query = (value:match("%?([^#]*)") or ""):lower()
  for name in query:gmatch("([^&=]+)=?[^&]*") do
    for _, word in ipairs(PRIVATE_QUERY) do
      if name:find(word, 1, true) then
        return nil
      end
    end
  end
  return value
end

-- The parts of a browsed item the room's lists use. Home Assistant also sends
-- search and child-class hints; leaving them out lets larger folders fit.
local BROWSE_KEYS = { "title", "media_class", "media_content_id", "media_content_type", "can_play", "can_expand" }
local function browseItem(node, entity, context)
  local item = {}
  for _, key in ipairs(BROWSE_KEYS) do
    if node[key] ~= codec.null then
      item[key] = node[key]
    end
  end
  item.image, item.image_id = thumbnail(node.thumbnail, entity, context)
  return codec.object(item)
end

local function imageIds(ids)
  if not codec.isArray(ids) or #ids < 1 or #ids > 64 then
    return false
  end
  for _, id in ipairs(ids) do
    if type(id) ~= "string" or not id:match("^%x+$") or #id ~= 32 then
      return false
    end
  end
  return true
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
    result = function(reply, entity, context)
      if not codec.isObject(reply) then
        return nil
      end
      local folder = browseItem(reply, entity, context)
      local children = {}
      for _, child in ipairs(codec.isArray(reply.children) and reply.children or {}) do
        if codec.isObject(child) then
          children[#children + 1] = browseItem(child, entity, context)
        end
      end
      folder.children = codec.array(children)
      return folder
    end,
  },
  -- The controller addresses of browse thumbnails, by the IDs browsing gave.
  thumbnails = {
    domain = "media_player",
    keys = { ids = true },
    valid = function(p)
      return imageIds(p.ids)
    end,
    fetch = function(entity, p, context)
      return context.images:fetch(entity, p.ids)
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
  -- `context` holds the Coordinator's thumbnail store and Home Assistant's
  -- address. A read that Home Assistant answers has an rpc; one the
  -- Coordinator answers itself has fetch.
  if read.fetch then
    return {
      fetch = function(context)
        return read.fetch(entity, parameters, context)
      end,
    }
  end
  return {
    rpc = read.request(entity, parameters),
    result = function(reply, context)
      return read.result(reply, entity, context or {})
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
