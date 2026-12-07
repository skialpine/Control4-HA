local T = require("testlib")
local deferred = require("deferred")
local F = require("c4_fixtures")
require("ha_shim")
local Artwork = require("ha.media-artwork")

local JPEG = "\255\216\255\224fixture-jpeg"
local PNG = "\137PNG\r\n\26\nfixture-png"
local folder = ShimFiles("C4Z/www")
local reads = {}
local connection = {
  config = { token = "fixture-token" },
  readMediaImage = function(_, entityId, maxBytes)
    local pending = deferred.new()
    reads[#reads + 1] = { entity = entityId, maxBytes = maxBytes, pending = pending }
    return pending
  end,
}
local savedName = C4.GetDriverFileName
C4.GetDriverFileName = function()
  return "HA.Coordinator.c4z"
end
local function served(name, address, pattern)
  return T.check(name, type(address) == "string" and address:match(pattern) ~= nil, tostring(address))
end
local function files()
  local names = {}
  for name in pairs(folder) do
    names[#names + 1] = name
  end
  table.sort(names)
  return names
end

T.section("Startup sweeps only this Coordinator's leftover pictures")
folder["artwork-12345-old.jpg"] = "stale"
folder["artwork-999-other.jpg"] = "another Coordinator's"
folder["documentation.html"] = "kept"
local ready = {}
local artwork = Artwork.new(connection, function(entity)
  ready[#ready + 1] = entity
end)
T.eq("its own leftover is deleted and nothing else", files(), { "artwork-999-other.jpg", "documentation.html" })

T.section("A new picture is read through Home Assistant and served by the controller")
local picture = "/api/media_player_proxy/media_player.lab?token=0a1b&cache=1"
T.eq("nothing is shown while the picture is read", artwork:address("media_player.lab", picture), nil)
T.eq("the read names only the player, with a size limit", { reads[1].entity, reads[1].maxBytes }, {
  "media_player.lab",
  2097152,
})
T.eq(
  "the same picture is not read twice",
  (function()
    artwork:address("media_player.lab", picture)
    return #reads
  end)(),
  1
)
reads[1].pending:resolve(JPEG)
local address = artwork:address("media_player.lab", picture)
T.truthy(
  "the address is in this package's www folder",
  address:match("^controller://driver/HA%.Coordinator/artwork%-12345%-%x+%.jpg$")
)
T.eq("the drivers showing it are told", ready, { "media_player.lab" })
local name = address:match("([^/]+)$")
T.eq("the file holds the picture", folder[name], JPEG)
T.falsy("the name does not show the token", name:find("fixture-token", 1, true))

T.section("A changed or stopped picture leaves no file behind")
artwork:address("media_player.lab", "/api/media_player_proxy/media_player.lab?token=0a1b&cache=2")
T.eq("the old file goes as soon as the picture changes", folder[name], nil)
reads[2].pending:resolve(PNG)
local second = artwork:address("media_player.lab", "/api/media_player_proxy/media_player.lab?token=0a1b&cache=2")
T.truthy("a PNG keeps its type", second:match("%.png$"))
T.falsy("and gets a new name, so Navigator shows the new one", second == address)
artwork:address("media_player.lab", nil)
T.eq("a stopped player's file is deleted", files(), { "artwork-999-other.jpg", "documentation.html" })

T.section("Late, failed or unexpected reads keep nothing, and a failed picture is retried a minute on")
local NONE = { "artwork-999-other.jpg", "documentation.html" }
local LAB = "^controller://driver/HA%.Coordinator/artwork%-12345%-%x+%.jpg$"
local clock = F.virtualClock()
artwork:address("media_player.lab", picture)
artwork:address("media_player.lab", nil)
reads[3].pending:resolve(JPEG)
T.eq("a read finishing after playback stopped is dropped", files(), NONE)
artwork:address("media_player.lab", picture)
reads[4].pending:resolve("<html>not a picture</html>")
T.eq("a reply that is not a picture is not served", artwork:address("media_player.lab", picture), nil)
clock.run(59999)
artwork:address("media_player.lab", picture)
T.eq("reports within the minute do not read it again", #reads, 4)
clock.run(1)
T.eq("the first report a minute on reads it again", artwork:address("media_player.lab", picture), nil)
T.eq("and only once", { #reads, (artwork:address("media_player.lab", picture)) }, { 5, nil })
reads[5].pending:reject({ kind = "permission_denied" })
T.eq("a refused read shows no picture", artwork:address("media_player.lab", picture), nil)
T.eq("and is not read again within the minute", #reads, 5)
clock.run(60000)
artwork:address("media_player.lab", picture)
T.eq("a minute on it is read again", #reads, 6)
reads[6].pending:resolve(JPEG)
served("the retry is served", artwork:address("media_player.lab", picture), LAB)
artwork:forget("media_player.lab")
T.eq("nor leaves a file", files(), NONE)
local fileRead = FileRead
FileRead = function()
  return "truncated"
end
artwork:address("media_player.lab", picture)
local readyBefore = #ready
local ok, err = pcall(reads[#reads].pending.resolve, reads[#reads].pending, JPEG)
FileRead = fileRead
T.check("the read back fails cleanly", ok, err)
T.eq("a file that does not read back is deleted", files(), NONE)
T.eq("and no address is given or announced", { artwork:address("media_player.lab", picture), #ready }, {
  nil,
  readyBefore,
})
local readsBefore = #reads
clock.run(60000)
artwork:address("media_player.lab", picture)
T.eq("a minute on it is read again", { #reads, reads[#reads].entity }, { readsBefore + 1, "media_player.lab" })
reads[#reads].pending:resolve(JPEG)
artwork:forget("media_player.lab")
clock.restore()

T.section("Two players showing the same picture keep their own files")
artwork:address("media_player.a", "/same")
reads[#reads].pending:resolve(JPEG)
artwork:address("media_player.b", "/same")
reads[#reads].pending:resolve(JPEG)
local a, b = artwork:address("media_player.a", "/same"), artwork:address("media_player.b", "/same")
T.truthy("each player gets its own address", a and b and a ~= b)
artwork:forget("media_player.a")
T.eq("forgetting one keeps the other's file", folder[b:match("([^/]+)$")], JPEG)
artwork:forget("media_player.b")

T.section("A GIF keeps its type, and nothing is read without a token")
artwork:address("media_player.gif", "/gif")
reads[#reads].pending:resolve("GIF89a-fixture")
served(
  "a GIF is served as .gif",
  artwork:address("media_player.gif", "/gif"),
  "^controller://driver/HA%.Coordinator/artwork%-12345%-%x+%.gif$"
)
artwork:forget("media_player.gif")
local readCount = #reads
connection.config.token = nil
T.eq("without a token there is no picture", artwork:address("media_player.lab", "/no-token"), nil)
T.eq("and no read is issued", #reads, readCount)
connection.config.token = "fixture-token"
artwork:forget("media_player.lab")

T.section("Disconnecting and removing the Coordinator delete every picture")
artwork:address("media_player.a", "/a")
artwork:address("media_player.b", "/b")
reads[#reads - 1].pending:resolve(JPEG)
reads[#reads].pending:resolve(PNG)
T.eq("two players each have a file", #files(), 4)
artwork:clear()
T.eq("a disconnect deletes them", files(), { "artwork-999-other.jpg", "documentation.html" })
artwork:address("media_player.a", "/a2")
reads[#reads].pending:resolve(JPEG)
artwork:destroy()
T.eq("removal deletes the rest", files(), { "artwork-999-other.jpg", "documentation.html" })
T.eq("and nothing is read afterwards", artwork:address("media_player.a", "/a3"), nil)

C4.GetDriverFileName = savedName
T.finish()
