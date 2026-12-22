-- For a driver that reads another device's variables. After a controller restart Director shows
-- every wireless light as off until the light has rejoined and reported. That took about three
-- minutes on a physical OS 3.3.0 controller, and a light came online some seconds before its own
-- level did. Until then its state is unknown. A device is the one with the wireless address, and
-- its proxy is the one with the variables.
local Settle = {}
local POLL, QUIET = 2000, 30000
local restarted, settled = false, {}

-- Call this once, before the first wait, with Director's reason for loading the driver. A driver
-- update leaves the lights as they are.
function Settle.start(reason)
  restarted, settled = reason == "DIT_STARTUP", {}
end

-- A device with no address has nothing to wait for.
local function online(device)
  local found = C4:GetNetworkBindingsByDevice(device)
  local _, first = next(found and found.networkbindings or {})
  return first == nil or first.status == "online"
end

function Settle.ready(proxy)
  return not restarted or settled[proxy] == true
end

-- Call this when a variable changes, which is the device's own report. Director also repeats the
-- current value to a new listener, and that is not a report.
function Settle.reported(proxy)
  settled[proxy] = true
  CancelTimer("Settle." .. proxy)
end

-- An unchanged device reports nothing new, so accept its state once it has stayed online.
function Settle.wait(device, proxy, done)
  if Settle.ready(proxy) then
    return
  end
  local waited = 0
  local function check()
    waited = online(device) and waited + POLL or 0
    if waited > QUIET then
      Settle.reported(proxy)
      return done()
    end
    SetTimer("Settle." .. proxy, POLL, check)
  end
  check()
end

function Settle.cancel(proxy)
  CancelTimer("Settle." .. proxy)
end

return Settle
