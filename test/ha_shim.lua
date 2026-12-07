-- The controller APIs the suite uses beyond the template's c4_shim, layered on
-- it without changing it. ha_fixtures loads this first; a suite test that does
-- not use ha_fixtures requires it itself, before it keeps any C4 function.
--
-- Usage:
--   require("ha_shim")

require("c4_shim")

-- The system events a driver can register for, by name, as the C4SystemEvents global has them.
C4SystemEvents = {
  OnAll = 1,
  OnAlive = 2,
  OnProjectChanged = 3,
  OnProjectNew = 4,
  OnProjectLoaded = 5,
  OnPIP = 6,
  OnItemAdded = 7,
  OnItemNameChanged = 8,
  OnItemDataChanged = 9,
  OnDeviceDataChanged = 10,
  OnItemRemoved = 11,
  OnItemMoved = 12,
  OnDriverAdded = 13,
  OnDeviceIdentified = 14,
  OnBindingAdded = 15,
  OnBindingRemoved = 16,
  OnVariableAdded = 34,
}
local system_events = {}

function C4:RegisterSystemEvent(eventId, deviceId)
  system_events[tonumber(eventId)] = tonumber(deviceId)
end

--- @return table events The system events registered, as { [event id] = device id }.
function ShimSystemEvents()
  return system_events
end

-- c4_shim keeps the current FileSetDir folder in its FileExists closure.
local fileExists = C4.FileExists
local function fileDir()
  for i = 1, math.huge do
    local name, value = debug.getupvalue(fileExists, i)
    if name == nil then
      error("c4_shim's C4:FileExists no longer reads file_dir")
    elseif name == "file_dir" then
      return value
    end
  end
end

-- The names in the current FileSetDir folder, or nil when it holds none.
function C4:FileList()
  local names = {}
  for name in pairs(ShimFiles(fileDir())) do
    names[#names + 1] = name
  end
  table.sort(names)
  return #names > 0 and names or nil
end

-- A location filter, a comma-separated list of location ids, keeps the devices
-- in those rooms (only rooms are modeled, not floors or buildings).
local getDevices = C4.GetDevices
function C4:GetDevices(filter, locationFilter)
  local devices = getDevices(self, filter)
  local rooms
  for roomId in string.gmatch(locationFilter or "", "([^,]+)") do
    rooms = rooms or {}
    rooms[tonumber(roomId)] = true
  end
  for deviceId, device in pairs(rooms and devices or {}) do
    if not rooms[tonumber(device.roomId)] then
      devices[deviceId] = nil
    end
  end
  return devices
end

-- Director connects a new driver to its proxy before it answers the add.
local addDevice = C4.AddDevice
function C4:AddDevice(...)
  local args = { n = select("#", ...), ... }
  local callback = args[args.n]
  if type(callback) == "function" then
    args[args.n] = function(id, info)
      if id ~= 0 then
        C4:Bind(id, 5001, id + 1, 5001, "PROXY")
      end
      return callback(id, info)
    end
  end
  return addDevice(self, unpack(args, 1, args.n))
end

--- Another device's variable value by numeric id, as on a controller.
function C4:GetDeviceVariable(deviceId, variableId)
  local variable = (C4:GetDeviceVariables(deviceId) or {})[tostring(variableId)]
  return variable and variable.value or nil
end
