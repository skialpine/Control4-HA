-- Reads that return data from Home Assistant for a child driver: browsing,
-- search and the queue, a lock's history and integration, and the requests
-- Home Assistant offers only beside them: playing an item of the queue and
-- setting or clearing a lock's user codes. The Coordinator runs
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
    -- As the server reads it: %74oken is token.
    name = name
      :gsub("%%(%x%x)", function(hex)
        return string.char(tonumber(hex, 16))
      end)
      :lower()
    for _, word in ipairs(PRIVATE_QUERY) do
      if name:find(word, 1, true) then
        return nil
      end
    end
  end
  return value
end

-- The parts of a browsed item the room's lists use. Home Assistant also sends
-- search and child-class hints; the Coordinator keeps only these.
local BROWSE_KEYS =
  { "title", "media_class", "media_content_id", "media_content_type", "can_play", "can_expand", "thumbnail" }
local function keptItem(node)
  local item = {}
  for _, key in ipairs(BROWSE_KEYS) do
    if node[key] ~= codec.null then
      item[key] = node[key]
    end
  end
  return item
end

-- An item as the room gets it: its thumbnail as a public address or an ID.
local function browseItem(kept, entity, context)
  local item = {}
  for key, value in pairs(kept) do
    if key ~= "thumbnail" then
      item[key] = value
    end
  end
  item.image, item.image_id = thumbnail(kept.thumbnail, entity, context)
  return codec.object(item)
end

-- The most rows a child asks for at once.
local PAGE_MAX = 200
local function position(value, most)
  return value == nil or (type(value) == "number" and value == math.floor(value) and value >= 0 and value <= most)
end

