-- Coordinator release selection and package integrity. Reads public GitHub assets only.
local http = require("lib.http")
local codec = require("ha.codec")
local contract = require("ha.contract")
local installedSuite = require("ha.installed-suite")
local Installer = require("ha.release-install")
local deferred = require("deferred")
local version = require("version")

local M = {}
local REPOSITORY = "skialpine/Control4-HA"
local MANIFEST = "ha-suite-release.json"
local MAX_PACKAGE = 4 * 1024 * 1024
local function revision(raw)
  return type(raw) == "string" and #raw == 10 and raw:match("^%d+$") and tonumber(raw) <= 2147483647 and tonumber(raw)
end

local hash = contract.sha256

-- The revision a published release offers this channel, or nil.
local function offered(release, preview)
  local tag = type(release) == "table" and release.tag_name
  local core = type(tag) == "string"
    and #tag <= 50
    and (tag:match("^v(%d+)$") or (preview and tag:match("^v(%d+)%-[%w][%w.%-]*$")))
  local candidate = revision(core)
  if
    candidate
    and release.draft == false
    and release.prerelease == (tag ~= "v" .. core)
    and (preview or not release.prerelease)
  then
    return candidate
  end
end

local function newest(releases, preview)
  if not codec.isArray(releases) then
    return nil, "invalid_release_list"
  end
  local chosen, highest, collision
  for _, release in ipairs(releases) do
    local candidate = offered(release, preview)
    if candidate then
      if not highest or candidate > highest then
        chosen, highest, collision = release, candidate, false
      elseif candidate == highest then
        collision = true
      end
    end
  end
  if collision then
    return nil, "ambiguous_release"
  end
  return chosen, not chosen and "no_release" or nil
end

local function asset(release, name, bytes)
  if not codec.isArray(release.assets) then
    return nil
  end
  local matches
  for _, row in ipairs(release.assets) do
    if type(row) == "table" and row.name == name then
      if matches then
        return nil
      end
      matches = row
    end
  end
  local url = "https://github.com/" .. REPOSITORY .. "/releases/download/" .. release.tag_name .. "/" .. name
  if
    not matches
    or matches.state ~= "uploaded"
    or matches.browser_download_url ~= url
    or type(matches.size) ~= "number"
    or matches.size < 1
    or matches.size > bytes
    or matches.size ~= math.floor(matches.size)
    or type(matches.digest) ~= "string"
    or not hash(matches.digest:match("^sha256:(.+)$"))
  then
    return nil
  end
  return matches
end

local function githubAssetRedirect(location)
  return type(location) == "string"
    and (
      location:match("^https://release%-assets%.githubusercontent%.com/") ~= nil
      or location:match("^https://objects%.githubusercontent%.com/") ~= nil
    )
end

