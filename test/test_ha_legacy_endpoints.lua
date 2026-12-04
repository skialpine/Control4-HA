local T = require("testlib")
local legacy = require("ha.legacy-driver-profile")
local endpoints = require("ha.legacy-endpoints")

T.section("Only legacy drivers without a migration profile are listed")
T.truthy("the legacy Alarm has a migration profile", legacy.contains(require("ha.legacy-identity").file("alarm")))
for listed in endpoints.files():gmatch("[^,]+") do
  T.falsy(listed .. " has no migration profile", legacy.contains(listed))
end

T.finish()
