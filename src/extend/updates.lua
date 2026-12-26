-- Updates the driver that carries the repo's others from its GitHub releases, for OSS builds. It asks a release for its
-- own file only: when the new version starts, it updates the others from the copies it carries (lib.embedded). Pass it as
-- extend.foundation's `updates`. Adapted from Control4-HA.
local log = require("lib.logging")
require("lib.utils")

local Updates = {}

-- options.file names this driver's package, for systems without C4:GetDriverFileName.
-- options.updater replaces the base's lib.github-updater.
function Updates.new(repo, options)
  local updater = options.updater or require("lib.github-updater")
  local updates = {}

  local function own()
    return C4.GetDriverFileName and C4:GetDriverFileName() or options.file
  end

  function updates.run(force)
    updater:updateAll(repo, { own() }, Properties["Update Channel"] == "Prerelease", force):next(function(updated)
      if IsEmpty(updated) then
        log:info("No driver updates available")
      else
        log:info("Updated driver(s): %s", table.concat(updated, ","))
      end
    end, function(reason)
      log:error("An error occurred updating drivers: %s", reason)
    end)
  end

  -- Only the item with the lowest ID checks, worked out each time in case that item was removed.
  local function check()
    for id in pairs(C4:GetDevicesByC4iName(own()) or {}) do
      if tointeger(id) < C4:GetDeviceID() then
        return
      end
    end
    if toboolean(Properties["Automatic Updates"]) then
      log:info("Checking for driver update (leader instance)")
      updates.run()
    end
  end

  function updates.start()
    SetTimer("UpdateCheck", 30 * ONE_MINUTE, check, true)
  end

  function EC.Update_Drivers()
    log:print("Updating drivers")
    updates.run(true)
  end

  return updates
end

return Updates
