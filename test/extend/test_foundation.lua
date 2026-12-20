require("c4_shim")
local foundation = require("extend.foundation")
local log = require("lib.logging")
Properties["Log Mode"], Properties["Log Level"] = "Log", "3 - Info"
Properties["Driver Version"] = ""
local run, allowed = {}, nil
function C4:AllowExecute(value)
  allowed = value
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
foundation.install({
  start = function()
    run[#run + 1] = "start"
  end,
  destroy = function()
    run[#run + 1] = "destroy"
  end,
})
OnDriverInit()
assert(allowed == false and log:isEnabled() and table.concat(run) == "values")
OnDriverLateInit()
OnDriverDestroyed()
assert(not log:isEnabled() and table.concat(run, ",") == "values,events,start,destroy")
