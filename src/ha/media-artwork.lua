-- Now Playing artwork, served by the controller so every touch screen and app
-- shows it wherever it is and whatever certificate Home Assistant uses. The
-- Coordinator reads each player's picture through its own Home Assistant
-- connection and keeps at most one file per player in its package's www
-- folder, which the controller serves to Navigator.
--
-- The controller serves package files to the home network without a login, so
-- each file's name is a hash of the player and picture salted with the HA
-- token: only a Navigator handed the address can find it. A file lives only
-- while its player shows that picture, and two players showing the same
-- picture keep separate files.
local log = require("lib.logging")

local Artwork = {}
Artwork.__index = Artwork

local DIR = "www"
-- Larger than any cover Home Assistant serves, small enough for the controller.
local MAX_BYTES = 2097152
-- Home Assistant reports a player's state on every attribute change, so a
-- picture that failed is read again at most this often, not on each report.
local RETRY_MS = 60000
local formats = {
  { "\255\216\255", "jpg" },
  { "\137PNG\r\n\26\n", "png" },
  { "GIF87a", "gif" },
  { "GIF89a", "gif" },
}

local function format(body)
  for _, row in ipairs(formats) do
    if body:sub(1, #row[1]) == row[1] then
      return row[2]
    end
  end
end

-- The folder name the controller serves this package under. A Coordinator
-- updated in place keeps its original file name, so it is read, not assumed.
local function package()
  local name = C4.GetDriverFileName and C4:GetDriverFileName()
  return type(name) == "string" and name:match("^(.+)%.c4z$") or nil
end

local function inFolder(work)
  local ok, result = pcall(function()
    if C4:FileSetDir("C4Z", DIR) == false then
      return nil
    end
    return work()
  end)
  return ok and result or nil
end

local function debug(message, ...)
  if log:isEnabled() and log:getLogLevel() >= log.LogLevel.DEBUG then
    pcall(log.debug, log, message, ...)
  end
end

-- Saves a picture as a controller-served file named from a hash of the token,
-- `key` and the picture, and returns its name and address, or nil when it is
-- not a JPEG, PNG or GIF or could not be saved. Browse thumbnails use it too.
function Artwork.save(prefix, token, key, body)
  local root = package()
  local kind = type(body) == "string" and format(body)
  if not root or not kind then
    return nil
  end
  local salted = token .. "\0" .. key .. "\0" .. body
  local name = prefix .. C4:Hash("SHA256", salted, { return_encoding = "HEX" }):lower():sub(1, 32) .. "." .. kind
  local written = inFolder(function()
    FileWrite(name, body, true)
    return FileRead(name) == body
  end)
  if not written then
    Artwork.remove(name)
    return nil
  end
  return name, "controller://driver/" .. root .. "/" .. name
end

function Artwork.remove(name)
  inFolder(function()
    return C4:FileDelete(name)
  end)
end

-- Deletes the files a power cut or crash left behind under `prefix`.
function Artwork.sweep(prefix)
  inFolder(function()
    for _, name in pairs(C4:FileList() or {}) do
      if type(name) == "string" and name:sub(1, #prefix) == prefix then
        C4:FileDelete(name)
      end
    end
    return true
  end)
end

function Artwork.new(connection, ready)
  local self = setmetatable({
    connection = connection,
    ready = ready,
    players = {},
    prefix = "artwork-" .. tostring(C4:GetDeviceID()) .. "-",
  }, Artwork)
  -- A power cut or crash can leave a file behind; only this Coordinator's go.
  Artwork.sweep(self.prefix)
  return self
end

-- The controller address of the player's current picture, or nil while there
-- is none or it is still being read. `picture` is Home Assistant's picture
-- field: it only marks a new picture and is never fetched or shown.
function Artwork:address(entityId, picture)
  if self.destroyed then
    return nil
  end
  if type(picture) ~= "string" or picture == "" then
    self:forget(entityId)
    return nil
  end
  local player = self.players[entityId]
  if player and player.picture == picture and not (player.retryAt and C4:GetTime() >= player.retryAt) then
    return player.address
  end
  self:_read(entityId, picture)
  return nil
end

function Artwork:_read(entityId, picture)
  local root = package()
  local token = self.connection.config and self.connection.config.token
  self:forget(entityId)
  local player = { picture = picture }
  self.players[entityId] = player
  if not root or not token then
    return
  end
  -- A picture that was not saved is read again on the first report a minute on.
  local function failed(message, ...)
    player.retryAt = C4:GetTime() + RETRY_MS
    debug(message, entityId, ...)
  end
  self.connection:readMediaImage(entityId, MAX_BYTES):next(function(body)
    if self.destroyed or self.players[entityId] ~= player then
      return
    end
    local name, address = Artwork.save(self.prefix, token, entityId, body)
    if not name then
      return failed("Now Playing artwork for %s is not a JPEG, PNG or GIF, or could not be saved")
    end
    player.file, player.address = name, address
    self.ready(entityId)
  end, function(failure)
    failed("Now Playing artwork for %s was not read: %s", tostring(failure and failure.kind))
  end)
end

-- Deletes the player's picture, when it stops playing or is no longer used.
function Artwork:forget(entityId)
  local player = self.players[entityId]
  self.players[entityId] = nil
  if player and player.file then
    Artwork.remove(player.file)
  end
end

function Artwork:clear()
  for entityId in pairs(self.players) do
    self:forget(entityId)
  end
end

function Artwork:destroy()
  self:clear()
  self.destroyed = true
end

return Artwork
