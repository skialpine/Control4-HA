-- HA Extend Connector's driver updates: the template's GitHub updater for the
-- Coordinator's own file, the shared update settings, the drivers this
-- Coordinator carries, and the automatic check every 30 minutes. A new
-- Coordinator updates the other drivers from its copies when it loads.
local log = require("lib.logging")
local githubUpdater = require("ha.rename-updater")
local updateSettings = require("lib.update-settings")
local embedded = require("lib.embedded")

local M = {}

local coordinator = require("ha.identities").packages.coordinator.file

--- Update the driver from the GitHub repository.
--- @param forceUpdate? boolean Force the update even if the driver is up to date (optional).
function UpdateDrivers(forceUpdate)
  log:trace("UpdateDrivers(%s)", forceUpdate)
  githubUpdater
    :updateAll(DRIVER_GITHUB_REPO, { coordinator }, Properties["Update Channel"] == "Prerelease", forceUpdate)
    :next(function(updatedDrivers)
      if not IsEmpty(updatedDrivers) then
        log:info("Updated driver(s): %s", table.concat(updatedDrivers, ","))
      else
        log:info("No driver updates available")
      end
    end, function(error)
      log:error("An error occurred updating drivers: %s", error)
    end)
end

-- Only the lowest-numbered Coordinator checks, worked out each time in case
-- that item was removed.
local function check()
  local own = C4.GetDriverFileName and C4:GetDriverFileName() or coordinator
  for id in pairs(C4:GetDevicesByC4iName(own) or {}) do
    if tointeger(id) < C4:GetDeviceID() then
      return
    end
  end
  if toboolean(Properties["Automatic Updates"]) then
    log:info("Checking for driver update (leader instance)")
    UpdateDrivers()
  end
end

-- The update handlers act once the Coordinator has started (`started()`).
function M.install(started)
  function OPC.Automatic_Updates(propertyValue)
    log:trace("OPC.Automatic_Updates('%s')", propertyValue)
    if started() then
      updateSettings:share("Automatic Updates", propertyValue)
    end
  end

  function OPC.Update_Channel(propertyValue)
    log:trace("OPC.Update_Channel('%s')", propertyValue)
    if started() then
      updateSettings:share("Update Channel", propertyValue)
    end
  end

  --- An update setting changed on another item.
  function EC.SET_UPDATE_SETTING(params)
    log:trace("EC.SET_UPDATE_SETTING(%s)", params)
    updateSettings:take(params)
  end

  -- Action: Update Drivers
  function EC.Update_Drivers()
    log:trace("EC.Update_Drivers()")
    log:print("Updating drivers")
    UpdateDrivers(true)
  end
end

function M.installCarried()
  embedded:install()
end

-- Checks for a driver update every 30 minutes.
function M.schedule()
  SetTimer("UpdateCheck", 30 * ONE_MINUTE, check, true)
end

return M
