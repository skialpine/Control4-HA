-- Exactly tracked companion drivers for Quick Setup, the switch upgrade and
-- Media Apps setup. Unlike the template's lib.companions setup, which picks a
-- companion for each binding itself, the caller here chooses the device, owns
-- its identity and checks each bind, so a late or shared add is never guessed.
-- Built on the same controller calls and spacing as lib.companions.
require("drivers-common-public.global.lib")
require("drivers-common-public.global.timer")
require("lib.bindings")
require("lib.utils")
local deferred = require("deferred")
local log = require("lib.logging")

local M = {}

-- Between one add and the next, so Director keeps up.
local ADD_SPACING_MS = 5000
local ADD_TIMEOUT_MS = 30000
local serial = 0

--- @param deviceId integer
--- @return integer|nil
local function proxyOf(deviceId)
  return tointeger((C4:GetProxyDevicesById(deviceId)))
end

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

--- Binds an exact selected companion, even when the provider has other peers.
--- The caller validates the candidate and supplies exact post-bind readback.
--- @param need CompanionNeed
--- @param deviceId integer
--- @param verify fun(): boolean
--- @param new boolean Whether the companion was just added, so is shown only in the need's room.
--- @return boolean bound
function M:bindSelected(need, deviceId, verify, new)
  Bind(tointeger(C4:GetDeviceID()), need.binding, deviceId, need.consumer, need.class)
  if not verify() then
    return false
  end
  if new then
    ShowOnlyInRoom(proxyOf(deviceId) or deviceId, roomOf(need))
  end
  RefreshNavs()
  return true
end

--- Wait before asking Director to add another companion.
function M:afterAdd()
  return delay(ADD_SPACING_MS)
end

return M
