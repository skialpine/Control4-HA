-- Director identifies drivers of the separate legacy suite only by their exact
-- file and manufacturer names, which migration must match. This is the one
-- place those names appear; everything else refers to them as legacy drivers.
local PREFIX = "chowmain_homeassistant_"

local M = {}

-- The legacy suite's manufacturer for drivers that do not report "Home Assistant".
M.vendor = "Chowmain"

-- File name of the legacy driver of one kind, e.g. "switch" or "gateway".
function M.file(kind)
  return PREFIX .. kind .. ".c4z"
end

-- Whether a driver file belongs to the legacy suite.
function M.owns(file)
  return type(file) == "string" and file:sub(1, #PREFIX) == PREFIX
end

return M
