local T = require("testlib")
local deviceData = require("ha.device-data")
local ids = require("ha.identities")
local installed = require("ha.installed-suite")

local data, reads = {}, {}
function C4:GetDeviceData(device, key)
  reads[#reads + 1] = device .. "." .. key
  return (data[device] or {})[key]
end
local function count()
  local n = #reads
  reads = {}
  return n
end

T.section("Inside a pass, a model, manufacturer or version is read once")
data[5] = { model = "HA Light", manufacturer = "Home Assistant", version = "2026120601", name = "Hall" }
deviceData.pass(function()
  for _ = 1, 3 do
    deviceData.get(5, "model")
    deviceData.get(5, "manufacturer")
    deviceData.get("5", "version")
  end
  T.eq("each key is read from Director once", count(), 3)
  T.eq("and answers what Director answered", deviceData.get(5, "version"), "2026120601")
  deviceData.get(5, "name")
  deviceData.get(5, "name")
  T.eq("a name is read each time, since a rename changes it", count(), 2)
  T.eq(
    "a device Director has no value for is read once",
    { deviceData.get(9, "model"), deviceData.get(9, "model") },
    {}
  )
  T.eq("and answers nil", count(), 1)
  deviceData.pass(function()
    deviceData.get(5, "model")
  end)
  T.eq("a pass inside a pass shares its values", count(), 0)
end)

T.section("Outside a pass, and in the next one, every read goes to Director")
deviceData.get(5, "model")
deviceData.get(5, "model")
T.eq("outside a pass nothing is kept", count(), 2)
data[5].version = "2026120701"
T.eq(
  "a new pass reads the value again",
  deviceData.pass(function()
    return deviceData.get(5, "version")
  end),
  "2026120701"
)

T.section("An error ends the pass and keeps the stack where it was raised")
T.raises("the error reaches the caller", function()
  deviceData.pass(function()
    deviceData.get(5, "model")
    error("check failed")
  end)
end, "check failed")
local ok, err = pcall(deviceData.pass, function()
  error("deep failure")
end)
T.eq("the error carries its stack", { ok, tostring(err):find("stack traceback", 1, true) ~= nil }, { false, true })
count()
deviceData.get(5, "model")
T.eq("after an error nothing is kept", count(), 1)

T.section("Reading the installed suite twice in a pass reads each device once")
local package = ids.packages.light
local lights = {}
for id = 100, 129 do
  lights[id] = true
  data[id] = { model = package.model, version = "2026120601" }
end
function C4:GetDevicesByC4iName(file)
  return file == package.file and lights or {}
end
count()
deviceData.pass(function()
  installed.read()
  installed.read()
end)
T.eq("30 lights cost 60 reads, not 120", count(), 60)

T.finish()
