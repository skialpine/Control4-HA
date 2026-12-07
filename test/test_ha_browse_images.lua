local T = require("testlib")
local deferred = require("deferred")
local F = require("c4_fixtures")
require("ha_shim")
local Images = require("ha.browse-images")

local PNG = "\137PNG\r\n\26\nfixture-png"
local folder = ShimFiles("C4Z/www")
local reads = {}
local connection = {
  config = { token = "fixture-token" },
  readImage = function(_, path, maxBytes)
    local pending = deferred.new()
    reads[#reads + 1] = { path = path, maxBytes = maxBytes, pending = pending }
    return pending
  end,
}
local savedName = C4.GetDriverFileName
C4.GetDriverFileName = function()
  return "HA.Coordinator.c4z"
end
local function count()
  local n = 0
  for name in pairs(folder) do
    if name:find("^thumb%-") then
      n = n + 1
    end
  end
  return n
end
local function fetched(images, entity, ids)
  local outcome
  images:fetch(entity, ids):next(function(found)
    outcome = found
  end)
  return function()
    return outcome
  end
end

T.section("Startup sweeps only this Coordinator's leftover thumbnails")
folder["thumb-12345-old.png"] = "stale"
folder["thumb-999-other.png"] = "another Coordinator's"
folder["artwork-12345-now.jpg"] = "Now Playing's"
local images = Images.new(connection)
T.eq("its own leftover is deleted and nothing else", {
  folder["thumb-12345-old.png"],
  folder["thumb-999-other.png"],
  folder["artwork-12345-now.jpg"],
}, { nil, "another Coordinator's", "Now Playing's" })
folder["thumb-999-other.png"], folder["artwork-12345-now.jpg"] = nil, nil

T.section("A thumbnail at Home Assistant's own path is read by the Coordinator and served by the controller")
local LOGO = "/api/brands/integration/radio_browser/logo.png"
local id = images:register("media_player.lab", LOGO)
T.truthy("a player's path gets an opaque ID", type(id) == "string" and #id == 32 and id:match("^%x+$"))
T.eq("the same path keeps its ID", images:register("media_player.lab", LOGO), id)
T.truthy("another player's ID for it differs", images:register("media_player.other", LOGO) ~= id)
local first = fetched(images, "media_player.lab", { id })
local second = fetched(images, "media_player.lab", { id })
T.eq("it is read once, from that path, with a size limit", { #reads, reads[1].path, reads[1].maxBytes }, {
  1,
  LOGO,
  1048576,
})
reads[1].pending:resolve(PNG)
local address = first()[id]
T.truthy(
  "the address is in this package's www folder",
  type(address) == "string" and address:match("^controller://driver/HA%.Coordinator/thumb%-12345%-%x+%.png$")
)
T.eq("both asks get it", second()[id], address)
local name = address:match("([^/]+)$")
T.eq("the file holds the picture", folder[name], PNG)
T.falsy("the name shows neither the token nor the path", name:find("fixture", 1, true) or name:find("brands", 1, true))
T.eq(
  "a saved thumbnail is given without reading it again",
  { fetched(images, "media_player.lab", { id })()[id], #reads },
  {
    address,
    1,
  }
)

T.section("A player gets only the thumbnails its own browsing gave")
T.eq("another player's ID is not read or served", { next(fetched(images, "media_player.other", { id })()), #reads }, {
  nil,
  1,
})
T.eq("nor is an ID browsing never gave", next(fetched(images, "media_player.lab", { string.rep("f", 32) })()), nil)

T.section("A thumbnail that fails is left out and read again a minute on")
local clock = F.virtualClock()
local broken = images:register("media_player.lab", "/api/media_player_proxy/media_player.lab/browse_media/x/1")
local failed = fetched(images, "media_player.lab", { broken, id })
reads[2].pending:resolve("<html>not a picture</html>")
T.eq("a reply that is not a picture is left out; the others still come", { failed()[broken], failed()[id] }, {
  nil,
  address,
})
fetched(images, "media_player.lab", { broken })
T.eq("within the minute it is not read again", #reads, 2)
clock.run(60000)
local retried = fetched(images, "media_player.lab", { broken })
reads[3].pending:reject({ kind = "not_found" })
T.eq("a minute on it is read again, and a refusal is left out too", { #reads, next(retried()) }, { 3, nil })
clock.restore()

T.section("The least recently shown thumbnails go once too many are kept")
local ids = {}
for i = 1, 256 do
  ids[i] = images:register("media_player.lab", "/api/thumb/" .. i)
  fetched(images, "media_player.lab", { ids[i] })
  reads[#reads].pending:resolve(PNG .. i)
end
T.eq("at most 256 are kept", count(), 256)
T.eq("the first, shown least recently, went first", folder[name], nil)
T.eq("a recent one is still served without reading it", {
  fetched(images, "media_player.lab", { ids[256] })()[ids[256]] ~= nil,
  #reads,
}, { true, 3 + 256 })

T.section("Removing the Coordinator deletes its thumbnails")
images:destroy()
T.eq("no thumbnail file is left", count(), 0)
T.eq("and nothing is given afterwards", { images:register("media_player.lab", LOGO) }, {})

C4.GetDriverFileName = savedName
T.finish()
