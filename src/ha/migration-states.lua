-- The names a migration record uses for where its original came from, the
-- phase it is in, and its replacement's status. Each is named once here.
-- Reading a name that is not defined raises an error, so a typo fails loudly.
local M = {}

local function names(kind, values)
  return setmetatable(values, {
    __index = function(_, name)
      error(("unknown migration %s %s"):format(kind, tostring(name)), 2)
    end,
  })
end

local function list(kind, values)
  local named = {}
  for _, value in ipairs(values) do
    named[value] = value
  end
  return names(kind, named)
end

-- Where an original driver came from.
M.origin = names("origin", { legacy = "Legacy HA", bp = "BP", prototype = "Prototype" })

-- Where a record stands in a migration. Saved batches and the setup page use
-- these strings, so they never change.
M.phase = list("phase", {
  "adding",
  "attention",
  "blocked",
  "cutover",
  "manual",
  "naming",
  "pending",
  "prepared",
  "ready",
  "recovery",
  "restored",
  "review",
  "scene_transfer",
  "target",
  "upgraded",
})

-- What a replacement Switch reports about its selection, as sent between drivers.
M.replacement = list("replacement status", { "blank", "matching", "occupied", "ready", "reserved", "unknown" })

return M
