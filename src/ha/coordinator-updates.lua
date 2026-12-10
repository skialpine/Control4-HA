-- Home Assistant Connection's driver updates: the template's GitHub updater for
-- the release's drivers, the shared update settings, the drivers this
-- Coordinator carries, and the automatic check every 30 minutes.
local log = require("lib.logging")
local driverFilenames = require("lib.driver-filenames")
local githubUpdater = require("lib.github-updater")
local updateSettings = require("lib.update-settings")
local carriedDrivers = require("ha.carried-drivers")

local M = {}

--- This driver's file name. GetDriverFileName is absent on some controller OS versions.
local function ownFilename()
  return C4.GetDriverFileName and C4:GetDriverFileName() or require("ha.identities").packages.coordinator.file
end

--- The project's Home Assistant Connections, lowest device ID first.
local function coordinatorIds()
  local ids = {}
  for id in pairs(C4:GetDevicesByC4iName(ownFilename()) or {}) do
    table.insert(ids, tointeger(id))
  end
  table.sort(ids)
  return ids
end

--- Installs the drivers this Coordinator carries, which brings the project's devices that run an older one up to date
--- and puts this release's copy of every other file in the driver store.
local function updateCarriedDrivers()
  if Select(coordinatorIds(), 1) ~= C4:GetDeviceID() then
    return
  end
  local carried = {}
  for _, filename in ipairs(driverFilenames) do
    if filename ~= ownFilename() then
      table.insert(carried, filename)
    end
  end
  carriedDrivers.install(carried):next(nil, function(err)
    log:warn("Couldn't install the drivers this Coordinator carries: %s", err)
  end)
end

--- Update the driver from the GitHub repository.
--- @param forceUpdate? boolean Force the update even if the driver is up to date (optional).
function UpdateDrivers(forceUpdate)
  log:trace("UpdateDrivers(%s)", forceUpdate)
  githubUpdater
    :updateAll(DRIVER_GITHUB_REPO, driverFilenames, Properties["Update Channel"] == "Prerelease", forceUpdate)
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
  if Select(coordinatorIds(), 1) == C4:GetDeviceID() and toboolean(Properties["Automatic Updates"]) then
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

M.installCarried = updateCarriedDrivers

-- Checks for a driver update every 30 minutes.
function M.schedule()
  SetTimer("UpdateCheck", 30 * ONE_MINUTE, check, true)
end

return M
