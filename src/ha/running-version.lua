-- Answers the suite updater's check that a device runs its reloaded driver.
-- ready reports whether the driver has finished starting.
local M = {}

function M.install(ready)
  UIR.HA_SUITE_RUNNING_VERSION = function()
    if ready() then
      local version = tostring(C4:GetDriverConfigInfo("version"))
      if version:match("^%d+$") then
        return "<version>" .. version .. "</version>"
      end
    end
  end
end

return M
