-- The legacy mini-apps on the Virtual Switcher of a legacy player that only
-- launches apps. A legacy mini-app works only while the legacy suite's other
-- drivers are in the project, so the migration replaces each one with
-- Control4's Universal Minidriver for its app, a copy of one the project
-- already uses. The suite carries no app driver: when the project has none for
-- an app, the installer adds it in Composer. The replacement takes the
-- mini-app's name and room, and its App output goes to the same-numbered App
-- input on HA Media Apps. The legacy mini-app stays as it is until the
-- installer removes it with the player.
require("lib.utils")
local assess = require("ha.migration-assessment")
local catalog = require("ha.media-app-catalog")
local legacy = require("ha.legacy-identity")
local legacyProfile = require("ha.legacy-driver-profile")
local project = require("ha.commissioning-project")
local shared = require("ha.upgrade-shared")
local topology = require("ha.media-topology")

local M = {}
-- The Home Assistant source a legacy mini-app opens, as its driver names it.
local SOURCE_PROPERTY = "Home Assistant Media Player App"
local RETRY = ", then choose Retry driver setup."

local function text(value)
  return type(value) == "string" and value:match("%S") and value or nil
end

local function propertiesOf(driver)
  local ok, properties = pcall(GetDeviceProperties, driver)
  return ok and type(properties) == "table" and properties or {}
end

-- The Home Assistant source a legacy mini-app opens: its driver's property,
-- else the name topology.miniApp reads, such as a per-app mini-app's APP_NAME.
local function haSource(entry, rows)
  return text(propertiesOf(entry.driver)[SOURCE_PROPERTY]) or topology.miniApp(entry.proxy, rows).name
end

