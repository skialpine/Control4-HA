-- The suite's Last Command Result variable: what the last command, setup step or refusal came to. It never
-- writes a property: the Lock has a Last Command Result property of its own, which Manage Lock keeps for user
-- changes, and Values would otherwise copy the variable into a property of the same name.
local values = require("lib.values")

local M = {}

M.NAME = "Last Command Result"
M.OPTIONS = { property = false }

--- @param text string
function M.set(text)
  values:update(M.NAME, text, "STRING", nil, nil, M.OPTIONS)
end

return M
