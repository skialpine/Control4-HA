require("c4_shim")
local project = require("extend.project")
function C4:GetDevicesByC4iName()
  return { ["2"] = "Study", [1] = "Bedroom" }
end
function C4:AddDevice(file, room, name, callback)
  assert(file == "fixture" and room == 2 and name == "Lamp")
  callback(14)
end
local rooms = project.rooms()
assert(rooms[1].id == 1 and rooms[2].id == 2)
local result
project:addSelected({ file = "fixture", room = 2, name = "Lamp" }, error):next(function(added)
  result = added.id
end)
assert(result == 14)

-- The next add waits, so Director can keep up.
local originalDelay, waited = delay, nil
function delay(ms)
  waited = ms
  return "paused"
end
assert(project:afterAdd() == "paused" and waited == 5000)
delay = originalDelay

-- A replacement is named as one until it takes over. Then the old device says which one it is.
local long = ("x"):rep(128)
assert(project.newName("Lamp") == "Lamp (new driver)" and project.newName("Lamp", " (2)") == "Lamp (2)")
assert(#project.newName(long) == 128 and project.newName(long):sub(-13) == " (new driver)")
assert(project.oldName("Lamp", 7, "light") == "Lamp (old driver 7)")
assert(
  project.oldName(long, 7, "light") == "Old light driver 7" and project.oldName(nil, 7, "light") == "Old light driver 7"
)
assert(project.isOldName("Lamp (old driver 7)", 7, "light") and project.isOldName("Old light driver 7", 7, "light"))
assert(not project.isOldName("Lamp (old driver 7)", 8, "light") and not project.isOldName("Lamp", 7, "light"))
assert(project.originalName("Lamp (old driver 7)", 7) == "Lamp" and project.originalName("Lamp", 7) == "Lamp")
