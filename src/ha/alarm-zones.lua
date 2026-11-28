-- Alarm zones from selected suite Binary Sensor drivers, as the legacy alarm
-- offered. Each selected sensor becomes a zone on the security panel and in
-- the partition, following the sensor's Signal Active variable. A sensor that
-- stops reporting keeps its last reading, so its zone reads open while it is
-- unavailable rather than showing a closed door that is no longer live.
require("lib.utils")
local log = require("lib.logging")
local M = {}

local PROPERTY = "Alarm zones"
local SIGNAL, AVAILABLE = "Signal Active", "Available"
local PARTITION_ID = 1

local function variable(device, name)
  for id, item in pairs(C4:GetDeviceVariables(device) or {}) do
    if item.name == name then
      return tonumber(item.variableId or id), item.value
    end
  end
end

local function isOpen(value)
  return value == "1" or value == 1 or value == true or value == "true"
end

-- Starts following the selected sensors and returns a stop function.
function M.install(panel, partition)
  local watched = {}
  local function stop(device)
    local entry = watched[device]
    if entry then
      UnregisterVariableListener(device, entry.signal)
      if entry.available then
        UnregisterVariableListener(device, entry.available)
      end
      C4:SendToProxy(panel, "PANEL_REMOVE_ZONE", { ZONE_ID = device }, "NOTIFY")
      C4:SendToProxy(partition, "REMOVE_ZONE", { ZONE_ID = device }, "NOTIFY")
      watched[device] = nil
    end
  end
  local function opened(device)
    local _, value = variable(device, SIGNAL)
    local _, available = variable(device, AVAILABLE)
    return isOpen(value) or (available ~= nil and not isOpen(available))
  end
  local function report(device, initializing)
    local open = opened(device)
    C4:SendToProxy(
      panel,
      "PANEL_ZONE_STATE",
      { ZONE_ID = device, ZONE_OPEN = open, INITIALIZING = initializing == true },
      "NOTIFY"
    )
    C4:SendToProxy(partition, "ZONE_STATE", { ZONE_ID = device, ZONE_OPEN = open, ZONE_BYPASSED = false }, "NOTIFY")
  end
  local function refresh()
    local selected = {}
    ParseDeviceIdPropertyList(PROPERTY, function(device, row)
      device = tonumber(device)
      local signalId = variable(device, SIGNAL)
      if not signalId then
        log:warn("Alarm zones: %s has not reported yet and is not a zone", tostring(device))
        return
      end
      selected[device] = true
      if not watched[device] then
        local availableId = variable(device, AVAILABLE)
        watched[device] = { signal = signalId, available = availableId }
        C4:SendToProxy(panel, "PANEL_ZONE_INFO", {
          ID = device,
          NAME = (row and row.deviceName) or C4:GetDeviceDisplayName(device) or ("Zone " .. device),
          TYPE_ID = 1,
          PARTITIONS = tostring(PARTITION_ID),
          IS_OPEN = opened(device),
        }, "NOTIFY")
        C4:SendToProxy(partition, "HAS_ZONE", { ZONE_ID = device }, "NOTIFY")
        local function changed()
          report(device, false)
        end
        RegisterVariableListener(device, signalId, changed)
        if availableId then
          RegisterVariableListener(device, availableId, changed)
        end
        report(device, true)
      end
    end, false)
    for device in pairs(watched) do
      if not selected[device] then
        stop(device)
      end
    end
  end
  OPC.Alarm_zones = refresh
  refresh()
  return function()
    OPC.Alarm_zones = nil
    for device, entry in pairs(watched) do
      UnregisterVariableListener(device, entry.signal)
      if entry.available then
        UnregisterVariableListener(device, entry.available)
      end
    end
    watched = {}
  end
end

return M
