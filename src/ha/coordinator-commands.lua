-- Home Assistant Connection's commands: suite messages and requests from the
-- other drivers, Programming's Call Service, and the Actions tab.
local codec = require("ha.codec")
local log = require("lib.logging")
local metrics = require("ha.performance").shared

local M = {}

-- The Actions tab's commands print why they did nothing before the driver starts.
local NOT_STARTED = "The Coordinator has not started. Check Driver Status, then try again."

-- The Call Service failure Last action shows and the call that made it: a later
-- call's success clears it, an older call's success finishing late does not.
local serviceProblem, serviceCalls = nil, 0

-- `S` is the Coordinator's live state: `ready`, `connection`, `hub` and
-- `legacy`, with `apply()`, `cancelPortSearch()` and `APPLY_TIMER`.
function M.install(S)
  EC.suppressDebug.HA_SUITE_V1 = true
  EC.HA_SUITE_V1 = function(params)
    if S.ready and S.hub then
      -- A decode error can quote the payload, which carries Home Assistant
      -- state; it is not logged. Any other error reaches the handler error log.
      local decoded, message = pcall(codec.decode, params.PAYLOAD)
      if decoded then
        S.hub:receive(message)
      else
        log:warn("Home Assistant Connection ignored a suite message it could not read")
      end
    end
  end
  RFP.suppressDebug[1] = RFP.suppressDebug[1] or {}
  RFP.suppressDebug[1].HA_GET_STATE = true
  RFP.HA_GET_STATE = function(binding, _, params)
    if S.ready and S.legacy then
      S.legacy:request(binding, params)
    end
  end
  RFP.suppressDebug[1].HA_RELEASE_STATES = true
  RFP.HA_RELEASE_STATES = function(binding, _, params)
    if S.ready and S.legacy then
      S.legacy:release(binding, params)
    end
  end
  RFP.HA_GET_CONNECTION_STATUS = function(binding)
    if S.ready and S.legacy then
      S.legacy:connectionStatus(binding, true)
    end
  end
  RFP.suppressDebug[1].HA_CALL_SERVICE = true
  RFP.HA_CALL_SERVICE = function(binding, _, params)
    if S.ready and S.legacy then
      S.legacy:service(binding, params)
    end
  end

  EC.PrintDiagnostics = function()
    if S.ready and S.hub then
      print("Home Assistant connection | " .. codec.encode(S.hub:diagnostics()))
    end
  end

  EC.PRINT_ENTITY_TABLE = function()
    if S.ready and S.hub then
      local list = S.hub:linkedEntityIds(S.legacy:linkedEntities())
      print("Linked Home Assistant IDs: " .. #list)
      for _, entity in ipairs(list) do
        print(entity)
      end
    end
  end

  EC.suppressDebug["Call Service"] = true
  EC.suppressDebug.Call_Service = true
  EC.Call_Service = function(params)
    if S.ready and S.hub then
      local current = S.hub
      serviceCalls = serviceCalls + 1
      local call = serviceCalls
      local function report(ok, problem)
        if not S.ready or current ~= S.hub then
          return
        elseif not ok then
          serviceProblem = { text = problem, call = call }
          UpdateProperty("Last action", problem)
          SetPropertyVisible("Last action", true)
        elseif serviceProblem and serviceProblem.call < call and Properties["Last action"] == serviceProblem.text then
          -- Only the failure goes: another action's result stays.
          serviceProblem = nil
          UpdateProperty("Last action", "")
          SetPropertyVisible("Last action", false)
        end
      end
      if not pcall(current.programmedService, current, params, report) then
        report(false, "Check the saved Home Assistant action and its selected variables.")
      end
    end
  end
  EC.PrintServices = function()
    if not (S.ready and S.hub) then
      return print(NOT_STARTED)
    end
    S.hub:services(function(lines, problem)
      if not lines then
        print(problem)
        return
      end
      -- One print: Composer's Lua tab can reorder many separate quick prints.
      print("Home Assistant services: " .. #lines .. "\n" .. table.concat(lines, "\n"))
    end)
  end
  -- Runs a service from the Actions tab, as Call Service would, so the installer
  -- can try it before writing Programming. Data can hold private values, so the
  -- parameters are not logged.
  EC.suppressDebug.RunService = true
  EC.RunService = function(params)
    if not (S.ready and S.hub) then
      return print(NOT_STARTED)
    end
    local service = tostring(params.Service or "")
    local function report(ok, problem)
      print(ok and ("Home Assistant ran " .. service .. ".") or problem)
    end
    if not pcall(S.hub.programmedService, S.hub, params, report) then
      report(false, "Check Service, Entity ID and Data.")
    end
  end
  EC.WS_CONNECT = function()
    if S.ready then
      CancelTimer(S.APPLY_TIMER)
      S.cancelPortSearch()
      S.apply()
    end
  end
  EC.WS_DISCONNECT = function()
    if S.ready and S.connection then
      CancelTimer(S.APPLY_TIMER)
      S.cancelPortSearch()
      S.connection:disconnect()
    end
  end
  EC.RetrySelected = function()
    if S.ready and S.hub then
      local result
      if not S.hub.online then
        result = "Connect to Home Assistant, then retry linked devices."
      elseif not next(S.hub.entities) then
        result = "There are no linked devices to retry."
      else
        S.hub:retry()
        result = "Requested a connection check for linked devices. Open Device Setup on a device to see its status."
      end
      UpdateProperty("Last action", result)
      SetPropertyVisible("Last action", true)
    end
  end
  OBC[1] = function(_, _, bIsBound, otherDeviceId)
    local span = metrics:start("binding.reconcile")
    if S.legacy then
      S.legacy:bindingChanged()
    end
    if S.hub then
      S.hub:reconcileBindings(bIsBound == false and tonumber(otherDeviceId) or nil)
    end
    metrics:finish(span, "ok")
  end
end

return M
