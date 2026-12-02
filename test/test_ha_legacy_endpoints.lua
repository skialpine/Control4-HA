local T = require("testlib")
local legacy = require("ha.legacy-driver-profile")
local endpoints = require("ha.legacy-endpoints")

local file = require("ha.legacy-identity").file("alarm")
local properties = {}
function C4:GetDeviceData(_, key)
  return ({
    model = "Home Assistant Alarm Control Panel",
    version = "20261008",
    manufacturer = require("ha.legacy-identity").vendor,
  })[key]
end
function GetDeviceProperties()
  return properties
end
legacy.gatewayAt = function()
  return 77
end

T.section("A review-only legacy driver reports the entity it controls")
T.falsy("a driver with a migration profile is offered for migration instead", legacy.contains(file))
properties = {
  ["Device Address Selection"] = "Automatic",
  ["Entity ID Selected"] = "[alarm_control_panel.home] Home alarm",
  ["Entity ID"] = "alarm_control_panel.stale_manual",
}
T.eq(
  "Automatic reads the bracketed selection, not the stale manual Entity ID",
  endpoints.inspect(41, file).selected,
  "alarm_control_panel.home"
)
properties["Device Address Selection"] = "Manual"
properties["Entity ID"] = "alarm_control_panel.home"
T.eq(
  "Manual reads the manual Entity ID when it agrees",
  endpoints.inspect(41, file).selected,
  "alarm_control_panel.home"
)
properties["Entity ID"] = "alarm_control_panel.other"
T.eq("a manual Entity ID that disagrees with the selection is unresolved", endpoints.inspect(41, file).selected, nil)
properties["Device Address Selection"] = "Automatic"
properties["Entity ID Selected"] = "[light.hall] Hall light"
T.eq("an entity outside the driver's family is never reported", endpoints.inspect(41, file).selected, nil)

T.section("Only legacy drivers without a migration profile are listed")
for listed in endpoints.files():gmatch("[^,]+") do
  T.falsy(listed .. " has no migration profile", legacy.contains(listed))
end

T.finish()
