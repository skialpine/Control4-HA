-- Fresh Control4 inventory and exact project matching for explicit deployment.
local contract = require("ha.contract")
local ids = require("ha.identities")
local families = require("ha.endpoint-families")
local assessment = require("ha.migration-assessment")
local legacyProfile = require("ha.legacy-driver-profile")
local legacyEndpoints = require("ha.legacy-endpoints")
local selection = require("ha.migration-selection")
local prototype = require("ha.prototype-selection")
local deferred = require("deferred")
require("lib.utils")
local log = require("lib.logging")
local companions = require("ha.selected-companions")
local deviceData = require("ha.device-data")
local carried = require("ha.carried-drivers")

local M = {}
local light, interimLight, switch = ids.packages.light, ids.packages.interimLight, ids.packages.switch
local packages = { [light.file] = "light", [interimLight.file] = "interimLight", [switch.file] = "switch" }
local files = { light.file, interimLight.file, switch.file, "HA.Switch.c4z" }
for _, family in ipairs(families.order) do
  for _, file in ipairs(families.files(family)) do
    packages[file], files[#files + 1] = family, file
  end
end
local projectFiles = table.concat(files, ",")

function M.file(family)
  local package = contract.family(family) and ids.packages[family]
  return package and package.file
end

-- The package file a new device of the family runs: a fan's declares the
-- speed count Home Assistant reports.
function M.fileFor(family, attributes)
  local package = contract.family(family) and ids.packages[family]
  return package and families.packageFile(package, families.fanSpeeds(attributes or {}))
end

-- Installs a package file when Director lacks it, the project runs an older
-- version, or no device runs it and the store's copy differs from the carried
-- one. Director then updates every device using that file in place, original
-- BP drivers included, before the new device is added.
function M.stagePackage(file)
  return M.stageFiles({ file }):next(function(missing)
    return #missing == 0
  end)
end

-- Installs each file the same way, and resolves with the files the driver
-- store still lacks. Nothing is written when the store already has the current
-- file or the package is not carried, so the file itself shows whether it is
-- ready.
function M.stageFiles(fileNames)
  return carried.install(fileNames):next(function()
    UnlockC4ZRoot()
    local store, missing = C4:FileSetDir("C4Z_ROOT") ~= false, {}
    for _, file in ipairs(fileNames) do
      if not (store and C4:FileExists(file) == true) then
        missing[#missing + 1] = file
      end
    end
    return missing
  end)
end

function M.requiresPackageCheck(family)
  return ids.packages[family] ~= nil and ids.coordinatorInput(family) == ids.lightCoordinatorBinding
end

function M.rooms()
  local rooms = {}
  for key, name in pairs(C4:GetDevicesByC4iName("roomdevice.c4i") or {}) do
    local id = tonumber(key)
    if contract.integer(id) and type(name) == "string" and name ~= "" then
      rooms[#rooms + 1] = { id = id, name = name }
    end
  end
  table.sort(rooms, function(a, b)
    return a.name == b.name and a.id < b.id or a.name < b.name
  end)
  return rooms
end

local function stringVariable(id, name)
  local selected
  for _, item in pairs(C4:GetDeviceVariables(id) or {}) do
    if item.name == name then
      if selected ~= nil or (item.type ~= "STRING" and item.type ~= "1") or type(item.value) ~= "string" then
        return nil, true
      end
      selected = item.value
    end
  end
  return selected
end

local function identified(id, row, outputs)
  local family = packages[row.driverFileName]
  local package = ids.packages[family]
  if not package or deviceData.get(id, "model") ~= package.model then
    return nil
  end
  local input, provider = contract.consumerBinding(id, outputs)
  local expected = ids.coordinatorInput(family)
  if input ~= expected then
    return nil
  end
  return {
    id = id,
    file = row.driverFileName,
    input = input,
    family = family == "interimLight" and "light" or family,
    room_id = tonumber(row.roomId),
    room = row.roomName,
    name = row.deviceName,
    selected = stringVariable(id, "Selected Endpoint"),
    provider = provider,
  }
end

-- The entities an older light or switch may use: its Entity ID property and
-- its ENTITY_ID variable. When they disagree both count, so only a migration
-- that may share one waits. Nil when neither can be read.
local function legacySelection(id)
  local ok, variable, invalid = pcall(stringVariable, id, "ENTITY_ID")
  local fromVariable = ok and not invalid and variable or nil
  local readable, properties = pcall(GetDeviceProperties, id)
  readable = readable and type(properties) == "table"
  local fromProperty = readable and properties["Entity ID"] or nil
  if type(fromProperty) ~= "string" and type(fromVariable) ~= "string" then
    return nil
  end
  local mode = readable and prototype.mode(properties["Operation Mode"]) or nil
  local claims = legacyProfile.distinctEntities(fromProperty, fromVariable)
  return claims[1] or "", mode, claims
end

local function legacyDevice(id, row, origin)
  local binding = GetDeviceBindings(id, nil, false, nil, ids.legacyCoordinatorClass)[ids.lightCoordinatorBinding]
  local provider = binding and tonumber(C4:GetBoundProviderDevice(id, ids.lightCoordinatorBinding))
  local selected, mode, claims
  if binding then
    selected, mode, claims = legacySelection(id)
  end
  return {
    id = id,
    file = row.driverFileName,
    family = origin.family,
    room_id = tonumber(row.roomId),
    room = row.roomName,
    name = row.deviceName,
    selected = selected,
    claims = claims,
    legacy = true,
    legacy_mode = mode,
    legacy_provider = provider,
    -- A legacy binding describes the old project device. Only identified
    -- suite consumers can establish ownership or resume a previous add.
    provider = false,
  }
end

function M.device(id)
  local rows = C4:GetDevices({ DeviceIds = tostring(id) }) or {}
  local row = rows[id] or rows[tostring(id)]
  return row and not assessment.source(id, row) and identified(id, row) or nil
end

-- What an original uses comes from its own settings, so a connection Quick
-- Setup does not know makes only that original unmigratable. One with no
-- Home Assistant connection uses nothing.
local function additionalLegacyDevice(id, row)
  local report = assessment.assess(id, { skipPrograms = true, skipLighting = true })
  local provider = report and legacyProfile.gateway(report) or nil
  local claims = report and (provider == 0 and {} or report.claims) or nil
  return {
    id = id,
    name = row.deviceName,
    room = row.roomName,
    room_id = tonumber(row.roomId),
    file = row.driverFileName,
    family = report and report.family,
    selected = claims and (claims[1] or "") or nil,
    claims = claims,
    legacy_provider = provider,
    legacy = true,
    provider = false,
  }
end

function M.inventory(includeAdditionalLegacy)
  local devices, outputs = {}, {}
  local names = includeAdditionalLegacy
      and (projectFiles .. "," .. legacyProfile.files() .. "," .. legacyEndpoints.files())
    or projectFiles
  local found = C4:GetDevices({ C4iNames = names })
  assert(type(found) == "table")
  for raw, row in pairs(found) do
    local id = tonumber(raw)
    if contract.integer(id) and not (type(row.protocol) == "table" and next(row.protocol)) then
      local legacy = includeAdditionalLegacy and legacyEndpoints.inspect(id, row.driverFileName)
      if legacy then
        legacy.id, legacy.file, legacy.name = id, row.driverFileName, row.deviceName
        legacy.room_id, legacy.room = tonumber(row.roomId), row.roomName
        devices[#devices + 1] = legacy
      elseif packages[row.driverFileName] or row.driverFileName == "HA.Switch.c4z" then
        local origin = assessment.source(id, row)
        local device = origin and legacyDevice(id, row, origin) or identified(id, row, outputs)
        devices[#devices + 1] = device
          or { id = id, file = row.driverFileName, room_id = tonumber(row.roomId), name = row.deviceName }
      elseif includeAdditionalLegacy and legacyProfile.contains(row.driverFileName) then
        devices[#devices + 1] = additionalLegacyDevice(id, row)
      end
    end
  end
  return devices
end

function M.roomName(rooms, id)
  for _, room in ipairs(rooms) do
    if room.id == id then
      return room.name
    end
  end
end

-- Every entity an inventory row may use: an older driver can name more than
-- one; a suite driver uses its selection.
function M.claims(device)
  if device.claims then
    return device.claims
  end
  return type(device.selected) == "string" and device.selected ~= "" and { device.selected } or {}
end

function M.matches(device, item)
  return device.family == item.family and device.room_id == item.room_id and device.name == item.name
end

function M.roomAndName(device)
  if contract.integer(device.room_id) and type(device.name) == "string" then
    return device.room_id .. "\n" .. device.name:lower()
  end
end

function M.buttonMatch(device, choice, coordinator)
  if
    not choice
    or device.legacy
    or device.provider ~= coordinator
    or type(device.selected) ~= "string"
    or device.selected:match("^device:([a-f0-9]+):[a-f0-9]+$") ~= choice.device_id
  then
    return false
  end
  local current = selection.read(device.id)
  return current
    and current.stable
    and current.buttons
    and current.key == device.selected
    and current.device == choice.device_id
    and current.gesture == choice.gesture_entity_id
end

-- A blank driver a receipt here names is this Coordinator's add, even when
-- Director connected it to another Coordinator; Quick Setup moves it back.
function M.unfinished(candidate, receipt, coordinator, selectedKeys)
  local owned = candidate and (candidate.provider == 0 or candidate.provider == coordinator)
  return candidate
    and not candidate.legacy
    and M.matches(candidate, receipt)
    and (owned or candidate.selected == "" and candidate.id == receipt.device_id)
    and (
      candidate.selected == ""
      or receipt.phase == "added"
        and candidate.id == receipt.device_id
        and selectedKeys
        and selectedKeys[candidate.selected]
    )
end

local function legacyMatch(device, item)
  for _, claimed in ipairs(M.claims(device)) do
    if item.keys[claimed] or claimed == item.legacy_gesture then
      return true
    end
  end
end

function M.decide(item, devices, receipt, coordinator)
  local selected, named, unreadable, recorded = {}, {}, {}, nil
  local buttonMatches = {}
  local roomAndName = M.roomAndName(item)
  for _, device in ipairs(devices) do
    if not device.other_installation then
      if device.selected == nil then
        local family = families[device.family]
        if not device.review_only or device.family == item.family or family and family.domain == item.domain then
          unreadable[#unreadable + 1] = device
        end
      elseif
        item.keys[device.selected]
        or (device.legacy and legacyMatch(device, item))
        or (device.selected == item.gesture_match and (device.provider == coordinator or device.provider == 0))
      then
        selected[#selected + 1] = device
      elseif M.buttonMatch(device, item.button_choice, coordinator) then
        selected[#selected + 1] = device
        buttonMatches[device] = true
      end
    end
    if M.roomAndName(device) == roomAndName then
      named[#named + 1] = device
    end
    if receipt and device.id == receipt.device_id then
      recorded = device
    end
  end
  local match = selected[1]
  if #selected > 1 then
    return "review", nil, "multiple_matches"
  elseif match then
    if match.legacy then
      return "review", match.id, "legacy_" .. match.family .. "_match"
    elseif buttonMatches[match] or not item.keys[match.selected] and match.selected == item.gesture_match then
      -- A shared physical control accounts for the button device in the
      -- picker, but does not establish that the installed driver owns its load.
      return "review", match.id, "button_device_match"
    elseif match.family == item.family and match.provider == coordinator then
      if receipt and (receipt.device_id ~= match.id or receipt.phase ~= "complete") then
        if receipt.device_id ~= match.id then
          return "review", nil, "unresolved_add"
        end
        return "resume", match.id
      end
      return "keep", match.id
    elseif recorded == match and match.family == item.family and match.provider == 0 then
      return "resume", match.id
    end
    return "review", match.id, "different_device_or_coordinator"
  elseif receipt then
    if
      (receipt.phase == "added" or receipt.phase == "complete")
      and not recorded
      and #named == 0
      and #unreadable == 0
    then
      -- A known add can be requested again after the installer removes it, even if setup was interrupted.
      -- Director can still report a live connection while the device is absent from inventory.
      local remaining = C4:GetDevices({ DeviceIds = tostring(receipt.device_id) })
      local bound = C4:GetBoundConsumerDevices(coordinator, ids.coordinatorBinding) or {}
      if
        type(remaining) == "table"
        and next(remaining) == nil
        and not bound[receipt.device_id]
        and not bound[tostring(receipt.device_id)]
        and tonumber(C4:GetBoundProviderDevice(receipt.device_id, ids.coordinatorBinding)) == 0
        and (
          receipt.family ~= "light"
          or tonumber(C4:GetBoundProviderDevice(receipt.device_id, ids.lightCoordinatorBinding)) == 0
        )
      then
        return "add"
      end
    end
    local candidate = recorded or (receipt.phase == "pending" and #named == 1 and named[1])
    if receipt.phase ~= "complete" and M.unfinished(candidate, receipt, coordinator) and M.matches(receipt, item) then
      return "resume", candidate.id, not recorded and "recovered_candidate" or nil
    end
    return "review", nil, "unresolved_add"
  elseif
    #unreadable == 1
    and unreadable[1].legacy
    and unreadable[1].family
    and (#named == 0 or (#named == 1 and named[1] == unreadable[1]))
  then
    return "review", unreadable[1].id, "legacy_" .. unreadable[1].family .. "_unconfirmed"
  elseif #named > 0 then
    return "review", nil, "name_in_use"
  elseif #unreadable > 0 then
    return "review", nil, "project_identity_unreadable"
  end
  return "add"
end

-- Renames a driver an add created to the name the add asked for. Director can
-- leave a driver with no proxy of its own, such as Garage Door, under its
-- package name. Only a still unclaimed driver of the requested file in the
-- requested room is renamed, and the result is read back.
local function nameAdded(added, need)
  local ok, named = pcall(function()
    local device = M.device(added.id)
    if
      device
      and type(device.name) == "string"
      and device.name ~= need.name
      and device.file == need.file
      and device.room_id == need.room
      and device.selected == ""
      and (device.provider == 0 or device.provider == tonumber(C4:GetDeviceID()))
      and device.name == C4:GetDeviceData(added.id, "name")
    then
      RenameDevice(added.id, need.name)
      device = M.device(added.id)
    end
    return device and device.name == need.name
  end)
  if not (ok and named) then
    log:warn("Quick Setup could not give the added driver %s the name %s", tostring(added.id), tostring(need.name))
  end
end

-- Adds one driver with the name given, naming a suite driver again whether
-- Director answers in time or late. Director's add already names any driver;
-- only a suite driver may rename itself as it starts, and only a suite
-- driver's identity can be read back.
function M.addNamed(need, late)
  local function named(added)
    if added and need.name and packages[need.file] then
      nameAdded(added, need)
    end
    return added
  end
  -- A plain deferred, like the add's own, so a rejection nobody waits for any
  -- more stays as quiet as before.
  local result = deferred.new()
  companions
    :addSelected(need, function(added)
      late(named(added))
    end)
    :next(function(added)
      result:resolve(named(added))
    end, function(problem)
      result:reject(problem)
    end)
  return result
end

-- Installs the carried copy of need.file when the driver store lacks it, then
-- adds the driver to need.room named need.name. Resolves the added { id };
-- rejects with what a migration tells the installer: { missingDrivers } when
-- the file is not in the store, { driverLoad } when Director added nothing,
-- or { lateAdd } with the name to look for when the add got no answer.
function M.addStaged(need)
  return M.stageFiles({ need.file })
    :next(function(absent)
      if #absent > 0 then
        error({ missingDrivers = absent }, 0)
      end
      return M.addNamed(need, function() end):next(nil, function()
        error({ lateAdd = need.name }, 0)
      end)
    end, function()
      error({ missingDrivers = { need.file } }, 0)
    end)
    :next(function(added)
      if not added then
        error({ driverLoad = need.file }, 0)
      end
      return companions:afterAdd():next(function()
        return added
      end)
    end)
end

return M
