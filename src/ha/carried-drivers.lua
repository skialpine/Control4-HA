-- Installs the drivers this driver carries, replacing the store's copy of any file no device runs.
require("lib.utils")

local M = {}

-- The template's InstallDrivers reads a carried file's installed version from the folder Director unpacks for a device
-- that runs it. A file no device runs has no such folder, so the store keeps whatever copy first put it there, and a
-- device added from it runs that older driver. For such a file the carried copy goes in as the package body, which
-- InstallDrivers writes when the store's copy differs. A file devices already run keeps the template's version check.
-- "c4z" is the template's folder for carried copies.
function M.install(files)
  local packages = {}
  for i, file in ipairs(files) do
    local package = { name = file }
    if next(C4:GetDevicesByC4iName(file) or {}) == nil then
      C4:FileSetDir("C4Z", "c4z")
      local body = FileRead(file)
      if type(body) == "string" and body ~= "" then
        package.body = body
      end
    end
    packages[i] = package
  end
  return InstallDrivers(packages)
end

return M
