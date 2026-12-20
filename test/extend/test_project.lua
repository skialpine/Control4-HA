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
