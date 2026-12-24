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
    log:warn("Log mode '%s' will expire in 3 hours", mode)
    SetTimer(LOG_TIMER, 3 * ONE_HOUR, function()
      if loggingActive then
        log:warn("Setting log mode to 'Off' (timer expired)")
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

-- The whole lifecycle, in the order of the base's example drivers. The adapter has:
--   init()             optional, in OnDriverInit, before Director resolves saved connections
--   start(reason)      sets Driver Status; Director's reason is DIT_STARTUP when it started itself
--   destroy()
--   licensed(allowed)  optional, a DriverCentral build's license: stop on false, start again on true
--   updates            optional, extend.updates in an OSS build
function M.install(adapter)
  local values = require("lib.values")
  local events = require("lib.events")
  local updateSettings = require("lib.update-settings")
  local drivercentral, supportCode
  --#ifdef DRIVERCENTRAL
  drivercentral = require("lib.drivercentral")
  supportCode = require("lib.support-code")
  --#endif
  -- Tests run the source as it is, where the second line wins.
  local licensedBuild = true
  --#ifndef DRIVERCENTRAL
  licensedBuild = false
  --#endif

  function OnDriverInit()
    if licensedBuild then
      drivercentral:startClient()
    end
    gInitialized = false
    -- A DriverCentral build keeps the Lua window closed until the Support Code opens it.
    M.init(not licensedBuild)
    values:restoreValues()
    if adapter.init then
      adapter.init()
    end
  end

  function OnDriverLateInit(reason)
    if not M.lateInit() then
      return
    end
    events:restoreEvents()
    for name in pairs(Properties) do
      OnPropertyChanged(name)
    end
    gInitialized = true
    adapter.start(reason)
    if adapter.updates then
      adapter.updates.start()
    end
    if licensedBuild then
      local status
      drivercentral:startGate(function(allowed)
        if not allowed then
          status = Properties["Driver Status"]
        end
        if adapter.licensed then
          adapter.licensed(allowed)
        elseif allowed and Properties["Driver Status"] == drivercentral.UNLICENSED_STATUS then
          UpdateProperty("Driver Status", status)
        end
        if not allowed then
          UpdateProperty("Driver Status", drivercentral.UNLICENSED_STATUS)
        end
      end)
    end
  end

  function OnDriverDestroyed()
    M.destroy()
    adapter.destroy()
  end

  function OPC.Driver_Status()
    if not gInitialized then
      UpdateProperty("Driver Status", "Initializing", false)
    end
  end

  -- Every item of the repo's drivers keeps the same update settings.
  function OPC.Automatic_Updates(value)
    if gInitialized then
      updateSettings:share("Automatic Updates", value)
    end
  end

  function OPC.Update_Channel(value)
    if gInitialized then
      updateSettings:share("Update Channel", value)
    end
  end

  function EC.SET_UPDATE_SETTING(params)
    updateSettings:take(params)
  end

  if licensedBuild then
    function OPC.Support_Code(value)
      supportCode:enter(value)
    end
  end
end

return M
