-- Browse thumbnails at Home Assistant's own addresses. Those need its token,
-- so only the Coordinator reads them: a browsed item carries an opaque ID in
-- place of the address, and a child asks for the pictures of the rows a touch
-- screen shows. Each is saved like Now Playing artwork and served by the
-- controller, so no Home Assistant address or token reaches a touch screen.
-- Only the Coordinator loads this module.
local Artwork = require("ha.media-artwork")
local codec = require("ha.codec")
local deferred = require("deferred")

local Images = {}
Images.__index = Images

-- Larger than a browse thumbnail, small enough for the controller.
local MAX_BYTES = 1048576
-- The most saved thumbnails; the least recently shown goes first.
local MAX_FILES = 256
-- The most addresses kept per player before they start over.
local MAX_PATHS = 8192
-- A thumbnail that failed is read again at most this often.
local RETRY_MS = 60000

function Images.new(connection)
  local self = setmetatable({
    connection = connection,
    paths = {},
    files = {},
    count = 0,
    shown = 0,
    reading = {},
    failed = {},
    prefix = "thumb-" .. tostring(C4:GetDeviceID()) .. "-",
  }, Images)
  Artwork.sweep(self.prefix)
  return self
end

local function token(self)
  return self.connection.config and self.connection.config.token
end

-- The ID a child uses for a thumbnail at `path` on `entity`'s browse screens.
function Images:register(entity, path)
  local secret = token(self)
  if self.destroyed or not secret then
    return nil
  end
  local id = C4:Hash("SHA256", secret .. "\0" .. entity .. "\0" .. path, { return_encoding = "HEX" }):lower():sub(1, 32)
  local known = self.paths[entity]
  if not known or known.size >= MAX_PATHS then
    known = { size = 0, ids = {} }
    self.paths[entity] = known
  end
  if not known.ids[id] then
    known.ids[id] = path
    known.size = known.size + 1
  end
  return id
end

function Images:_evict()
  while self.count > MAX_FILES do
    local oldestKey, oldest
    for key, file in pairs(self.files) do
      if not oldest or file.shown < oldest.shown then
        oldestKey, oldest = key, file
      end
    end
    self.files[oldestKey] = nil
    self.count = self.count - 1
    Artwork.remove(oldest.name)
  end
end

function Images:_read(key, path)
  if self.reading[key] then
    return self.reading[key]
  end
  local result = deferred.new()
  self.reading[key] = result
  local function done(address)
    self.reading[key] = nil
    if address then
      result:resolve(address)
    else
      self.failed[key] = C4:GetTime() + RETRY_MS
      result:reject({ kind = "unavailable" })
    end
  end
  self.connection:readImage(path, MAX_BYTES):next(function(body)
    local secret = token(self)
    if self.destroyed or not secret then
      return done(nil)
    end
    local name, address = Artwork.save(self.prefix, secret, key, body)
    if not name then
      return done(nil)
    end
    self.files[key] = { name = name, address = address, shown = self.shown }
    self.count = self.count + 1
    self:_evict()
    done(address)
  end, function()
    done(nil)
  end)
  return result
end

-- The controller addresses of the thumbnails with these IDs, by ID, once each
-- is saved or has failed. IDs this player's browsing did not give are left out.
function Images:fetch(entity, ids)
  local result = deferred.new()
  local found, waiting = {}, 1
  local known = self.paths[entity]
  local function settle()
    waiting = waiting - 1
    if waiting == 0 then
      result:resolve(codec.object(found))
    end
  end
  for _, id in ipairs(ids) do
    local path = known and known.ids[id]
    local key = path and entity .. "\0" .. path
    local file = key and self.files[key]
    self.shown = self.shown + 1
    if file then
      file.shown = self.shown
      found[id] = file.address
    elseif key and not self.destroyed and not (self.failed[key] and C4:GetTime() < self.failed[key]) then
      waiting = waiting + 1
      self:_read(key, path):next(function(address)
        found[id] = address
        settle()
      end, settle)
    end
  end
  settle()
  return result
end

function Images:destroy()
  self.destroyed = true
  for _, file in pairs(self.files) do
    Artwork.remove(file.name)
  end
  self.files, self.count, self.paths = {}, 0, {}
end

return Images
