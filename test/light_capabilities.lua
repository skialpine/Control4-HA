-- Seed the shim with the packaged Light driver's driver.xml capabilities, with
-- any overrides, for suite tests that build the Light adapter directly.
local D = require("light_drivers")
local F = require("c4_fixtures")

return function(overrides)
  local caps = F.capabilities(assert(D.xml(D.root(), "light")))
  for key, value in pairs(overrides or {}) do
    caps[key] = value
  end
  ShimSetCapabilities(caps)
  return caps
end
