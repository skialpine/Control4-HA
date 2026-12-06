-- Read-only candidate identities for legacy drivers with no migration profile.
-- Detection never grants a migration or service lease.
local ids = require("ha.identities")
local contract = require("ha.contract")
local legacy = require("ha.legacy-driver-profile")
local deviceData = require("ha.device-data")
local M = {}
local originals = {}
local function original(family, model, versions, files)
  local row = { family = family, model = model, versions = versions, manufacturer = "BP" }
  for _, file in ipairs(files or { model:gsub(" ", ".") .. ".c4z" }) do
    originals[file] = row
  end
end
original("alarm_control_panel", "HA Alarm Panel", { ["101"] = true, ["102"] = true })
original("binary_sensor", "HA Binary Sensor", { ["102"] = true })
original("blinds", "HA Blinds", { ["102"] = true })
original("fan", "HA Fan", { ["102"] = true, ["104"] = true })
original("fan", "HA Fan", { ["103"] = true }, {
  "HA.Fan.3-speed.c4z",
  "HA.Fan.4-speed.c4z",
  "HA.Fan.5-speed.c4z",
  "HA.Fan.6-speed.c4z",
})
original("fan", "HA Fan", { ["104"] = true }, { "HA.Fan.9-speed.c4z" })
original("sensor", "HA Generic Sensor", { ["110"] = true })
original("lock", "HA Lock", { ["102"] = true })
original("media_player", "HA Media Player", { ["102"] = true })
original("climate", "HA Thermostat", { ["108"] = true })

function M.files()
  local matches = {}
  for file in pairs(originals) do
    matches[#matches + 1] = file
  end
  table.sort(matches)
  return table.concat(matches, ",")
end

function M.inspect(id, file)
  local profile = originals[file]
  -- A driver with a migration profile is offered for migration instead.
  if not profile or legacy.contains(file) then
    return nil
  end
  local model = deviceData.get(id, "model")
  local version = deviceData.get(id, "version")
  if
    type(model) ~= "string"
    or model:match("^%s*(.-)%s*$") ~= profile.model
    or not profile.versions[tostring(version)]
    or deviceData.get(id, "manufacturer") ~= profile.manufacturer
  then
    return nil
  end
  local scope = ids.packages[profile.family]
  local ok, properties = pcall(GetDeviceProperties, id)
  local entity = ok and type(properties) == "table" and properties["Entity ID"]
  local bound = contract.boundProvider(id, ids.lightCoordinatorBinding, ids.legacyCoordinatorClass)
  local provider = (bound == 0 or bound == C4:GetDeviceID()) and bound or nil
  return {
    selected = provider == 0 and "" or contract.endpointDomain(entity) == scope.domain and entity or nil,
    family = profile.family,
    legacy = true,
    review_only = true,
    legacy_provider = provider,
    provider = false,
  }
end

return M
