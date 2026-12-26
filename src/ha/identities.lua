-- Installed identities are an append-only contract; AGPL-3.0.
local identities = {
  api = 1,
  packages = {
    coordinator = { file = "HA.Coordinator.c4z", model = "HA Coordinator" },
    light = { file = "HA.Light.c4z", model = "HA Light", proxy = "light_v2" },
    interimLight = { file = "Control4.HA.Light.c4z", model = "Control4.HA.Light" },
    switch = { file = "Control4.HA.Switch.c4z", model = "Control4.HA.Switch", proxy = "uibutton" },
    relay = { file = "Control4.HA.Relay.c4z", model = "Control4.HA.Relay" },
  },
  legacyPrototypes = {
    ["HA.Light.c4z"] = { model = "HA Light", family = "light", version = "1" },
    ["HA.Switch.c4z"] = { model = "HA Switch", family = "switch", version = "107" },
  },
  minimumOS = "3.3.0",
  coordinatorClass = "SKIALPINE_HA_SUITE_V1",
  legacyCoordinatorClass = "HA_DEVICE",
  coordinatorBinding = 1,
  lightCoordinatorBinding = 999,
  proxy = 5001,
  relay = 2,
  targetLinks = { top = 203, bottom = 204, toggle = 205 },
  lightLinks = { top = 200, bottom = 201, toggle = 202 },
  -- The legacy HA Light's White temperature and Hue links, under their own IDs.
  lightColorLinks = { whiteOff = 82, hueOff = 83, whiteOn = 87, hueOn = 88, whiteToggle = 92, hueToggle = 93 },
  links = { top = 300, toggle = 301, bottom = 302 },
  events = { stateOn = 1000, stateOff = 1001, unavailable = 1002 },
  conditions = { on = 1000, off = 1001, available = 1002 },
  -- Values allocates these in this order on first install and restores their IDs.
  variables = {
    { name = "Selected Endpoint", kind = "STRING", initial = "" },
    { name = "State", kind = "STRING", initial = "Unknown" },
    { name = "Available", kind = "BOOL", initial = false },
    -- Never a property: see ha.command-result.
    { name = "Last Command Result", kind = "STRING", initial = "", options = { property = false } },
    { name = "Latency Report", kind = "STRING", initial = "" },
  },
}
local families = require("ha.endpoint-families")
for _, family in ipairs(families.order) do
  identities.packages[family] = families[family]
end
-- The Coordinator input a family's driver uses: the Light and every package
-- that keeps its predecessor's connection use the legacy input.
function identities.coordinatorInput(family)
  local package = identities.packages[family]
  return (family == "light" or package and package.retainsLegacyInput) and identities.lightCoordinatorBinding
    or identities.coordinatorBinding
end
return identities
