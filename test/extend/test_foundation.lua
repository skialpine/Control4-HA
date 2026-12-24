require("c4_shim")
local foundation = require("extend.foundation")
local log = require("lib.logging")
Properties["Log Mode"], Properties["Log Level"] = "Log", "3 - Info"
Properties["Driver Version"] = ""
local run, allowed = {}, nil
function C4:AllowExecute(value)
  allowed = value
end
function C4:UpdateProperty(name, value)
  Properties[name] = value
end
function CheckMinimumVersion()
  return true
end
require("lib.values").restoreValues = function()
  run[#run + 1] = "values"
end
require("lib.events").restoreEvents = function()
  run[#run + 1] = "events"
end
local sent, saw = {}, nil
Properties["Automatic Updates"], Properties["Update Channel"] = "On", "Production"
Properties["Example"] = "saved"
function OPC.Example(value)
  saw = value
end
function C4:GetDevicesByC4iName()
  return { [C4:GetDeviceID()] = "This", [900] = "Other" }
end
require("lib.driver-filenames")[1] = "Example.c4z"
function SendToDevice(id, command, params)
  sent[#sent + 1] = id .. command .. params.Name .. "=" .. params.Value
end
foundation.install({
  init = function()
    run[#run + 1] = "init"
  end,
  start = function(reason)
    assert(reason == "DIT_STARTUP" and gInitialized)
    -- Every property handler has run, and none shared a setting that nobody changed.
    assert(saw == "saved" and #sent == 0)
    assert(Properties["Driver Status"] == "Initializing")
    run[#run + 1] = "start"
  end,
  destroy = function()
    run[#run + 1] = "destroy"
  end,
  updates = {
    start = function()
      run[#run + 1] = "updates"
    end,
  },
})
Properties["Driver Status"] = "From before"
OnDriverInit()
assert(allowed == true and log:isEnabled() and table.concat(run, ",") == "values,init")
OnDriverLateInit("DIT_STARTUP")

-- A setting changed here goes to the other items. One that arrives is kept and not sent on.
OnPropertyChanged("Automatic Updates")
assert(#sent == 1 and sent[1] == "900SET_UPDATE_SETTINGAutomatic Updates=On", sent[1])
EC.SET_UPDATE_SETTING({ Name = "Automatic Updates", Value = "Off" })
assert(Properties["Automatic Updates"] == "Off" and #sent == 1)
OnPropertyChanged("Update Channel")
assert(#sent == 2 and sent[2] == "900SET_UPDATE_SETTINGUpdate Channel=Production", sent[2])

OnDriverDestroyed()
assert(not log:isEnabled() and table.concat(run, ",") == "values,init,events,start,updates,destroy")

-- The init phase is optional.
foundation.install({ start = function() end, destroy = function() end })
OnDriverInit()

-- A DriverCentral build, as the base's preprocessor leaves the source.
local file = assert(io.open("src/extend/foundation.lua"))
local source = file:read("*a"):gsub("%-%-#ifndef DRIVERCENTRAL.-%-%-#endif", "")
file:close()
local gate, code
local clients = 0
package.loaded["lib.drivercentral"] = {
  UNLICENSED_STATUS = "No active license",
  startClient = function()
    assert(OnDriverLateInit)
    clients = clients + 1
  end,
  startGate = function(_, changed)
    gate = changed
  end,
}
package.loaded["lib.support-code"] = {
  enter = function(_, value)
    code = value
  end,
}
local licensed = assert(loadstring(source))()
local function status()
  return Properties["Driver Status"]
end
local started = 0
licensed.install({
  start = function()
    started = started + 1
    UpdateProperty("Driver Status", "Connected")
  end,
  destroy = function() end,
})
OnDriverInit()
assert(allowed == false and clients == 1)
OnDriverLateInit()
gate(false)
assert(status() == "No active license")
gate(true)
assert(status() == "Connected" and started == 1)
-- A status the adapter set while unlicensed is newer than the saved one.
gate(false)
UpdateProperty("Driver Status", "Waiting for connector")
gate(true)
assert(status() == "Waiting for connector")
Properties["Support Code"] = "123"
OnPropertyChanged("Support Code")
assert(code == "123")

-- An adapter that stops without a license starts itself again.
local heard = {}
licensed.install({
  start = function() end,
  destroy = function() end,
  licensed = function(value)
    heard[#heard + 1] = tostring(value)
    UpdateProperty("Driver Status", value and "Connecting" or "Stopped")
  end,
})
OnDriverInit()
OnDriverLateInit()
gate(false)
assert(status() == "No active license")
gate(true)
assert(status() == "Connecting" and table.concat(heard, ",") == "false,true")
