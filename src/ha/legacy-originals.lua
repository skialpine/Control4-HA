-- The original BP drivers, by model: the versions released under the model's
-- own file name, any other released files with their version and the Home
-- Assistant domain it controls. family is the suite family Quick Setup lists
-- an original under for review (legacy-endpoints); one without is not listed.
local M = {}
M.models = {
  ["HA Alarm Panel"] = {
    family = "alarm_control_panel",
    domain = "alarm_control_panel",
    versions = { "101", "102" },
  },
  ["HA Binary Sensor"] = { family = "binary_sensor", domain = "binary_sensor", versions = { "102" } },
  ["HA Blinds"] = { family = "blinds", domain = "cover", versions = { "102" } },
  ["HA Fan"] = {
    family = "fan",
    domain = "fan",
    versions = { "102", "104" },
    variants = {
      ["HA.Fan.3-speed.c4z"] = "103",
      ["HA.Fan.4-speed.c4z"] = "103",
      ["HA.Fan.5-speed.c4z"] = "103",
      ["HA.Fan.6-speed.c4z"] = "103",
      ["HA.Fan.9-speed.c4z"] = "104",
    },
  },
  ["HA Garage Door"] = { domain = "cover", versions = { "101" } },
  ["HA Generic Sensor"] = { family = "sensor", domain = "sensor", versions = { "110" } },
  ["HA Light"] = { domain = "light", versions = { "106" } },
  ["HA Lock"] = { family = "lock", domain = "lock", versions = { "102" } },
  ["HA Media Player"] = { family = "media_player", domain = "media_player", versions = { "102" } },
  ["HA Switch"] = { domain = "switch", versions = { "106" } },
  ["HA Thermostat"] = { family = "climate", domain = "climate", versions = { "108" } },
}

-- The model's own file name, as BP built it.
function M.file(model)
  return (model:gsub(" ", ".")) .. ".c4z"
end

-- The model's row when file, model, manufacturer and version name a released
-- original, and nil otherwise.
function M.released(file, model, manufacturer, version)
  local row = M.models[model]
  if not row or manufacturer ~= "BP" then
    return nil
  end
  version = tostring(version)
  if file == M.file(model) then
    for _, released in ipairs(row.versions) do
      if released == version then
        return row
      end
    end
  elseif row.variants and row.variants[file] == version then
    return row
  end
end

return M
