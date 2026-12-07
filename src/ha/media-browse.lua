-- The room's Browse, Favorites and Sources tabs for Media Player, and choosing
-- an item in Now Playing's queue (ha.media-queue). A player that
-- can browse lists Home Assistant's media library one folder at a time, read
-- through the Coordinator, and plays what the homeowner chooses. A player with
-- sources lists them, and one Home Assistant can search (Music Assistant)
-- searches. Each touch screen asks for its tabs when it opens the
-- player, so a player only shows the tabs it supports.
--
-- Navigator asks for a long list a page at a time. Home Assistant returns a
-- whole folder at once, so each touch screen's last folder is kept and later
-- pages come from it.
local codec = require("ha.codec")
local features = require("ha.media-features")
local log = require("lib.logging")
local xml = require("ha.msp-xml")
local values = require("lib.values")

local M = {}

-- Why a source can't be chosen, on Navigator and in Last Command Result.
M.SOURCE_UNAVAILABLE = "That source is not available on this player."

local PROXY = 5001
local SCREEN = "BrowseScreen"

local READ_FAILURES = {
  too_large = "This folder is too large to show here.",
  not_found = "This is no longer available in Home Assistant.",
  permission_denied = "Home Assistant does not allow this controller to browse this player.",
  timeout = "Home Assistant did not answer. Try again.",
  disconnected = "Home Assistant is not connected.",
  unbound = "Home Assistant is not connected.",
}

-- The touch screen's search filters (driver.xml) and the Home Assistant media
-- class each one asks for; All asks for none.
local SEARCH_CLASSES = {
  artists = "artist",
  albums = "album",
  tracks = "track",
  playlists = "playlist",
  podcasts = "podcast",
}

local RECENT_SEARCHES = 10
-- The commands that need the player's state to answer.
local NEEDS_PLAYER = { Browse = true, Search = true, PlayItem = true, SelectSource = true }

-- The most pictures one thumbnails read may ask for (ha.data-reads).
local THUMBNAIL_IDS = 64

local escape, element, shown = xml.escape, xml.element, xml.shown

-- Shows a failure in the player's notice on that touch screen.
local function notify(params, failure)
  C4:SendToProxy(PROXY, "SEND_EVENT", {
    NAME = "DriverNotification",
    EVTARGS = element("Id", "ActionFailed") .. element("Title", "Media Player") .. element("Message", failure),
    NAVID = params.NAVID,
    ROOMS = params.ROOMID,
  }, "COMMAND")
end

-- Answers a touch screen's request. Navigator shows a list's ERROR only as "No
-- results found", so a failure also shows its reason in the player's notice.
local function reply(params, data, failure)
  log:trace(
    "Navigator %s answered: %d bytes%s",
    tostring(params.NAVID),
    #(data or ""),
    failure and ", " .. failure or ""
  )
  C4:SendToProxy(PROXY, "DATA_RECEIVED", {
    NAVID = params.NAVID,
    SEQ = params.SEQ,
    DATA = data or "",
    ERROR = failure,
  })
  if failure then
    notify(params, failure)
  end
end

local function tab(id)
  return "<Tab>"
    .. element("Id", id)
    .. element("Name", id)
    .. element("IconId", "tab_" .. id:lower())
    .. element("ScreenId", SCREEN)
    .. "</Tab>"
end

-- The player's favorites folder at the top of its library, when it has one.
-- Home Assistant has no standard favorites, but players that keep them list
-- them there, by type or by ID.
local function favoritesIn(root)
  for _, child in ipairs(root and root.children or {}) do
    local kind, id = tostring(child.media_content_type or ""):lower(), tostring(child.media_content_id or ""):lower()
    if child.can_expand == true and (kind:find("favorite", 1, true) or id:find("favorite", 1, true)) then
      return child
    end
  end
end

