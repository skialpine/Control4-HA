local Source = require("extend.source")
C4, Properties = {}, {}
function UpdateProperty(key, value)
  Properties[key] = value
end
local device = { roomName = "Study", deviceName = "Reading lamp" }
assert(Source.show(Source.describe(10, device)))
assert(not Source.show({ device = "Other" }))
assert(Properties["Source Room"] == "Study" and Properties["Source Device"] == "Reading lamp")
Source.clear()
assert(Properties["Source Room"] == "Not paired" and Properties["Source Device"] == "Not paired")

function C4:GetRoomID(proxy)
  assert(proxy == 10)
  return 20
end
local current = "Library"
function C4:GetDeviceData(id, key)
  assert(id == 20 and key == "name")
  return current
end
assert(Source.describe(10, device).room == "Library")
current = ""
assert(Source.describe(10, device).room == "Study")

-- A saved assignment owns its original even while offline or renamed.
UIR = { suppressDebug = {} }
local existing = { target = "light/7/8", peer = "first", origin = "project" }
Source.register(function()
  return existing
end)
function C4:GetDeviceID()
  return 1
end
function C4:GetDevices(filter)
  return {
    [1] = { driverFileName = filter.C4iNames },
    [2] = { driverFileName = filter.C4iNames, deviceName = "Renamed light" },
  }
end
function C4:Hash(_, input)
  return input
end
function SendUIRequest(id, command, params)
  assert(id == 2)
  return UIR[command](params)
end
local function available(peer, origin, key)
  return Source.available("fixture", peer, origin, key or "light/7/8")
end
local free, owner = available("changed", "project")
assert(not free and owner == "Renamed light")
assert(available("first", "other"))
assert(available("first", "project", "light/9/10"))
assert(not available("first", nil))
existing.origin = nil
assert(not available("first", "project"))
existing = nil
assert(available("first", "project"))
function SendUIRequest()
  return nil
end
assert(not available("first", "project"))
