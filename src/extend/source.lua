-- Last approved display names survive outages in read-only Composer properties.
-- These labels never select a device or authorize a command.
local Source = {}

-- GetRoomID accepts a proxy ID on OS 4.1 and newer. Discovery also
-- carries the room name on legacy systems. Use it if the lookup is empty.
function Source.describe(proxy, device)
  local room
  if type(C4.GetRoomID) == "function" then
    local id = tonumber(C4:GetRoomID(proxy))
    if id and id > 0 then
      room = C4:GetDeviceData(id, "name")
    end
  end
  return { room = room and room ~= "" and room or device.roomName or "", device = device.deviceName }
end

function Source.show(labels)
  if type(labels) ~= "table" or type(labels.room) ~= "string" or type(labels.device) ~= "string" then
    return false
  end
  UpdateProperty("Source Room", labels.room ~= "" and labels.room or "Unknown room")
  UpdateProperty("Source Device", labels.device ~= "" and labels.device or "Unknown device")
  return true
end

function Source.wait()
  if Properties["Source Device"] == "Not paired" or Properties["Source Device"] == "" then
    UpdateProperty("Source Room", "Waiting for details")
    UpdateProperty("Source Device", "Waiting for details")
  end
end

function Source.clear()
  UpdateProperty("Source Room", "Not paired")
  UpdateProperty("Source Device", "Not paired")
end

-- Ask other installed endpoints about their saved selections, including
-- offline ones. Only opaque comparison values cross the local driver boundary.
local function fingerprint(scope, key)
  return C4:Hash("SHA256", scope .. "/" .. key, { return_encoding = "HEX" })
end

function Source.register(saved)
  UIR.suppressDebug.EXTEND_SOURCE_MATCH = true
  UIR.EXTEND_SOURCE_MATCH = function(params)
    local record = saved()
    if record and record.target then
      -- Older links identify the authenticated project by its paired address.
      local match
      if record.origin and params.ORIGIN and params.ORIGIN ~= "" then
        match = fingerprint(record.origin, record.target) == params.ORIGIN
      else
        match = fingerprint(record.peer, record.target) == params.PEER
      end
      if match then
        return "<assigned>yes</assigned>"
      end
    end
    return "<assigned>no</assigned>"
  end
end

function Source.available(packageName, peer, origin, key)
  local devices = C4:GetDevices({ C4iNames = packageName })
  if not devices then
    return false
  end
  local params = { PEER = fingerprint(peer, key), ORIGIN = origin and fingerprint(origin, key) or "" }
  for raw, device in pairs(devices) do
    local id = tonumber(raw)
    if id and id ~= C4:GetDeviceID() and device.driverFileName == packageName then
      local ok, answer = pcall(SendUIRequest, id, "EXTEND_SOURCE_MATCH", params)
      if not ok or answer ~= "<assigned>no</assigned>" then
        return false, answer == "<assigned>yes</assigned>" and device.deviceName or nil
      end
    end
  end
  return true
end

return Source
