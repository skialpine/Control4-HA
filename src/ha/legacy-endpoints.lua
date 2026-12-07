-- Read-only candidate identities for legacy drivers with no migration profile.
-- Detection never grants a migration or service lease.
local ids = require("ha.identities")
local contract = require("ha.contract")
local legacy = require("ha.legacy-driver-profile")
local deviceData = require("ha.device-data")
local originals = require("ha.legacy-originals")
local M = {}
-- The model each listed original's file names.
local listed = {}
for model, row in pairs(originals.models) do
  if row.family then
    listed[originals.file(model)] = model
    for file in pairs(row.variants or {}) do
      listed[file] = model
    end
  end
end

function M.files()
  local matches = {}
  for file in pairs(listed) do
    matches[#matches + 1] = file
  end
  table.sort(matches)
  return table.concat(matches, ",")
end

function M.inspect(id, file)
  local model = listed[file]
  -- A driver with a migration profile is offered for migration instead.
  if not model or legacy.contains(file) then
    return nil
  end
  local reported = deviceData.get(id, "model")
  local profile = type(reported) == "string"
    and reported:match("^%s*(.-)%s*$") == model
    and originals.released(file, model, deviceData.get(id, "manufacturer"), deviceData.get(id, "version"))
  if not profile then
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