local function readDriverXML(archive)
  -- The build writes uncompressed driver.xml as the first local ZIP member.
  local function word(offset, length)
    local value = 0
    for index = length - 1, 0, -1 do
      value = 256 * value + archive:byte(offset + index)
    end
    return value
  end
  if
    #archive < 64
    or archive:sub(1, 4) ~= "PK\003\004"
    or archive:sub(-22, -19) ~= "PK\005\006"
    or word(7, 2) ~= 0
    or word(9, 2) ~= 0
    or word(27, 2) ~= 10
    or word(29, 2) ~= 0
    or archive:sub(31, 40) ~= "driver.xml"
  then
    return nil
  end
  local length = word(19, 4)
  local trailer = #archive - 21
  local count = word(trailer + 10, 2)
  local start = word(trailer + 16, 4) + 1
  if
    length == 0
    or length > 65536
    or length ~= word(23, 4)
    or start <= 40 + length
    or start >= trailer
    or start + word(trailer + 12, 4) ~= trailer
    or count < 2
    or count > 128
    or count ~= word(trailer + 8, 2)
    or word(trailer + 4, 4) ~= 0
    or word(trailer + 20, 2) ~= 0
  then
    return nil
  end
  local cursor, required = start, {}
  for _ = 1, count do
    if cursor + 46 > trailer or archive:sub(cursor, cursor + 3) ~= "PK\001\002" then
      return nil
    end
    local nameLength = word(cursor + 28, 2)
    local nextEntry = cursor + 46 + nameLength + word(cursor + 30, 2) + word(cursor + 32, 2)
    if nameLength == 0 or nextEntry > trailer or word(cursor + 34, 2) ~= 0 then
      return nil
    end
    local name = archive:sub(cursor + 46, cursor + 45 + nameLength)
    if name == "driver.xml" or name == "driver.lua" then
      local member = word(cursor + 42, 4) + 1
      local method, bytes = word(cursor + 10, 2), word(cursor + 20, 4)
      if
        required[name]
        or member + 30 + nameLength > start
        or (name == "driver.xml" and member ~= 1)
        or (name == "driver.lua" and member <= 40 + length)
        or archive:sub(member, member + 3) ~= "PK\003\004"
        or word(member + 26, 2) ~= nameLength
        or archive:sub(member + 30, member + 29 + nameLength) ~= name
        or word(member + 6, 2) ~= 0
        or word(cursor + 8, 2) ~= 0
        or (method ~= 0 and method ~= 8)
        or method ~= word(member + 8, 2)
        or bytes == 0
        or bytes ~= word(member + 18, 4)
        or word(cursor + 24, 4) ~= word(member + 22, 4)
        or word(cursor + 16, 4) ~= word(member + 14, 4)
        or member + 30 + nameLength + word(member + 28, 2) + bytes > start
      then
        return nil
      end
      required[name] = true
    end
    cursor = nextEntry
  end
  if cursor ~= trailer or not required["driver.xml"] or not required["driver.lua"] then
    return nil
  end
  local xml = archive:sub(41, 40 + length)
  if xml:find("<!DOCTYPE", 1, true) or xml:find("<!ENTITY", 1, true) then
    return nil
  end
  return Select(ParseXml(xml), "devicedata")
end

local function download(row)
  return http
    :get(row.browser_download_url, { Accept = "application/octet-stream" }, {
      rawBody = true,
      maxBytes = row.size,
      maxRedirects = 1,
      allowRedirect = githubAssetRedirect,
      privateUrl = true,
      timeout = 12,
      ssl_verify_host = true,
      ssl_verify_peer = true,
      cookies_enable = false,
    })
    :next(function(response)
      local body = response.body
      if
        type(body) ~= "string"
        or #body ~= row.size
        or "sha256:" .. C4:Hash("SHA256", body, { return_encoding = "HEX" }):lower() ~= row.digest
      then
        return reject("integrity")
      end
      return body
    end, function(problem)
      return reject(type(problem) == "table" and problem.tooLarge and "integrity" or "unreachable")
    end)
end

local function installationMatches(installed, latest)
  if not latest or #latest ~= #installed then
    return false
  end
  for index, row in ipairs(installed) do
    local current = latest[index]
    if row.package ~= current.package then
      return false
    end
    for device, rev in pairs(row.instances) do
      if current.instances[device] ~= rev then
        return false
      end
    end
    for device in pairs(current.instances) do
      if not row.instances[device] then
        return false
      end
    end
  end
  return true
end

local function matchesProxies(expected, actual)
  for id, value in pairs(expected) do
    if actual[id] ~= value then
      return false
    end
  end
  for id in pairs(actual) do
    if not expected[id] then
      return false
    end
  end
  return true
end

local function archiveProxies(xml)
  local proxies = Select(xml, "proxies", "proxy")
  local result = {}
  if proxies == nil then
    return result
  end
  if type(proxies) ~= "table" then
    return nil
  end
  local entries = proxies._attr and { proxies } or proxies
  for _, entry in ipairs(entries) do
    local binding = Select(entry, "_attr", "proxybindingid")
    if not binding or result[binding] or type(entry[1]) ~= "string" then
      return nil
    end
    result[binding] = entry[1]
  end
  return result
end

