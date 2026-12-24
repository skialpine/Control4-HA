-- Explicit installer additions tracked by their exact Director receipt.
require("lib.utils")
local log = require("lib.logging")
local deferred = require("deferred")
local M = {}
function M.rooms()
  local rooms = {}
  for key, name in pairs(C4:GetDevicesByC4iName("roomdevice.c4i") or {}) do
    local id = tonumber(key)
    if id and id > 0 and id == math.floor(id) and type(name) == "string" and name ~= "" then
      rooms[#rooms + 1] = { id = id, name = name }
    end
  end
  table.sort(rooms, function(a, b)
    return a.name == b.name and a.id < b.id or a.name < b.name
  end)
  return rooms
end

local ADD_TIMEOUT_MS, ADD_SPACING_MS = 30000, 5000
local NAME_BYTES, NEW = 128, " (new driver)"
local serial = 0

--- @param need CompanionNeed
--- @return integer
local function roomOf(need)
  return need.room or tointeger(C4:RoomGetId())
end

--- Adds one explicitly tracked companion in the need's room with its name. The
--- caller owns its identity and handles the receipt before requesting a link
--- or starting another add.
--- @param need CompanionNeed
--- @param late fun(added: { id: integer }|nil) Receives the answer to an add that timed out.
--- @return Deferred<{ id: integer }|nil, string> added Nil when the controller could not add the file; rejected when
--- it never answered, answered with an invalid id, or the request could not be made.
function M:addSelected(need, late)
  serial = serial + 1
  local d, settled, timedOut = deferred.new(), false, false
  local timer = "Companions.Selected." .. serial
  SetTimer(timer, ADD_TIMEOUT_MS, function()
    settled, timedOut = true, true
    d:reject(string.format("no answer to adding %s in %d s", need.file, ADD_TIMEOUT_MS / 1000))
  end)
  log:info("Companions: adding %s as %s in room %s", need.file, need.name, roomOf(need))
  local function onAdded(deviceId, info)
    deviceId = tonumber(deviceId)
    if deviceId == nil or deviceId < 0 or deviceId >= 2147483648 or deviceId ~= math.floor(deviceId) then
      if not settled then
        settled = true
        CancelTimer(timer)
        d:reject("invalid add receipt")
      end
      return
    end
    local added = deviceId ~= 0 and { id = deviceId } or nil
    if settled then
      -- Shared bindings cannot establish which endpoint owns a late add.
      -- Return its receipt to the caller without binding or showing it.
      if timedOut then
        timedOut = false
        late(added)
      end
      return
    end
    settled = true
    CancelTimer(timer)
    if not added then
      log:warn("Companions: the controller could not add %s: %s", need.file, type(info) == "table" and info.Value or "")
    end
    d:resolve(added)
  end
  local ok = pcall(C4.AddDevice, C4, need.file, roomOf(need), need.name, onAdded)
  if not ok and not settled then
    settled, timedOut = true, true
    CancelTimer(timer)
    d:reject("add request could not be confirmed")
  end
  return d
end

--- Wait before asking Director for another device, so Composer and the other drivers keep up.
--- @return Deferred<nil, string>
function M:afterAdd()
  return delay(ADD_SPACING_MS)
end

local function oldSuffix(id)
  return " (old driver " .. id .. ")"
end

--- The name of a replacement until it takes over from the device it replaces.
--- @param name string The replaced device's name.
--- @param suffix string|nil Another ending, such as when this name is already used.
function M.newName(name, suffix)
  suffix = suffix or NEW
  return require("lib.ui.page").cut(name, NAME_BYTES - #suffix) .. suffix
end

--- The name of a device after its replacement took its name.
--- @param name string|nil
--- @param id integer The replaced device.
--- @param noun string What it is, for a name too long for the ending.
function M.oldName(name, id, noun)
  local suffix = oldSuffix(id)
  if type(name) == "string" and #name + #suffix <= NAME_BYTES then
    return name .. suffix
  end
  return "Old " .. noun .. " driver " .. id
end

--- Whether `name` is already the one oldName gives this device.
function M.isOldName(name, id, noun)
  local suffix = oldSuffix(id)
  return type(name) == "string" and (name:sub(-#suffix) == suffix or name == M.oldName(nil, id, noun))
end

--- The name a device had before oldName, or `name` when it has no such ending.
function M.originalName(name, id)
  local suffix = oldSuffix(id)
  return #name > #suffix and name:sub(-#suffix) == suffix and name:sub(1, -#suffix - 1) or name
end

M.roomOf = roomOf
return M
