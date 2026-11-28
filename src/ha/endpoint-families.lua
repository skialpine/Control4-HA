-- Native HA families use independent catalog scopes and existing suite wiring.
local M = {}
M.order =
  { "binary_sensor", "sensor", "fan", "blinds", "garage", "climate", "lock", "alarm_control_panel", "media_player" }
local entries = {
  binary_sensor = { "Binary sensors", "binary_sensor", "BinarySensor" },
  sensor = { "Sensors", "sensor", "Sensor" },
  fan = { "Fans", "fan", "Fan", "fan" },
  blinds = { "Blinds", "cover", "Blinds", "blind" },
  garage = { "Garage doors", "cover", "GarageDoor", "blind" },
  climate = { "Thermostats", "climate", "Thermostat", "thermostatV2" },
  lock = { "Locks", "lock", "Lock", "lock" },
  alarm_control_panel = { "Alarm panels", "alarm_control_panel", "AlarmPanel", "securitypanel", "security" },
  media_player = { "Media players", "media_player", "MediaPlayer", "media_service" },
}
M.domains = {}
for _, family in ipairs(M.order) do
  local name, domain, suffix, proxy, extraProxy = unpack(entries[family])
  local model = "Control4.HA." .. suffix
  M[family] = {
    name = name,
    domain = domain,
    model = model,
    file = model .. ".c4z",
    proxies = { ["5001"] = proxy, ["5002"] = extraProxy },
  }
  M.domains[domain] = true
end
M.binary_sensor.file = "HA.Binary.Sensor.c4z"
M.binary_sensor.model = "HA Binary Sensor"
M.binary_sensor.retainsLegacyInput = true
M.binary_sensor.predecessorVersion = 102
M.sensor.file = "HA.Generic.Sensor.c4z"
M.sensor.model = "HA Generic Sensor"
M.sensor.retainsLegacyInput = true
M.sensor.predecessorVersion = 110
M.climate.file = "HA.Thermostat.c4z"
M.climate.model = "HA Thermostat"
M.climate.retainsLegacyInput = true
M.climate.predecessorVersion = 108
-- These keep the original BP file, model, proxy and connections so the
-- installer's import updates an original in place. Only a needed proxy change
-- (Switch, Garage Door) justifies a replacement.
for family, identity in pairs({
  fan = { "HA.Fan.c4z", "HA Fan", 102 },
  blinds = { "HA.Blinds.c4z", "HA Blinds", 102 },
  lock = { "HA.Lock.c4z", "HA Lock", 102 },
  alarm_control_panel = { "HA.Alarm.Panel.c4z", "HA Alarm Panel", 101 },
  media_player = { "HA.Media.Player.c4z", "HA Media Player", 102 },
}) do
  local package = M[family]
  package.file, package.model, package.predecessorVersion = unpack(identity)
  package.retainsLegacyInput = true
end
-- BP also released HA.Fan.c4z as 104.
M.fan.predecessorVersions = { [102] = true, [104] = true }
-- BP Alarm Panel 102 is a later release of the same package.
M.alarm_control_panel.predecessorVersions = { [101] = true, [102] = true }
-- BP shipped one Fan package per speed count. Each variant is the same suite
-- driver under the original file name, so its devices update in place and
-- keep the speed count their Programming was written for.
M.fan.speeds = 6
M.fan.variants = {
  { file = "HA.Fan.3-speed.c4z", speeds = 3, predecessorVersion = 103 },
  { file = "HA.Fan.4-speed.c4z", speeds = 4, predecessorVersion = 103 },
  { file = "HA.Fan.5-speed.c4z", speeds = 5, predecessorVersion = 103 },
  { file = "HA.Fan.6-speed.c4z", speeds = 6, predecessorVersion = 103 },
  { file = "HA.Fan.9-speed.c4z", speeds = 9, predecessorVersion = 104 },
}
-- Every package file of a family, the default first.
function M.files(family)
  local package = M[family]
  local files = { package.file }
  for _, variant in ipairs(package.variants or {}) do
    files[#files + 1] = variant.file
  end
  return files
end
-- Singular names for installer messages about one driver of a family.
local nouns = {
  light = "light",
  switch = "switch",
  binary_sensor = "sensor",
  sensor = "sensor",
  fan = "fan",
  blinds = "blind",
  garage = "garage door",
  climate = "thermostat",
  lock = "lock",
  alarm_control_panel = "alarm panel",
  media_player = "media player",
}
function M.noun(family)
  return nouns[family] or "device"
end
function M.eligible(family, domain, attributes)
  local definition = entries[family]
  if not definition or definition[2] ~= domain then
    return false
  end
  if domain == "cover" then
    local class = attributes.device_class
    local door = class == "garage"
    return (family == "garage") == door
  end
  return true
end
return M
