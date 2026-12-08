-- Native HA families use independent catalog scopes and existing suite wiring.
local M = {}
M.order = {
  "binary_sensor",
  "sensor",
  "fan",
  "blinds",
  "garage",
  "climate",
  "lock",
  "alarm_control_panel",
  "media_player",
  "event",
  "select",
  "humidifier",
}
local entries = {
  binary_sensor = { "Binary sensors", "binary_sensor", "BinarySensor" },
  sensor = { "Sensors", "sensor", "Sensor" },
  fan = { "Fans", "fan", "Fan", "fan" },
  blinds = { "Blinds", "cover", "Blinds", "blind" },
  garage = { "Garage doors", "cover", "GarageDoor" },
  climate = { "Thermostats", "climate", "Thermostat", "thermostatV2" },
  lock = { "Locks", "lock", "Lock", "lock" },
  alarm_control_panel = { "Alarm panels", "alarm_control_panel", "AlarmPanel", "securitypanel", "security" },
  media_player = { "Media players", "media_player", "MediaPlayer", "media_service" },
  event = { "Events", "event", "Event" },
  select = { "Selects", "select", "Select" },
  humidifier = { "Humidifiers and dehumidifiers", "humidifier", "Humidifier", "thermostatV2" },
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
-- The proxy commands the Alarm Panel carries out, each with the settings that
-- identify it. Programming that sends one to an original's proxy of the same
-- type moves with the migration; the code an action carries is not compared,
-- so the migration never keeps it.
M.alarm_control_panel.proxyCommands = {
  ["security.c4i"] = { PARTITION_ARM = { ArmType = true }, PARTITION_DISARM = {} },
}
M.binary_sensor.file = "HA.Binary.Sensor.c4z"
M.binary_sensor.model = "HA Binary Sensor"
M.binary_sensor.retainsLegacyInput = true
M.sensor.file = "HA.Generic.Sensor.c4z"
M.sensor.model = "HA Generic Sensor"
M.sensor.retainsLegacyInput = true
M.climate.file = "HA.Thermostat.c4z"
M.climate.model = "HA Thermostat"
M.climate.retainsLegacyInput = true
-- These keep the original BP file, model, proxy and connections so a suite
-- update brings an original up in place. Only a needed proxy change (the
-- Switch's app control) justifies a replacement.
for family, identity in pairs({
  garage = { "HA.Garage.Door.c4z", "HA Garage Door" },
  fan = { "HA.Fan.c4z", "HA Fan" },
  blinds = { "HA.Blinds.c4z", "HA Blinds" },
  lock = { "HA.Lock.c4z", "HA Lock" },
  alarm_control_panel = { "HA.Alarm.Panel.c4z", "HA Alarm Panel" },
  media_player = { "HA.Media.Player.c4z", "HA Media Player" },
}) do
  local package = M[family]
  package.file, package.model = unpack(identity)
  package.retainsLegacyInput = true
end
-- The fan proxy takes its speed count only from driver.xml, so BP shipped one
-- Fan package per count (the default has six). Each variant is the suite Fan
-- under the original file name, so BP devices update in place and keep the
-- count their Programming was written for. The on/off and two-speed
-- packages, which BP did not ship, take fans without speed control and the
-- two-speed legacy fans.
M.fan.speeds = 6
M.fan.variants = {
  { file = "HA.Fan.1-speed.c4z", speeds = 1 },
  { file = "HA.Fan.2-speed.c4z", speeds = 2 },
  { file = "HA.Fan.3-speed.c4z", speeds = 3 },
  { file = "HA.Fan.4-speed.c4z", speeds = 4 },
  { file = "HA.Fan.5-speed.c4z", speeds = 5 },
  { file = "HA.Fan.6-speed.c4z", speeds = 6 },
  { file = "HA.Fan.9-speed.c4z", speeds = 9 },
}
-- Every file of a package, the default first.
function M.packageFiles(package)
  local files = { package.file }
  for _, variant in ipairs(package.variants or {}) do
    files[#files + 1] = variant.file
  end
  return files
end
-- Every package file of a family, the default first.
function M.files(family)
  return M.packageFiles(M[family])
end
-- The file a new device of this package runs: the variant declaring the given
-- speed count, otherwise the default.
function M.packageFile(package, speeds)
  if speeds ~= package.speeds then
    for _, variant in ipairs(package.variants or {}) do
      if variant.speeds == speeds then
        return variant.file
      end
    end
  end
  return package.file
end
-- The speed count Home Assistant reports for a fan: one without speed
-- control, otherwise 100 / percentage_step when that is a whole count of 2 to 9.
function M.fanSpeeds(attributes)
  local features, step = attributes.supported_features, attributes.percentage_step
  if type(features) ~= "number" then
    return nil
  elseif bit.band(features, 1) == 0 then
    return 1
  elseif type(step) ~= "number" or step <= 0 then
    return nil
  end
  local count = 100 / step
  local rounded = math.floor(count + 0.5)
  if rounded >= 2 and rounded <= 9 and math.abs(count - rounded) < 0.01 then
    return rounded
  end
end
-- Installer messages about one driver of a family. A driver with no family is
-- an original BP Switch, the only predecessor whose rows do not name one.
local function familyOf(family)
  return family or "switch"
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
  event = "event entity",
  select = "select entity",
  humidifier = "humidifier or dehumidifier",
}
function M.noun(family)
  return nouns[familyOf(family)] or "device"
end
-- What a driver of the family does with its device, as in "still reports the sensor".
local verbs = {
  binary_sensor = "reports",
  sensor = "reports",
  event = "reports",
}
function M.verb(family)
  return verbs[familyOf(family)] or "controls"
end
-- What to try after migrating a driver of the family, before removing the old one.
local tests = {
  light = "Test on/off and any dimming or color controls you use.",
  switch = "Turn the switch on and off.",
  binary_sensor = "Check that the sensor shows its current state.",
  sensor = "Check that the sensor shows its current reading.",
  fan = "Turn the fan on and off, and change its speed if it has speeds.",
  blinds = "Open and close the blind, and try any stop, position or tilt controls it has.",
  garage = "Open and close the garage door.",
  climate = "Change the mode and setpoint, and check the temperature it shows.",
  lock = "Lock and unlock it, and check the state it shows.",
  alarm_control_panel = "Arm and disarm it, and check the state it shows.",
  media_player = "Play, pause and change the volume, and open an app if you use them.",
  event = "Trigger the event in Home Assistant and check that the Programming event runs.",
  select = "Choose an option, and check the option it shows.",
  humidifier = "Turn it on and off, change its target humidity, and check the humidity it shows.",
}
function M.test(family)
  return tests[familyOf(family)] or "Test the controls you use."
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