-- A list Home Assistant returns whole, kept with only the parts rooms use:
-- the folder's own details and its items, from `rows`.
local function keepList(reply, rows)
  if not codec.isObject(reply) then
    return nil
  end
  local folder, children = keptItem(reply), {}
  for _, child in ipairs(codec.isArray(rows) and rows or {}) do
    if codec.isObject(child) then
      children[#children + 1] = keptItem(child)
    end
  end
  folder.children = children
  return folder
end

-- The rows of a kept list from `start`, at most `count`, with its length.
local function slice(folder, entity, p, context)
  local page = browseItem(folder, entity, context)
  local start = p.start or 0
  local rows = {}
  for i = start + 1, math.min(#folder.children, start + (p.count or PAGE_MAX)) do
    rows[#rows + 1] = browseItem(folder.children[i], entity, context)
  end
  page.children = codec.array(rows)
  page.children_total = #folder.children
  page.start = start
  return page
end

-- A touch screen opening a list sees it as Home Assistant has it now; its
-- later pages come from the kept list.
local function fresh(p)
  return (p.start or 0) == 0
end

-- The media classes a search may be narrowed to.
local SEARCH_CLASSES = { artist = true, album = true, track = true, playlist = true, podcast = true }
local function searchClasses(classes)
  if classes == nil then
    return true
  end
  if not codec.isArray(classes) or #classes ~= 1 then
    return false
  end
  return SEARCH_CLASSES[classes[1]] == true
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

-- The most queue items a child asks for at once.
local QUEUE_MAX = 100

local function whole(value)
  return type(value) == "number" and value == math.floor(value) and value >= 0 and value or nil
end

local function name(value)
  return type(value) == "string" and value ~= "" and #value <= 1024 and value or nil
end

-- A queue item as a room's list shows it: its ID, title, artists, length and
-- picture, which is vetted like a browsed item's.
local function queueItem(item, entity, context)
  if not codec.isObject(item) or type(item.queue_item_id) ~= "string" or #item.queue_item_id > 64 then
    return nil
  end
  local media = codec.isObject(item.media_item) and item.media_item or {}
  local artists = {}
  for _, artist in ipairs(codec.isArray(media.artists) and media.artists or {}) do
    artists[#artists + 1] = codec.isObject(artist) and name(artist.name) or nil
  end
  local album = codec.isObject(media.album) and media.album or {}
  local picture = name(media.image) or name(album.image)
  local kept = {
    id = item.queue_item_id,
    title = name(media.name) or name(item.stream_title) or name(item.name),
    artist = #artists > 0 and table.concat(artists, ", ") or nil,
    duration = whole(item.duration),
  }
  kept.image, kept.image_id = thumbnail(picture, entity, context)
  return codec.object(kept)
end

-- The integrations whose locks take user codes by slot, and the actions each
-- names for them. Matter stores a user per slot with one PIN credential.
local CODE_INTEGRATIONS = { zwave_js = true, zha = true, matter = true }
local function codeSlot(value)
  return type(value) == "number" and value == math.floor(value) and value >= 1 and value <= 250
end
local function pin(value)
  return type(value) == "string" and value:match("^%d+$") ~= nil and #value >= 4 and #value <= 10
end
local function lockService(entity, domain, service, data, response)
  return {
    type = "call_service",
    domain = domain,
    service = service,
    service_data = data,
    target = { entity_id = entity },
    return_response = response or nil,
  }
end
local function done()
  return codec.object({ done = true })
end

-- The most changes a lock's history returns, newest first: enough for the
-- Lock's 50 settled changes with the moves between them.
local HISTORY_MAX = 200

-- Each read: the entity domain it serves, the parameters it takes and checks,
-- the Home Assistant request it makes and the part of the reply it returns.
local READS = {
  -- A media player's library, one level at a time. Home Assistant returns a
  -- whole folder, which the Coordinator keeps (see M.folders); the child gets
  -- the page of rows from `start`, at most `count`, with the folder's length.
  browse_media = {
    domain = "media_player",
    keys = { media_content_id = true, media_content_type = true, start = true, count = true },
    valid = function(p)
      return text(p.media_content_id, 4096)
        and text(p.media_content_type, 255)
        and position(p.start, 1000000)
        and position(p.count, PAGE_MAX)
    end,
    request = function(entity, p)
      return {
        type = "media_player/browse_media",
        entity_id = entity,
        media_content_id = p.media_content_id,
        media_content_type = p.media_content_type,
      }
    end,
    key = function(entity, p)
      return table.concat({ entity, p.media_content_id or "", p.media_content_type or "" }, "\0")
    end,
    fresh = fresh,
    keep = function(reply)
      return keepList(reply, codec.isObject(reply) and reply.children)
    end,
    slice = slice,
  },
  -- A media player's search, kept and paged like a folder.
  search_media = {
    domain = "media_player",
    keys = { search_query = true, media_filter_classes = true, start = true, count = true },
    valid = function(p)
      return type(p.search_query) == "string"
        and p.search_query ~= ""
        and #p.search_query <= 256
        and searchClasses(p.media_filter_classes)
        and position(p.start, 1000000)
        and position(p.count, PAGE_MAX)
    end,
    request = function(entity, p)
      return {
        type = "media_player/search_media",
        entity_id = entity,
        search_query = p.search_query,
        media_filter_classes = p.media_filter_classes,
      }
    end,
    key = function(entity, p)
      local class = p.media_filter_classes and p.media_filter_classes[1] or ""
      return table.concat({ "search", entity, p.search_query, class }, "\0")
    end,
    fresh = fresh,
    keep = function(reply)
      return keepList(reply, codec.isObject(reply) and reply.result)
    end,
    slice = slice,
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
  -- A Music Assistant player's queue: the playing and next items and, where
  -- Home Assistant returns them (2026.12 and later), `limit` items from
  -- `offset`. Each item keeps only what a room's queue list shows.
  get_queue = {
    domain = "media_player",
    keys = { limit = true, offset = true },
    valid = function(p)
      return position(p.limit, QUEUE_MAX)
        and (p.limit == nil or p.limit > 0)
        and position(p.offset, 1000000)
        and (p.offset == nil or p.limit ~= nil)
    end,
    request = function(entity, p)
      return {
        type = "call_service",
        domain = "music_assistant",
        service = "get_queue",
        service_data = p.limit and { limit = p.limit, offset = p.offset or 0 } or nil,
        target = { entity_id = entity },
        return_response = true,
      }
    end,
    result = function(reply, entity, context)
      local response = codec.isObject(reply) and reply.response
      local queue = codec.isObject(response) and response[entity]
      if not codec.isObject(queue) then
        return nil
      end
      local kept = codec.object({
        current_index = whole(queue.current_index),
        total = whole(queue.items),
        current = queueItem(queue.current_item, entity, context),
        next = queueItem(queue.next_item, entity, context),
      })
      if codec.isArray(queue.queue_items) then
        local items = {}
        for _, item in ipairs(queue.queue_items) do
          items[#items + 1] = queueItem(item, entity, context) or codec.object({})
        end
        kept.items = codec.array(items)
      end
      return kept
    end,
  },
  -- Plays an item of a Music Assistant player's queue (Home Assistant 2027.1
  -- and later).
  play_queue_item = {
    domain = "media_player",
    keys = { queue_item_id = true },
    valid = function(p)
      return type(p.queue_item_id) == "string" and p.queue_item_id:match("^[%w%-_]+$") ~= nil and #p.queue_item_id <= 64
    end,
    request = function(entity, p)
      return {
        type = "call_service",
        domain = "music_assistant",
        service = "play_queue_item",
        service_data = { queue_item_id = p.queue_item_id },
        target = { entity_id = entity },
      }
    end,
    result = function()
      return codec.object({ played = true })
    end,
  },
  -- The integration that provides a lock, when it is one whose codes the
  -- Lock can manage; an empty result otherwise, as for a lock with no registry
  -- entry, which get_entries answers with null rather than an error.
  lock_integration = {
    domain = "lock",
    keys = {},
    valid = function()
      return true
    end,
    request = function(entity)
      return { type = "config/entity_registry/get_entries", entity_ids = codec.array({ entity }) }
    end,
    result = function(reply, entity)
      local entry = codec.isObject(reply) and reply[entity]
      local platform = codec.isObject(entry) and entry.platform
      return codec.object({ integration = CODE_INTEGRATIONS[platform] and platform or nil })
    end,
  },
  -- A lock's changes since `since` (seconds since the epoch), newest first:
  -- the state, when it changed and who changed it, where the lock says.
  lock_history = {
    domain = "lock",
    keys = { since = true },
    valid = function(p)
      return type(p.since) == "number" and p.since == math.floor(p.since) and p.since >= 0 and p.since < 2 ^ 32
    end,
    request = function(entity, p)
      return {
        type = "history/history_during_period",
        start_time = os.date("!%Y-%m-%dT%H:%M:%SZ", p.since),
        entity_ids = codec.array({ entity }),
        minimal_response = false,
        no_attributes = false,
        significant_changes_only = false,
        -- Only changes in the window, not the state it started in.
        include_start_time_state = false,
      }
    end,
    result = function(reply, entity)
      local rows = codec.isObject(reply) and reply[entity]
      local changes = {}
      for index = codec.isArray(rows) and #rows or 0, 1, -1 do
        local row = rows[index]
        local at = codec.isObject(row) and (tonumber(row.lc) or tonumber(row.lu))
        if at and name(row.s) then
          local attributes = codec.isObject(row.a) and row.a or {}
          changes[#changes + 1] =
            codec.object({ state = row.s, at = math.floor(at), by = contract.lockChangedBy(attributes.changed_by) })
          if #changes == HISTORY_MAX then
            break
          end
        end
      end
      return codec.object({ changes = codec.array(changes) })
    end,
  },
  -- Sets the code in a lock's slot.
  lock_set_code = {
    domain = "lock",
    keys = { integration = true, slot = true, code = true },
    valid = function(p)
      return CODE_INTEGRATIONS[p.integration] == true and codeSlot(p.slot) and pin(p.code)
    end,
    request = function(entity, p)
      if p.integration == "zwave_js" then
        return lockService(entity, "zwave_js", "set_lock_usercode", { code_slot = p.slot, usercode = p.code })
      elseif p.integration == "zha" then
        return lockService(entity, "zha", "set_lock_user_code", { code_slot = p.slot, user_code = p.code })
      end
      return lockService(
        entity,
        "matter",
        "set_lock_credential",
        { credential_type = "pin", credential_data = p.code, user_index = p.slot },
        true
      )
    end,
    result = done,
  },
  -- Clears a lock's slot: its code, and on Matter the slot's user too.
  lock_clear_code = {
    domain = "lock",
    keys = { integration = true, slot = true },
    valid = function(p)
      return CODE_INTEGRATIONS[p.integration] == true and codeSlot(p.slot)
    end,
    request = function(entity, p)
      if p.integration == "zwave_js" then
        return lockService(entity, "zwave_js", "clear_lock_usercode", { code_slot = p.slot })
      elseif p.integration == "zha" then
        return lockService(entity, "zha", "clear_lock_user_code", { code_slot = p.slot })
      end
      return lockService(entity, "matter", "clear_lock_user", { user_index = p.slot })
    end,
    result = done,
  },
  -- Names a Matter lock's user in a slot, creating the user if needed.
  lock_set_user = {
    domain = "lock",
    keys = { slot = true, name = true },
    valid = function(p)
      return codeSlot(p.slot) and type(p.name) == "string" and #p.name <= 64
    end,
    request = function(entity, p)
      return lockService(entity, "matter", "set_lock_user", { user_index = p.slot, user_name = p.name })
    end,
    result = done,
  },
  -- Turns a ZHA lock's code in a slot on or off without clearing it.
  lock_enable_code = {
    domain = "lock",
    keys = { slot = true, enabled = true },
    valid = function(p)
      return codeSlot(p.slot) and type(p.enabled) == "boolean"
    end,
    request = function(entity, p)
      return lockService(entity, "zha", p.enabled and "enable_lock_user_code" or "disable_lock_user_code", {
        code_slot = p.slot,
      })
    end,
    result = done,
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
  if read.keep then
    return {
      rpc = read.request(entity, parameters),
      key = read.key(entity, parameters),
      fresh = read.fresh(parameters),
      keep = read.keep,
      slice = function(folder, context)
        return read.slice(folder, entity, parameters, context or {})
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

-- The folders the Coordinator keeps for paging: the most recent few, and no
-- more rows than a large library's biggest folders hold.
local KEEP_FOLDERS, KEEP_ROWS = 8, 50000
function M.folders()
  local kept, order, rows = {}, {}, 0
  local store = {}
  local function drop(index)
    local key = table.remove(order, index)
    rows = rows - #kept[key].children
    kept[key] = nil
  end
  function store.get(key)
    local folder = kept[key]
    if folder then
      store.put(key, folder)
    end
    return folder
  end
  function store.put(key, folder)
    for index, known in ipairs(order) do
      if known == key then
        drop(index)
        break
      end
    end
    kept[key] = folder
    order[#order + 1] = key
    rows = rows + #folder.children
    while #order > 1 and (#order > KEEP_FOLDERS or rows > KEEP_ROWS) do
      drop(1)
    end
  end
  function store.clear()
    kept, order, rows = {}, {}, 0
  end
  return store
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
