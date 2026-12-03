-- The queue on the room's Now Playing screen. A Music Assistant player's queue
-- comes from Home Assistant's music_assistant.get_queue: the playing item and
-- what plays after it, which the homeowner can choose to play. Before Home
-- Assistant 2026.12 that action returns only the playing and next items, so
-- the room shows those. Any other player shows only what it plays now.
local codec = require("ha.codec")
local log = require("lib.logging")
local xml = require("ha.msp-xml")

local M = {}

-- The upcoming items a room's queue shows.
local UPCOMING = 50

local escape, element, shown = xml.escape, xml.element, xml.shown

local function timeLabel(seconds)
  if type(seconds) ~= "number" or seconds <= 0 then
    return nil
  end
  if seconds >= 3600 then
    return string.format("%d:%02d:%02d", math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60)
  end
  return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

-- Every row carries a picture, as the SDK's queue does: an item without one
-- shows the player's icon.
local ICON = "controller://driver/HA.Media.Player/icons/device/experience_"
local function pictures(image)
  if image then
    return '<image_list width="512" height="512">' .. escape(image) .. "</image_list>"
  end
  local sizes = {}
  for _, size in ipairs({ 70, 90, 300, 512 }) do
    sizes[#sizes + 1] = '<image_list width="'
      .. size
      .. '" height="'
      .. size
      .. '">'
      .. ICON
      .. size
      .. ".png</image_list>"
  end
  return table.concat(sizes)
end

local function header(title)
  return "<item>" .. element("title", title) .. pictures() .. element("isHeader", "true") .. "</item>"
end

-- An item's row; one the homeowner may choose plays when chosen.
local function row(item, image, choosable)
  return "<item>"
    .. element("title", shown(item.title))
    .. element("subtitle", item.artist and shown(item.artist))
    .. pictures(image)
    .. element("duration", timeLabel(item.duration))
    .. element("qid", choosable and item.id or nil)
    .. element("default_action", choosable and item.id and "PlayQueueItem" or nil)
    .. "</item>"
end

-- The queue of `owner`'s player. `publish` shows the rooms the queue again
-- once Home Assistant has answered.
function M.install(owner, publish)
  -- The queue the player plays from, whether Home Assistant returns its
  -- items, its last reply and where that reply's items start, and the
  -- pictures read for it.
  local queueId, listsItems, kept, offset, images = nil, nil, nil, 0, {}
  local reading, again, seen

  local function imageOf(item)
    return item.image or (item.image_id and images[item.image_id]) or nil
  end

  -- The rows of the queue, from Music Assistant's last reply or, without one,
  -- what the player reports.
  local function rows(state)
    local current, upcoming = nil, {}
    if kept and kept.current then
      current = kept.current
      if kept.items then
        local index = kept.current_index or 0
        for i, item in ipairs(kept.items) do
          if offset + i - 1 > index and item.id and #upcoming < UPCOMING then
            upcoming[#upcoming + 1] = item
          end
        end
      elseif kept.next then
        upcoming[1] = kept.next
      end
    elseif state and state.title ~= "" then
      current = { title = state.title, artist = state.artist ~= "" and state.artist or nil, duration = state.duration }
      current.image = state.artwork ~= "" and state.artwork or nil
    end
    if not current then
      return "<List></List>"
    end
    local list = { header("Now playing"), row(current, imageOf(current), false) }
    if #upcoming > 0 then
      list[#list + 1] = header("Up next")
      for _, item in ipairs(upcoming) do
        list[#list + 1] = row(item, imageOf(item), true)
      end
    end
    return "<List>" .. table.concat(list) .. "</List>", 1
  end

  local fetch

  -- The pictures of a reply that Home Assistant serves itself, read through
  -- the Coordinator once each, then `done`.
  local function readPictures(reply, done)
    local wanted = {}
    for _, item in ipairs(reply.items or { reply.current, reply.next }) do
      local id = type(item) == "table" and item.image_id
      if id and images[id] == nil then
        images[id] = false
        wanted[#wanted + 1] = id
      end
    end
    if #wanted == 0 then
      return done()
    end
    -- A picture not read now is asked for again when the queue is next read.
    owner:read("thumbnails", { ids = codec.array(wanted) }):next(function(found)
      for _, id in ipairs(wanted) do
        images[id] = type(found) == "table" and type(found[id]) == "string" and found[id] or nil
      end
      done()
    end, function()
      for _, id in ipairs(wanted) do
        images[id] = nil
      end
      done()
    end)
  end

  local function finished()
    reading = false
    if again then
      again = false
      return fetch()
    end
    publish()
  end

  -- Reads the queue, from where the playing item was, then shows it.
  function fetch(moved)
    if reading then
      again = true
      return
    end
    reading = true
    local parameters = listsItems ~= false and { limit = UPCOMING + 1, offset = offset } or {}
    local readFor = queueId
    -- A reply for a queue the player has left since is dropped; the queue it
    -- plays now, if any, is read instead.
    local function left()
      if queueId == readFor then
        return false
      end
      reading, again = false, false
      if queueId then
        fetch()
      end
      return true
    end
    owner:read("get_queue", parameters):next(function(reply)
      if left() then
        return
      end
      if type(reply) ~= "table" then
        kept = nil
        return finished()
      end
      listsItems = reply.items ~= nil
      local index = reply.current_index
      -- The playing item moved out of the items read, or far enough into them
      -- that fewer than half the upcoming items show: read from it once.
      local short = index and index > offset + UPCOMING / 2 and offset + #(reply.items or {}) < (reply.total or 0)
      if reply.items and index and not moved and (index < offset or index > offset + #reply.items - 1 or short) then
        offset, reading = index, false
        return fetch(true)
      end
      kept = reply
      readPictures(reply, finished)
    end, function(failure)
      if left() then
        return
      end
      local kind = type(failure) == "table" and failure.kind
      if kind == "unsupported" and parameters.limit then
        -- Home Assistant before 2026.12 takes no limit and returns no items.
        listsItems, reading = false, false
        return fetch()
      end
      log:trace("Queue not read: %s", tostring(kind))
      kept = nil
      finished()
    end)
  end

  local queue = {}

  -- The rows to show now. A player with a Music Assistant queue reads it again
  -- when its item, shuffle, repeat or state changes, or when a room opens Now
  -- Playing (`asked`).
  function queue.show(state, asked)
    local id = state and state.queue
    if id ~= queueId then
      queueId, kept, offset, images, seen, listsItems = id, nil, 0, {}, nil, nil
    end
    if not id then
      return rows(state)
    end
    local fingerprint = table.concat({
      state.item or state.title or "",
      tostring(state.shuffle),
      state.repeatMode or "",
      state.state or "",
    }, "\n")
    if asked or fingerprint ~= seen then
      seen = fingerprint
      fetch()
    end
    return rows(state)
  end

  -- Plays an item of the queue; returns a promise.
  function queue.play(id)
    return owner:read("play_queue_item", { queue_item_id = id }):next(function(result)
      queue.refresh()
      return result
    end)
  end

  -- Reads the queue again, as after the homeowner adds to it.
  function queue.refresh()
    if queueId then
      fetch()
    end
  end

  return queue
end

return M
