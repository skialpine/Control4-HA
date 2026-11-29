local T = require("testlib")
require("lib.utils")
require("lib.bindings")

-- Every global an src/ha module reads must exist once the drivers' libraries are
-- loaded. A misspelled or missing local reads a nil global, which otherwise
-- fails only when that line runs on a controller.
local RUNTIME = { PersistData = "Director creates it for each driver" }
local root = (debug.getinfo(1, "S").source:match("^@(.*/)test/") or "./")
local listing = assert(io.popen("luajit " .. root .. "tools/globals.lua " .. root .. "src/ha/*.lua"))
local missing, files = {}, {}
for line in listing:lines() do
  local file, op, name = line:match("^(%S+)\t(%S+)\t(.*)$")
  files[file] = true
  if op == "ERROR" then
    missing[#missing + 1] = file .. " does not compile: " .. name
  elseif op == "GGET" and _G[name] == nil and not RUNTIME[name] then
    missing[#missing + 1] = file:match("src/ha/.*") .. " reads undefined global " .. name
  end
end
listing:close()
table.sort(missing)

T.section("src/ha modules read only globals that exist")
T.truthy("the listing covers the migration modules", files[root .. "src/ha/upgrade-shared.lua"])
T.eq("no module reads an undefined global", table.concat(missing, "; "), "")

T.finish()
