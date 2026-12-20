local T = require("testlib")
local deferred = require("deferred")
local http = require("lib.http")
local updater = require("ha.rename-updater")
local current, previous = "skialpine/Control4-Extend-HA", "skialpine/Control4-HA"
local file = require("ha.identities").packages.coordinator.file

function GetDriverVersion()
  return "2026120101"
end

local function check(label, newTag, oldTag, preview, expected)
  local requests, result = {}, nil
  function http:get(url)
    local name = url:match("^https://api.github.com/repos/(.-)/releases$")
    requests[#requests + 1] = name
    local tag = ({ [current] = newTag, [previous] = oldTag })[name]
    if not tag then
      return deferred.new():reject({ error = "unavailable" })
    end
    local release = {
      tag_name = tag,
      prerelease = tag:find("-rc") ~= nil,
      assets = { { name = file, browser_download_url = name } },
    }
    return deferred.new():resolve({ body = { release } })
  end
  updater:getOutdatedDriverAssets(current, { file }, preview):next(function(assets)
    result = assets[1] and assets[1].browser_download_url or "unchanged"
  end, function()
    result = "failed"
  end)
  T.eq(label, { requests, result }, { { current, previous }, expected })
end

local early, late, rc = "v2026120102", "v2026120103", "v2026120104-rc1"
check("before rename", nil, early, false, previous)
check("after rename", late, nil, false, current)
check("redirect to the same release", late, late, false, current)
check("newer release at previous name", early, late, false, previous)
check("production skips prereleases", rc, early, false, previous)
check("prerelease takes newest", rc, early, true, current)
check("both unavailable", nil, nil, false, "failed")
check("no downgrade", "v2026110101", nil, false, "unchanged")
T.finish()
