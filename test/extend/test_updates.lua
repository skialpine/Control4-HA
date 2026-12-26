require("c4_shim")
local log = require("lib.logging")
local deferred = require("deferred")
local Updates = require("extend.updates")
Properties["Automatic Updates"], Properties["Update Channel"] = "On", "Production"

local calls, answer = {}, { "Example.c4z" }
local updater = {
  updateAll = function(_, repo, files, prerelease, force)
    -- Only the driver itself: a release need not list the ones it carries.
    assert(#files == 1 and files[1] == "Example.c4z")
    calls[#calls + 1] = table.concat({ repo, tostring(prerelease), tostring(force) }, " ")
    return type(answer) == "table" and deferred.new():resolve(answer) or deferred.new():reject(answer)
  end,
}
local lines = {}
for _, level in ipairs({ "info", "error" }) do
  log[level] = function(_, text, ...)
    lines[#lines + 1] = level .. " " .. text:format(...)
  end
end

local items = { [C4:GetDeviceID()] = "This", [C4:GetDeviceID() + 1] = "Other" }
function C4:GetDevicesByC4iName(file)
  return file == "Example.c4z" and items or {}
end
C4.GetDriverFileName = nil
local updates = Updates.new("owner/repo", { file = "Example.c4z", updater = updater })

-- The timer repeats, and only the lowest-numbered item asks.
updates.start()
assert(#calls == 0)
ShimFireTimers("UpdateCheck")
ShimFireTimers("UpdateCheck")
assert(#calls == 2 and calls[1] == "owner/repo false nil")
assert(lines[#lines] == "info Updated driver(s): Example.c4z")
items[C4:GetDeviceID() - 1] = "Lower"
ShimFireTimers("UpdateCheck")
assert(#calls == 2)
items[C4:GetDeviceID() - 1] = nil
Properties["Automatic Updates"] = "Off"
ShimFireTimers("UpdateCheck")
assert(#calls == 2)

-- The action works with automatic updates off, on any item.
Properties["Update Channel"], answer = "Prerelease", {}
EC.Update_Drivers()
assert(calls[3] == "owner/repo true true" and lines[#lines] == "info No driver updates available")
answer = "no releases"
EC.Update_Drivers()
assert(lines[#lines] == "error An error occurred updating drivers: no releases")
