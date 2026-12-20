-- Exactly tracked companion drivers for Quick Setup, the switch upgrade and
-- Media Apps setup. Unlike the template's lib.companions setup, which picks a
-- companion for each binding itself, the caller here chooses the device, owns
-- its identity and checks each bind, so a late or shared add is never guessed.
-- Built on the same controller calls and spacing as lib.companions.
require("drivers-common-public.global.lib")
require("drivers-common-public.global.timer")
require("lib.bindings")
require("lib.utils")

local M = {}

-- Between one add and the next, so Director keeps up.
local ADD_SPACING_MS = 5000
local Project = require("extend.project")
M.addSelected = Project.addSelected
local roomOf = Project.roomOf

--- @param deviceId integer
--- @return integer|nil
local function proxyOf(deviceId)
  return tointeger((C4:GetProxyDevicesById(deviceId)))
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
  self:finishSelected(need, deviceId, new)
  return true
end

-- Director may already have connected the exact child before the add returns.
function M:finishSelected(need, deviceId, new)
  if new then
    ShowOnlyInRoom(proxyOf(deviceId) or deviceId, roomOf(need))
  end
  RefreshNavs()
end

--- Wait before asking Director to add another companion.
function M:afterAdd()
  return delay(ADD_SPACING_MS)
end

return M
