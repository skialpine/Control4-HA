-- The text the Media Player sends touch screens in its lists: escaped XML
-- elements, and names cleaned so a list row can show them.
local M = {}

local TEXT_LIMIT = 256

local ESCAPES = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&apos;" }

function M.escape(value)
  return (tostring(value):gsub("[&<>\"']", ESCAPES))
end

-- An element holding `value`, or nothing without one.
function M.element(name, value)
  return value and ("<" .. name .. ">" .. M.escape(value) .. "</" .. name .. ">") or ""
end

-- A name to show: printable, and short enough for a list row.
function M.shown(value)
  if type(value) ~= "string" then
    return ""
  end
  value = value:gsub("%c", " ")
  if #value > TEXT_LIMIT then
    local last = TEXT_LIMIT
    -- End between characters, not inside one.
    while last > 0 and value:byte(last + 1) >= 0x80 and value:byte(last + 1) < 0xC0 do
      last = last - 1
    end
    value = value:sub(1, last)
  end
  return value
end

return M
