-- Shared lifecycle from Control4-HA. One Lua environment per driver.
require("lib.utils")
local log = require("lib.logging")
local M = {}
local LOG_TIMER = "Extend.LogMode"
local loggingActive = false
local DIAGNOSTIC_LIMIT = 25
local diagnosticLines = {}

local function applyLogMode(mode)
  CancelTimer(LOG_TIMER)
  log:setLogMode(mode)
  if not log:isEnabled() then
    diagnosticLines = {}
  else
    SetTimer(LOG_TIMER, 3 * ONE_HOUR, function()
      if loggingActive then
        UpdateProperty("Log Mode", "Off", true)
      end
    end)
  end
end

function M.canLogDiagnostic(label)
  return log:isEnabled()
    and log:getLogLevel() >= log.LogLevel.DEBUG
    and (diagnosticLines[label] or 0) < DIAGNOSTIC_LIMIT
end

function M.logDiagnostic(label, message)
  if M.canLogDiagnostic(label) then
    local count = (diagnosticLines[label] or 0) + 1
    diagnosticLines[label] = count
    local suffix = count == DIAGNOSTIC_LIMIT
        and " | Limit reached. Turn Log Mode off and back on, then set Log Level to 4 - Debug."
      or ""
    pcall(log.debug, log, "%s | %s%s", label, message, suffix)
  end
end

OPC.Log_Mode = function(mode)
  if loggingActive then
    applyLogMode(mode)
    if mode == "Off" and Properties["Log Level"] ~= nil then
      UpdateProperty("Log Level", "3 - Info", true)
    end
  end
end

OPC.Log_Level = function(level)
  if loggingActive then
    log:setLogLevel(level)
  end
end

local timing

function M.diagnostics(metrics, product, encode)
  local values = require("lib.values")
  timing = metrics
  OPC.Latency_Diagnostics = function()
    metrics:setEnabled(Properties["Latency Diagnostics"] == "On")
  end
  EC.PrintTiming = function()
    local report = encode(metrics:report())
    values:update("Latency Report", report, "STRING")
    print(product .. " Timing | " .. report)
  end
  EC.ResetTiming = function()
    metrics:reset()
    values:update("Latency Report", "", "STRING")
  end
end

function M.init(allowExecute)
  if timing then
    timing:reset()
    OPC.Latency_Diagnostics()
  end
  C4:AllowExecute(allowExecute == true)
  loggingActive = false
  log:setLogMode("Off")
  diagnosticLines = {}
  log:setLogName(C4:GetDeviceData(C4:GetDeviceID(), "name"))
  loggingActive = true
  log:setLogLevel(Properties["Log Level"])
  applyLogMode(Properties["Log Mode"])
end

function M.lateInit()
  if not CheckMinimumVersion("Driver Status") then
    return false
  end
  UpdateProperty("Driver Version", C4:GetDriverConfigInfo("version"))
  return true
end

function M.destroy()
  loggingActive = false
  pcall(CancelTimer, LOG_TIMER)
  log:setLogMode("Off")
end

-- For drivers that have no extra teardown phases. An adapter's optional init runs
-- in OnDriverInit, before Director resolves saved connections.
function M.install(adapter)
  local values = require("lib.values")
  local events = require("lib.events")

  function OnDriverInit()
    M.init(false)
    values:restoreValues()
    if adapter.init then
      adapter.init()
    end
  end

  -- Director says why it loaded the driver, such as DIT_STARTUP when it started itself.
  function OnDriverLateInit(reason)
    if M.lateInit() then
      events:restoreEvents()
      adapter.start(reason)
    end
  end

  function OnDriverDestroyed()
    M.destroy()
    adapter.destroy()
  end
end

return M