local function row(state, item, image)
  -- Play is offered only when the player itself can play an item: some can
  -- browse a library but not play from it.
  local playable = item.can_play == true and features.has(state, "play_media")
  local folder = item.can_expand == true
  local actions = {}
  if folder then
    actions[#actions + 1] = "Open"
  end
  if playable then
    actions[#actions + 1] = "Play"
    if features.has(state, "media_enqueue") then
      actions[#actions + 1] = "PlayNext"
      actions[#actions + 1] = "AddToQueue"
    end
  end
  return "<item>"
    .. element("title", shown(item.title))
    .. (image and '<image_list width="512" height="512">' .. escape(image) .. "</image_list>" or "")
    .. element("cid", item.media_content_id)
    .. element("ctype", item.media_content_type)
    .. element("isLink", folder and "true" or nil)
    .. element("default_action", actions[1])
    .. element("actions_list", #actions > 0 and table.concat(actions, " ") or nil)
    .. "</item>"
end

-- The most rows asked of the Coordinator at once, and the rows a page holds
-- when Navigator does not say.
local PAGE_MAX, PAGE_ROWS = 200, 50

-- The rows Navigator asked for, counted from 1: from `start`, at most `count`.
local function window(args, total)
  local start = math.max(0, math.floor(tonumber(args.start) or 0))
  local count = math.max(0, math.floor(tonumber(args.count) or PAGE_ROWS))
  return start + 1, math.min(total or math.huge, start + count)
end

-- One page of a list of rows, with its full length for Navigator's scrolling.
local function page(rows, args)
  local first, last = window(args, #rows)
  local shownRows = {}
  for i = first, last do
    shownRows[#shownRows + 1] = rows[i]
  end
  return '<List length="' .. #rows .. '">' .. table.concat(shownRows) .. "</List>"
end

-- `played(image, before)` is told when an item with a picture is played, with
-- the fingerprint of what played before, and `played(nil)` if Home Assistant
-- refuses it. `queue` is the player's queue (ha.media-queue), which plays an
-- item the homeowner chooses in Now Playing.
function M.install(owner, played, queue)
  -- Each touch screen's last folder, and the player's favorites folder, both
  -- for the entity they were read from.
  local folders, favorites = {}, {}
  -- The player's recent searches, newest first, offered when the homeowner
  -- opens search.
  local searches = {}

  local function failed(params, failure)
    reply(params, "", READ_FAILURES[type(failure) == "table" and failure.kind] or "Home Assistant could not open this.")
  end

  -- A folder of the library as the Coordinator reads it: the top without an ID.
  local function folderOf(cid, ctype)
    return { read = "browse_media", media_content_id = cid, media_content_type = ctype }
  end

  -- Reads rows `first` to `last` of a folder or a search's results and passes
  -- on the list and the rows it has, or tells the touch screen why it could
  -- not, unless `otherwise` handles it. The Coordinator keeps the whole list;
  -- rows this touch screen already has are not asked for again.
  local function read(params, source, first, last, done, otherwise)
    otherwise = otherwise or function(failure)
      failed(params, failure)
    end
    local cid = source.media_content_id
    local key = table.concat({
      owner.entity or "",
      source.read,
      cid or "",
      source.media_content_type or source.search_query or "",
      source.class or "",
    }, "\n")
    local kept = folders[params.NAVID]
    local folder = kept and kept.key == key and kept.folder or nil
    local from = first
    if folder then
      last = math.min(last, folder.total)
      while from <= last and folder.children[from] do
        from = from + 1
      end
      if from > last then
        return done(folder, first, last)
      end
    end
    local parameters = {
      start = from - 1,
      count = math.max(1, math.min(PAGE_MAX, last - from + 1)),
    }
    if source.read == "search_media" then
      parameters.search_query = source.search_query
      parameters.media_filter_classes = source.class and codec.array({ source.class }) or nil
    else
      parameters.media_content_id = cid
      parameters.media_content_type = source.media_content_type
    end
    owner:read(source.read, parameters):next(function(response)
      if
        type(response) ~= "table"
        or type(response.children) ~= "table"
        or type(response.children_total) ~= "number"
        or type(response.start) ~= "number"
      then
        return otherwise({ kind = "invalid_response" })
      end
      -- The first rows are read fresh, so the folder starts over from them.
      if not folder or response.start == 0 then
        folder = { total = 0, children = {}, images = folder and folder.images or {} }
        folders[params.NAVID] = { key = key, folder = folder }
      end
      folder.total = response.children_total
      for index, item in ipairs(response.children) do
        folder.children[response.start + index] = item
      end
      if source.read == "browse_media" and not cid and response.start == 0 then
        favorites[owner.entity or ""] = favoritesIn(folder) or false
      end
      done(folder, first, math.min(last, folder.total))
    end, otherwise)
  end

  -- The picture of an item in the touch screen's kept folder.
  local function pictureOf(navid, cid)
    local kept = folders[navid]
    local folder = kept and kept.folder
    for _, item in pairs(folder and folder.children or {}) do
      if item.media_content_id == cid then
        return item.image or (item.image_id and folder.images and folder.images[item.image_id]) or nil
      end
    end
  end

  local function sources(state, params, args)
    local rows = {}
    for _, source in ipairs(state and state.sourceList or {}) do
      rows[#rows + 1] = "<item>"
        .. element("title", source)
        .. element("subtitle", source == state.source and "Current" or nil)
        .. element("cid", source)
        .. element("default_action", "SelectSource")
        .. "</item>"
    end
    reply(params, page(rows, args))
  end

  -- Answers with rows `first` to `last` of a kept list. A page's pictures at
  -- Home Assistant's own addresses come from the Coordinator; each is asked
  -- for once while the list is kept.
  local function show(state, params, folder, first, last)
    local items, images = folder.children, folder.images
    local function send()
      local rows = {}
      for i = first, last do
        local item = items[i]
        if item then
          rows[#rows + 1] = row(state, item, item.image or (item.image_id and images[item.image_id]) or nil)
        end
      end
      reply(params, '<List length="' .. folder.total .. '">' .. table.concat(rows) .. "</List>")
    end
    local wanted = {}
    for i = first, last do
      local id = items[i] and items[i].image_id
      if id and images[id] == nil then
        images[id] = false
        wanted[#wanted + 1] = id
      end
    end
    if #wanted == 0 then
      return send()
    end
    -- The Coordinator reads up to THUMBNAIL_IDS pictures at once; the page
    -- shows once every read has answered.
    local left = math.ceil(#wanted / THUMBNAIL_IDS)
    local function settled()
      left = left - 1
      if left == 0 then
        send()
      end
    end
    for from = 1, #wanted, THUMBNAIL_IDS do
      local batch = { unpack(wanted, from, math.min(#wanted, from + THUMBNAIL_IDS - 1)) }
      owner:read("thumbnails", { ids = codec.array(batch) }):next(function(found)
        -- A picture not read now is asked for again when its row next shows.
        for _, id in ipairs(batch) do
          images[id] = type(found) == "table" and type(found[id]) == "string" and found[id] or nil
        end
        settled()
      end, function()
        for _, id in ipairs(batch) do
          images[id] = nil
        end
        settled()
      end)
    end
  end

  local function list(state, params, args)
    local first, last = window(args)
    local function open(cid, ctype)
      read(params, folderOf(cid, ctype), first, last, function(folder, _, shownLast)
        show(state, params, folder, first, shownLast)
      end)
    end
    if args.cid or args.tabId ~= "Favorites" then
      return open(args.cid, args.ctype)
    end
    local function openFavorites()
      local folder = favorites[owner.entity or ""]
      if not folder then
        return failed(params, { kind = "not_found" })
      end
      open(folder.media_content_id, folder.media_content_type)
    end
    if favorites[owner.entity or ""] == nil then
      return read(params, folderOf(), 1, PAGE_MAX, openFavorites)
    end
    openFavorites()
  end

  -- What the homeowner typed, in the filter they chose. Nothing typed lists
  -- nothing.
  local function search(state, params, args)
    if not features.has(state, "search_media") then
      return reply(params, "", "This player cannot search its media.")
    end
    local query = shown(args.search):match("^%s*(.-)%s*$")
    if query == "" then
      return reply(params, '<List length="0"></List>')
    end
    for i = #searches, 1, -1 do
      if searches[i] == query then
        table.remove(searches, i)
      end
    end
    table.insert(searches, 1, query)
    searches[RECENT_SEARCHES + 1] = nil
    local first, last = window(args)
    local source = {
      read = "search_media",
      search_query = query,
      class = SEARCH_CLASSES[args.search_filter],
    }
    read(params, source, first, last, function(folder, _, shownLast)
      show(state, params, folder, first, shownLast)
    end)
  end

  local function tabs(state, params)
    local found = {}
    local function send()
      reply(params, "<Tabs>" .. table.concat(found) .. "</Tabs>")
    end
    local canBrowse = features.has(state, "browse_media")
    if canBrowse then
      found[#found + 1] = tab("Browse")
    end
    if state and #state.sourceList > 0 then
      found[#found + 1] = tab("Sources")
    end
    if not canBrowse then
      return send()
    end
    -- Favorites shows only when the top of the library has them. The top is
    -- kept for this touch screen's Browse tab, which opens next.
    read(params, folderOf(), 1, PAGE_MAX, function()
      if favorites[owner.entity or ""] then
        table.insert(found, 2, tab("Favorites"))
      end
      send()
    end, send)
  end

  -- The homeowner's plays and source choices, counted so that only the latest
  -- of each reports a refusal; other commands sent meanwhile do not count.
  local plays, choices = 0, 0

  -- Plays an item and shows Now Playing at once, since a player can take
  -- seconds to start a stream; queued items leave the list open. A refusal
  -- that comes later shows in the player's notice.
  local function play(state, params, args)
    local service = {
      media_content_id = args.cid,
      media_content_type = args.ctype,
      enqueue = features.has(state, "media_enqueue") and args.enqueue or nil,
    }
    if not features.has(state, "play_media") or not args.cid or not args.ctype then
      return reply(params, "", "This player cannot play items from its library.")
    end
    -- The item's picture shows in Now Playing at once, and goes if refused.
    local image = not service.enqueue and played and pictureOf(params.NAVID, args.cid) or nil
    if image then
      played(image, state and state.item)
    end
    plays = plays + 1
    local this = plays
    local sent = owner:command("play_media", service, function(status)
      if status == "accepted" and service.enqueue and queue then
        queue.refresh()
      elseif status ~= "accepted" and this == plays then
        -- A refusal of an earlier choice leaves the homeowner's newer one be.
        if image then
          played(nil)
        end
        local result = values:getValue("Last Command Result")
        notify(params, result and result.value or "Home Assistant could not play this.")
      end
    end)
    if sent then
      reply(params, service.enqueue and "" or "<NextScreen>#nowplaying</NextScreen>")
    else
      if image then
        played(nil)
      end
      reply(params, "", "Home Assistant is not connected.")
    end
  end

  -- Plays the item of the queue the homeowner chose in Now Playing.
  local function playQueued(_, params, args)
    if not queue or type(args.qid) ~= "string" then
      return reply(params, "", "This is no longer in the queue.")
    end
    queue.play(args.qid):next(function()
      reply(params, "")
    end, function(failure)
      local kind = type(failure) == "table" and failure.kind
      reply(
        params,
        "",
        kind == "not_found" and "Choosing an item in the queue needs Home Assistant 2027.1 or later."
          or READ_FAILURES[kind]
          or "Home Assistant could not play this."
      )
    end)
  end

  local function selectSource(state, params, args)
    if not (state and args.cid and state.sources[args.cid]) then
      return reply(params, "", M.SOURCE_UNAVAILABLE)
    end
    choices = choices + 1
    local this = choices
    local sent = owner:command("select_source", { source = args.cid }, function(status)
      if this ~= choices then
        -- A newer choice answers for the homeowner.
        reply(params, "")
      elseif status == "accepted" then
        reply(params, "<NextScreen>#nowplaying</NextScreen>")
      else
        reply(params, "", "Home Assistant could not choose this source.")
      end
    end)
    if not sent then
      reply(params, "", "Home Assistant is not connected.")
    end
  end

  local commands = {
    GetTabs = function(state, params)
      tabs(state, params)
    end,
    Browse = function(state, params, args)
      if args.tabId == "Sources" then
        return sources(state, params, args)
      end
      if not features.has(state, "browse_media") then
        return reply(params, "", "This player cannot browse its media.")
      end
      list(state, params, args)
    end,
    Search = search,
    GetSearchHistory = function(_, params)
      local rows = {}
      for i, query in ipairs(searches) do
        rows[i] = "<item>" .. element("name", query) .. "</item>"
      end
      reply(params, "<List>" .. table.concat(rows) .. "</List>")
    end,
    OpenItem = function(_, params)
      reply(params, "<NextScreen>" .. SCREEN .. "</NextScreen>")
    end,
    PlayItem = play,
    PlayQueueItem = playQueued,
    SelectSource = selectSource,
  }

  -- Handles a Navigator's browse command, with the arguments its ARGS carried;
  -- returns whether it was one.
  return function(command, params, args, state)
    if command == "DESTROY_NAV" or command == "DESTROY_NAVIGATOR" then
      folders[params and params.NAVID or ""] = nil
      return false
    end
    local handler = commands[command]
    if not handler or not (params and params.NAVID) then
      return false
    end
    -- Without the player's state, its capabilities are unknown: say why
    -- rather than that the player cannot.
    if not state and NEEDS_PLAYER[command] then
      reply(params, "", READ_FAILURES.disconnected)
      return true
    end
    handler(state, params, args or {})
    return true
  end
end

return M
