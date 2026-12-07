require("c4_shim")
local T = require("testlib")
local F = require("c4_fixtures")
local Installer = require("ha.release-install")
local ids = require("ha.identities")
local light, switch, coordinator = ids.packages.light, ids.packages.switch, ids.packages.coordinator
local sandbox, root = ShimFiles("SANDBOX"), ShimFiles("C4Z_ROOT")
local previous, target = 2026112107, 2026112108
local versions, liveVersions, rows, ownVersion
local function setup()
  for key in pairs(sandbox) do
    sandbox[key] = nil
  end
  Properties = {}
  versions = { [10] = previous, [11] = previous, [20] = previous, [40] = previous }
  liveVersions = { [10] = previous, [11] = previous, [20] = previous }
  ownVersion = previous
  rows = {
    [light.file] = { [10] = light, [11] = light },
    [switch.file] = { [20] = switch },
    [coordinator.file] = { [40] = coordinator },
  }
  local assets = {}
  for name, devices in pairs(rows) do
    root[name] = "previous " .. name
    local members = {}
    for id in pairs(devices) do
      members[id] = previous
    end
    assets[#assets + 1] = { name = name, instances = members, body = "qualified " .. name }
  end
  return { revision = target, prerelease = false, assets = assets }
end

ShimSetUIRequest(function(device, request)
  assert(request == "HA_SUITE_RUNNING_VERSION")
  local version = liveVersions[device]
  return version and "<version>" .. version .. "</version>"
end)

function C4:GetDevicesByC4iName(filename)
  return rows[filename]
end

function C4:GetDeviceData(id, key)
  for _, devices in pairs(rows) do
    if devices[id] then
      return key == "version" and versions[id] or devices[id].model
    end
  end
end

function C4:GetDeviceID()
  return 40
end

function C4:GetDriverConfigInfo(key)
  if key == "version" then
    return ownVersion
  end
end

local function sent(tcp)
  local names = {}
  for _, request in ipairs(tcp.writes) do
    names[#names + 1] = request:match("([%w_.]+%.c4z)")
  end
  return names
end

local function newInstaller()
  return Installer.new(function()
    return Properties["CA Certificate Path"] ~= nil and Properties["CA Certificate Path"] ~= ""
  end)
end

T.section("one owner, protected local trust and exact inventory")
local result = setup()
local installer = newInstaller()
Properties["CA Certificate Path"] = "./fixture-ca.pem"
T.eq("driver-local trust blocks replacement", installer:prepare(result), false)
T.eq("the Coordinator file is unchanged", root[coordinator.file], "previous " .. coordinator.file)
Properties["CA Certificate Path"] = ""
rows[coordinator.file][39], versions[39] = coordinator, previous
T.eq("a second Coordinator cannot stage packages", installer:prepare(result), false)
rows[coordinator.file][39] = nil
rows[coordinator.file][41], versions[41] = coordinator, previous
T.eq("the owner cannot replace a shared Coordinator with unknown trust settings", installer:prepare(result), false)
rows[coordinator.file][41] = nil
versions[10] = target
T.eq("inventory changed since verification", installer:prepare(result), false)
T.eq("there is no pending write", installer:pending(), false)

T.section("all packages staged before installation and exact bytes resumed")
result = setup()
installer = newInstaller()
T.truthy("prepare stages the verified batch", installer:prepare(result))
T.eq("stage leaves installed archive untouched", root[light.file], "previous " .. light.file)
T.eq("stage backs up exact previous bytes", sandbox["previous-" .. switch.file], root[switch.file])
local tcp = F.captureTcpClient({ holdReplies = true })
local status, revision, progress
local replies = 0
local function allowWrites()
  return true
end
local function done(value, number, report)
  replies = replies + 1
  status, revision, progress = value, number, report
end
T.truthy("execute starts the first package", installer:runPending(allowWrites, done))
T.eq("Light is submitted before other packages", sent(tcp), { light.file })
T.eq("Director will read the qualified bytes", root[light.file], "qualified " .. light.file)
versions[10] = target
versions[11] = target
liveVersions[10] = target
tcp.reply()
ShimFireTimers()
T.eq("target metadata does not advance until both running Lights confirm", sent(tcp), { light.file })
versions[11] = previous
liveVersions[11] = target
ShimFireTimers()
T.eq("both live Lights can advance despite lagging metadata", sent(tcp), { light.file, switch.file })
installer:stop()
tcp.restore()
local resumed = newInstaller()
tcp = F.captureTcpClient({ holdReplies = true })
T.truthy("cold restart reads the journal without applying", resumed:runPending(nil, done))
T.eq("read-only restart reports an incomplete suite", status, "attention")
T.eq("read-only restart reports verified and pending packages", progress, {
  completed = { "Light" },
  pending = { "Switch", "Home Assistant Connection" },
})
T.eq("read-only restart sends no reload", sent(tcp), {})
status = nil
T.truthy("explicit check resumes the saved release", resumed:runPending(allowWrites, done))
T.eq("resume keeps already verified Light and resumes Switch", sent(tcp), { switch.file })
Properties["CA Certificate Path"] = "./fixture-ca.pem"
versions[20] = target
liveVersions[20] = target
tcp.reply()
ShimFireTimers()
T.eq(
  "newly configured trust stops before replacing the Coordinator",
  { status, sent(tcp) },
  { "driver_local_trust", { switch.file } }
)
T.eq("the archive that supplies trust is retained", root[coordinator.file], "previous " .. coordinator.file)
T.truthy("the saved release also checks trust on resume", resumed:runPending(allowWrites, done))
T.eq("resume leaves the archive in place while trust depends on it", status, "driver_local_trust")
Properties["CA Certificate Path"] = ""
status = nil
T.truthy("the same release can resume after trust is moved", resumed:runPending(allowWrites, done))
T.eq("Coordinator goes last", sent(tcp), { switch.file, coordinator.file })
T.eq("submitting self-update cannot report success", status, nil)
resumed:stop()
tcp.restore()
versions[40] = target
T.truthy("new metadata alone cannot complete a Coordinator reload", newInstaller():runPending(nil, done))
T.eq("current Lua version remains authoritative for self", status, "attention")
ownVersion = target
T.truthy("the new Coordinator verifies the saved job", newInstaller():runPending(nil, done))
T.eq("all drivers share the target revision", { status, revision }, { "updated", target })
T.eq("successful completion removes the journal", next(sandbox), nil)

T.section("a changed installation stops the update and clears it unless a write was cut short")
installer = newInstaller()
T.truthy("stage again", installer:prepare(setup()))
root[switch.file] = "external replacement"
tcp = F.captureTcpClient()
T.truthy("inspect the saved operation", installer:runPending(allowWrites, done))
T.eq("external changes stop the entire next attempt", sent(tcp), {})
T.eq("the stopped update names no updated driver", { status, progress.completed }, { "stopped", {} })
T.eq("the saved update and its staged files are cleared", next(sandbox), nil)
T.falsy("Quick Setup and other updates can go ahead", installer:pending())
tcp.restore()

-- Light is written, then the installation changes before Switch. Each run
-- starts from setup(), which restores the installation.
local function stopAfterLight(change)
  installer = newInstaller()
  T.truthy("stage the batch", installer:prepare(setup()))
  tcp = F.captureTcpClient({ holdReplies = true })
  installer:runPending(allowWrites, done)
  installer:stop()
  tcp.restore()
  change()
  status, progress = nil, nil
  T.truthy("a restart reads the saved update", newInstaller():runPending(nil, done))
end
for _, case in ipairs({
  {
    "another Light device",
    function()
      rows[light.file][12], versions[12] = light, previous
    end,
  },
  {
    "a device of a family the update does not carry",
    function()
      local blinds = require("ha.endpoint-families").blinds
      rows[blinds.file], versions[50] = { [50] = blinds }, previous
    end,
  },
  {
    "a hand-imported Switch file",
    function()
      root[switch.file] = "imported by hand"
    end,
  },
}) do
  stopAfterLight(case[2])
  T.eq(case[1] .. " stops the update and reports the written Light", { status, progress.completed }, {
    "stopped",
    { "Light" },
  })
  T.eq(case[1] .. " clears the saved update", { installer:pending(), next(sandbox) }, { false, nil })
end
stopAfterLight(function()
  root[light.file] = "qualified "
  rows[switch.file][21], versions[21] = switch, previous
end)
T.eq("a Light write cut short keeps the saved update to finish it", { status, installer:pending() }, {
  "blocked",
  true,
})
T.eq("and its staged bytes", sandbox["qualified-" .. light.file], "qualified " .. light.file)

setup()
sandbox["ha-suite-update.json"], sandbox["previous-" .. light.file] = "{", "previous " .. light.file
T.truthy("an unreadable saved update is read", newInstaller():runPending(nil, done))
T.eq("and stopped, with its staged files cleared", { status, installer:pending(), next(sandbox) }, {
  "stopped",
  false,
  nil,
})

T.section("timeout and a failed replacement leave recoverable bytes")
installer = newInstaller()
T.truthy("stage the batch again", installer:prepare(setup()))
tcp = F.captureTcpClient({ holdReplies = true })
installer:runPending(allowWrites, done)
for _ = 1, 16 do
  ShimFireTimers()
end
T.eq("a missing Director response falls back to the version checks", status, "attention")
T.eq("an unconfirmed reload never submits the next package", sent(tcp), { light.file })
tcp.restore()

tcp = F.captureTcpClient({ holdReplies = true })
status, revision, progress = nil, nil, nil
local beforeRejection = replies
installer:runPending(allowWrites, done)
tcp.reply('<c4soap name="UpdateProjectC4i" result="0"/>\0')
T.eq("Director rejection completes this attempt once", replies, beforeRejection + 1)
T.eq("Director rejection reports attention immediately", status, "attention")
T.eq(
  "Director rejection leaves every unverified package pending",
  progress.pending,
  { "Light", "Switch", "Home Assistant Connection" }
)
T.eq("Director rejection stops the installation", sent(tcp), { light.file })
tcp.restore()
local write = C4.FileWrite
C4.FileWrite = function(self, handle, count, bytes)
  if bytes == "qualified " .. light.file then
    return -1
  end
  return write(self, handle, count, bytes)
end
tcp = F.captureTcpClient({ holdReplies = true })
installer:runPending(allowWrites, done)
C4.FileWrite = write
T.eq("a failed rewrite restores the saved prior archive", root[light.file], "previous " .. light.file)
T.eq("failed file write is never submitted to Director", sent(tcp), {})
T.truthy("the operation remains available for a later retry", installer:pending())
tcp.restore()

-- A controller interruption can stop FileWrite before the archive exists or
-- after transferring only part of the queued archive.
for _, incomplete in ipairs({ false, "qualified " }) do
  root[light.file] = incomplete or nil
  tcp = F.captureTcpClient({ holdReplies = true })
  local afterCrash = newInstaller()
  local intent = sandbox["writing-" .. light.file]
  C4.FileWrite = function(self, handle, count, bytes)
    if bytes == intent then
      return -1
    end
    return write(self, handle, count, bytes)
  end
  afterCrash:runPending(allowWrites, done)
  C4.FileWrite = write
  T.eq("retry preserves the existing write intent", sandbox["writing-" .. light.file], intent)
  T.eq("saved write intent permits the identical archive after interruption", sent(tcp), { light.file })
  T.eq("the entire archive has been recovered", root[light.file], "qualified " .. light.file)
  afterCrash:stop()
  tcp.restore()
end
root[light.file] = "different archive"
tcp = F.captureTcpClient()
newInstaller():runPending(allowWrites, done)
T.eq("write intent cannot overwrite unrelated bytes", sent(tcp), {})
tcp.restore()

T.section("Loading the Coordinator brings every other suite file up in place")
do
  setup()
  local requested
  local savedInstall = InstallDrivers
  InstallDrivers = function(packages)
    requested = packages
    return require("deferred").new():resolve({})
  end
  T.truthy("the owning Coordinator updates in place", Installer.updateInPlace())
  local files = {}
  for _, package in ipairs(requested or {}) do
    files[#files + 1] = package.name
  end
  table.sort(files)
  local expected = { light.file, switch.file }
  table.sort(expected)
  T.eq("every file a device uses, except the Coordinator's own", files, expected)
  -- A BP Fan variant is the suite Fan under its own file name.
  local variant = "HA.Fan.3-speed.c4z"
  rows[variant], versions[30] = { [30] = require("ha.endpoint-families").fan }, previous
  Installer.updateInPlace()
  local sources = {}
  for _, package in ipairs(requested) do
    if package.source then
      sources[#sources + 1] = { package.name, package.source }
    end
  end
  T.eq("a Fan variant installs the carried Fan under its own file name", sources, { { variant, "HA.Fan.c4z" } })
  rows[variant] = nil
  requested = nil
  function C4:GetDeviceID()
    return 41
  end
  T.falsy("another Coordinator leaves it to the owner", Installer.updateInPlace())
  T.eq("and sends nothing", requested, nil)
  function C4:GetDeviceID()
    return 40
  end
  InstallDrivers = savedInstall
end

T.section("a missing Director response still finds the reloaded package")
installer = newInstaller()
T.truthy("stage the batch", installer:prepare(setup()))
tcp = F.captureTcpClient({ holdReplies = true })
status = nil
installer:runPending(allowWrites, done)
versions[10], versions[11], liveVersions[10], liveVersions[11] = target, target, target, target
ShimFireTimers()
T.eq("the running version confirms the package without a reply", sent(tcp), { light.file, switch.file })
T.eq("the update goes on", status, nil)
installer:stop()
tcp.restore()

T.finish()
