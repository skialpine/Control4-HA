-- Running release identity shared by update qualification and migration.
local ids = require("ha.identities")
local families = require("ha.endpoint-families")
local deviceData = require("ha.device-data")

local M = {}
local light, switch, relay = ids.packages.light, ids.packages.switch, ids.packages.relay
-- The suite's packages, each once: its file, model, proxies, installer label
-- and kind ("suite", "endpoint", a Fan "variant" or a "companion"). The
-- Coordinator comes first. A variant is its family's package under an original
-- BP file name.
M.coordinator = {
  label = "Home Assistant Connection",
  file = ids.packages.coordinator.file,
  model = ids.packages.coordinator.model,
  proxies = {},
  kind = "suite",
}
M.packages = {
  M.coordinator,
  { label = "Light", file = light.file, model = light.model, proxies = { ["5001"] = light.proxy }, kind = "suite" },
  { label = "Switch", file = switch.file, model = switch.model, proxies = { ["5001"] = switch.proxy }, kind = "suite" },
  { label = "Relay", file = relay.file, model = relay.model, proxies = {}, kind = "suite" },
}
-- A Fan package also carries the speed count it declares.
local function add(label, file, package, kind, speeds)
  M.packages[#M.packages + 1] =
    { label = label, file = file, model = package.model, proxies = package.proxies, kind = kind, speeds = speeds }
end
for _, family in ipairs(families.order) do
  local package = families[family]
  add(package.name, package.file, package, "endpoint", package.speeds)
  for _, variant in ipairs(package.variants or {}) do
    add(package.name .. " (" .. variant.speeds .. "-speed)", variant.file, package, "variant", variant.speeds)
  end
end
-- HA Media Apps, added from a Media Player's Device Setup.
for _, package in ipairs(require("ha.media-app-packages").packages) do
  add(package.label, package.file, package, "companion")
end

-- Every device using a suite file is counted, original BP drivers included:
-- Director updates every instance of a file together, so an update brings
-- each original up to the suite in place.
function M.read()
  local installed, summary = {}, {}
  for _, package in ipairs(M.packages) do
    local instances = {}
    local low, high
    for key in pairs(C4:GetDevicesByC4iName(package.file) or {}) do
      local device = tonumber(key)
      if
        not device
        or device < 1
        or device ~= math.floor(device)
        or deviceData.get(device, "model") ~= package.model
      then
        return nil
      end
      local rev = tonumber(deviceData.get(device, "version"))
      if not rev or rev < 1 or rev > 2147483647 or rev ~= math.floor(rev) then
        return nil
      end
      instances[device] = rev
      low, high = math.min(low or rev, rev), math.max(high or rev, rev)
    end
    if low then
      installed[#installed + 1] = { package = package, low = low, high = high, instances = instances }
      summary[#summary + 1] = package.label .. " " .. (low == high and tostring(low) or low .. "–" .. high)
    end
  end
  return #installed > 0 and installed or nil, table.concat(summary, ", ")
end

-- The package files a family's replacement can run from: the Light or Switch,
-- or each package of an endpoint family, its variants included.
local function replacementFiles(family)
  if family == "light" then
    return { [ids.packages.light.file] = true }
  elseif not families[family] then
    return { [ids.packages.switch.file] = true }
  end
  local files = {}
  for _, file in ipairs(families.files(family)) do
    files[file] = true
  end
  return files
end

-- Inspect the running versions of every installed suite instance, including
-- unbound ones. The replacement and Coordinator must both be in this set.
local function aligned(coordinatorId, replacement, family)
  local inventory = M.read()
  local childFiles = replacementFiles(family)
  local revision, coordinator, child
  for _, row in ipairs(inventory or {}) do
    if row.low ~= row.high or #tostring(row.high) ~= 10 or (revision and revision ~= row.high) then
      return nil
    end
    revision = row.high
    coordinator = coordinator
      or (row.package == M.coordinator and (not coordinatorId or row.instances[coordinatorId] ~= nil))
    child = child or (childFiles[row.package.file] and row.instances[replacement] ~= nil)
  end
  return coordinator and (not replacement or child) and revision or nil
end

function M.migrationRevision(replacement)
  return aligned(nil, replacement)
end

function M.upgradeRevision(coordinator, replacement, family)
  return aligned(coordinator, replacement, family)
end

return M
