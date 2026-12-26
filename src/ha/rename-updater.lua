-- Temporary for the repository rename. After rollout, delete this module, its
-- test and the updater option in coordinator.lua.
local github = require("lib.github-updater")
local deferred = require("deferred")
local updater = setmetatable({}, { __index = github })

-- Select one release before the template downloads or installs any files.
function updater:getLatestRelease(repo, prerelease)
  local function lookup(name)
    return github:getLatestRelease(name, prerelease):next(nil, function(reason)
      return { error = tostring(reason) }
    end)
  end
  return deferred.all({ lookup(repo), lookup("skialpine/Control4-HA") }):next(function(results)
    local current, previous = results[1], results[2]
    if current.error and previous.error then
      return deferred.new():reject(current.error .. " / " .. previous.error)
    end
    if current.error or (not previous.error and previous.version > current.version) then
      return previous
    end
    return current
  end)
end

return updater
