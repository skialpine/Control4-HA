local T = require("testlib")
local at = 0
local metrics = require("ha.performance").new({
  clock = function()
    return at
  end,
})
metrics:setEnabled(true)
local span, row
local artworkRead, servicesRead = metrics:start("artwork.http"), metrics:start("services.list")
T.truthy("Now Playing artwork and service-list reads are timed", artworkRead and servicesRead)
at = 4
metrics:finish(artworkRead, "ok")
metrics:finish(servicesRead, "ok")
local timed = metrics:report().operations
T.eq(
  "and each finished read is recorded with its time",
  { timed["artwork.http"].count, timed["artwork.http"].p50_ms, timed["services.list"].count },
  { 1, 4, 1 }
)
at = 0
T.section("Quick Setup reports the Control4 work after fetching a catalog page")
span = metrics:start("commissioning.catalog_matches")
at = at + 18
metrics:finish(span, "ok")
row = metrics:report().operations["commissioning.catalog_matches"]
T.eq("catalog matching records its own elapsed time", row and row.p50_ms, 18)
span = metrics:start("transport.port_probe")
at = at + 25
metrics:finish(span, "ok")
row = metrics:report().operations["transport.port_probe"]
T.eq("port discovery exports elapsed time", row and row.p50_ms, 25)
T.finish()