-- Each mini-app on the original's Virtual Switcher, by App input: { input
-- (the switcher's), app (HA Media Apps'), proxy, driver, name, appName (the app
-- it opens, as Home Assistant names it), known (its catalog app, found by that
-- name on the original's platform, or nil), room, roomName }.
-- rows is every device's row (topology.devices()). retired is what M.retire
-- recorded, so a mini-app the installer has since removed keeps its driver ID
-- and old driver's name.
function M.originals(source, rows, retired)
  rows = rows or topology.devices()
  retired = retired or {}
  local profile = legacyProfile.forSource(source)
  local platform = profile and profile.platform
  local found = {}
  for _, edge in ipairs(source.edges or {}) do
    local role = edge.direction == "input" and assess.destination(edge.binding, source, edge.owner)
    if role and role.miniApp then
      local row = rows[edge.device] or {}
      local room = topology.id(row.roomId) or source.room_id
      local gone = retired[tostring(edge.device)] or {}
      found[#found + 1] = {
        input = edge.binding,
        app = topology.FIRST_INPUT + role.miniApp - 1,
        proxy = edge.device,
        driver = topology.id(C4:GetBoundProviderDevice(edge.device, topology.PROXY)) or gone.driver or edge.device,
        name = C4:GetDeviceDisplayName(edge.device) or gone.name or row.deviceName or ("Mini App " .. role.miniApp),
        room = room,
        roomName = row.roomName or (room and C4:GetDeviceDisplayName(room)) or source.room or "its room",
      }
      local entry = found[#found]
      entry.appName = (next(row) and haSource(entry, rows)) or gone.app
      entry.known = catalog.find(entry.appName, platform)
    end
  end
  table.sort(found, function(a, b)
    return a.input < b.input
  end)
  return found
end

-- Whether app (a mini-app as topology.miniApp reads it) opens the app of
-- entry (one of M.originals).
local function opens(entry, app)
  return catalog.same(entry.appName, app.name) or catalog.same(entry.known or entry.appName, app.known)
end

-- The app's name as the installer finds it in Composer: the catalog's, else
-- Home Assistant's.
local function appTitle(entry)
  return entry.known and entry.known.name or entry.appName
end

-- The originals, each with file, its replacement's: the Universal Minidriver
-- for the same app among apps (topology.projectApps, read here when not
-- given). file is nil while the project has none.
function M.plan(source, apps)
  local rows = topology.devices()
  local plan = M.originals(source, rows)
  apps = apps or topology.projectApps(rows)
  for _, entry in ipairs(plan) do
    for _, app in ipairs(apps) do
      if opens(entry, app) then
        entry.file = app.file
        break
      end
    end
  end
  return plan
end

-- What replaces a planned mini-app, as the review shows it.
function M.label(entry)
  return "Control4's " .. appTitle(entry) .. " Universal Minidriver"
end

-- What the installer adds in Composer before the record can go on: one step
-- for each app the project has no Universal Minidriver for, or nil.
function M.composerSteps(plan)
  local steps = {}
  for _, entry in ipairs(plan) do
    if not entry.file then
      -- Any room will do: the migration copies it into the mini-app's room.
      steps[#steps + 1] = ("Add Control4's %s Universal Minidriver to any room in Composer, then choose Check Composer changes."):format(
        appTitle(entry)
      )
    end
  end
  return #steps > 0 and table.concat(steps, " ") or nil
end

-- A mini-app's App input on HA Media Apps, as Composer names it.
local function inputName(entry, switcher)
  return topology.inputLabel(entry.app) .. " on " .. (switcher and C4:GetDeviceDisplayName(switcher) or "HA Media Apps")
end
M.inputName = inputName

-- The replacement on a mini-app's App input of HA Media Apps, or nil. HA Media
-- Apps' App inputs also take the legacy suite's class, so a legacy mini-app,
-- this one or another, can sit on the input; it is no replacement, and it
-- stops working once the legacy player is removed.
local function onInput(entry, switcher)
  local on = switcher and topology.id(C4:GetBoundProviderDevice(switcher, entry.app))
  if on and not legacy.owns(topology.appFile(on)) then
    return on
  end
end

-- The app on a mini-app's App input of HA Media Apps when it opens the
-- mini-app's app, or nil. The installer can connect another app there after
-- the migration; it replaces nothing.
local function replacementOn(entry, switcher, rows)
  local on = onInput(entry, switcher)
  if not on or not entry.appName then
    return nil
  end
  return opens(entry, topology.miniApp(on, rows)) and on or nil
end

-- A copy of the replacement's file in the mini-app's room whose App output is
-- free.
local function idleCopy(entry)
  return topology.idleInRoom(entry.file, entry.room, function(proxy)
    return not topology.appConsumer(proxy)
  end)
end

-- What the run tells the installer when a replacement was not added. A
-- Universal Minidriver comes from Control4, not from the Coordinator, so the
-- common advice to choose Update Drivers does not apply. An add that
-- answered too late leaves its copy in the room for the next attempt to
-- connect (idleCopy); the common advice to look for it by name would point at
-- the legacy mini-app, which has the same name.
local function addProblem(entry, problem)
  if type(problem) ~= "table" then
    return problem
  elseif problem.lateAdd then
    return {
      attention = (
        "Control4 did not confirm adding %s to %s in time, so nothing changed and the old driver remains"
        .. " in place. Choose Retry driver setup."
      ):format(entry.name, entry.roomName),
    }
  elseif problem.driverLoad or problem.missingDrivers then
    return {
      attention = (
        "Control4 could not add a copy of %s to %s, so nothing changed and the old driver remains in place."
        .. " Add Control4's %s Universal Minidriver to %s in Composer"
        .. RETRY
      ):format(entry.file, entry.roomName, appTitle(entry), entry.roomName),
    }
  end
  return problem
end

local function addCopy(entry)
  return project
    .addStaged({ file = entry.file, room = entry.room, name = entry.name, external = true })
    :next(function(added)
      return topology.proxyOf(added.id) or error({ driverLoad = entry.file }, 0)
    end)
    :next(nil, function(problem)
      error(addProblem(entry, problem), 0)
    end)
end

-- The replacement takes the mini-app's name, which rooms show.
local function takeName(entry, proxy)
  if C4:GetDeviceDisplayName(proxy) ~= entry.name then
    RenameDevice(proxy, entry.name)
  end
  local current = C4:GetDeviceDisplayName(proxy)
  if current ~= entry.name then
    error({
      attention = ("Rename %s in %s to %s in Composer" .. RETRY):format(
        current or topology.appFile(proxy) or "the new app",
        entry.roomName,
        entry.name
      ),
    }, 0)
  end
  return proxy
end

-- Gives one mini-app its replacement on HA Media Apps: the copy already on
-- its App input, a free copy in its room, else a new one, named as the
-- mini-app and connected to the mini-app's App input number.
local function replace(entry, switcher)
  local on = onInput(entry, switcher)
  local taken = switcher and topology.id(C4:GetBoundProviderDevice(switcher, entry.app))
  local copy
  if taken and (not on or topology.appFile(on) ~= entry.file) then
    error({
      attention = ("%s already has %s. Disconnect it in Composer" .. RETRY):format(
        inputName(entry, switcher),
        C4:GetDeviceDisplayName(taken) or "another app"
      ),
    }, 0)
  elseif on then
    copy = resolve(on)
  else
    local idle = idleCopy(entry)
    copy = idle and resolve(idle) or addCopy(entry)
  end
  return copy
    :next(function(proxy)
      return takeName(entry, proxy)
    end)
    :next(function(proxy)
      if proxy ~= on and not topology.bindApp(proxy, switcher, entry.app) then
        error({
          attention = ("Connect the App output of %s to %s in Composer" .. RETRY):format(
            entry.name,
            inputName(entry, switcher)
          ),
        }, 0)
      end
    end)
end

-- Gives every planned mini-app its replacement on HA Media Apps, one at a
-- time. Rejects with what the run tells the installer.
function M.add(plan, switcher)
  local work = resolve()
  for _, entry in ipairs(plan) do
    work = work:next(function()
      return replace(entry, switcher)
    end)
  end
  return work
end

-- The first mini-app whose App input on HA Media Apps has no replacement, or
-- nil when each has one. retired is what M.retire recorded.
function M.unconnected(source, switcher, retired)
  local rows = topology.devices()
  for _, entry in ipairs(M.originals(source, rows, retired)) do
    if not replacementOn(entry, switcher, rows) then
      return entry
    end
  end
end

-- What the migration set for each mini-app, as the result shows it: { input,
-- name, app, replacement, test } with the app on its App input of HA Media
-- Apps. test is that app's name, the app to test; unconnected replaces it
-- when there is none, and replacement says why. app is the mini-app's app as
-- the installer knows it. retired is what M.retire recorded.
function M.connected(source, switcher, retired)
  local rows = topology.devices()
  local found = {}
  for _, entry in ipairs(M.originals(source, rows, retired)) do
    local on, where = replacementOn(entry, switcher, rows), inputName(entry, switcher)
    local line = {
      input = entry.input,
      name = entry.name,
      app = appTitle(entry) or entry.name,
      replacement = "Not connected to " .. where,
      unconnected = true,
    }
    local other = not on and switcher and topology.id(C4:GetBoundProviderDevice(switcher, entry.app))
    if other and legacy.owns(topology.appFile(other, rows)) then
      line.replacement = ("%s is on %s, but it's the old mini-app, not its replacement"):format(
        C4:GetDeviceDisplayName(other) or entry.name,
        where
      )
    elseif other then
      line.replacement = ("%s is on %s, but it doesn't open %s"):format(
        C4:GetDeviceDisplayName(other) or "Another app",
        where,
        appTitle(entry) or entry.name
      )
    elseif on then
      local name = C4:GetDeviceDisplayName(on) or topology.appFile(on, rows) or "An app"
      line.replacement = ("%s, connected to %s"):format(name, where)
      line.unconnected, line.test = nil, name
    end
    found[#found + 1] = line
  end
  return found
end

-- The Programming that uses each legacy mini-app, as review steps that move
-- it to the app that replaces it, in the same form as the original's.
function M.programmingSteps(source)
  local steps = {}
  for _, entry in ipairs(M.originals(source)) do
    local programs = assess.deviceProgramming(entry.driver)
    if not programs.readable or programs.truncated then
      steps[#steps + 1] = {
        location = entry.name,
        instruction = ("Quick Setup could not read the programming that uses the legacy %s mini-app."):format(
          entry.name
        ) .. " Check it in Composer Programming, then choose Check Composer changes.",
      }
    end
    for _, reference in ipairs(programs.attached) do
      local item = assess.programReference(reference)
      item.instruction = (
        "Move this event’s programming from the legacy %s mini-app to the app that replaces it,"
        .. " then remove it from the legacy mini-app."
      ):format(entry.name)
      steps[#steps + 1] = item
    end
    for _, reference in ipairs(programs.incoming) do
      local item = assess.programReference(reference)
      item.instruction = ("Change the actions that use the legacy %s mini-app to use the app that replaces it."):format(
        entry.name
      )
      steps[#steps + 1] = item
    end
  end
  return steps
end

-- The Programming that uses each replacement, for the installer to test.
function M.testEvents(source, switcher)
  local events = {}
  local rows = topology.devices()
  for _, entry in ipairs(M.originals(source, rows)) do
    local on = replacementOn(entry, switcher, rows)
    local driver = on and select(2, topology.appFile(on, rows))
    for _, reference in ipairs(driver and assess.deviceProgramming(driver).incoming or {}) do
      events[#events + 1] = assess.programReference(reference)
    end
  end
  return events
end

-- Gives each legacy mini-app an old driver's name, as its player has, so
-- Composer shows which of two same-named apps to delete. retired (proxy IDs,
-- as strings, to { driver, name }) records each, for M.originals once the
-- installer removes it. True once each name reads back.
function M.retire(source, retired)
  local named = true
  for _, entry in ipairs(M.originals(source, nil, retired)) do
    local old = { id = entry.driver, name = entry.name, family = "media_player" }
    if not shared.isOldDriverName(old) then
      RenameDevice(entry.proxy, shared.oldDriverName(old))
    end
    old.name = C4:GetDeviceDisplayName(entry.proxy)
    retired[tostring(entry.proxy)] = { driver = entry.driver, name = old.name, app = entry.appName }
    named = named and shared.isOldDriverName(old)
  end
  return named
end

-- The removal rows of the legacy mini-apps beside their player's, as
-- reviewRemoval lists them. switcher is the HA Media Apps the replacement
-- feeds, or nil; retired is what M.retire recorded. Each is ready once its
-- replacement is connected and nothing in Programming uses it.
function M.removalRows(source, switcher, retired)
  local rows = topology.devices()
  local found = {}
  for _, entry in ipairs(M.originals(source, rows, retired)) do
    local row = { id = entry.driver, name = entry.name, room = entry.roomName, state = "blocked" }
    local on = replacementOn(entry, switcher, rows)
    if not rows[entry.driver] then
      row.state, row.message = "removed", "Removed from Control4."
    elseif not on then
      row.message = ("In Composer Connections, connect the app that replaces this one to %s, then choose Check removal."):format(
        inputName(entry, switcher)
      )
    elseif shared.hasProgrammingWork(assess.deviceProgramming(entry.driver)) then
      row.message = ("Move the programming that uses this driver to %s, then choose Check removal."):format(
        C4:GetDeviceDisplayName(on) or "its replacement"
      )
    else
      row.state, row.message = "ready", "Ready to remove."
    end
    found[#found + 1] = row
  end
  return found
end

return M
