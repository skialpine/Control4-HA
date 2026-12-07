-- The suite's exact-selected companion bind in lib.companions: it binds the chosen device, and a new one is shown
-- only in its room's Navigators.
--
-- Run from the driver root:
--   make test
-- or:
--   ./test/run_test.sh test_companions_selected.lua

local T = require("testlib")

require("c4_shim")
local companions = require("lib.companions")

local ME = C4:GetDeviceID()
local LIGHT = "example_light.c4z"
local KITCHEN, OFFICE = 10, 11
local COMPANION = 500

local refreshed, shown = 0, {}
function RefreshNavs()
  refreshed = refreshed + 1
end
local sendToDevice = C4.SendToDevice
function C4:SendToDevice(...)
  local id, command, params = ...
  if command == "SET_DEVICE_HIDDEN_STATE" then
    shown[#shown + 1] = string.format("%d %d %s", id, params.DEVICE_ID, tostring(params.IS_HIDDEN))
  end
  return sendToDevice(self, ...)
end

local function project()
  ShimResetDynamicBindings()
  ShimSetDevices({
    [KITCHEN] = { deviceName = "Kitchen", driverFileName = "roomdevice.c4i" },
    [OFFICE] = { deviceName = "Office", driverFileName = "roomdevice.c4i" },
    [COMPANION] = {
      deviceName = "Pendant",
      driverFileName = LIGHT,
      roomId = OFFICE,
      proxies = { [COMPANION + 1] = true },
    },
    [COMPANION + 1] = { deviceName = "Pendant", driverFileName = "proxy.c4i", roomId = OFFICE },
  })
  ShimSetRoom(KITCHEN)
  companions:reset()
  refreshed, shown = 0, {}
end

local need = { binding = 5012, file = LIGHT, consumer = 5002, class = "EXAMPLE_LIGHT", name = "Pendant", room = OFFICE }

T.section("A new selected companion is bound and shown only in its room")
project()
T.eq(
  "the bind is confirmed",
  companions:bindSelected(need, COMPANION, function()
    return true
  end, true),
  true
)
T.eq("it is bound to the binding", C4:GetBoundProviderDevice(COMPANION, 5002), ME)
table.sort(shown)
T.eq("its proxy is shown in the office and hidden in the kitchen", shown, {
  string.format("%d %d true", KITCHEN, COMPANION + 1),
  string.format("%d %d false", OFFICE, COMPANION + 1),
})
T.eq("Navigators are refreshed once", refreshed, 1)

T.section("An existing selected companion keeps where it is shown")
project()
companions:bindSelected(need, COMPANION, function()
  return true
end, false)
T.eq("nothing is shown or hidden", shown, {})
T.eq("Navigators are still refreshed", refreshed, 1)

T.section("A bind that does not read back reports failure and changes nothing else")
project()
T.eq(
  "the bind is refused",
  companions:bindSelected(need, COMPANION, function()
    return false
  end, true),
  false
)
T.eq("nothing is shown or hidden", shown, {})
T.eq("Navigators are not refreshed", refreshed, 0)

T.finish()
