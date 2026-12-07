-- Apply one already-qualified release through the template updater.
local updater = require("lib.github-updater")
local codec = require("ha.codec")
local inventory = require("ha.installed-suite")
local log = require("lib.logging")
require("lib.utils")

local Installer = {}
Installer.__index = Installer
local JOURNAL = "ha-suite-update.json"
local TIMER = "HA.SuiteUpdate"
local ROOT, STAGING = "C4Z_ROOT", "SANDBOX"
local COORDINATOR = inventory.coordinator.file
-- Every package file in update order: the Coordinator last.
local ORDER, labels, sourceOf = {}, {}, {}
for _, package in ipairs(inventory.packages) do
  if package.file ~= COORDINATOR then
    ORDER[#ORDER + 1] = package.file
  end
  labels[package.file], sourceOf[package.file] = package.label, package.source
end
ORDER[#ORDER + 1] = COORDINATOR
local MAX_BYTES = 4 * 1024 * 1024

local function digest(bytes)
  if type(bytes) == "string" and #bytes > 0 and #bytes <= MAX_BYTES then
    return C4:Hash("SHA256", bytes, { return_encoding = "HEX" }):lower()
  end
end

local function installed()
  local rows = inventory.read()
  if not rows then
    return
  end
  local result = {}
  for _, row in ipairs(rows) do
    result[row.package.file] = row.instances
  end
  return result
end

function Installer.owner()
  local coordinators = installed()
  coordinators = coordinators and coordinators[COORDINATOR]
  local owner
  for device in pairs(coordinators or {}) do
    owner = math.min(owner or device, device)
  end
  return owner
end

function Installer.isOwner()
  local owner = Installer.owner()
  return owner ~= nil and owner == C4:GetDeviceID()
end

local function hasOneCoordinator(running)
  local coordinators = running and running[COORDINATOR]
  local first = coordinators and next(coordinators)
  return first ~= nil and next(coordinators, first) == nil
end

local function withMembers(row, members, revision)
  if not members then
    return nil
  end
  local remaining, current = {}, true
  for device, previous in pairs(row.members) do
    local id = tonumber(device)
    if not id or not members[id] or (members[id] ~= previous and members[id] ~= revision) then
      return nil
    end
    remaining[id] = true
    current = current and members[id] == revision
  end
  for id in pairs(members) do
    if not remaining[id] then
      return nil
    end
  end
  return next(remaining) ~= nil and current
end

local function matchesWriteIntent(row, bytes, qualified, previous)
  if updater:readArchive(STAGING, "writing-" .. row.name) ~= row.old .. ":" .. row.new then
    return false
  end
  -- The template deletes the archive before opening the replacement. A
  -- restart may leave it missing or at any prefix of the attempted write.
  if bytes == nil or bytes == "" then
    return true
  end
  return #bytes < #qualified and qualified:sub(1, #bytes) == bytes
    or #bytes < #previous and previous:sub(1, #bytes) == bytes
end

local function packageRunning(name, members, revision)
  if name == COORDINATOR then
    return tonumber(C4:GetDriverConfigInfo("version")) == revision
  end
  local expected = "<version>" .. revision .. "</version>"
  for device in pairs(members) do
    local ok, reply = pcall(SendUIRequest, device, "HA_SUITE_RUNNING_VERSION", {})
    if not ok or reply ~= expected then
      return false
    end
  end
  return true
end

function Installer.new(usesDriverLocalTrust)
  return setmetatable({ usesDriverLocalTrust = usesDriverLocalTrust }, Installer)
end

function Installer:stop()
  local run = self.run
  self.run = nil
  CancelTimer(TIMER)
  if run and run.cancelReload then
    run.cancelReload()
  end
end

local function readJournal()
  local bytes = updater:readArchive(STAGING, JOURNAL)
  if bytes == nil then
    return nil
  end
  local ok, job = pcall(codec.decode, bytes)
  if
    not ok
    or not codec.isObject(job)
    or not codec.isArray(job.archives)
    or type(job.revision) ~= "number"
    or job.revision ~= math.floor(job.revision)
    or job.revision < 1000000000
    or job.revision > 2147483647
  then
    return false
  end
  local index, previous = {}, 0
  for position, name in ipairs(ORDER) do
    index[name] = position
  end
  for _, row in ipairs(job.archives) do
    local position = codec.isObject(row) and index[row.name]
    if
      not position
      or position <= previous
      or not codec.isObject(row.members)
      or not next(row.members)
      or type(row.old) ~= "string"
      or type(row.new) ~= "string"
    then
      return false
    end
    previous = position
  end
  return previous == #ORDER and job or false
end

-- True while a saved suite update is unfinished. It checks every instance of
-- each file it writes, so a device or app added before it finishes would stop
-- it; callers that add drivers refuse until this is false.
function Installer:pending()
  return readJournal() ~= nil
end

-- Deletes the saved update and every staged file. False if the journal stays.
local function clearJournal()
  if C4:FileSetDir(STAGING) == false then
    return false
  end
  C4:FileDelete(JOURNAL)
  if C4:FileExists(JOURNAL) then
    return false
  end
  for _, name in ipairs(ORDER) do
    C4:FileDelete("previous-" .. name)
    C4:FileDelete("qualified-" .. name)
    C4:FileDelete("writing-" .. name)
  end
  return true
end

-- Brings every device under a suite file up to the drivers this Coordinator
-- carries, in place, original BP drivers included. InstallDrivers leaves a
-- current file alone, so this is a no-op once the project matches. Only the
-- owning Coordinator does it, and never while a saved update is running.
function Installer.updateInPlace()
  if not Installer.isOwner() or Installer:pending() then
    return false
  end
  local packages = {}
  for _, file in ipairs(ORDER) do
    if file ~= COORDINATOR and next(C4:GetDevicesByC4iName(file) or {}) then
      -- The Coordinator carries a variant's package once, under its family's
      -- file name, which keeps it within the package size limit.
      packages[#packages + 1] = { name = file, source = sourceOf[file] }
    end
  end
  if #packages > 0 then
    InstallDrivers(packages):next(function() end, function(err)
      log:warn("Suite: could not update drivers in place: %s", tostring(err))
    end)
  end
  return true
end

function Installer:prepare(result)
  if not Installer.isOwner() or self:pending() then
    return false
  end
  if self.usesDriverLocalTrust and self.usesDriverLocalTrust() then
    return false, "This Coordinator uses a certificate file stored with its driver. Ask your installer to update it."
  end
  local running, assets = installed(), {}
  if not hasOneCoordinator(running) then
    return false, "More than one Home Assistant Coordinator is installed. Ask your installer to update the suite."
  end
  for _, asset in ipairs(result.assets or {}) do
    assets[asset.name] = asset
  end
  local job = { revision = result.revision, prerelease = result.prerelease, archives = codec.array({}) }
  for _, name in ipairs(ORDER) do
    local members, asset = running and running[name], assets[name]
    if (members ~= nil) ~= (asset ~= nil) then
      return false
    end
    if asset then
      local row = { name = name, members = {} }
      for id, rev in pairs(asset.instances) do
        row.members[tostring(id)] = rev
      end
      if withMembers(row, members) == nil then
        return false
      end
      local previous = updater:readArchive(ROOT, name)
      row.old, row.new = digest(previous), digest(asset.body)
      if
        not row.old
        or not row.new
        or not updater:writeArchive(STAGING, "previous-" .. name, previous)
        or not updater:writeArchive(STAGING, "qualified-" .. name, asset.body)
      then
        return false
      end
      job.archives[#job.archives + 1] = row
    end
  end
  return updater:writeArchive(STAGING, JOURNAL, codec.encode(job))
end

-- After restart the Coordinator observes the saved operation. A manual check
-- can resume writes. The other packages are always handled before self.
function Installer:runPending(mayWrite, onDone)
  if self.run or not Installer.isOwner() then
    return false
  end
  local job = readJournal()
  if job == nil then
    return false
  end
  local run = { attempted = {}, checks = {}, verified = {} }
  self.run = run
  local function finish(status)
    if self.run == run then
      self:stop()
      onDone(status, job and job.revision or nil, run.progress)
    end
  end
  local function check()
    if self.run ~= run then
      return
    end
    local running = installed()
    local pending, archives, installedCount = nil, {}, 0
    run.progress = nil
    if not running or not Installer.isOwner() then
      return finish("blocked")
    end
    -- An unreadable journal names no write to finish.
    if not job then
      return finish(clearJournal() and "stopped" or "attention")
    end
    for _ in pairs(running) do
      installedCount = installedCount + 1
    end
    local progress, written, unwritten = { completed = {}, pending = {} }, {}, {}
    -- A changed installation or saved file stops the update. Only a file one
    -- of its writes may have cut short keeps the journal, to finish that write.
    local blocked, cutShort = not hasOneCoordinator(running) or installedCount ~= #job.archives, false
    for _, row in ipairs(job.archives) do
      local current = withMembers(row, running[row.name], job.revision)
      local bytes = updater:readArchive(ROOT, row.name)
      local onDisk = digest(bytes)
      local qualified = updater:readArchive(STAGING, "qualified-" .. row.name)
      local previous = updater:readArchive(STAGING, "previous-" .. row.name)
      local staged = digest(qualified) == row.new and digest(previous) == row.old
      local replaced = onDisk ~= row.old and onDisk ~= row.new
      local midWrite = staged and replaced and matchesWriteIntent(row, bytes, qualified, previous)
      blocked = blocked or current == nil or not staged or (replaced and not midWrite)
      cutShort = cutShort or midWrite
      local files = onDisk == row.new and written or unwritten
      files[#files + 1] = labels[row.name]
      archives[row.name] = qualified
      if current ~= nil and onDisk == row.new and not run.verified[row.name] then
        run.verified[row.name] = packageRunning(row.name, running[row.name], job.revision)
      end
      if current ~= nil and onDisk == row.new and run.verified[row.name] then
        progress.completed[#progress.completed + 1] = labels[row.name]
      else
        run.verified[row.name] = nil
        progress.pending[#progress.pending + 1] = labels[row.name]
        pending = pending or row
      end
    end
    run.progress = progress
    if blocked and cutShort then
      return finish("blocked")
    elseif blocked then
      run.progress = { completed = written, pending = unwritten }
      return finish(clearJournal() and "stopped" or "attention")
    end
    if not pending then
      return finish(clearJournal() and "updated" or "attention")
    end
    if not mayWrite then
      return finish("attention")
    end
    local checked, allowed, reason = pcall(mayWrite, job)
    if not checked or not allowed then
      return finish(reason or "attention")
    end
    local name = pending.name
    if name == COORDINATOR and self.usesDriverLocalTrust and self.usesDriverLocalTrust() then
      return finish("driver_local_trust")
    end
    if run.attempted[name] then
      run.checks[name] = (run.checks[name] or 0) + 1
      if run.checks[name] >= 15 then
        log:warn("Suite update: %s did not report version %s", name, tostring(job.revision))
        return finish("attention")
      end
      SetTimer(TIMER, 1000, check)
      return
    end
    run.attempted[name] = true
    local marker = "writing-" .. name
    local intent = pending.old .. ":" .. pending.new
    if updater:readArchive(STAGING, marker) ~= intent and not updater:writeArchive(STAGING, marker, intent) then
      return finish("attention")
    end
    if not updater:writeArchive(ROOT, name, archives[name]) then
      updater:writeArchive(ROOT, name, updater:readArchive(STAGING, "previous-" .. name))
      return finish("attention")
    end
    -- Director's reply only says when to start checking: each package counts
    -- as installed once its drivers report the new version. A reply can go
    -- missing after Director has reloaded the package, so its absence starts
    -- the same checks rather than stopping the update.
    SetTimer(TIMER, 20000, function()
      log:warn("Suite update: Director did not confirm reloading %s; checking its version", name)
      check()
    end)
    if run.cancelReload then
      run.cancelReload()
    end
    local reload, cancel = ReloadDriverArchive(name, name == COORDINATOR)
    run.cancelReload = cancel
    reload:next(function()
      if self.run == run and name ~= COORDINATOR then
        SetTimer(TIMER, 1000, check)
      end
    end, function(err)
      log:warn("Suite update: Director could not reload %s: %s", name, tostring(err))
      finish("attention")
    end)
  end
  check()
  return true
end

return Installer
