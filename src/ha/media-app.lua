-- A Media App: one service's icon in the room. Selecting it routes its App
-- output on HA Media Apps, which opens the app on the Media Player. Its room
-- controls pass through to the player the same way.
require("drivers-common-public.global.lib")
require("drivers-common-public.global.handlers")
require("lib.utils")
local catalog = require("ha.media-app-catalog")
local topology = require("ha.media-topology")

local M = {}
local PROXY, OUTPUT = topology.PROXY, topology.APP_OUTPUT

local function text(value, limit)
  return type(value) == "string" and #value <= (limit or 255) and not value:find("%c") and value or ""
end

-- The name and app IDs HA Media Apps reads from this driver's variables.
function M.identity(app)
  if app.custom then
    local name = text(Properties["App Name"])
    return {
      APP_NAME = name ~= "" and name or app.name,
      HA_APPLE_TV_ID = text(Properties["Apple TV App ID"]),
      HA_ANDROID_TV_ID = text(Properties["Android TV App ID"]),
    }
  end
  return { APP_NAME = app.name, HA_APPLE_TV_ID = app.apple_tv or "", HA_ANDROID_TV_ID = app.android_tv or "" }
end

-- The App output is on this driver's proxy.
local function switchers()
  local list = {}
  local proxy = topology.proxyOf()
  for id in pairs(proxy and C4:GetBoundConsumerDevices(proxy, OUTPUT) or {}) do
    list[#list + 1] = tonumber(id)
  end
  table.sort(list)
  return list
end

local function connected()
  local names = {}
  for _, id in ipairs(switchers()) do
    names[#names + 1] = C4:GetDeviceDisplayName(id) or tostring(id)
  end
  UpdateProperty("Connected Players", #names > 0 and table.concat(names, ", ") or "Not connected")
end

function M.install(slug)
  local app = assert(catalog.bySlug[slug], "unknown Media App")
  local function publish()
    local identity = M.identity(app)
    for _, name in ipairs({ "APP_NAME", "HA_APPLE_TV_ID", "HA_ANDROID_TV_ID" }) do
      AddVariable(name, identity[name], "STRING", true, false)
    end
  end
  RFP[PROXY] = function(_, command, params)
    local forwarded = { PASSTHROUGH_COMMAND = command }
    for key, value in pairs(params or {}) do
      forwarded[key] = value
    end
    for _, id in ipairs(switchers()) do
      C4:SendToDevice(id, "PASSTHROUGH", forwarded)
    end
  end
  OBC[OUTPUT] = connected
  if app.custom then
    OPC.App_Name, OPC.Apple_TV_App_ID, OPC.Android_TV_App_ID = publish, publish, publish
  end
  local started = false
  require("ha.running-version").install(function()
    return started
  end)
  function OnDriverLateInit()
    publish()
    connected()
    started = true
  end
end

return M