local function compatible(package, item, osVersion)
  if
    not codec.isObject(item)
    or item.model ~= package.model
    or not codec.isObject(item.proxies)
    or type(item.minimum_os) ~= "string"
    or not item.minimum_os:match("^%d+%.%d+%.%d+$")
    or #item.minimum_os > 15
    or not hash(item.sha256)
    or type(item.size) ~= "number"
    or not matchesProxies(package.proxies, item.proxies)
  then
    return false, "invalid_manifest"
  end
  local actual, actualError = version(osVersion)
  local required, requiredError = version(item.minimum_os)
  if actualError or requiredError then
    return false, "invalid_manifest"
  end
  if actual < required then
    return false, "incompatible", item.minimum_os
  end
  return true
end

local function qualify(release, installed, target, retainBytes)
  local manifestAsset = asset(release, MANIFEST, 16000)
  if not manifestAsset then
    return reject("invalid_manifest")
  end
  return download(manifestAsset):next(function(body)
    local ok, manifest = pcall(codec.decode, body)
    if
      not ok
      or not codec.isObject(manifest)
      or manifest.schema ~= 1
      or revision(manifest.revision) ~= target
      or not codec.isObject(manifest.assets)
    then
      return reject("invalid_manifest")
    end
    local archives = {}
    local os = C4:GetVersionInfo().version
    for _, entry in ipairs(installed) do
      local package = entry.package
      local item = manifest.assets[package.file]
      local candidate = asset(release, package.file, MAX_PACKAGE)
      if not item or not candidate then
        return reject({ kind = "incomplete", detail = package.label })
      end
      local accepted, errorKind, detail = compatible(package, item, os)
      if not accepted then
        return reject({ kind = errorKind, detail = detail })
      end
      if candidate.digest ~= "sha256:" .. item.sha256 or candidate.size ~= item.size then
        return reject("integrity")
      end
      archives[#archives + 1] = { asset = candidate, entry = entry, item = item }
    end
    -- Only hand a complete batch to the caller after every package passes.
    local qualified = {}
    local promise = deferred.new():resolve()
    for _, row in ipairs(archives) do
      local archive = row
      promise = promise:next(function()
        return download(archive.asset):next(function(bytes)
          local package = archive.entry.package
          local parsed, xml = pcall(readDriverXML, bytes)
          local proxies = parsed and type(xml) == "table" and archiveProxies(xml)
          if
            not parsed
            or type(xml) ~= "table"
            or xml.model ~= package.model
            or xml.version ~= manifest.revision
            or xml.minimum_os_version ~= archive.item.minimum_os
            or not proxies
            or not matchesProxies(archive.item.proxies, proxies)
          then
            return reject("invalid_archive")
          end
          if retainBytes then
            qualified[#qualified + 1] = { name = package.file, body = bytes, instances = archive.entry.instances }
          end
        end)
      end)
    end
    return promise:next(function()
      return qualified
    end)
  end)
end

-- GitHub lists releases newest first, each with every file it carries (up to
-- about 90 KB each so far). Three a page keeps a response well inside the
-- transfer bound as releases grow. The check reads pages until one offers its
-- channel a release, so Production finds the newest stable release behind a
-- run of prereleases.
local RELEASES = "https://api.github.com/repos/" .. REPOSITORY .. "/releases?per_page=3&page="
local MAX_PAGES = 30

local function hasNextPage(headers)
  for name, value in pairs(headers or {}) do
    if
      type(name) == "string"
      and name:lower() == "link"
      and type(value) == "string"
      and value:find('rel="next"', 1, true)
    then
      return true
    end
  end
  return false
end

local function releaseList(preview, page, combined)
  -- The template updater's listReleases takes no page size, so this sends its
  -- request and GitHub headers directly, with this check's transfer bounds.
  return http
    :get(RELEASES .. page, { ["User-Agent"] = "curl/8.1.2", Accept = "*/*" }, {
      rawBody = true,
      maxBytes = 512 * 1024,
      rejectRedirects = true,
      timeout = 12,
      ssl_verify_host = true,
      ssl_verify_peer = true,
      cookies_enable = false,
    })
    :next(function(response)
      local ok, rows = pcall(codec.decode, response.body)
      if not ok or not codec.isArray(rows) then
        return reject("invalid_release_list")
      end
      local found = false
      for _, row in ipairs(rows) do
        combined[#combined + 1] = row
        found = found or offered(row, preview) ~= nil
      end
      -- GitHub lists the newest release first, and releases are tagged from
      -- main, so the first page offering this channel a release has its newest.
      if found or not hasNextPage(response.headers) then
        return combined
      end
      if page >= MAX_PAGES then
        return reject("partial_release_list")
      end
      return releaseList(preview, page + 1, combined)
    end, function(response)
      if type(response) == "table" and response.tooLarge then
        return reject("oversized_release_list")
      end
      return reject(type(response) == "table" and response.code == 404 and "unavailable_repository" or "unreachable")
    end)
end

local function check(channel, retainBytes)
  local preview = channel == "Pre-release"
  return releaseList(preview, 1, codec.array({})):next(function(releases)
    local installed, summary = installedSuite.read()
    if not installed then
      return reject("installed_unknown")
    end
    local release, problem = newest(releases, preview)
    if not release then
      return reject(problem)
    end
    local target = tonumber(release.tag_name:match("^v(%d+)"))
    local older = false
    for _, row in ipairs(installed) do
      if target < row.high then
        return { kind = "ahead", installed = summary, revision = target }
      elseif target > row.low then
        older = true
      end
    end
    if not older then
      return { kind = "current", installed = summary, revision = target }
    end
    return qualify(release, installed, target, retainBytes):next(function(qualified)
      if not installationMatches(installed, installedSuite.read()) then
        return reject("installed_changed")
      end
      return {
        kind = "available",
        installed = summary,
        revision = target,
        assets = retainBytes and qualified or nil,
        prerelease = release.prerelease,
      }
    end, function(error)
      local result = type(error) == "table" and error or { kind = error }
      result.revision = target
      return reject(result)
    end)
  end)
end

function M.check(channel)
  return check(channel, false)
end

-- The installer can use these exact bytes without selecting a release again.
-- This step performs no writes. Apply immediately or recheck the inventory.
function M.prepare(channel)
  return check(channel, true)
end

local STATUS = "Driver update status"
local CHANNEL = "Update channel"
local AUTOMATIC = "Automatic Updates"
local SCHEDULE = "HA.ReleaseCheck"
local HELP = "Use Actions → Check for driver updates to install available updates."
local problems = {
  ambiguous_release = "GitHub has more than one release with the same revision. Ask your installer to check the release.",
  no_release = "There are no published releases on this channel.",
  invalid_release_list = "GitHub returned an unreadable release list. Try again later.",
  invalid_manifest = "The release manifest is incomplete or invalid. Ask your installer to check the release.",
  installed_unknown = "The installed driver versions could not be read. Ask your installer to check the suite.",
  installed_changed = "The installed driver versions changed during the check. Run the check again.",
  invalid_archive = "A driver file does not match the release manifest. Ask your installer to check the release.",
  partial_release_list = "GitHub has more releases than this check could read. Ask your installer to check the release.",
  oversized_release_list = "GitHub's release list is larger than this check can read. Ask your installer to check the release.",
  integrity = "The release files failed verification. Ask your installer to check the release.",
  unavailable_repository = "The GitHub release repository is unavailable.",
  unreachable = "Couldn’t reach GitHub. Try again in a few minutes.",
}

local QUICK_SETUP_BUSY = "Finish the current migration or device setup in Quick Setup before installing driver updates."

-- The Composer action handlers below share one context table, built by
-- M.installActions:
--   isReady         function returning true once the driver can show status
--   quickSetupBusy  optional function returning true while Quick Setup is busy
--   installer       the Installer created with the driver's usesDriverLocalTrust
--   running         the active check request, or nil. A request holds
--                   scheduled (started by the daily timer), channel (the
--                   release channel it checks) and stale (set once the
--                   channel or the automatic setting changes under it).

local function automaticEnabled()
  return Properties[AUTOMATIC] == "On"
end

local function installStatus(status, installedRevision, progress)
  if status == "updated" then
    return "Installed version " .. installedRevision .. " on all suite drivers."
  end
  if status == "prerelease_channel" then
    return "A prerelease update is pending. Set Update channel to Pre-release in Properties, then choose Check for driver updates in Actions."
  end
  if status == "unverified_channel" then
    return "This saved update needs to be checked before it can continue. Ask your installer to finish it."
  end
  if status == "driver_local_trust" then
    return "This Coordinator uses a certificate file stored with its driver. Ask your installer to update it."
  end
  if status == "migration_pending" then
    return QUICK_SETUP_BUSY
  end
  local completed = progress
      and #progress.completed > 0
      and " Updated " .. table.concat(progress.completed, ", ") .. "."
    or ""
  if status == "stopped" then
    return "The suite update stopped because installed drivers or its saved files changed."
      .. completed
      .. " Check for driver updates to try again."
  end
  local action = status == "blocked" and "Ask your installer." or "Check for driver updates."
  if progress and #progress.pending > 0 then
    return table.concat(progress.pending, ", ") .. " pending. " .. action .. completed
  end
  if status == "blocked" then
    return "Saved files or installed drivers changed. " .. action
  end
  return "The suite update needs attention. " .. action
end

local function ownerMessage(owner)
  local name = C4:GetDeviceData(owner, "name")
  if type(name) == "string" and name ~= "" then
    return "Driver updates are managed by " .. name .. "."
  end
  return "Driver updates are managed by the other Home Assistant Coordinator."
end

local function resetStatus(ctx)
  -- One active request can settle after the channel changes. Its response
  -- still clears the request, but it no longer owns the status field.
  if ctx.running then
    ctx.running.stale = true
  end
  if Properties[STATUS] ~= nil then
    UpdateProperty(STATUS, ctx.running and "Waiting for the previous update check to finish…" or HELP)
  end
end

local function complete(ctx, request, message, installing)
  if ctx.running ~= request then
    return
  end
  ctx.running = nil
  if ctx.isReady() then
    UpdateProperty(STATUS, request.stale and not installing and HELP or message)
  end
end

local function canInstall(ctx, request)
  return ctx.running == request
    and not request.stale
    and ctx.isReady()
    and (not request.scheduled or automaticEnabled())
    and Installer.isOwner()
end

local function mayWrite(ctx, request, job)
  if not canInstall(ctx, request) then
    return false
  end
  if ctx.quickSetupBusy and ctx.quickSetupBusy() then
    return false, "migration_pending"
  end
  if type(job.prerelease) ~= "boolean" then
    return false, "unverified_channel"
  end
  if job.prerelease and request.channel == "Production" then
    return false, "prerelease_channel"
  end
  return true
end

-- Runs the saved suite update and reports its outcome as this request's status.
-- Without mayWriteSaved, the installer reports the saved update but writes no drivers.
local function runSavedUpdate(ctx, request, mayWriteSaved)
  local guard = mayWriteSaved and function(job)
    return mayWrite(ctx, request, job)
  end or nil
  if
    not ctx.installer:runPending(guard, function(status, installedRevision, progress)
      complete(ctx, request, installStatus(status, installedRevision, progress), true)
    end)
  then
    complete(ctx, request, installStatus("attention"), true)
  end
end

local function installAvailable(ctx, request, result)
  if ctx.quickSetupBusy and ctx.quickSetupBusy() then
    complete(ctx, request, QUICK_SETUP_BUSY)
    return
  end
  local installer = ctx.installer
  local staged, accepted, problem = pcall(installer.prepare, installer, result)
  if not staged or not accepted then
    complete(ctx, request, staged and problem or "Could not prepare the suite update. Ask your installer.", true)
    return
  end
  UpdateProperty(STATUS, "Installing suite version " .. result.revision .. "…")
  runSavedUpdate(ctx, request, true)
end

local function reportResult(ctx, request, apply, result)
  local channel = request.channel
  local current = " Installed: " .. result.installed .. "."
  if result.kind == "available" then
    if apply and canInstall(ctx, request) then
      installAvailable(ctx, request, result)
      return
    end
    complete(
      ctx,
      request,
      "Version " .. result.revision .. " is available. Ask your Control4 installer to update the suite." .. current
    )
  elseif result.kind == "ahead" then
    complete(
      ctx,
      request,
      "An installed driver is newer than " .. channel .. " version " .. result.revision .. "." .. current
    )
  else
    complete(ctx, request, "Installed drivers are current on " .. channel .. "." .. current)
  end
end

local function reportFailure(ctx, request, error)
  local kind = type(error) == "table" and error.kind or error
  if kind == "incomplete" then
    complete(
      ctx,
      request,
      "Version "
        .. error.revision
        .. " is missing the "
        .. error.detail
        .. " driver. Check again after the release is fixed."
    )
  elseif kind == "incompatible" then
    complete(
      ctx,
      request,
      "Version "
        .. error.revision
        .. " requires Control4 OS "
        .. error.detail
        .. ". Ask your installer to check compatibility."
    )
  else
    complete(ctx, request, problems[kind] or problems.unreachable)
  end
end

local function checkForUpdates(ctx, scheduled)
  if ctx.running or not ctx.isReady() or (scheduled and not automaticEnabled()) then
    return
  end
  local owner = Installer.owner()
  if owner and owner ~= C4:GetDeviceID() then
    UpdateProperty(STATUS, ownerMessage(owner))
    return
  end
  local apply = owner ~= nil
  if apply and ctx.quickSetupBusy and ctx.quickSetupBusy() then
    UpdateProperty(STATUS, QUICK_SETUP_BUSY)
    return
  end
  local channel = Properties[CHANNEL] == "Pre-release" and "Pre-release" or "Production"
  local request = { scheduled = scheduled, channel = channel }
  ctx.running = request
  if ctx.installer:pending() then
    UpdateProperty(STATUS, "Checking the saved suite update…")
    runSavedUpdate(ctx, request, apply)
    return
  end
  UpdateProperty(STATUS, "Checking GitHub for driver updates…")
  local ok, promise = pcall(apply and M.prepare or M.check, channel)
  if not ok then
    complete(ctx, request, problems.installed_unknown)
    return
  end
  promise:next(function(result)
    reportResult(ctx, request, apply, result)
  end, function(error)
    reportFailure(ctx, request, error)
  end)
end

local function scheduledCheck(ctx)
  if not ctx.installer:pending() then
    checkForUpdates(ctx, true)
  end
  if ctx.isReady() and automaticEnabled() and Installer.isOwner() then
    SetTimer(SCHEDULE, 86400000, function()
      scheduledCheck(ctx)
    end)
  end
end

local function start(ctx, checkSoon)
  CancelTimer(SCHEDULE)
  if not ctx.isReady() then
    return
  end
  local owner = Installer.owner()
  local ownsUpdates = owner == C4:GetDeviceID()
  for _, property in ipairs({ AUTOMATIC, CHANNEL }) do
    if Properties[property] ~= nil then
      SetPropertyVisible(property, ownsUpdates)
    end
  end
  if owner and not ownsUpdates and Properties[STATUS] ~= nil then
    UpdateProperty(STATUS, ownerMessage(owner))
  end
  if not ctx.running and ctx.installer:pending() then
    ctx.installer:runPending(nil, function(status, installedRevision, progress)
      if ctx.isReady() then
        UpdateProperty(STATUS, installStatus(status, installedRevision, progress))
      end
    end)
  end
  if ownsUpdates and automaticEnabled() then
    SetTimer(SCHEDULE, checkSoon and 5000 or 86400000, function()
      scheduledCheck(ctx)
    end)
  end
end

function M.installActions(isReady, quickSetupBusy, usesDriverLocalTrust)
  local ctx = {
    isReady = isReady,
    quickSetupBusy = quickSetupBusy,
    installer = Installer.new(usesDriverLocalTrust),
  }
  OPC.Update_channel = function()
    resetStatus(ctx)
  end
  EC.CheckDriverUpdates = function()
    checkForUpdates(ctx, false)
  end
  OPC.Automatic_Updates = function()
    if ctx.running and ctx.running.scheduled then
      ctx.running.stale = true
    end
    start(ctx, true)
  end
  return function()
    ctx.running = nil
    ctx.installer:stop()
    CancelTimer(SCHEDULE)
    resetStatus(ctx)
  end, function()
    start(ctx, true)
  end
end

return M
