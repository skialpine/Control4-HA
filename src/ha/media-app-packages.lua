-- The packages a Media Player's Apps setup may ask the Coordinator to install:
-- HA Media Apps and the Custom App. Every other app is Control4's Universal
-- Minidriver for it, which the project already has.
require("lib.utils")
local catalog = require("ha.media-app-catalog")

local M = { switcher = "HA.Media.Apps.c4z", custom = catalog.custom.file }
local allowed = { [M.switcher] = true, [M.custom] = true }
M.all = { M.switcher, M.custom }
-- Each package's installer label, model and proxies, for suite updates.
M.packages = {
  { family = "Media apps", file = M.switcher, model = "HA Media Apps", proxies = { ["5001"] = "avswitch" } },
  {
    family = catalog.custom.name,
    file = M.custom,
    model = catalog.custom.model,
    proxies = { ["5001"] = "media_player" },
  },
}

-- A checked copy of a requested file list, or nil when any entry is not one
-- of these packages.
function M.files(list)
  if type(list) ~= "table" or #list < 1 or #list > #M.all then
    return nil
  end
  local count, seen, result = 0, {}, {}
  for key, file in pairs(list) do
    count = count + 1
    if type(key) ~= "number" or not allowed[file] or seen[file] then
      return nil
    end
    seen[file], result[key] = true, file
  end
  return count == #list and result or nil
end

-- Installs the carried copy of each file the driver store lacks or holds an
-- older version of. InstallDrivers compares the versions and skips the rest.
function M.install(files)
  local packages = {}
  for i, file in ipairs(files) do
    packages[i] = { name = file }
  end
  return InstallDrivers(packages)
end

return M
