local T = require("testlib")
local function reviewRemoval(wizard, tested, reviewed, evidence)
  return wizard:reviewRemoval(tested, reviewed, evidence, wizard:state().removalScope)
end

local Upgrade = require("ha.migration")
local assess = require("ha.migration-assessment")
local project = require("ha.commissioning-project")
local selection = require("ha.migration-selection")
local profile = require("ha.legacy-driver-profile")
local lighting = require("ha.migration-lighting")
local installed = require("ha.installed-suite")
local ids = require("ha.identities")
local deferred = require("deferred")
local contract = require("ha.contract")
local codec = require("ha.codec")
local metrics = require("ha.performance").shared

local fixtures = require("ha_fixtures")
-- The bindings each driver of the current fixture declares, by device ID.
local declaredBindings = {}
fixtures.deviceBindings(function(id)
  return declaredBindings[id] or {}
end)

local readLighting = lighting.read
local revision, gateway, coordinator = 2026112210, 30, 40
local resolved = fixtures.resolved
local function settings(id, rate)
  local saved = tostring(rate)
  return {
    version = 2,
    scenes = { [id] = { [0] = { id = 0, name = "Patio", saved = saved } } },
    groups = {},
    members = { scenes = { ["0"] = { [tostring(id)] = saved } }, groups = {} },
  }
end
local emptyPrograms = { readable = true, incoming = {}, attached = {} }
local function fixture(family, options)
  fixtures.carryPackages()
  family = family or "light"
  options = options or {}
  -- A BP original reaches Home Assistant through the Coordinator itself.
  local link = options.gateway or gateway
  local savedLighting = family == "light" and settings(52, 750)
    or { version = 2, scenes = {}, groups = {}, members = { scenes = {}, groups = {} } }
  local original = {
    id = 51,
    file = options.file or require("ha.legacy-identity").file(family),
    name = "Light",
    family = family,
    version = options.version or "20261008",
    origin = "Legacy HA",
    room_id = 7,
    room = "Room",
    interfaces = true,
    entity = options.entity or "switch.lamp",
    compatibility = family == "light" and { kind = "On/off" } or nil,
    proxies = options.proxies or { { id = 52 } },
    lighting = lighting.checkpoint(savedLighting),
    edges = {},
    programs = emptyPrograms,
  }
  local input = options.input or ids.coordinatorInput(family)
  local replacement = { id = 61, family = family, room_id = 7, name = "New Driver", input = input, provider = 0 }
  local record = {
    source = original,
    name = replacement.name,
    destination = replacement.id,
    gateway = link,
    endpoint = { origin = "https://ha.test:443", unregistered = true },
    phase = "prepared",
    mappedConnections = {},
    deviceName = "Lamp",
  }
  local f = {
    link = link,
    settings = savedLighting,
    calls = {},
    record = record,
    original = original,
    replacement = replacement,
    programs = emptyPrograms,
    originalPrograms = emptyPrograms,
    originalOrigin = "https://ha.test:443",
  }
  assess.assess = function()
    local live = {}
    for key, value in pairs(original) do
      live[key] = value
    end
    live.programs = f.originalPrograms
    return live
  end
  assess.deviceProgramming = function()
    return f.programs
  end
  lighting.read = function(_, _, _, full)
    if f.sceneReads then
      f.sceneReads[#f.sceneReads + 1] = full and "all" or "affected"
    end
    return f.settings
  end
  project.device = function()
    return replacement
  end
  profile.gateway = function()
    return f.link
  end
  profile.networkAddresses = function()
    return {}
  end
  profile.gatewayOrigin = function()
    return f.originalOrigin
  end
  selection.read = function()
    if f.selected then
      return {
        stable = true,
        ready = f.ready ~= false,
        settings_verified = f.settingsVerified ~= false,
        saved = true,
        mode = "Home Assistant device",
        key = f.target or original.entity,
        load = f.target or original.entity,
      }
    end
    return { key = "", stable = true }
  end
  installed.upgradeRevision = function(_, _, deviceFamily)
    return (not deviceFamily or deviceFamily == family) and revision
  end
  contract.provider = function()
    return replacement.provider
  end
  function C4:GetProxyDevicesById()
    return 62
  end
  -- The replacement declares its Coordinator input.
  declaredBindings = { [replacement.id] = { [input] = { class = ids.coordinatorClass, provider = false } } }
  function C4:Unbind(id, binding)
    if id == original.id then
      f.calls[#f.calls + 1] = "release old"
      f.releasedInput = binding
      f.link = 0
    else
      f.calls[#f.calls + 1] = "release replacement"
      replacement.provider = 0
    end
  end
  function Bind(provider, port, id, input)
    f.restoredBinding = { provider, port, id, input }
    f.link = provider
  end
  f.wizard = setmetatable({
    coordinator = coordinator,
    serial = 0,
    batch = { revision = revision },
    save = function() end,
    notify = function() end,
    checkOwnership = function()
      return not f.duplicate
    end,
    bindReplacement = function()
      T.eq("only a blank replacement can bind before gateway release", f.link, f.selected and 0 or link)
      f.calls[#f.calls + 1] = "bind replacement"
      replacement.provider = coordinator
    end,
    waitReady = function()
      f.calls[#f.calls + 1] = "read feedback"
      if f.afterSelection then
        f.afterSelection()
      end
      return resolved(true)
    end,
    finishRecordNames = function()
      f.calls[#f.calls + 1] = "verify names"
    end,
    hub = {
      online = true,
      -- Each family reads its own device list; the fixture serves one.
      catalogFor = function(hub, deviceFamily)
        f.catalogFamily = deviceFamily
        return hub.catalog
      end,
      catalog = {
        hasVerifiedSnapshot = function()
          return true
        end,
        loadDetails = function()
          return nil, nil, f.registry, f.registryUnknown ~= true
        end,
        verifyEndpointRegistry = function(_, entity, registry, unregistered, oldEntity, oldRegistry)
          if f.target then
            return resolved(
              entity == f.target
                and registry == f.targetRegistry
                and not unregistered
                and oldEntity == original.entity
                and oldRegistry == f.registry
                and not f.registryMismatch
            )
          end
          return resolved(
            entity == original.entity
              and registry == f.registry
              and (not f.registry) == (unregistered == true)
              and f.registryMismatch ~= true
          )
        end,
      },
      connection = {
        config = { origin = "https://ha.test" },
        readState = function(_, entity)
          f.calls[#f.calls + 1] = "read HA"
          local state
          if f.feedback then
            state = f.feedback()
          end
          -- Each family reports its own kind of state, as Home Assistant does.
          local reported = entity:match("^cover%.") and "closed" or entity:match("^sensor%.") and "21.5" or "off"
          return resolved(
            state or codec.object({ entity_id = entity, state = reported, attributes = codec.object({}) })
          )
        end,
      },
      transfer = {
        stageSettings = function(_, _, family, entity, proposed)
          f.stagedFamily = family
          T.eq("settings stay on the blank replacement while the original controls the load", {
            entity,
            proposed,
            f.link,
            f.selected,
          }, { original.entity, record.settings, link })
          f.calls[#f.calls + 1] = "stage settings"
          return f.settingsReceipt or resolved(true)
        end,
        directLoad = function(_, _, deviceFamily, entity, _, proposed, migration)
          T.eq("the original remains connected until the replacement claims the selection", f.link, link)
          return migration
            .beforeApply(function()
              return true
            end)
            :next(function(released)
              T.truthy("the claimed selection can release the verified original gateway", released)
              if not released then
                error({ kind = "configuration_unconfirmed", step = "releasing" }, 0)
              end
              T.eq(
                "retains the device family and approved entity",
                { deviceFamily, entity },
                { family, f.target or original.entity }
              )
              if record.settings then
                T.eq("selection can check the same saved settings", proposed, record.settings)
                T.eq("selection only follows release of the original", f.link, 0)
              end
              f.calls[#f.calls + 1] = "select"
              f.selected = true
              return true
            end)
        end,
      },
    },
  }, Upgrade)
  return f
end

T.section("Additional legacy Light remains authoritative while the scene is unresolved")
local f = fixture()
f.wizard:applyAdditional(f.record, 61)
T.eq("the staged review guides the exact scene move", f.record.phase, "review")
T.contains("the message points to Composer", f.record.message, "Advanced Lighting")
T.eq("no control connection has changed", f.link, gateway)
f.settings = settings(62, 500)
f.wizard:applyAdditional(f.record, 61)
T.contains("edited settings block cutover", f.record.message, "Check the saved settings of Patio")
T.eq("no HA or control calls before reference verification", #f.calls, 0)

T.section("A visible light can safely replace the hidden relay of a legacy Light")
for _, changed in ipairs({ false, true }) do
  f = fixture()
  f.settings, f.target = settings(62, 750), "light.lamp"
  f.registry, f.targetRegistry = string.rep("a", 32), string.rep("b", 32)
  f.wizard.hub.catalog.exactLoadChoice = function()
    return { name = "Lamp" }, f.target, f.targetRegistry
  end
  f.record.endpoint = {
    origin = "https://ha.test:443",
    entity = f.target,
    source_registry = f.registry,
    registry = f.targetRegistry,
  }
  f.registryMismatch = changed
  local succeeded = false
  f.wizard:applyAdditional(f.record, 61):next(function()
    succeeded = true
  end)
  T.eq("the approved wrapper cuts over only while the registry relationship is verified", succeeded, not changed)
  T.eq("a changed relationship leaves control with the original", f.link, changed and gateway or 0)
  T.eq("new feedback uses the reviewed light", f.selected == true, not changed)
end

T.section("Timer programming must move to the matching replacement events")
for _, change in ipairs({ "none", "wrong timer", "wrong event", "duplicate on original" }) do
  f = fixture()
  f.settings = settings(62, 750)
  local function timers(device, event, proof)
    return {
      readable = true,
      incoming = {},
      attached = {
        { device = device, event = 5100, timerScript = "start", script = "start" },
        { device = device, event = event, timerScript = proof, script = proof },
      },
    }
  end
  f.record.source.programs = timers(52, 5101, "stop")
  f.programs = timers(62, change == "wrong event" and 5102 or 5101, change == "wrong timer" and "other" or "stop")
  if change == "duplicate on original" then
    f.originalPrograms = f.record.source.programs
  end
  f.wizard:applyAdditional(f.record, 61)
  T.eq(
    "only the unchanged timer script on the same proxy event releases the old driver",
    f.link,
    change == "none" and 0 or gateway
  )
end

T.section("An unavailable legacy Light explains the retry without transferring the load")
do
  local blocked = fixture()
  blocked.settings = settings(62, 750)
  blocked.wizard.batch.records = { blocked.record }
  blocked.wizard.destination = function()
    return resolved(61)
  end
  blocked.feedback = function()
    return codec.object({
      entity_id = blocked.original.entity,
      state = "unavailable",
      attributes = codec.object({}),
    })
  end
  local row = blocked.wizard:run().rows[1]
  T.eq("the original stays connected with no replacement selected", { row.state, blocked.link, blocked.selected }, {
    "attention",
    gateway,
  })
  T.contains(
    "the reason and next action are visible",
    row.message,
    "light is unavailable in Home Assistant. Retry when"
  )
end

T.section("A check that fails just before cutover names what changed")
do
  local changed = fixture()
  changed.settings = settings(62, 750)
  changed.wizard.batch.records = { changed.record }
  changed.wizard.destination = function()
    return resolved(61)
  end
  local revisionOf = installed.upgradeRevision
  installed.upgradeRevision = function(coordinator, device, family)
    local current = revisionOf(coordinator, device, family)
    return device and current and current + 1 or current
  end
  local row = changed.wizard:run().rows[1]
  T.eq("the original stays connected", { row.state, changed.link }, { "attention", gateway })
  T.contains("the message names the update", row.message, "A Home Assistant driver was updated during the migration.")
end

T.section("Every driver a migration adds is installed before any record starts")
do
  -- The project's first device of a family: the controller does not have its
  -- package until the migration installs the one the Coordinator carries.
  local file = ids.packages.light.file
  local apps = require("ha.media-app-packages").switcher
  local root, carried = ShimFiles("C4Z_ROOT"), ShimFiles("C4Z/c4z")
  local stored = { root[file], carried[file], root[apps], carried[apps] }
  local first = fixture()
  first.wizard.batch.records = { first.record }
  first.record.destination, first.record.phase = nil, "pending"
  local storedAtAdd
  first.wizard.destination = function()
    storedAtAdd = root[file] ~= nil
    local stop = deferred.new()
    stop:reject("stop after the add")
    return stop
  end
  root[file] = nil
  first.wizard:run()
  T.eq("the package is installed before the replacement is added", storedAtAdd, true)

  local missing = fixture()
  missing.wizard.batch.records = { missing.record }
  missing.record.destination, missing.record.phase = nil, "pending"
  root[file], carried[file] = nil, nil
  local adds = 0
  missing.wizard.destination = function()
    adds = adds + 1
    return resolved(61)
  end
  local row = missing.wizard:run().rows[1]
  T.eq("a package that cannot be installed adds nothing and keeps the original", { row.state, adds, missing.link }, {
    "attention",
    0,
    gateway,
  })
  T.eq("the message names the file to import and the next step", row.message, fixtures.notInstalled(file))

  -- A record that already has its replacement keeps its own recovery.
  local added = fixture()
  added.wizard.batch.records = { added.record }
  root[file], carried[file] = nil, nil
  local resumed = 0
  added.wizard.destination = function()
    resumed = resumed + 1
    local stop = deferred.new()
    stop:reject("stop after resuming")
    return stop
  end
  local installing = false
  local showProgress = added.wizard.showProgress
  added.wizard.showProgress = function(self, message)
    installing = installing or message == "Installing the new drivers…"
    return showProgress(self, message)
  end
  added.wizard:run()
  T.eq("a record with its replacement resumes without the install check", { resumed, installing }, { 1, false })
  root[file], carried[file], root[apps], carried[apps] = unpack(stored, 1, 4)
end

T.section("A player whose apps move to HA Media Apps adds it after its replacement, before any original moves")
do
  local apps = require("ha.media-app-packages").switcher
  local companions = require("ha.selected-companions")
  local topology = require("ha.media-topology")
  local root, carried = ShimFiles("C4Z_ROOT"), ShimFiles("C4Z/c4z")
  local stored = { root[apps], carried[apps] }
  local addSelected, afterAdd, idleSwitcher = companions.addSelected, companions.afterAdd, topology.idleSwitcher
  -- Each case answers the HA Media Apps add as given, and counts the
  -- replacement's add and the original's move. uninstalled leaves no copy to
  -- install.
  local function run(answer, uninstalled)
    local player = fixture("media_player", { file = require("ha.legacy-identity").file("media_player_appletv") })
    if uninstalled then
      root[apps], carried[apps] = nil, nil
    end
    -- The replacement's outputs reach HA Media Apps as Director connects them.
    Bind = function(provider, port, device, input, class)
      C4:Bind(provider, port, device, input, class)
    end
    player.wizard.batch.records = { player.record }
    player.record.destination, player.record.phase = nil, "pending"
    local counts = { apps = 0, replacement = 0, moved = 0 }
    companions.addSelected = function(_, need)
      counts.apps = counts.apps + (need.file == apps and 1 or 0)
      return answer()
    end
    companions.afterAdd = function()
      return resolved()
    end
    player.wizard.destination = function()
      counts.replacement = counts.replacement + 1
      return resolved(61)
    end
    player.wizard.applyAdditional = function()
      counts.moved = counts.moved + 1
      counts.fedBeforeMove = C4:GetBoundProviderDevice(70, 2100) == 62
    end
    local row = player.wizard:run().rows[1]
    ShimResetDynamicBindings()
    return row, counts
  end
  local function staged(counts)
    return { counts.apps, counts.replacement, counts.moved }
  end

  local row, counts = run(function()
    return resolved({ id = 70 })
  end, true)
  T.eq("without HA Media Apps to install, its add is not tried and nothing moves", { row.state, staged(counts) }, {
    "attention",
    { 0, 1, 0 },
  })
  T.eq("the message names HA Media Apps and the next step", row.message, fixtures.notInstalled(apps))
  root[apps], carried[apps] = unpack(stored, 1, 2)

  row, counts = run(function()
    return resolved(nil)
  end)
  T.eq(
    "one Control4 cannot load stops the record before the original moves, in attention like the replacement's own",
    { row.state, staged(counts) },
    { "attention", { 1, 1, 0 } }
  )
  T.eq("the message names the file and the button the page shows", row.message, fixtures.notLoaded(apps))

  row, counts = run(function()
    return reject("no answer to adding " .. apps)
  end)
  T.eq("an add with no answer stops the record before the original moves", { row.state, staged(counts) }, {
    "attention",
    { 1, 1, 0 },
  })
  T.eq(
    "the message says what to look for in Composer",
    row.message,
    "Look for “Light Apps” in this room in Composer, then return to Quick Setup to continue."
  )

  -- The late add arrives, or the installer adds HA Media Apps in Composer.
  topology.idleSwitcher = function(file, room)
    return file == apps and room == 7 and 70 or nil
  end
  row, counts = run(function()
    return resolved({ id = 71 })
  end)
  T.eq("the idle one in the room is used, with no second add, and the original then moves", staged(counts), {
    0,
    1,
    1,
  })
  T.truthy("the replacement feeds it before the original moves", counts.fedBeforeMove)
  companions.addSelected, companions.afterAdd, topology.idleSwitcher = addSelected, afterAdd, idleSwitcher
end

T.section("A launcher's legacy mini-apps are replaced through the run, before the original moves")
do
  local appletv = require("ha.legacy-identity").file("media_player_appletv")
  local legacyCustom = require("ha.legacy-identity").file("media_player_miniapp_custom")
  local miniApps = require("ha.migration-mini-apps")
  local companion = require("ha.migration-companion")
  local topology = require("ha.media-topology")
  local companions = require("ha.selected-companions")
  local SWITCHER, ROOM, DEN = 54, 7, 8
  local proxies = {
    { id = 52, file = "media_player.c4i" },
    { id = 53, file = "media_service.c4i" },
    { id = SWITCHER, file = "avswitch.c4i" },
  }
  -- The project as Director lists it: the original, its legacy mini-apps on
  -- its Virtual Switcher in the room, and the Universal Minidrivers the project
  -- uses in the Den. Each driver's proxy is the next ID.
  local devices, properties = {}, {}
  local function addDevice(id, file, name, room, appName)
    devices[id] = { deviceName = name, driverFileName = file, roomId = room, proxies = { [id + 1] = true } }
    devices[id + 1] = { deviceName = name, driverFileName = "media_player.c4i", roomId = room }
    C4:Bind(id, 5001, id + 1, 5001, "PROXY")
    if appName then
      devices[id].variables = { ["1"] = { name = "APP_NAME", value = appName } }
    end
  end
  local legacyApps = { { 3600, "Netflix" }, { 3602, "YouTube TV" }, { 3604, "Stremio" } }
  -- stremio: whether the installer has added Stremio's Universal Minidriver,
  -- to the Den, as the review asks.
  local function setUp(stremio)
    local f = fixture("media_player", { file = appletv, proxies = proxies })
    ShimResetDynamicBindings()
    devices = { [51] = { deviceName = "Light", driverFileName = appletv, roomId = ROOM } }
    properties = {}
    f.original.edges = {}
    for index, app in ipairs(legacyApps) do
      addDevice(app[1], legacyCustom, app[2], ROOM)
      properties[app[1]] = { ["Home Assistant Media Player App"] = app[2] }
      f.original.edges[index] =
        { owner = SWITCHER, binding = 3200 + index, device = app[1] + 1, port = 3101, direction = "input" }
    end
    addDevice(3700, "um_netflix.c4z", "Netflix", DEN, "Netflix")
    addDevice(3702, "um_youtube_TV.c4z", "YouTube TV", DEN, "YouTube TV")
    if stremio then
      addDevice(3704, "um_Stremio.c4z", "Stremio", DEN, "Stremio")
    end
    for _, proxy in ipairs({ 3701, 3703, 3705 }) do
      declaredBindings[proxy] = { [3101] = { class = "RF_MINI_APP", provider = true } }
    end
    ShimSetDevices(devices)
    f.calls = {}
    f.wizard.batch.records, f.wizard.batch.token = { f.record }, "apps"
    f.record.destination, f.record.phase = nil, "pending"
    f.wizard.destination = function()
      f.calls[#f.calls + 1] = "replacement"
      f.record.destination = 61
      return resolved(61)
    end
    f.wizard.applyAdditional = function()
      f.calls[#f.calls + 1] = "original moves"
    end
    return f
  end
  -- Only the adds are stubbed: each adds the driver and its proxy as Director
  -- does, in the room asked, with the name asked.
  local nextDevice, addAnswer = 3800, nil
  local function addStaged(need)
    local refused = addAnswer and addAnswer(need)
    if refused then
      return refused
    end
    nextDevice = nextDevice + 2
    addDevice(nextDevice, need.file, need.name, need.room)
    if need.file ~= "HA.Media.Apps.c4z" then
      declaredBindings[nextDevice + 1] = { [3101] = { class = "RF_MINI_APP", provider = true } }
    end
    return resolved({ id = nextDevice })
  end
  local saved = {
    addStaged = project.addStaged,
    afterAdd = companions.afterAdd,
    proxies = C4.GetProxyDevicesById,
    properties = GetDeviceProperties,
  }
  local current
  project.addStaged = function(need)
    current.calls[#current.calls + 1] = { need.file, need.room, need.name }
    return addStaged(need)
  end
  companions.afterAdd = function()
    return resolved()
  end
  local function proxyOf(_, id)
    if id == 61 then
      return 62
    end
    local row = devices[id]
    return row and row.proxies and next(row.proxies) or nil
  end
  function GetDeviceProperties(id)
    return properties[id] or {}
  end
  local function run(stremio)
    current = setUp(stremio)
    -- The fixture's own stand-ins serve the original's gateway; these serve
    -- the apps as Director does.
    C4.GetProxyDevicesById = proxyOf
    Bind = function(provider, port, device, input, class)
      C4:Bind(provider, port, device, input, class)
    end
    return current.wizard:run().rows[1], current
  end

  local row, f = run()
  local plan = miniApps.plan(f.record.source)
  T.eq("each app the project has a Universal Minidriver for is matched to it", {
    plan[1].file or false,
    plan[2].file or false,
    plan[3].file or false,
  }, { "um_netflix.c4z", "um_youtube_TV.c4z", false })
  T.eq("with none for one app, nothing is added", { row.state, f.calls }, { "review", {} })
  T.eq("the review's list says what to add, so the row has no message of its own", row.message, nil)
  local listed = {}
  for index, entry in ipairs(plan) do
    listed[index] = { row.miniApps[index].name, row.miniApps[index].replacement, row.miniApps[index].missing }
    T.eq("the row shows " .. entry.name .. " with its replacement", listed[index], {
      entry.name,
      miniApps.label(entry),
      not entry.file or nil,
    })
  end
  T.eq("the review offers no app driver of the suite's own", miniApps.composerSteps(plan):find("Custom", 1, true), nil)

  -- A saved review that added nothing, as an earlier build left it: the row
  -- reads what to add from the project, not the saved message.
  f.record.message = "an earlier build's message"
  local function missing()
    local names = {}
    for _, app in ipairs(f.wizard:state().rows[1].miniApps) do
      if app.missing then
        names[#names + 1] = app.name
      end
    end
    return names
  end
  T.eq("the row lists what the project still needs, without the saved message", {
    f.wizard:state().rows[1].message,
    missing(),
  }, { nil, { "Stremio" } })
  addDevice(3704, "um_Stremio.c4z", "Stremio", DEN, "Stremio")
  ShimSetDevices(devices)
  T.eq("once every app has one, the row asks for nothing", missing(), {})
  -- The suite is updated before Check Composer changes. Nothing was added,
  -- so there is no stage to verify: the run checks the project again.
  local savedRevision = installed.upgradeRevision
  installed.upgradeRevision = function(...)
    local found = savedRevision(...)
    return found and found + 1
  end
  local resumed = f.wizard:resume(f.wizard.batch.token)
  installed.upgradeRevision = savedRevision
  T.eq("after a driver update, Check Composer changes is not refused", resumed.error, nil)
  T.eq("and adds the replacement, HA Media Apps and every app before the original moves", f.calls, {
    "replacement",
    { "HA.Media.Apps.c4z", ROOM, "Light Apps" },
    { "um_netflix.c4z", ROOM, "Netflix" },
    { "um_youtube_TV.c4z", ROOM, "YouTube TV" },
    { "um_Stremio.c4z", ROOM, "Stremio" },
    "original moves",
  })

  row, f = run(true)
  T.eq(
    "then the replacement, HA Media Apps and each mini-app's replacement are added before the original moves",
    f.calls,
    {
      "replacement",
      { "HA.Media.Apps.c4z", ROOM, "Light Apps" },
      { "um_netflix.c4z", ROOM, "Netflix" },
      { "um_youtube_TV.c4z", ROOM, "YouTube TV" },
      { "um_Stremio.c4z", ROOM, "Stremio" },
      "original moves",
    }
  )
  local switcher = companion.find(62)
  T.truthy("the replacement feeds HA Media Apps", switcher)
  local onInputs = {}
  for input = 3101, 3103 do
    local proxy = topology.id(C4:GetBoundProviderDevice(switcher, input))
    onInputs[#onInputs + 1] = { topology.appFile(proxy), C4:GetDeviceDisplayName(proxy) }
  end
  T.eq("each replacement is on its mini-app's App input, named as the mini-app", onInputs, {
    { "um_netflix.c4z", "Netflix" },
    { "um_youtube_TV.c4z", "YouTube TV" },
    { "um_Stremio.c4z", "Stremio" },
  })

  f.record.phase = "review"
  f.programs = { readable = true, attached = {}, incoming = { { device = 3700, event = 1 } } }
  local steps = {}
  for _, item in ipairs(f.wizard:state().rows[1].details) do
    steps[#steps + 1] = item.instruction
  end
  T.eq("the reference review lists the Programming that uses each mini-app, to move to its replacement", steps, {
    "Change the actions that use the legacy Netflix mini-app to use the app that replaces it.",
    "Change the actions that use the legacy YouTube TV mini-app to use the app that replaces it.",
    "Change the actions that use the legacy Stremio mini-app to use the app that replaces it.",
  })
  f.programs = emptyPrograms

  T.section("Check removal waits for every replacement and names each mini-app left in the project")
  f.record.phase, f.record.namesVerified, f.record.retiredName = "upgraded", true, "Light (old driver 51)"
  f.record.tested, f.record.referencesReviewed = true, true
  f.selected, f.link = true, 0
  devices[51].deviceName = f.record.retiredName
  local result = {}
  for _, line in ipairs(f.wizard:state().rows[1].miniApps) do
    result[#result + 1] = line.name .. ": " .. line.replacement
  end
  T.eq("the result names the app on each App input", result, {
    "Netflix: Netflix, connected to App 1 on Light Apps",
    "YouTube TV: YouTube TV, connected to App 2 on Light Apps",
    "Stremio: Stremio, connected to App 3 on Light Apps",
  })
  devices[52] = { deviceName = "Light", driverFileName = "media_player.c4i", roomId = ROOM }
  f.replacement.provider = coordinator
  local netflix = C4:GetBoundProviderDevice(switcher, 3101)
  local connections = ShimConnections()
  for index = #connections, 1, -1 do
    if connections[index].consumer == switcher and connections[index].consumerBinding == 3101 then
      table.remove(connections, index)
    end
  end
  local rows = reviewRemoval(f.wizard).rows
  T.eq("while one App input is empty, the player waits for its replacement", { rows[1].state, rows[1].message }, {
    "blocked",
    "In Composer Connections, connect the app that replaces Netflix to App 1 on Light Apps, then choose Check removal.",
  })
  T.eq("and so does that mini-app", { rows[2].id, rows[2].state, rows[2].message }, {
    3600,
    "blocked",
    "In Composer Connections, connect the app that replaces this one to App 1 on Light Apps, then choose Check removal.",
  })
  C4:Bind(netflix, 3101, switcher, 3101, "RF_MINI_APP")
  devices[51] = nil
  local function states(found)
    local result = {}
    for _, item in ipairs(found) do
      result[#result + 1] = { item.id, item.state, item.name }
    end
    return result
  end
  T.eq("with the player deleted, each mini-app is listed by name and ready", states(reviewRemoval(f.wizard).rows), {
    { 51, "removed", "Light (old driver 51)" },
    { 3600, "ready", "Netflix" },
    { 3602, "ready", "YouTube TV" },
    { 3604, "ready", "Stremio" },
  })
  T.eq("so the migration stays open", f.wizard:availability().pending, true)
  devices[3600], devices[3602] = nil, nil
  T.eq("one mini-app left is still named", states(reviewRemoval(f.wizard).rows)[4], { 3604, "ready", "Stremio" })
  T.eq("and keeps the migration open", f.wizard:availability().pending, true)
  devices[3604] = nil
  local last = reviewRemoval(f.wizard)
  T.eq("once every old driver is gone, all read as removed", states(last.rows), {
    { 51, "removed", "Light (old driver 51)" },
    { 3600, "removed", "Netflix" },
    { 3602, "removed", "YouTube TV" },
    { 3604, "removed", "Stremio" },
  })
  T.eq("and the migration is done and cleared", {
    last.done,
    f.wizard:state().saved,
    require("lib.persist"):get("HA.SwitchUpgrade.v1", nil, true),
  }, { true, false, nil })

  T.section("A mini-app's replacement that cannot be added keeps the original in place")
  addAnswer = function(need)
    if need.file == "um_youtube_TV.c4z" then
      return reject({ driverLoad = need.file })
    end
  end
  row, f = run({ ["3203"] = true })
  T.eq("the record stops before the original moves, with nothing added after it", { row.state, f.calls }, {
    "attention",
    {
      "replacement",
      { "HA.Media.Apps.c4z", ROOM, "Light Apps" },
      { "um_netflix.c4z", ROOM, "Netflix" },
      { "um_youtube_TV.c4z", ROOM, "YouTube TV" },
    },
  })
  T.eq(
    "the message says to add the Universal Minidriver in Composer",
    row.message,
    "Control4 could not add a copy of um_youtube_TV.c4z to Room, so nothing changed and the old driver remains in"
      .. " place. Add Control4's YouTube TV Universal Minidriver to Room in Composer, then choose Retry driver setup."
  )
  T.truthy("the legacy mini-app is still there", devices[3602])
  addAnswer = nil
  project.addStaged, companions.afterAdd, C4.GetProxyDevicesById = saved.addStaged, saved.afterAdd, saved.proxies
  GetDeviceProperties = saved.properties
  for id in pairs(declaredBindings) do
    if id >= 3700 then
      declaredBindings[id] = nil
    end
  end
  ShimResetDynamicBindings()
  ShimResetDevices()
end

T.section("Legacy migration recovers once from a Home Assistant state read timeout")
for _, outcome in ipairs({ "recovered", "timed out again", "registry changed", "registry mismatch", "closed" }) do
  local scenario = fixture()
  scenario.settings = settings(62, 750)
  scenario.wizard.batch.records = { scenario.record }
  scenario.wizard.destination = function()
    return resolved(61)
  end
  local catalog = scenario.wizard.hub.catalog
  local verifyRegistry, registryReads = catalog.verifyEndpointRegistry, 0
  catalog.verifyEndpointRegistry = function(...)
    registryReads = registryReads + 1
    return verifyRegistry(...)
  end
  local connection = scenario.wizard.hub.connection
  local readState, stateReads = connection.readState, 0
  local firstRead = deferred.new()
  connection.readState = function(self, entity)
    stateReads = stateReads + 1
    if stateReads == 1 then
      return firstRead
    end
    if outcome == "timed out again" then
      local timeout = deferred.new()
      timeout:reject({ kind = "timeout" })
      return timeout
    end
    return readState(self, entity)
  end

  scenario.registryMismatch = outcome == "registry mismatch"
  scenario.wizard:run()
  T.eq("pending state read leaves the original connected", { scenario.link, #scenario.calls }, { gateway, 0 })
  scenario.registryMismatch = outcome == "registry changed"
  if outcome == "closed" then
    scenario.wizard:destroy()
  end
  firstRead:reject({ kind = "timeout" })

  local expectedReads = (outcome == "closed" or outcome == "registry mismatch") and 1 or 2
  T.eq("the same migration tries the read at most twice", stateReads, expectedReads)
  if outcome == "recovered" then
    T.eq("the original is released after fresh evidence", { scenario.record.phase, scenario.link, registryReads }, {
      "naming",
      0,
      3,
    })
  else
    T.eq("a failed or closed preflight does not change either driver", {
      scenario.link,
      scenario.replacement.provider,
      scenario.selected,
      registryReads,
    }, { gateway, 0, nil, expectedReads })
  end
  if outcome == "timed out again" then
    T.contains("a persistent timeout is reported", scenario.record.message, "took too long")
  end
end

T.section("A matching saved scene permits a verified staged cutover")
f = fixture()
f.settings = settings(62, 750)
f.wizard:applyAdditional(f.record, 61)
T.eq("cutover releases, configures and verifies in safe order", f.calls, {
  "read HA",
  "bind replacement",
  "release old",
  "select",
  "read feedback",
  "verify names",
})
T.eq("names remain a separate resumable phase", f.record.phase, "naming")
T.eq(
  "naming that does not finish leaves the installer a next step",
  f.record.message,
  "Check the old and new driver names in Composer, then finish naming again."
)
-- The fixture stubs naming; this runs the real one up to the replacement check.
local stubbedNames = f.wizard.finishRecordNames
f.wizard.finishRecordNames = nil
f.wizard.checkReplacement = function()
  return nil, nil, "Keep the new driver in Study, then choose Check removal."
end
f.wizard:finishNaming(f.record)
T.eq(
  "naming names the check that stopped it, with the step that retries it",
  f.record.message,
  "Keep the new driver in Study, then choose Finish naming drivers."
)
f.wizard.checkReplacement, f.wizard.finishRecordNames = nil, stubbedNames

T.section("A legacy Blind stages its reviewed settings under its own family before release")
local function legacyBlind()
  local scenario = fixture(
    "blinds",
    { entity = "cover.study", proxies = { { id = 52 } }, file = require("ha.legacy-identity").file("blind") }
  )
  scenario.original.settings = { ["Control method"] = "Tilt", ["Position control"] = "Open and close" }
  scenario.record.settings = scenario.original.settings
  scenario.settingsReceipt = deferred.new()
  return scenario
end
f = legacyBlind()
f.wizard:applyAdditional(f.record, 61)
T.eq("the blank replacement is bound and receives the settings first", f.calls, {
  "read HA",
  "bind replacement",
  "stage settings",
})
T.eq("the settings are staged for the Blinds family", f.stagedFamily, "blinds")
T.eq("the original stays connected while the settings save", f.link, gateway)
f.settingsReceipt:resolve(true)
T.eq("cutover follows without a Light capability check", f.calls, {
  "read HA",
  "bind replacement",
  "stage settings",
  "read HA",
  "release old",
  "select",
  "read feedback",
  "verify names",
})
T.eq("the Blind reaches naming", f.record.phase, "naming")
do
  local scenario = legacyBlind()
  local sources, inventory, lightingSnapshot = assess.sources, project.inventory, lighting.snapshot
  assess.sources = function()
    return { { id = 51, origin = "Legacy HA", file = scenario.original.file } }
  end
  project.inventory = function()
    return {}
  end
  lighting.snapshot = function()
    return {}
  end
  scenario.wizard.hub.catalog.exactLoadChoice = function()
    return { name = "Study blind" }
  end
  scenario.original.settingsOriginal = { ["Control Method"] = "Tilt", ["Blind Type"] = "Non-Positional" }
  local rows = scenario.wizard:list()
  T.eq("a legacy Blind with mapped settings is ready for review", rows[1].state, "ready")
  T.eq("the result asks for a test that fits a blind", { rows[1].noun, rows[1].verb, rows[1].test }, {
    "blind",
    "controls",
    "Open and close the blind, and try any stop, position or tilt controls it has.",
  })
  local preview = scenario.wizard:review({ 51 })
  T.eq("review shows the original and new settings", preview.rows[1].settings, {
    original = { ["Control Method"] = "Tilt", ["Blind Type"] = "Non-Positional" },
    replacement = { ["Control method"] = "Tilt", ["Position control"] = "Open and close" },
  })
  scenario.original.settings, scenario.original.settingsMapped = nil, false
  rows = scenario.wizard:list()
  T.eq("an unmapped saved setting blocks migration", rows[1].state, "blocked")
  T.contains("the row explains what to check", rows[1].message, "no verified equivalent")
  assess.sources, project.inventory, lighting.snapshot = sources, inventory, lightingSnapshot
end
f = legacyBlind()
f.wizard:applyAdditional(f.record, 61)
f.settingsReceipt:reject({ kind = "configuration_unconfirmed" })
T.eq("a rejected settings write keeps the original", { f.record.phase, f.link, f.selected }, { "review", gateway })

T.section("A legacy sensor without a proxy migrates through the same staged cutover")
f = fixture("sensor", { entity = "sensor.head_temp", proxies = {} })
f.wizard:applyAdditional(f.record, 61)
T.eq("the legacy gateway is released only after the replacement is bound", f.calls, {
  "read HA",
  "bind replacement",
  "release old",
  "select",
  "read feedback",
  "verify names",
})
T.eq("the sensor reaches naming with its original released", { f.record.phase, f.link }, { "naming", 0 })

T.section("A blocked original says what to change")
do
  local function message(original)
    f = fixture("sensor", { entity = original.entity, proxies = {} })
    f.wizard.hub.catalog.exactLoadChoice = function() end
    for key, value in pairs(original) do
      f.original[key] = value
    end
    return f.wizard:additionalRecord({ revision = "r" }, f.original).message
  end
  T.contains(
    "nothing selected asks for a device or removal",
    message({ entity = false, claims = {} }),
    "has no Home Assistant device selected"
  )
  T.contains(
    "two selections that disagree name both settings",
    message({ entity = false, claims = { "sensor.a", "sensor.b" }, selection_disagrees = true }),
    "Entity ID and Entity ID Selected"
  )
  T.contains(
    "a device of another kind asks for one of the right kind",
    message({ entity = false, claims = { "switch.pump" } }),
    "of the right kind"
  )
  T.contains(
    "settings that could not be read say so, not that the device is wrong",
    message({ entity = false }),
    "could not read which Home Assistant device"
  )
  T.contains(
    "a device Home Assistant does not offer is named by its label",
    message({ entity = "sensor.gone", selectedName = "Gone Sensor" }),
    'does not offer "Gone Sensor"'
  )
  local unnamed = message({ entity = "sensor.gone" })
  T.contains("without a label it is the original's selected device", unnamed, "the original's selected device")
  T.excludes("the entity ID stays out of the message", unnamed, "sensor.gone")
  T.contains(
    "a connection Quick Setup does not know is named as such",
    message({ entity = "sensor.head_temp", interfaces = false }),
    "does not recognize"
  )
  -- An oscillating fan's Oscillation output in use: the suite Fan has no such output.
  f = fixture("fan", {
    file = require("ha.legacy-identity").file("fan_3_speed"),
    entity = "fan.porch",
    proxies = { { id = 52, file = "fan.c4i" } },
  })
  f.wizard.hub.catalog.exactLoadChoice = function() end
  f.original.edges = { { owner = 51, binding = 10, direction = "output", device = 77, port = 1, class = "RELAY" } }
  T.contains(
    "a connection with nowhere to go on the new driver holds the original before it starts",
    f.wizard:additionalRecord({ revision = "r" }, f.original).message,
    "cannot move to the new driver"
  )
end

T.section("A legacy Binary Sensor, Lock and Climate migrate through the same staged cutover")
for _, case in ipairs({
  { "binary_sensor", "binarysensor", "binary_sensor.door", {} },
  { "lock", "lock", "lock.front_door", {} },
  { "climate", "climate", "climate.hall", { { id = 52 } } },
}) do
  local family, kind, entity, proxies = unpack(case)
  f = fixture(family, { file = require("ha.legacy-identity").file(kind), entity = entity, proxies = proxies })
  f.wizard:applyAdditional(f.record, 61)
  T.eq("the " .. family .. " reaches naming with its original released", { f.record.phase, f.link }, { "naming", 0 })
end
f = fixture("binary_sensor", { file = require("ha.legacy-identity").file("binarysensor"), proxies = {} })
f.original.edges = {
  { owner = 51, binding = 10, direction = "output", device = 77, port = 3, class = "CONTACT_SENSOR" },
}
f.wizard.hub.catalog.exactLoadChoice = function() end
T.eq(
  "review moves the Binary Sensor's contact to the suite output",
  f.wizard:additionalRecord({}, f.original).mappedConnections,
  { { from = 10, to = 1, device = 77, port = 3, class = "CONTACT_SENSOR" } }
)
f = fixture("climate", { file = require("ha.legacy-identity").file("climate"), proxies = { { id = 52 } } })
f.original.edges = {
  { owner = 51, binding = 500, direction = "input", device = 77, port = 1, class = "TEMPERATURE_VALUE" },
}
f.wizard.hub.catalog.exactLoadChoice = function() end
T.eq(
  "review moves a temperature sensor on the Climate's input to the suite's input",
  f.wizard:additionalRecord({}, f.original).mappedConnections,
  { { from = 500, to = 1, device = 77, port = 1, class = "TEMPERATURE_VALUE", input = true } }
)
f = fixture("climate", {
  file = require("ha.legacy-identity").file("climate"),
  proxies = { { id = 52, file = "thermostatV2.c4i" } },
})
f.original.edges = {
  { owner = 52, binding = 7000, direction = "output", device = 247, port = 12, class = "TEMPERATURE" },
  { owner = 52, binding = 7000, direction = "output", device = 247, port = 13, class = "TEMPERATURE_CONTROL" },
}
f.wizard.hub.catalog.exactLoadChoice = function() end
local function roomLink(port, class)
  return {
    from = 7000,
    to = 7000,
    device = 247,
    port = port,
    class = class,
    proxy = "thermostatV2.c4i",
    autobind = true,
    owner = 52,
  }
end
T.eq(
  "review moves the thermostat's room temperature links to the new thermostat",
  f.wizard:additionalRecord({}, f.original).mappedConnections,
  { roomLink(12, "TEMPERATURE"), roomLink(13, "TEMPERATURE_CONTROL") }
)
-- A temperature sensor 77 on a Climate input: who provides each consumer port,
-- and the consumer ports each driver declares with their class, which the
-- suite's GetDeviceBindings filters as on a controller.
local relays = require("ha.migration-relays")
local function sensorModel(fallbackUnbind, fallbackBind)
  local model = { providerOf = { ["51.500"] = { 77, 1 } }, calls = {} }
  local consumerPorts = {
    [51] = { [500] = "TEMPERATURE_VALUE" },
    [61] = { [ids.coordinatorInput("climate")] = ids.coordinatorClass, [1] = "TEMPERATURE_VALUE" },
  }
  local saved = { relays.provider, C4.Unbind, Bind }
  relays.provider = function(device, port)
    local p = model.providerOf[device .. "." .. port]
    return p and p[1] or 0, p and p[2] or 0
  end
  C4.Unbind = function(c4, device, port)
    if not (device == 51 and port == 500 or device == 61 and port == 1) then
      return fallbackUnbind(c4, device, port)
    end
    model.calls[#model.calls + 1] = "unbind " .. device .. "." .. port
    model.providerOf[device .. "." .. port] = nil
  end
  Bind = function(provider, providerPort, consumer, consumerPort, ...)
    if provider ~= 77 then
      return fallbackBind(provider, providerPort, consumer, consumerPort, ...)
    end
    model.calls[#model.calls + 1] = ("bind %d.%d -> %d.%d"):format(provider, providerPort, consumer, consumerPort)
    model.providerOf[consumer .. "." .. consumerPort] = { provider, providerPort }
  end
  local restoreBindings = fixtures.deviceBindings(function(device)
    if not consumerPorts[device] then
      return nil
    end
    local rows = {}
    for port, class in pairs(consumerPorts[device]) do
      local p = port ~= ids.coordinatorInput("climate") and model.providerOf[device .. "." .. port]
      rows[port] = {
        class = class,
        provider = false,
        isbound = p and true or false,
        boundprovider = p and { bound = { deviceid = p[1], bindingid = p[2] } } or nil,
      }
    end
    return rows
  end)
  function model.restore()
    relays.provider, C4.Unbind, Bind = unpack(saved)
    restoreBindings()
  end
  return model
end
do
  -- The sensor's edge moves from input 500 on the original 51 to input 1 on
  -- the replacement 61.
  local model = sensorModel(C4.Unbind, Bind)
  local plan = {
    source = { id = 51, family = "climate" },
    mappedConnections = {
      { from = 500, to = 1, device = 77, port = 1, class = "TEMPERATURE_VALUE", input = true },
    },
  }
  T.eq("the move succeeds", relays.move(plan, 61, false, function() end), {})
  T.eq("it disconnects the original input, then connects the sensor to the replacement", model.calls, {
    "unbind 51.500",
    "bind 77.1 -> 61.1",
  })
  T.truthy("the moved input verifies", relays.transferred(plan, 61))
  T.truthy("and could be put back", relays.canRestore(plan, 61, { edges = {} }))
  model.restore()
end
do
  -- The same ports, but the plan's connection class is one the replacement's
  -- input does not declare.
  local model = sensorModel(C4.Unbind, Bind)
  local plan = {
    source = { id = 51, family = "climate" },
    mappedConnections = {
      { from = 500, to = 1, device = 77, port = 1, class = "HUMIDITY_VALUE", input = true },
    },
  }
  T.eq(
    "a move whose connection class the replacement's port does not declare is refused",
    relays.move(plan, 61, false, function() end),
    { error = "A replacement connection port could not be verified." }
  )
  T.eq("and nothing is disconnected", model.calls, {})
  model.restore()
end

T.section("A legacy Climate with a sensor on Temperature In migrates it to the suite's input")
do
  f = fixture("climate", { file = require("ha.legacy-identity").file("climate"), proxies = { { id = 52 } } })
  f.original.edges = {
    { owner = 51, binding = 500, direction = "input", device = 77, port = 1, class = "TEMPERATURE_VALUE" },
  }
  f.record.mappedConnections = {
    { from = 500, to = 1, device = 77, port = 1, class = "TEMPERATURE_VALUE", input = true },
  }
  local model = sensorModel(C4.Unbind, Bind)
  f.wizard:applyAdditional(f.record, 61)
  T.eq(
    "the connection check passes and the Climate reaches naming with the sensor on the suite's input",
    { f.record.phase, model.providerOf["61.1"], model.providerOf["51.500"] },
    { "naming", { 77, 1 }, nil }
  )
  T.eq(
    "undo finds the original's input port and puts the sensor back",
    { relays.destinationIssue(f.record, 61, true), relays.move(f.record, 61, true, function() end) },
    { nil, {} }
  )
  T.eq("the sensor is on the original's input again", model.providerOf["51.500"], { 77, 1 })
  model.restore()
end

T.section("A legacy Event's programming moves to the replacement's event of the same name")
do
  local legacyNames, replacementEvents = assess.legacyEventNames, assess.replacementEvents
  local function legacyEvent(change)
    local scenario = fixture("event", { entity = "event.paddle", proxies = {} })
    local value = "KeyPressed1x, KeyReleased"
    scenario.original.settings = { ["Programming events"] = value }
    scenario.record.settings = scenario.original.settings
    scenario.original.programs =
      { readable = true, incoming = {}, attached = { { device = 51, event = 10, script = "press" } } }
    scenario.originalPrograms = scenario.original.programs
    assess.legacyEventNames = function(id)
      local names = change == "duplicate names" and { [10] = "KeyPressed1x", [11] = "KeyPressed1x" }
        or { [10] = "KeyPressed1x", [11] = "KeyReleased" }
      return id == 51 and names or nil
    end
    assess.replacementEvents = function(id)
      T.eq("the replacement is asked for its own events", id, 61)
      if change == "no reply" then
        return nil
      end
      return scenario.declared and { KeyPressed1x = 20, KeyReleased = 21 } or {}
    end
    local stage = scenario.wizard.hub.transfer.stageSettings
    scenario.wizard.hub.transfer.stageSettings = function(...)
      scenario.declared = change ~= "events not declared"
      return stage(...)
    end
    return scenario
  end
  local function stages()
    local count = 0
    for _, call in ipairs(f.calls) do
      count = count + (call == "stage settings" and 1 or 0)
    end
    return count
  end
  for _, change in ipairs({
    "none",
    "edited script",
    "wrong event",
    "left on original",
    "events not declared",
    "no reply",
  }) do
    f = legacyEvent(change)
    f.wizard:applyAdditional(f.record, 61)
    T.eq(change .. ": the replacement declares the original's events before review", f.calls, {
      "bind replacement",
      "stage settings",
    })
    T.eq(change .. ": the Event's own device list finds its entity", f.catalogFamily, "event")
    T.eq(change .. ": programming waits for the installer", { f.record.phase, f.link }, { "review", gateway })
    T.contains(change .. ": the review asks to move the listed actions", f.record.message, "move the listed actions")
    f.originalPrograms = change == "left on original" and f.original.programs or emptyPrograms
    f.programs = {
      readable = true,
      incoming = {},
      attached = {
        {
          device = 61,
          event = change == "wrong event" and 21 or 20,
          script = change == "edited script" and "changed" or "press",
        },
      },
    }
    f.wizard:applyAdditional(f.record, 61)
    T.eq(
      change .. ": only the unchanged script on the same-named event releases the original",
      f.link,
      change == "none" and 0 or gateway
    )
    T.eq(
      change .. ": the events are declared once; only the cutover stages the settings again",
      stages(),
      change == "none" and 2 or 1
    )
  end

  -- Two of the original's events published the same name.
  f = legacyEvent("duplicate names")
  f.original.programs.attached[2] = { device = 51, event = 11, script = "hold" }
  f.wizard:applyAdditional(f.record, 61)
  T.eq("two events that would share one equivalent keep the original", { f.record.phase, f.link }, {
    "recovery",
    gateway,
  })

  -- The replacement refuses the event names.
  f = legacyEvent("none")
  f.settingsReceipt = deferred.new()
  f.wizard:applyAdditional(f.record, 61)
  f.settingsReceipt:reject({ kind = "configuration_unconfirmed", rejected = { contract.programmingEvents } })
  T.eq(
    "a refused declaration keeps the original for another try",
    { f.record.phase, f.link, f.record.eventsDeclared },
    {
      "review",
      gateway,
    }
  )
  T.contains("the installer is told what failed", f.record.message, "did not keep the original’s event names")
  assess.legacyEventNames, assess.replacementEvents = legacyNames, replacementEvents
end

T.section("A legacy Humidifier moves its unavailable event, and thermostat events stay with the original")
f = fixture("humidifier", { entity = "humidifier.hygrostat", proxies = { { id = 52 } } })
f.original.programs = { readable = true, incoming = {}, attached = { { device = 51, event = 1, script = "lost" } } }
f.programs = { readable = true, incoming = {}, attached = { { device = 61, event = 1000, script = "lost" } } }
f.wizard:applyAdditional(f.record, 61)
T.eq("the moved unavailable event passes", { f.record.phase, f.link }, { "naming", 0 })
f = fixture("humidifier", { entity = "humidifier.hygrostat", proxies = { { id = 52 } } })
f.original.programs = { readable = true, incoming = {}, attached = { { device = 52, event = 5, script = "temp" } } }
f.wizard:applyAdditional(f.record, 61)
T.eq("a thermostat event has no verified equivalent", { f.record.phase, f.link, #f.calls }, { "recovery", gateway, 0 })

T.section("A legacy Blind's proxy event moves to the same event on the replacement's proxy")
for _, change in ipairs({ "none", "edited script", "moved to the driver" }) do
  f = fixture("blinds", {
    entity = "cover.study",
    proxies = { { id = 52 } },
    file = require("ha.legacy-identity").file("blind"),
  })
  f.original.programs = { readable = true, incoming = {}, attached = { { device = 52, event = 5, script = "opened" } } }
  f.programs = {
    readable = true,
    incoming = {},
    attached = {
      {
        device = change == "moved to the driver" and 61 or 62,
        event = 5,
        script = change == "edited script" and "changed" or "opened",
      },
    },
  }
  f.wizard:applyAdditional(f.record, 61)
  T.eq(
    change .. ": only the unchanged script on the replacement's proxy releases the original",
    f.link,
    change == "none" and 0 or gateway
  )
end

T.section("Immediate naming reuses read-only cutover checks")
do
  local scenario = fixture()
  scenario.settings, scenario.sceneReads = settings(62, 750), {}
  local checkedOwners, names = 0, { [52] = scenario.original.name, [62] = scenario.replacement.name }
  local previousRename, previousDisplay, readOriginal = RenameDevice, C4.GetDeviceDisplayName, assess.assess
  assess.assess = function(...)
    local current = readOriginal(...)
    current.name = names[52]
    return current
  end
  RenameDevice = function(id, name)
    names[id] = name
  end
  function C4:GetDeviceDisplayName(id)
    return names[id]
  end
  scenario.wizard.checkOwnership = function()
    checkedOwners = checkedOwners + 1
    return true
  end
  scenario.wizard.batch.records = { scenario.record }
  scenario.wizard.finishRecordNames = nil
  scenario.wizard:applyAdditional(scenario.record, 61)
  T.eq("cutover and naming succeed with one full scene check", {
    scenario.record.phase,
    scenario.sceneReads,
    checkedOwners,
  }, { "upgraded", { "affected", "all", "affected" }, 2 })

  scenario.record.phase = "naming"
  scenario.settings = settings(62, 500)
  T.falsy("a separate naming retry rejects a newly changed scene", scenario.wizard:finishRecordNames(scenario.record))
  T.eq("the retry reads the affected scene again", scenario.sceneReads[4], "affected")
  RenameDevice, C4.GetDeviceDisplayName, assess.assess = previousRename, previousDisplay, readOriginal
end

T.section("A player whose apps move to HA Media Apps gives the Media Player only the name rooms show")
do
  local scenario = fixture("media_player", {
    file = require("ha.legacy-identity").file("media_player_appletv"),
    entity = "media_player.bedroom",
    proxies = {
      { id = 52, file = "media_player.c4i", name = "Bedroom Apple TV" },
      { id = 53, file = "media_service.c4i", name = "Apps" },
      { id = 54, file = "avswitch.c4i", name = "Virtual Switcher" },
    },
  })
  scenario.original.name = "Bedroom Apple TV"
  local names = { [52] = "Bedroom Apple TV", [53] = "Apps", [54] = "Virtual Switcher", [62] = "New Driver" }
  local previousRename, previousDisplay, readOriginal = RenameDevice, C4.GetDeviceDisplayName, assess.assess
  assess.assess = function(...)
    local current = readOriginal(...)
    current.name = names[52]
    return current
  end
  RenameDevice = function(id, name)
    names[id] = name
  end
  function C4:GetDeviceDisplayName(id)
    return names[id]
  end
  scenario.wizard.checkOwnership = function()
    return true
  end
  -- HA Media Apps is connected to the Media Player's outputs.
  local companion = require("ha.migration-companion")
  local connected, find, refresh = companion.connected, companion.find, companion.refresh
  companion.connected = function(proxy)
    return proxy == 62
  end
  companion.find, companion.refresh = function() end, function() end
  scenario.link = 0
  scenario.replacement.provider = coordinator
  scenario.selected = true
  scenario.wizard.batch.records = { scenario.record }
  scenario.wizard.finishRecordNames = nil
  scenario.record.phase, scenario.record.retiredName = "naming", "Bedroom Apple TV (old driver 51)"
  T.truthy("naming finishes", scenario.wizard:finishRecordNames(scenario.record))
  T.eq("the Media Player takes the player's name and nothing else is renamed", {
    scenario.record.phase,
    names[62],
    names[52],
    names[53],
    names[54],
  }, { "upgraded", "Bedroom Apple TV", "Bedroom Apple TV (old driver 51)", "Apps", "Virtual Switcher" })
  T.eq("a launcher without mini-apps records none to retire", scenario.record.retiredApps, {})
  RenameDevice, C4.GetDeviceDisplayName, assess.assess = previousRename, previousDisplay, readOriginal
  companion.connected, companion.find, companion.refresh = connected, find, refresh
end

T.section("Explicit Light settings are staged and confirmed before releasing the original")
local function colorLight()
  local scenario = fixture()
  scenario.original.entity = "light.lamp"
  -- As the light profile's settings reach the assessment.
  local reviewed = { kind = "Color and white temperature", format = "HS", range = "2700-5500" }
  scenario.record.settings = codec.object(reviewed)
  scenario.original.settings, scenario.original.settingsMapped = scenario.record.settings, true
  scenario.original.settingsOriginal = reviewed
  scenario.settings = settings(62, 750)
  scenario.settingsReceipt = deferred.new()
  scenario.feedback = function()
    return codec.object({
      entity_id = "light.lamp",
      state = "on",
      attributes = codec.object({
        brightness = 120,
        supported_color_modes = codec.array({ "rgb", "color_temp" }),
        min_color_temp_kelvin = 2000,
        max_color_temp_kelvin = 6500,
      }),
    })
  end
  return scenario
end

do
  local scenario = colorLight()
  local sources, inventory, lightingSnapshot = assess.sources, project.inventory, lighting.snapshot
  assess.sources = function()
    return { { id = 51, origin = "Legacy HA", file = scenario.original.file } }
  end
  project.inventory = function()
    return {}
  end
  lighting.snapshot = function()
    return {}
  end
  scenario.wizard.hub.catalog.exactLoadChoice = function()
    return { name = "Lamp" }
  end
  local rows = scenario.wizard:list()
  T.eq("an explicit supported light can be selected for review", rows[1].state, "ready")
  local preview = scenario.wizard:review({ 51 })
  T.eq("review displays the original and proposed overrides", preview.rows[1].settings, {
    original = { kind = "Color and white temperature", format = "HS", range = "2700-5500" },
    replacement = { kind = "Color and white temperature", format = "HS", range = "2700-5500" },
  })
  scenario.original.settings, scenario.original.settingsMapped = nil, false
  rows = scenario.wizard:list()
  T.eq("an unqualified legacy capability setting is visibly blocked", rows[1].state, "blocked")
  T.contains("the row identifies the unsupported settings", rows[1].message, "no verified equivalent")
  assess.sources, project.inventory, lighting.snapshot = sources, inventory, lightingSnapshot
end

f = colorLight()
f.wizard:applyAdditional(f.record, 61)
T.eq(
  "only a blank binding and settings write precede readback",
  f.calls,
  { "read HA", "bind replacement", "stage settings" }
)
T.eq("the old driver remains authoritative while settings are saving", f.link, gateway)
f.settingsReceipt:resolve(true)
T.eq("cutover uses fresh HA state and confirms replacement feedback before naming", f.calls, {
  "read HA",
  "bind replacement",
  "stage settings",
  "read HA",
  "release old",
  "select",
  "read feedback",
  "verify names",
})
T.eq("the replacement is ready to name after verified cutover", f.record.phase, "naming")

f = colorLight()
f.wizard:applyAdditional(f.record, 61)
f.settingsReceipt:reject({ kind = "configuration_unconfirmed" })
T.eq(
  "a rejected write retains the original and keeps the replacement unselected",
  { f.record.phase, f.link, f.selected },
  {
    "review",
    gateway,
  }
)
T.contains(
  "a rejection that names no setting asks to check the new driver",
  f.record.message,
  "did not confirm the original’s settings"
)

f = colorLight()
f.wizard:applyAdditional(f.record, 61)
local colorFeedback = f.feedback
f.feedback = function()
  local state = colorFeedback()
  state.attributes.supported_color_modes = codec.array({ "brightness" })
  return state
end
f.settingsReceipt:resolve(true)
T.eq("changed capability feedback prevents cutover", { f.record.phase, f.link, f.selected }, { "review", gateway })
T.contains("the review identifies the feedback problem", f.record.message, "supports the settings you reviewed")

f = colorLight()
f.wizard.batch.records = { f.record }
f.wizard:run()
f.registryMismatch = true
f.settingsReceipt:resolve(true)
T.eq("new registry results prevent release even while cached preview matches", { f.link, f.selected }, { gateway })

f = colorLight()
f.wizard.batch.records = { f.record }
f.afterSelection = function()
  f.registryMismatch = true
end
f.wizard:run()
f.settingsReceipt:resolve(true)
T.eq(
  "a registry mismatch after selection restores the original connection",
  { f.record.phase, f.link },
  { "recovery", gateway }
)
T.eq("the replacement cannot be renamed after registry drift", f.calls[#f.calls], "release replacement")

T.section("Incoming native power actions must reach the exact replacement event")
local function incoming(command, event, position)
  return {
    readable = true,
    attached = {},
    incoming = {
      {
        device = 17,
        event = event,
        actionCount = 1,
        commands = { [command] = 1 },
        positions = { [tostring(position or 1)] = command },
      },
    },
  }
end
f = fixture()
f.settings = settings(62, 750)
f.original.programs = incoming("TurnOff", 2)
f.originalPrograms = f.original.programs
f.programs = incoming("Turn Off", 2)
f.wizard:applyAdditional(f.record, 61)
T.eq("duplicate action on the old driver blocks cutover", f.link, gateway)
f.originalPrograms, f.programs = emptyPrograms, incoming("Turn Off", 3)
f.wizard:applyAdditional(f.record, 61)
T.eq("an otherwise matching command on another event blocks cutover", f.link, gateway)
f.programs = incoming("Turn Off", 2, 2)
f.wizard:applyAdditional(f.record, 61)
T.eq("moving a command to another position changes the reviewed script", f.link, gateway)
f.programs = incoming("Turn Off", 2)
f.wizard:applyAdditional(f.record, 61)
T.eq("the exact moved native action passes readback", f.record.phase, "naming")

f = fixture("switch")
f.original.programs = incoming("Toggle", 2)
f.originalPrograms = emptyPrograms
f.programs = incoming("Toggle", 2)
f.wizard:applyAdditional(f.record, 61)
T.eq("the mapped native Toggle passes Switch recheck", f.record.phase, "naming")

T.section("A BP Switch 106 moves like any legacy driver")
local function bpSwitch()
  local bp = fixture("switch", {
    file = "HA.Switch.c4z",
    version = "106",
    gateway = coordinator,
    proxies = {},
    entity = "switch.hall",
  })
  bp.original.model = "HA Switch"
  return bp
end
f = bpSwitch()
f.wizard:applyAdditional(f.record, 61)
T.eq("its Home Assistant link (999) is released, not moved, and the new driver takes over", {
  f.releasedInput,
  f.link,
  f.selected,
  f.record.phase,
}, { 999, 0, true, "naming" })
for _, command in ipairs({ { "TurnOn", "Turn On" }, { "TurnOff", "Turn Off" } }) do
  f = bpSwitch()
  f.original.programs = incoming(command[1], 2)
  f.originalPrograms = emptyPrograms
  f.programs = incoming(command[2], 2)
  f.wizard:applyAdditional(f.record, 61)
  T.eq("a moved " .. command[2] .. " action is verified", f.record.phase, "naming")
end
f = bpSwitch()
f.original.programs = incoming("TurnOn", 2)
f.originalPrograms = emptyPrograms
f.programs = incoming("Turn Off", 2)
f.wizard:applyAdditional(f.record, 61)
T.eq("an action that changed command holds the original", f.link, coordinator)
f = bpSwitch()
f.duplicate = true
f.wizard:applyAdditional(f.record, 61)
T.eq("a Switch that already uses its entity holds the original", { f.link, f.selected }, { coordinator })
f = bpSwitch()
f.link, f.replacement.provider = 0, coordinator
T.truthy("rollback can restore the original", f.wizard:restoreControl(f.record))
T.eq("rollback rebinds 999 to the Coordinator's port 1", f.restoredBinding, { coordinator, 1, 51, 999 })

T.section("Unverifiable staged programming has a recovery path")
f = fixture()
f.original.programs = { readable = true, attached = { { device = 51, event = 2 } }, incoming = {} }
f.wizard:applyAdditional(f.record, 61)
T.eq("a saved owned event cannot cause cutover", { f.record.phase, f.link, #f.calls }, { "recovery", gateway, 0 })
T.contains("the saved plan explains how to recover", f.record.message, "Restore the project backup")

T.section("An unverifiable stage after a suite update gives a useful check")
f = fixture()
f.record.phase = "review"
f.wizard.batch.records, f.wizard.batch.token = { f.record }, "staged-before-update"
installed.upgradeRevision = function()
  return revision + 1
end
f.selected = true
local unverified = f.wizard:resume(f.wizard.batch.token)
T.eq("a newer release leaves the original connected", { f.record.phase, f.link, #f.calls }, { "review", gateway, 0 })
T.contains("the installer is directed to check the two drivers", unverified.error, "Check the original and replacement")

T.section("Continuing while the suite drivers are on different versions says so")
f = fixture()
f.record.phase = "review"
f.wizard.batch.records, f.wizard.batch.token = { f.record }, "staged-before-update"
installed.upgradeRevision = function() end
local mixed = f.wizard:resume(f.wizard.batch.token)
T.eq("the original stays connected", { f.record.phase, f.link, #f.calls }, { "review", gateway, 0 })
T.contains("the installer is told the versions differ", mixed.error, "all on the same version")

T.section("A verified blank legacy stage survives a suite update")
f = fixture()
f.original.bindingsVerified = true
f.settings = settings(62, 750)
f.record.phase = "review"
f.wizard.batch.records, f.wizard.batch.token = { f.record }, "staged-before-update"
installed.upgradeRevision = function()
  return revision + 1
end
f.wizard:resume(f.wizard.batch.token)
T.eq("one Continue carries the approved stage forward and applies it", {
  f.wizard.batch.revision,
  f.record.phase,
  f.link,
}, { revision + 1, "naming", 0 })

T.section("The page asks for one old driver's removal check and reports what its removals answered")
do
  local uiPage = require("lib.ui.page")
  local sendPage = uiPage.send
  local owner = { online = false, catalogFor = function() end }
  local asked, reviewed = {}, {}
  owner.switchUpgrade = {
    prepareRemoval = function(_, id, scope)
      asked = { id, scope }
      return { id = id, ready = true, state = "ready" }
    end,
    reviewRemoval = function(_, tested, referencesReviewed, _, scope)
      reviewed = { tested, referencesReviewed, scope }
      return { rows = {} }
    end,
  }
  require("ha.switch-upgrade-page").install(function()
    return owner
  end)
  local reply
  uiPage.send = function(_, data)
    reply = data
  end
  local function request(params)
    UIR.HA_SWITCH_UPGRADE({ DATA = C4:Base64Encode(JSON:encode(params)) })
    return reply
  end
  local answer = request({ request = "r1", action = "prepare_removal", id = 51, scope = "batch-scope" })
  T.eq("the check names the driver and the batch", asked, { 51, "batch-scope" })
  T.eq("the reply carries the check's answer", { answer.id, answer.ready }, { 51, true })
  local lines = {}
  local trace = require("lib.logging").trace
  require("lib.logging").trace = function(_, format, ...)
    lines[#lines + 1] = format:format(...)
  end
  request({
    request = "r2",
    action = "review_removal",
    tested = true,
    referencesReviewed = true,
    scope = "batch-scope",
    removalResults = { { id = 51, outcome = "Deleted" }, { id = 91, outcome = "HTTP 403" } },
  })
  require("lib.logging").trace = trace
  T.eq("the closing review is the usual one", reviewed, { true, true, "batch-scope" })
  local logged = table.concat(lines, "\n")
  T.contains("the log has each removal's outcome", logged, "Old driver 51 removal: Deleted")
  T.contains("including a refused one", logged, "Old driver 91 removal: HTTP 403")
  uiPage.send = sendPage
end

T.section("Quick Setup retries the migration list from fresh readiness checks")
do
  local uiPage = require("lib.ui.page")
  local sendPage, inventory = uiPage.send, project.inventory
  local updateRevision = installed.upgradeRevision
  f = fixture()
  local wizard, owner = f.wizard, f.wizard.hub
  owner.switchUpgrade = wizard
  require("ha.switch-upgrade-page").install(function()
    return owner
  end)
  local reply, version, checks, catalogReads, projectReads, lists
  checks, catalogReads, projectReads, lists = 0, 0, 0, 0
  uiPage.send = function(_, data)
    reply = data
  end
  installed.upgradeRevision = function()
    checks = checks + 1
    return version
  end
  owner.catalog.refresh = function(_, force)
    T.truthy("manual Refresh requests a fresh Home Assistant catalog", force)
    catalogReads = catalogReads + 1
    return resolved(true)
  end
  project.inventory = function()
    projectReads = projectReads + 1
    return {}
  end
  owner.installation = {
    prepare = function()
      return resolved({})
    end,
  }
  wizard.list = function(_, _, actual)
    lists = lists + 1
    T.eq("scan uses the rechecked running revision", actual, revision)
    return { { state = "ready" } }
  end
  local function scan()
    UIR.HA_SWITCH_UPGRADE({
      DATA = C4:Base64Encode(JSON:encode({
        request = "readiness",
        action = "scan",
        refresh = true,
      })),
    })
    return reply
  end
  owner.online = false
  T.eq("an offline scan reports a connection wait with no inventory reads", {
    scan().waiting,
    checks,
    catalogReads,
    projectReads,
    lists,
  }, { "home_assistant", 0, 0, 0, 0 })
  owner.online = true
  T.eq("an online scan can report a version wait without reading the catalog", {
    scan().waiting,
    checks,
    catalogReads,
    projectReads,
    lists,
  }, { "driver_versions", 1, 0, 0, 0 })
  version = revision
  T.eq("a fresh scan opens the migration list in the same page", {
    scan().rows[1].state,
    checks,
    catalogReads,
    projectReads,
    lists,
  }, { "ready", 3, 1, 1, 1 })
  uiPage.send, project.inventory, installed.upgradeRevision = sendPage, inventory, updateRevision
end

T.section("A cutover releases the old gateway only after the batch is saved at cutover")
do
  local key, persist = "HA.SwitchUpgrade.v1", require("lib.persist")
  f = fixture("switch")
  f.wizard.batch.records, f.wizard.batch.token = { f.record }, "gateway-checkpoint"
  f.wizard.save = nil
  ShimPersistLater(false)
  local unbind, savedPhase = C4.Unbind, nil
  function C4:Unbind(id, binding)
    if id == f.original.id then
      savedPhase = codec.storedObject(C4:PersistGetValue(key, true)).records[1].phase
    end
    return unbind(self, id, binding)
  end
  f.wizard:run()
  C4.Unbind = unbind
  T.eq(
    "the saved batch is at cutover when the old gateway is released",
    { savedPhase, f.link, f.selected, f.record.phase },
    { "cutover", 0, true, "naming" }
  )
  persist:delete(key)
  ShimPersistLater(true)
end

T.section("A staged scene move on an updated release")
do
  local GetProjectItems, SendUIRequest, SetTimer = C4.GetProjectItems, C4.SendUIRequest, C4.SetTimer
  local persist = require("lib.persist")
  local page = require("lib.ui.page")
  local pending = {}
  local members = { [0] = { [52] = true }, [1] = { [52] = true, [62] = true } }
  local offScene, stagedLevel, stagedRate, stagedColorRate, siblingCoordinates
  f = fixture()
  f.original.bindingsVerified = true
  f.record.sceneAttempted = revision
  f.record.phase = "prepared"
  local function sceneXml(id)
    local loads = {}
    for device in pairs(members[id]) do
      local level = id == offScene and (device == 62 and stagedLevel or 0) or 100
      local rate = id == offScene and device == 62 and stagedRate or 750
      local colorRate = id == offScene and device == 62 and stagedColorRate or 1000
      local x = device == 62 and "0.34" or device == 63 and siblingCoordinates and "0.31" or "0"
      local y = device == 62 and "0.37" or device == 63 and siblingCoordinates and "0.32" or "0"
      loads[#loads + 1] = (
        "<AdvSceneMember><device_id>%d</device_id><track_color_tracking>0</track_color_tracking>"
        .. "<track_color_x>%s</track_color_x><track_color_y>%s</track_color_y><all_elements><element>"
        .. "<level>%d</level><levelPresetID>%d</levelPresetID><levelRate>%d</levelRate>"
        .. "<colorRate>%d</colorRate><colorEnabled>False</colorEnabled>"
        .. "</element></all_elements></AdvSceneMember>"
      ):format(device, x, y, level, level == 0 and 0 or 1, rate, colorRate)
    end
    return ("<AdvScene><scene_id>%d</scene_id><name>Scene %d</name><all_members>%s</all_members>" .. "</AdvScene>"):format(
      id,
      id,
      table.concat(loads)
    )
  end
  local function snapshot()
    return "<systemitems><item><id>30</id><c4i>control4_agent_adv_lighting.c4i</c4i><state>"
      .. XMLEncode("<State><all_scenes>" .. sceneXml(0) .. sceneXml(1) .. "</all_scenes></State>")
      .. "</state></item></systemitems>"
  end
  local function lightingState()
    local scenes, saved = lighting.scenes(snapshot(), { [52] = true, [62] = true })
    return { version = 2, scenes = scenes, groups = {}, members = { scenes = saved, groups = {} } }
  end
  members[1][62] = nil
  f.original.lighting = lighting.checkpoint(lightingState())
  members[1][62] = true
  f.wizard.save = nil
  f.wizard.notify = function() end
  f.wizard.batch.records, f.wizard.batch.token = { f.record }, "scene-recovery"
  lighting.read = lightingState
  function C4:GetProjectItems()
    return snapshot()
  end
  function C4:SetTimer(_, callback)
    local timer = { Cancel = function() end }
    pending[#pending + 1] = function()
      callback(timer)
    end
    return timer
  end
  local sceneUnavailable
  function C4:SendUIRequest(_, command, params)
    if command == "GET_SCENE" then
      return not sceneUnavailable and sceneXml(params.SCENE_ID) or ""
    end
    local scene = members[params.SCENE_ID]
    if command == "ADD_MEMBERS" then
      scene[62] = true
    elseif params.SCENE_ID == 0 or params.MEMBER_ID == 62 then
      scene[params.MEMBER_ID] = nil
    end
    return ""
  end
  installed.upgradeRevision = function()
    return revision + 1
  end
  -- The saved stage was checked on the updated release.
  f.wizard.batch.revision = revision + 1
  f.wizard:save()

  T.section("An interrupted scene transfer requires backup recovery")
  local moveScene, reopened = C4.SendUIRequest, nil
  function C4:SendUIRequest(id, command, params)
    if command == "DELETE_MEMBER" and params.MEMBER_ID == 52 and not reopened then
      fixtures.coldStoredObject("HA.SwitchUpgrade.v1")
      reopened = Upgrade.new(f.wizard.hub, function() end)
      T.eq("a restart at the first original removal shows recovery", reopened:state().rows[1].state, "recovery")
      T.contains(
        "Continue cannot repeat an interrupted move",
        reopened:resume("scene-recovery").error,
        "Restore the project backup"
      )
    end
    return moveScene(self, id, command, params)
  end
  f.wizard:resume("scene-recovery")
  while #pending > 0 do
    table.remove(pending, 1)()
  end
  C4.SendUIRequest = moveScene
  T.truthy("the move reached the removal of an original member", reopened)
  T.eq("the rejected removal keeps the working replacement connected and in both scenes", {
    f.wizard.batch.records[1].phase,
    f.link,
    members[0][62],
    members[1][62],
  }, { "recovery", 0, true, true })
  T.eq("the current release does not offer a recheck of the partial move", f.wizard:state().rows[1].state, "recovery")
  installed.upgradeRevision = function()
    return revision + 2
  end
  T.contains(
    "a newer release still refuses to resume a partial move",
    f.wizard:resume("scene-recovery").error,
    "Restore the project backup"
  )
  T.eq("the failed recheck preserves scene membership and replacement control", {
    members[0][52],
    members[0][62],
    members[1][52],
    members[1][62],
    f.link,
  }, { nil, true, true, true, 0 })
  persist:delete("HA.SwitchUpgrade.v1")

  T.section("Quick Setup resumes an interrupted two-scene migration after an update")
  local sendPage = page.send
  local log = require("lib.logging")
  local savedPrint, rename, displayName = print, RenameDevice, C4.GetDeviceDisplayName
  local modes = { "absent", "reusable", "changed", "lost_feedback", "lost_feedback_staged", "moved_recovery" }
  for _, stagedOff in ipairs(modes) do
    siblingCoordinates = nil
    local movedRecovery = stagedOff == "moved_recovery"
    local existingAddition = stagedOff == "lost_feedback_staged"
    -- The replacement loses feedback as the batch is saved for original removal.
    local feedbackLost = stagedOff == "lost_feedback" or existingAddition
    local missingStage = stagedOff == "absent" or feedbackLost and not existingAddition
    local receipts, operations, removing = {}, {}, false
    members = { [0] = { [52] = true, [63] = true }, [1] = { [52] = true, [63] = true } }
    offScene, stagedLevel, stagedRate, stagedColorRate = 1, 100, stagedOff == "changed" and 500 or 750, 1000
    f = fixture()
    f.original.bindingsVerified = true
    f.original.lighting = lighting.checkpoint(lightingState())
    members[1][62] = not missingStage or nil
    if movedRecovery then
      members[0][52], members[0][62], members[1][52] = nil, true, nil
      stagedLevel, stagedColorRate = 0, 750
      siblingCoordinates = true
    end
    local staleSnapshot = snapshot()
    function C4:GetProjectItems()
      return staleSnapshot
    end
    f.record.phase, f.record.lightingReview, f.record.sceneAttempted = "review", true, revision
    if movedRecovery then
      f.record.phase, f.record.lightingReview = "recovery", nil
      f.record.recovery = "restored_control"
      f.record.message =
        "The original Home Assistant connection was restored. Restore the project backup to undo any reference changes."
    end
    f.wizard.batch.records, f.wizard.batch.token = { f.record }, "resume-scenes"
    f.wizard.save = nil
    f.wizard.notify = function() end
    f.wizard.hub.catalog.refresh = function(_, force)
      T.eq("continuing refreshes Home Assistant evidence", force, true)
      return resolved(true)
    end
    -- Moved scenes are checked again on the same release; every other mode
    -- continues a saved stage on an updated one.
    installed.upgradeRevision = function()
      return movedRecovery and revision or revision + 1
    end
    lighting.read = readLighting
    function C4:SendUIRequest(_, command, params)
      if command == "GET_SCENE" then
        -- Native scene readback includes inactive color fields absent from the saved project XML.
        return (
          sceneXml(params.SCENE_ID):gsub(
            "</element>",
            "<colorHue>110</colorHue><colorSaturation>35</colorSaturation>"
              .. "<colorTemperature>3200</colorTemperature></element>"
          )
        )
      end
      local scene = members[params.SCENE_ID]
      operations[#operations + 1] = { command, params.SCENE_ID }
      if command == "ADD_MEMBERS" then
        T.falsy("only the scene without a replacement gets an addition", scene[62])
        scene[62] = true
      elseif command == "EDIT_ELEMENT" then
        T.eq("Off is written to the staged member with its saved brightness fade", {
          params.MEMBER_ID,
          tonumber(params.level),
          tonumber(params.level_rate),
          f.link,
        }, { 62, 0, 750, 0 })
        -- A native read can lag the command. Director generates the Off preset
        -- and can copy the active brightness fade into the disabled color fade.
        pending[#pending + 1] = function()
          stagedLevel, stagedColorRate = 0, 750
        end
      elseif command == "DELETE_MEMBER" then
        if feedbackLost then
          T.eq("lost feedback can remove only a staged replacement", params.MEMBER_ID, 62)
          scene[params.MEMBER_ID] = nil
          return ""
        end
        T.eq(
          "both scenes must be staged and Off verified before an original is removed",
          { members[0][62], members[1][62], stagedLevel, f.link, f.selected },
          { true, true, 0, 0, true }
        )
        if not removing then
          removing = true
          -- A write reads back once it lands; a restart lands every write.
          ShimPersistLand()
          local saved = codec.storedObject(PersistGetValue("HA.SwitchUpgrade.v1", true))
          T.eq(
            "the journal keeps the approved stage at scene_transfer before the first delete",
            { saved.records[1].movingScenes, saved.records[1].phase },
            { true, "scene_transfer" }
          )
          fixtures.coldStoredObject("HA.SwitchUpgrade.v1")
          T.eq(
            "a restart at the first original removal shows recovery",
            Upgrade.new(f.wizard.hub, function() end):state().rows[1].state,
            "recovery"
          )
        end
        scene[params.MEMBER_ID] = nil
      end
      return ""
    end
    local owner, savedWizard = f.wizard.hub, f.wizard
    savedWizard:save()
    fixtures.coldStoredObject("HA.SwitchUpgrade.v1")
    require("ha.switch-upgrade-page").install(function()
      return owner
    end)
    page.send = function(command, result)
      receipts[command] = result
    end
    local function request(action)
      UIR.HA_SWITCH_UPGRADE({
        DATA = C4:Base64Encode(JSON:encode({ request = action, action = action, token = "resume-scenes" })),
      })
      return receipts.HA_SWITCH_UPGRADE_REPLY
    end
    local GetDeviceID = C4.GetDeviceID
    function C4:GetDeviceID()
      return coordinator
    end
    local initial = request("status")
    C4.GetDeviceID = GetDeviceID
    f.wizard = owner.switchUpgrade
    T.eq("the opened driver reloads the approved batch at its saved revision", {
      f.wizard.batch.token,
      f.wizard.batch.revision,
    }, { "resume-scenes", revision })
    for _, method in ipairs({ "checkOwnership", "bindReplacement", "waitReady", "finishRecordNames" }) do
      f.wizard[method] = savedWizard[method]
    end
    function f.wizard:checkpointSceneRemoval(record)
      if feedbackLost then
        f.ready = false
      end
      return Upgrade.checkpointSceneRemoval(self, record)
    end
    local lines = {}
    if stagedOff == "absent" then
      f.wizard.waitReady, f.wizard.finishRecordNames = nil, nil
      local readOriginal, originalName = assess.assess, f.original.name
      assess.assess = function(...)
        local live = readOriginal(...)
        live.name = originalName
        return live
      end
      RenameDevice = function(id, name)
        if id == 52 then
          originalName = name
        else
          f.replacement.name = name
        end
      end
      function C4:GetDeviceDisplayName(id)
        return id == 52 and originalName or f.replacement.name
      end
      print = function(line, ...)
        if type(line) == "string" and line:find("[TRACE]", 1, true) then
          lines[#lines + 1] = line
        else
          savedPrint(line, ...)
        end
      end
      log:setLogMode("Print")
      log:setLogLevel("5 - Trace")
    end
    if movedRecovery then
      T.eq(
        "the updated release offers to verify the previously failed migration",
        initial.rows[1].state,
        "release_recheck"
      )
    else
      T.contains(
        "the saved newer build directs the installer to Continue",
        initial.rows[1].message,
        "Continue migration"
      )
    end
    T.falsy(
      "Quick Setup hides the earlier manual instructions while a new check is available",
      initial.rows[1].lightingReview
    )
    ShimPersistLand()
    local saved = codec.storedObject(PersistGetValue("HA.SwitchUpgrade.v1", true))
    T.eq("opening Quick Setup leaves the saved review, scenes, and control unchanged", {
      saved.records[1].lightingReview,
      #operations,
      #f.calls,
    }, { not movedRecovery and true or nil, 0, 0 })
    if movedRecovery then
      stagedRate = 500
      T.contains(
        "changed lighting cannot authorize a cutover retry",
        request("resume").error,
        "check the scene members"
      )
      T.eq(
        "rejecting changed lighting touches neither scenes nor control",
        { #operations, #f.calls, f.link },
        { 0, 0, gateway }
      )
      stagedRate = 750
    end
    if stagedOff == "lost_feedback" then
      metrics:reset()
      metrics:setEnabled(true)
    end
    request("resume")
    while #pending > 0 do
      table.remove(pending, 1)()
    end
    if stagedOff == "lost_feedback" then
      T.eq("feedback lost before removal is reported as a rejected cutover", {
        metrics:report().operations["migration.cutover"].outcomes,
        metrics:report().operations["migration.restore"].outcomes,
      }, { { rejected = 1 }, { ok = 1 } })
      metrics:setEnabled(false)
      metrics:reset()
    end
    local final = request("status")
    if movedRecovery then
      T.eq(
        "the recovery recognizes moved scenes despite inactive sibling coordinate drift",
        final.rows[1].state,
        "prepared"
      )
      T.contains("retry copy confirms the scenes already use the new driver", final.rows[1].message, "already use")
      T.eq("the saved migration check only reads scenes and bindings", { #operations, #f.calls }, { 0, 0 })
      ShimPersistLand()
      local journal = assert(codec.storedObject(C4:PersistGetValue("HA.SwitchUpgrade.v1", true)))
      T.eq("a successful recheck records that the scenes are already moved", journal.records[1].sceneMoveVerified, true)
      owner.switchUpgrade = nil
      persist._persist["HA.SwitchUpgrade.v1"] = nil
      C4.GetDeviceID = function()
        return coordinator
      end
      local refreshed = request("status")
      C4.GetDeviceID = GetDeviceID
      T.eq("refresh keeps Continue available after the recheck", refreshed.rows[1].state, "prepared")
      f.wizard = owner.switchUpgrade
      for _, method in ipairs({ "checkOwnership", "bindReplacement", "waitReady", "finishRecordNames" }) do
        f.wizard[method] = savedWizard[method]
      end
      local directLoad, trace = f.wizard.hub.transfer.directLoad, log.trace
      function f.wizard.hub.transfer:directLoad()
        T.eq("an unclaimed selection leaves the original gateway bound", f.link, gateway)
        local failure = deferred.new()
        failure:reject({ kind = "timeout", step = "offered" })
        return failure
      end
      request("resume")
      local failedCheck
      log.trace = function(_, format, value)
        if format == "Legacy migration saved cutover failure: %s" then
          failedCheck = value
        end
      end
      owner.switchUpgrade = nil
      fixtures.coldStoredObject("HA.SwitchUpgrade.v1")
      C4.GetDeviceID = function()
        return coordinator
      end
      local afterFailure = request("status")
      C4.GetDeviceID, log.trace = GetDeviceID, trace
      T.eq(
        "refresh reads the saved failure after reloading the journal",
        failedCheck,
        "send replacement selection: timeout (offered)"
      )
      T.eq(
        "a subsequent failure can be checked again on the same release",
        { afterFailure.rows[1].state, f.link, #operations },
        {
          "release_recheck",
          gateway,
          0,
        }
      )
      f.wizard = owner.switchUpgrade
      for _, method in ipairs({ "checkOwnership", "bindReplacement", "waitReady", "finishRecordNames" }) do
        f.wizard[method] = savedWizard[method]
      end
      f.wizard.hub.transfer.directLoad = directLoad
      request("resume")
      request("resume")
      final = request("status")
    end
    if feedbackLost then
      T.eq("verified original scenes are eligible for another attempt", final.rows[1].state, "attention")
      T.contains("the installer sees the next action", final.rows[1].message, "Retry driver setup")
      T.eq("the original connection and exact scene membership are preserved before retry", { f.link, members }, {
        gateway,
        {
          [0] = { [52] = true, [63] = true },
          [1] = { [52] = true, [62] = existingAddition or nil, [63] = true },
        },
      })
      T.eq("only additions made by this attempt are cleaned up", operations, existingAddition and {
        { "ADD_MEMBERS", 0 },
        { "EDIT_ELEMENT", 1 },
        { "DELETE_MEMBER", 0 },
      } or {
        { "ADD_MEMBERS", 0 },
        { "ADD_MEMBERS", 1 },
        { "EDIT_ELEMENT", 1 },
        { "DELETE_MEMBER", 0 },
        { "DELETE_MEMBER", 1 },
      })
      T.eq(
        "cleanup retains an attempt only if a staged addition remains",
        not not f.wizard.batch.records[1].sceneAttempted,
        existingAddition
      )
      feedbackLost, f.ready = false, true
      if not existingAddition then
        stagedLevel, stagedColorRate = 100, 1000
      end
      operations = {}
      request("resume")
      while #pending > 0 do
        table.remove(pending, 1)()
      end
      final = request("status")
    end
    if stagedOff == "absent" then
      log:setLogMode("Off")
      log:setLogLevel("3 - Info")
      print, RenameDevice, C4.GetDeviceDisplayName = savedPrint, rename, displayName
      local trace = table.concat(lines, "\n")
      local position = 1
      for _, message in ipairs({
        "Scene 1 saved-stage check: original membership verified",
        "Scene 2 saved-stage check: original membership verified",
        "saved stage verified on the updated release",
        "cutover checkpoint saved",
        "replacement selection accepted",
        "replacement feedback verified",
        "Scene 1 ADD_MEMBERS readback: verified",
        "Scene 2 EDIT_ELEMENT readback: verified",
        "Scene 2 remove original member readback: verified",
        "Scene migration verified",
        "Lighting comparison: current references verified",
        "cutover verified. Applying driver names.",
        "Ready for testing.",
        "run finished in phase upgraded",
      }) do
        local reached = trace:find(message, position, true)
        T.truthy("trace reaches " .. message, reached)
        position = reached and reached + #message or position
      end
    end
    if stagedOff == "changed" then
      T.truthy("an unrelated fade difference falls back to Composer guidance", final.rows[1].lightingReview)
      T.eq("the fallback changes neither scene nor control", { #operations, #f.calls, f.link }, { 0, 0, gateway })
    else
      local expected = { { "ADD_MEMBERS", 0 }, { "EDIT_ELEMENT", 1 }, { "DELETE_MEMBER", 0 }, { "DELETE_MEMBER", 1 } }
      if missingStage then
        table.insert(expected, 2, { "ADD_MEMBERS", 1 })
      elseif existingAddition then
        table.remove(expected, 2)
      elseif movedRecovery then
        expected = {}
      end
      T.eq("the operation stages both replacements, verifies Off, then removes both originals", operations, expected)
      T.eq("the final scene selections and original sibling memberships are correct", members, {
        [0] = { [62] = true, [63] = true },
        [1] = { [62] = true, [63] = true },
      })
      if stagedOff == "absent" then
        T.eq("one Continue moves selection and finishes naming after feedback", {
          final.rows[1].state,
          f.link,
          f.selected,
          f.replacement.name,
        }, { "upgraded", 0, true, f.original.name })
      else
        T.eq("one Continue moves selection and reaches naming after feedback", {
          final.rows[1].state,
          f.link,
          f.selected,
          f.calls[#f.calls],
        }, { "naming", 0, true, "verify names" })
      end
      request("resume")
      T.eq("another Continue cannot replay scene writes", #operations, #expected)
    end
    persist:delete("HA.SwitchUpgrade.v1")
  end
  page.send = sendPage
  C4.GetProjectItems, C4.SendUIRequest, C4.SetTimer = GetProjectItems, SendUIRequest, SetTimer
end

T.section("Programming the wizard cannot verify is blocked before staging")
do
  local sources, snapshot, inventory = assess.sources, assess.programmingSnapshot, project.inventory
  local scenario = fixture()
  scenario.original.name = "Legacy Light"
  scenario.wizard.hub.catalog.exactLoadChoice = function()
    return { name = "Lamp" }
  end
  assess.sources = function()
    return { { id = 51, origin = "Legacy HA", file = scenario.original.file } }
  end
  assess.programmingSnapshot = function()
    return {}
  end
  project.inventory = function()
    return {}
  end
  scenario.originalPrograms = { readable = true, attached = { { device = 51, event = 2 } }, incoming = {} }
  local rows = scenario.wizard:list()
  T.eq("an owned event is blocked at discovery", rows[1].state, "blocked")
  T.contains("the row names the specific blocked event", rows[1].message, "Event 2")
  scenario.originalPrograms = incoming("TurnOff", 2)
  scenario.originalPrograms.incoming[1].positions = {}
  rows = scenario.wizard:list()
  T.eq("an unmapped incoming action is also blocked", rows[1].state, "blocked")
  assess.sources, assess.programmingSnapshot, project.inventory = sources, snapshot, inventory
end

T.section("The approved Home Assistant identity is required before writes")
f = fixture()
f.originalOrigin = "https://other.test:443"
f.wizard:applyAdditional(f.record, 61)
T.eq("a matching entity on a different installation stays on the old driver", { f.record.phase, f.link, #f.calls }, {
  "attention",
  gateway,
  0,
})
f = fixture()
f.record.endpoint.registry, f.registry = string.rep("a", 32), string.rep("b", 32)
f.wizard:applyAdditional(f.record, 61)
T.eq("a changed registry identity stays on the old driver", { f.record.phase, f.link, #f.calls }, {
  "attention",
  gateway,
  0,
})
f = fixture()
f.originalOrigin = nil
f.wizard:applyAdditional(f.record, 61)
T.eq("an unverified source stays attached", { f.record.phase, f.link, #f.calls }, { "attention", gateway, 0 })
f = fixture()
f.settings = settings(62, 750)
f.wizard.batch.records = { f.record }
local stateRead = deferred.new()
f.wizard.hub.connection.readState = function()
  return stateRead
end
f.wizard:run()
f.originalOrigin = "https://ha.test:8444"
stateRead:resolve(codec.object({ entity_id = f.original.entity, state = "off", attributes = codec.object({}) }))
T.eq("an endpoint change during the state read prevents cutover", { f.link, #f.calls }, { gateway, 0 })

T.section("Legacy routing proof is checked again before and after control transfers")
do
  local http = require("lib.http")
  local get, inventory = http.get, project.inventory
  local nonce, proof = string.rep("b", 32), string.rep("a", 64)
  local function scenario(route, alternate)
    local current = fixture()
    current.settings = settings(62, 750)
    current.originalOrigin = route
    current.record.endpoint.source_origin = route
    current.alternate = alternate
    local hub = current.wizard.hub
    hub.epoch = 2
    hub._request = function(_, message, done)
      assert(message.type == "ha_gesture_bridge/installation_proof")
      done(true, codec.object({ version = 1, nonce = nonce, proof = proof }))
    end
    hub.installation = require("ha.installation-scope").new(hub)
    http.get = function()
      return resolved({
        code = 200,
        body = codec.encode(codec.object({
          version = 1,
          nonce = nonce,
          proof = current.alternate,
        })),
      })
    end
    project.inventory = function()
      return {}
    end
    current.wizard.batch.records = { current.record }
    return current
  end
  local same = scenario("http://legacy.test:8124", proof)
  same.wizard:run()
  T.eq("a proven alias permits the reviewed cutover across ports", same.record.phase, "naming")
  local separate = scenario("https://other.test:443", string.rep("c", 64))
  separate.wizard:run()
  T.eq(
    "a proven separate installation with the same entity keeps control",
    { separate.link, #separate.calls },
    { gateway, 0 }
  )
  local changing = scenario("https://legacy.test:443", proof)
  changing.afterSelection = function()
    changing.alternate = string.rep("c", 64)
  end
  changing.wizard:run()
  T.eq("a changed route before naming rolls back the replacement", { changing.record.phase, changing.link }, {
    "recovery",
    gateway,
  })
  T.eq("the drift leaves the replacement disconnected", changing.replacement.provider, 0)
  http.get, project.inventory = get, inventory
end

T.section("Drift while awaiting feedback runs recovery before any renames")
f = fixture()
f.settings = settings(62, 750)
f.afterSelection = function()
  f.programs = incoming("Turn On", 2)
end
f.wizard.batch.records = { f.record }
f.wizard:run()
T.eq("moved scene references require a recheck after restoring the original", f.record.phase, "recovery")
T.eq("the original connection is restored", f.link, gateway)
T.eq("the last call releases the replacement without renaming", f.calls[#f.calls], "release replacement")

T.section("A duplicate owner cannot release the original")
f = fixture()
f.duplicate, f.settings = true, settings(62, 750)
f.wizard:applyAdditional(f.record, 61)
T.eq("late duplicate detection protects the original", f.link, gateway)
T.eq("the replacement remains disconnected", f.replacement.provider, 0)

T.section("Unmapped brightness, white-temperature and hue links keep the original in place")
for _, binding in ipairs({ 81, 82, 83, 86, 87, 88, 91, 92, 93 }) do
  f = fixture()
  f.settings = settings(62, 750)
  f.original.edges = {
    { owner = 51, binding = binding, direction = "output", device = 77, port = 1, class = "BUTTON_LINK" },
  }
  f.wizard.batch.records = { f.record }
  f.record.mappedConnections = nil
  f.wizard:applyAdditional(f.record, 61)
  local status = f.wizard:state()
  T.eq(
    "link " .. binding .. " stays in review with the original connected",
    { f.record.phase, f.link },
    { "review", gateway }
  )
  T.truthy("link " .. binding .. " remains visible", status.rows[1].unresolvedConnections)
  T.falsy("link " .. binding .. " cannot proceed to removal", status.canReviewRemoval)
  T.contains("the review points to Composer connections", f.record.message, "Composer")
  T.eq("no cutover command is sent while the link is unresolved", #f.calls, 0)
end

T.section("Recovery restores the original gateway before requesting project restoration")
f = fixture()
f.link, f.replacement.provider = 0, coordinator
T.truthy("the original connection can be restored", f.wizard:restoreControl(f.record))
T.eq("recovery restores the exact original gateway and port", f.restoredBinding, { gateway, 5, 51, 5 })
T.eq(
  "the replacement releases authority before reattaching the old device",
  { f.calls[1], f.link },
  { "release replacement", gateway }
)
T.eq("a verified rollback before scene edits can retry", f.record.phase, "attention")

T.section("A relay restore failure leaves the original gateway connected")
do
  local scenario = fixture()
  scenario.link, scenario.replacement.provider = 0, coordinator
  scenario.record.relayStarted = true
  local relays = require("ha.migration-relays")
  local canRestore = relays.canRestore
  relays.canRestore = function()
    return false
  end
  local restored = scenario.wizard:restoreControl(scenario.record)
  relays.canRestore = canRestore
  T.eq("relay failure remains visible after restoring the original connection", {
    restored,
    scenario.link,
    scenario.replacement.provider,
    scenario.record.phase,
  }, { false, gateway, 0, "recovery" })
end

T.section("A failed initial save leaves migration retryable")
do
  local scenario = fixture()
  scenario.wizard.batch.records = { scenario.record }
  scenario.wizard.save = function()
    error("fixture save failure")
  end
  local result = scenario.wizard:run()
  T.contains("the start reports a save failure", result.error, "Could not save migration progress")
  T.eq("failed save clears the running projection", scenario.wizard:state().running, false)
  T.eq("failed save does not change either binding", #scenario.calls, 0)
end

T.section("Retry adopts only the exact saved replacement selection and settings")
for _, matchingSettings in ipairs({ true, false }) do
  f = colorLight()
  f.settings = { version = 2, scenes = {}, groups = {}, members = { scenes = {}, groups = {} } }
  f.original.lighting = lighting.checkpoint(f.settings)
  f.link, f.replacement.provider, f.selected = 0, coordinator, true
  f.settingsVerified = matchingSettings
  f.record.phase = "cutover"
  f.wizard.batch.records = { f.record }
  T.truthy("a failed first attempt can reconnect the original gateway", f.wizard:restoreControl(f.record))
  f.calls = {}
  if matchingSettings then
    T.eq(
      "verified detached selection is eligible for retry",
      { f.record.phase, f.record.resumeSelection },
      { "attention", true }
    )
    f.wizard:run()
    T.eq("retry reuses the exact selection without commissioner apply", { f.record.phase, f.link, f.calls }, {
      "naming",
      0,
      { "read HA", "release old", "bind replacement", "read feedback", "verify names" },
    })
  else
    T.eq("different stored settings cannot give control back to the replacement", {
      f.record.phase,
      f.record.resumeSelection,
      f.link,
      f.replacement.provider,
    }, { "recovery", nil, gateway, 0 })
  end
end

T.section("Explicit approval and a saved staged driver are required before proceeding")
f = fixture()
f.record.reviewedLoad = { load = f.original.entity, name = "Lamp" }
local review = { token = "migration-approval", revision = revision, records = { f.record } }
f.wizard.batch, f.wizard.preview = nil, review
f.wizard.list = function()
  return {}, { [f.original.id] = f.record }, revision
end
T.eq(
  "a preview cannot start without a project backup",
  f.wizard:start(review.token, false).error,
  "Review the drivers and confirm your backup before starting."
)
T.eq("an unapproved migration does not touch the original", #f.calls, 0)
local journal
f.wizard.save = function(self)
  journal = codec.encode(self.batch)
end
f.wizard:start(review.token, true)
T.eq("approval checkpoints the existing staged record", f.record.phase, "review")
f.wizard.batch = codec.storedObject(journal)
T.eq(
  "a stale page cannot resume the saved batch",
  f.wizard:resume("previous-approval").error,
  "Choose Refresh status, then continue."
)
f.settings = settings(62, 750)
f.wizard:resume(review.token)
T.eq("resume reuses the saved replacement", f.wizard.batch.records[1].destination, 61)
T.eq("the journal can advance to naming after resume", f.wizard.batch.records[1].phase, "naming")

T.section("Start checks a fresh preview with the shared scene comparison")
do
  local function scene(x)
    local original = "<AdvSceneMember><device_id>52</device_id>"
      .. "<all_elements><element><level>100</level></element></all_elements></AdvSceneMember>"
    local sibling = (
      "<AdvSceneMember><device_id>63</device_id><track_color_tracking>0</track_color_tracking>"
      .. "<track_color_x>%s</track_color_x><track_color_y>0</track_color_y><all_elements><element>"
      .. "<colorEnabled>False</colorEnabled><level>100</level></element></all_elements></AdvSceneMember>"
    ):format(x)
    local sceneXml = "<State><all_scenes><AdvScene><scene_id>0</scene_id><name>Fixture</name><all_members>"
      .. original
      .. sibling
      .. "</all_members></AdvScene></all_scenes></State>"
    local xml = "<systemitems><item><id>30</id><c4i>control4_agent_adv_lighting.c4i</c4i><state>"
      .. XMLEncode(sceneXml)
      .. "</state></item></systemitems>"
    local refs, members = lighting.scenes(xml, { [52] = true })
    return lighting.checkpoint({
      version = 2,
      scenes = refs,
      groups = {},
      members = { scenes = members, groups = {} },
    })
  end
  local scenario = fixture()
  local approved = scenario.record
  approved.source.lighting = scene("0.1")
  local current = codec.storedObject(codec.encode(approved))
  current.source.lighting = scene("0.3")
  scenario.wizard.batch = nil
  scenario.wizard.preview = { token = "review-fixture", revision = revision, records = { approved } }
  scenario.wizard.list = function()
    return {}, { [approved.source.id] = current }, revision
  end
  scenario.wizard.run = function()
    return { started = true }
  end
  current.source.room_id = 98
  T.eq(
    "a real project change still blocks Start",
    scenario.wizard:start("review-fixture", true).error,
    "The project changed. Review the drivers again before starting."
  )
  current.source.room_id = approved.source.room_id
  T.truthy("equivalent saved scene settings pass Start", scenario.wizard:start("review-fixture", true).started)
  T.eq("Start retains the reviewed snapshot", approved.source.lighting, scene("0.1"))
end

T.section("A moved scene proof survives an unavailable read")
do
  local scenario = fixture()
  scenario.record.sceneMoveVerified = true
  scenario.wizard.batch.records = { scenario.record }
  scenario.settings = { version = 2, scenes = nil, groups = {}, members = { groups = {} } }
  scenario.wizard:applyAdditional(scenario.record, 61)
  T.truthy("a failed read keeps evidence that the scenes were already moved", scenario.record.sceneMoveVerified)
  T.eq("the subsequent explicit check remains available", scenario.wizard:state().rows[1].state, "release_recheck")
  T.eq("an unavailable read causes no scene or gateway writes", { scenario.link, #scenario.calls }, { gateway, 0 })
end

T.section("Feedback retries defer a full-version scan until the replacement is ready")
do
  local scenario = fixture()
  scenario.link, scenario.replacement.provider = 0, coordinator
  local previousTimer, previousVersion = SetTimer, installed.upgradeRevision
  local callback, counts, result = nil, 0, nil
  SetTimer = function(_, _, nextCheck)
    callback = nextCheck
    return true
  end
  installed.upgradeRevision = function(...)
    counts = counts + 1
    return previousVersion(...)
  end
  Upgrade.waitReady(scenario.wizard, scenario.record):next(function(value)
    result = value
  end)
  for _ = 1, 4 do
    callback()
  end
  T.eq("waiting reads the binding and selection without a full version scan", counts, 0)
  scenario.selected = true
  callback()
  T.eq("confirming feedback scans the suite once before advancing", { result, counts }, { true, 1 })
  SetTimer, installed.upgradeRevision = previousTimer, previousVersion
end

-- A migrated Light whose names are verified, ready for the removal check. Its
-- old driver is gone once oldRemoved is set.
local devicesBeforeRemoval, displayNameBeforeRemoval = C4.GetDevices, C4.GetDeviceDisplayName
local function removalFixture()
  local scenario = fixture()
  scenario.settings, scenario.selected, scenario.link = settings(62, 750), true, 0
  scenario.replacement.provider = coordinator
  local record = scenario.record
  record.namesVerified, record.phase, record.retiredName = true, "upgraded", "Light (old driver 51)"
  record.source = codec.storedObject(codec.encode(scenario.original))
  scenario.original.name = record.retiredName
  scenario.wizard.batch.records = { record }
  function C4:GetDevices()
    return scenario.oldRemoved and {} or { [51] = {} }
  end
  function C4:GetDeviceDisplayName(id)
    return id == 52 and scenario.original.name or "Light"
  end
  return scenario
end

T.section("Removal uses current rather than previously verified reference state")
f = removalFixture()
T.eq(
  "old removal requires testing and reference review",
  reviewRemoval(f.wizard, false, false).error,
  "Confirm testing and review scenes and programming before checking old drivers for removal."
)
local shown = f.wizard:state().removalScope
T.eq(
  "a different batch cannot inherit testing approval",
  f.wizard:reviewRemoval(true, true, nil, "previous" .. shown).error,
  "Choose Refresh status, then continue."
)
local destination = f.record.destination
f.record.destination = destination + 1
T.eq(
  "a changed replacement cannot inherit testing approval",
  f.wizard:reviewRemoval(true, true, nil, shown).error,
  "Choose Refresh status, then continue."
)
T.eq("stale approval cannot mark any current driver tested", f.record.tested, nil)
f.record.destination = destination
T.eq(
  "an unchanged tested replacement permits separate removal review",
  reviewRemoval(f.wizard, true, true).rows[1].state,
  "ready"
)
f.settings = settings(62, 500)
local edited = reviewRemoval(f.wizard).rows[1]
T.eq("scene edit invalidates existing removal approval", edited.state, "blocked")
T.contains("the row says what to check instead of a general warning", edited.message, "Advanced Lighting scenes")
f.settings, f.oldRemoved = settings(62, 750), true
T.eq("actual removal is reported only after readback", reviewRemoval(f.wizard).rows[1].state, "removed")

T.section("A later migration keeps the earlier one's old drivers in the removal review")
do
  local scenario = removalFixture()
  local earlier = scenario.record
  local later = { source = { id = 71, name = "Porch", file = scenario.original.file, origin = "Legacy HA" } }
  scenario.wizard.preview = { token = "later", revision = revision, records = { later } }
  scenario.wizard.list = function()
    return nil, { [71] = later }, revision
  end
  local ran
  scenario.wizard.run = function(wizard)
    ran = wizard.batch.records
    return {}
  end
  scenario.wizard:start("later", true)
  T.eq("the new batch carries the earlier record whose old driver remains", {
    #ran,
    ran[1].source.id,
    ran[2] == earlier,
  }, { 2, 71, true })
  scenario.oldRemoved = true
  scenario.wizard.batch = { revision = revision, records = { earlier } }
  scenario.wizard.preview = { token = "next", revision = revision, records = { later } }
  scenario.wizard:start("next", true)
  T.eq("an earlier record whose old driver is gone is not carried", #ran, 1)
end

T.section("Naming and removal carry the proven installation scope")
f = removalFixture()
do
  local inventory, gatewayOrigin = project.inventory, profile.gatewayOrigin
  local otherOrigin = "https://other.test:443"
  local other = {
    id = 90,
    file = require("ha.legacy-identity").file("switch"),
    legacy = true,
    legacy_provider = 33,
    selected = f.original.entity,
  }
  project.inventory = function()
    return { other }
  end
  profile.gatewayOrigin = function()
    return otherOrigin
  end
  f.wizard.checkOwnership = nil
  f.wizard.hub.epoch = 7
  f.wizard.hub.catalog.endpointKeys = function(_, entities)
    return { [entities[1]] = true }
  end
  f.wizard.hub.installation = require("ha.installation-scope").new(f.wizard.hub)
  local evidence = { origin = "https://ha.test:443", epoch = 7, routes = { [otherOrigin] = "separate" } }
  f.record.phase, f.record.namesVerified = "naming", nil
  T.falsy("an unscoped duplicate blocks naming", Upgrade.finishRecordNames(f.wizard, f.record))
  T.truthy(
    "a proven separate installation permits naming",
    Upgrade.finishRecordNames(f.wizard, f.record, nil, evidence)
  )
  T.eq(
    "retirement verifies ownership using the same evidence",
    reviewRemoval(f.wizard, true, true, evidence).rows[1].state,
    "ready"
  )
  f.wizard.hub.epoch = 8
  T.eq(
    "stale scope cannot exclude the duplicate",
    reviewRemoval(f.wizard, true, true, evidence).rows[1].state,
    "blocked"
  )
  project.inventory, profile.gatewayOrigin = inventory, gatewayOrigin
end

T.section("Each old driver is checked again just before Quick Setup removes it")
do
  local cutover = require("ha.migration-cutover")
  local scenario = removalFixture()
  local wizard = scenario.wizard
  local scope = wizard:state().removalScope
  T.eq(
    "nothing is removed before testing is confirmed",
    wizard:prepareRemoval(51, scope).error,
    "Confirm testing and review scenes and programming before removing old drivers."
  )
  T.eq("the review records the confirmation", reviewRemoval(wizard, true, true).rows[1].state, "ready")
  T.eq("a ready original may be removed", wizard:prepareRemoval(51, scope), {
    id = 51,
    ready = true,
    state = "ready",
    message = "Ready to remove.",
  })
  T.eq("a page id read as text names the same driver", wizard:prepareRemoval("51", scope).ready, true)
  T.eq(
    "another batch's scope removes nothing",
    wizard:prepareRemoval(51, "previous" .. scope).error,
    "Choose Refresh status, then continue."
  )
  local stranger = wizard:prepareRemoval(77, scope)
  T.eq("a driver outside the migration is never ready", { stranger.ready, stranger.message }, {
    nil,
    "This driver is not part of the migration.",
  })
  T.eq("an id that is not a device id is never ready", wizard:prepareRemoval("51; 52", scope).ready, nil)
  local programs = scenario.programs
  scenario.programs = incoming("Turn On", 2)
  local changed = wizard:prepareRemoval(51, scope)
  T.eq("Programming added after the review keeps the driver", { changed.ready, changed.state }, { nil, "blocked" })
  T.truthy("and its row says why", changed.message)
  scenario.programs = programs
  local retiredDrivers, removalRows = cutover.retiredDrivers, cutover.removalRows
  cutover.retiredDrivers = function()
    return { 91 }
  end
  cutover.removalRows = function()
    return { { id = 91, name = "Netflix (old driver)", room = "Den", state = "ready", message = "Ready to remove." } }
  end
  T.eq("a retired mini-app is checked with its player", wizard:prepareRemoval(91, scope).ready, true)
  cutover.retiredDrivers, cutover.removalRows = retiredDrivers, removalRows
  wizard.running = true
  T.contains(
    "nothing is removed while the migration runs",
    wizard:prepareRemoval(51, scope).error,
    "Wait for the migration"
  )
  wizard.running = nil
  wizard.batch = nil
  T.eq(
    "a finished migration removes nothing",
    wizard:prepareRemoval(51, scope).error,
    "This migration is finished. Choose Refresh status."
  )
end

C4.GetDevices, C4.GetDeviceDisplayName = devicesBeforeRemoval, displayNameBeforeRemoval

T.section("Passive diagnostic spans preserve the migration command order")
local originalClock, stamp = metrics.clock, 0
local function monitored(enabled)
  stamp = 0
  local scenario = fixture()
  scenario.settings = settings(62, 750)
  scenario.wizard.batch.records = { scenario.record }
  scenario.wizard.waitReady = function(self, record)
    scenario.selected = false
    return Upgrade.waitReady(self, record)
  end
  local timer, originalSetTimer = nil, SetTimer
  SetTimer = function(name, delay, callback)
    scenario.calls[#scenario.calls + 1] = { name, delay }
    timer = function()
      stamp = stamp + delay
      callback()
    end
    return true
  end
  metrics:setEnabled(enabled)
  scenario.wizard:run()
  T.eq("cutover waits for actual replacement feedback", scenario.record.phase, "cutover")
  scenario.selected, scenario.ready = true, false
  timer()
  T.eq("a retry without feedback leaves cutover pending", scenario.record.phase, "cutover")
  scenario.ready = true
  timer()
  SetTimer = originalSetTimer
  T.eq("confirmed feedback permits naming", scenario.record.phase, "naming")
  return scenario.calls
end
metrics.clock = function()
  return stamp
end
metrics:reset()
T.eq("enabling diagnostics preserves calls and readiness polling", monitored(true), monitored(false))
local report = metrics:report()
metrics.clock = originalClock
T.eq("one stage, dependency and cutover sample was captured", {
  report.operations["migration.stage"].count,
  report.operations["migration.dependencies"].count,
  report.operations["migration.cutover"].count,
}, { 1, 1, 1 })
T.eq("existing polls time selection persistence and feedback separately", {
  report.operations["migration.selection_readback"].p50_ms,
  report.operations["migration.feedback_after_selection"].p50_ms,
  report.operations["migration.feedback"].p50_ms,
}, { 500, 500, 1000 })
T.eq("feedback timing reports both existing 500 ms poll waits", {
  report.operations["migration.feedback_poll_interval"].count,
  report.operations["migration.feedback_poll_interval"].min_ms,
  report.operations["migration.feedback_poll_interval"].max_ms,
}, { 2, 500, 500 })

T.section("Migration evidence timings separate the requests that overlap")
do
  local originalSources = assess.sources
  assess.sources = function()
    return {}
  end
  local function measure(enabled)
    stamp = 0
    local scenario = fixture()
    local hub = scenario.wizard.hub
    local state, preRegistry, postRegistry = deferred.new(), deferred.new(), deferred.new()
    local preInstallation, postInstallation = deferred.new(), deferred.new()
    local registryReads, installationReads = 0, 0
    scenario.settings = settings(62, 750)
    hub.connection.readState = function()
      scenario.calls[#scenario.calls + 1] = "read HA"
      return state
    end
    hub.catalog.verifyEndpointRegistry = function()
      registryReads = registryReads + 1
      scenario.calls[#scenario.calls + 1] = "read registry"
      return registryReads == 1 and preRegistry or postRegistry
    end
    hub.installation = {
      relation = function()
        return "same", "https://ha.test:443", "https://ha.test:443"
      end,
      prepare = function()
        installationReads = installationReads + 1
        scenario.calls[#scenario.calls + 1] = "check installation"
        return installationReads == 1 and preInstallation or postInstallation
      end,
    }
    metrics:setEnabled(enabled)
    scenario.wizard:applyAdditional(scenario.record, 61)
    stamp = 30
    preInstallation:resolve({})
    stamp = 40
    preRegistry:resolve(true)
    T.eq("the original remains connected until the state read finishes", scenario.link, gateway)
    stamp = 65
    state:resolve(codec.object({ entity_id = scenario.original.entity, state = "off", attributes = codec.object({}) }))
    stamp = 80
    postInstallation:resolve({})
    T.eq("naming still waits for post-cutover registry readback", scenario.record.phase, "cutover")
    stamp = 100
    postRegistry:resolve(true)
    T.eq("fresh evidence permits naming", scenario.record.phase, "naming")
    return scenario.calls
  end
  local originalMode, originalLevel = Properties["Log Mode"], Properties["Log Level"]
  Properties["Log Mode"], Properties["Log Level"] = "Off", "3 - Info"
  metrics.clock = function()
    return stamp
  end
  metrics:reset()
  local unmeasured = measure(false)
  T.eq("disabled diagnostics collect no samples", next(metrics:report().operations), nil)
  T.eq("diagnostics preserve request and command order", measure(true), unmeasured)
  local operations = metrics:report().operations
  for operation, elapsed in pairs({
    ["migration.preflight_installation"] = 30,
    ["migration.preflight_registry"] = 10,
    ["migration.preflight_state"] = 35,
    ["migration.post_cutover_installation"] = 15,
    ["migration.post_cutover_registry"] = 35,
  }) do
    local result = operations[operation]
    T.eq(operation .. " measures its own wait once", {
      result and result.count,
      result and result.p50_ms,
      result and result.p95_ms,
      result and result.logging,
    }, { 1, elapsed, elapsed, { ["Off/3"] = 1 } })
  end
  Properties["Log Mode"], Properties["Log Level"] = originalMode, originalLevel
  metrics.clock, assess.sources = originalClock, originalSources
  metrics:reset()
end

local function monitoredRecovery(enabled)
  local scenario = fixture()
  scenario.link, scenario.replacement.provider = 0, coordinator
  metrics:setEnabled(enabled)
  local restored = scenario.wizard:restoreControl(scenario.record)
  return { restored, scenario.calls, scenario.link, scenario.restoredBinding }
end

T.eq(
  "timing preserves recovery command order and restored authority",
  monitoredRecovery(true),
  monitoredRecovery(false)
)
T.eq("recovery records a single successful sample", metrics:report().operations["migration.restore"].outcomes, {
  ok = 1,
})

if arg[1] == "--benchmark-recovery" then
  metrics.clock = function()
    return os.clock() * 1000
  end
  metrics.clockName = "Lua os.clock (process CPU time)"
  Properties["Log Mode"], Properties["Log Level"] = "Off", "3 - Info"
  local function recover()
    local outcome = monitoredRecovery(true)
    assert(outcome[1] and outcome[3] == gateway, "Fixture did not restore the original gateway")
    local binding = outcome[4]
    assert(
      binding[1] == gateway and binding[2] == 5 and binding[3] == 51 and binding[4] == 5,
      "Unexpected restored binding"
    )
  end
  for _ = 1, 32 do
    recover()
  end
  metrics:reset()
  for _ = 1, 64 do
    recover()
  end
  print(codec.encode(metrics:report()))
elseif arg[1] == "--benchmark-readiness" then
  metrics.clock = function()
    return stamp
  end
  metrics.clockName = "virtual Director timer (ms)"
  Properties["Log Mode"], Properties["Log Level"] = "Off", "3 - Info"
  metrics:reset()
  for _ = 1, 64 do
    monitored(true)
  end
  print(codec.encode(metrics:report()))
end

T.section("A replacement deleted before anything moved to it is added again")
do
  local f = fixture()
  f.record.phase = "attention"
  f.wizard.batch.token = f.wizard.batch.token or "batch"
  local devices, data = C4.GetDevices, C4.GetDeviceData
  function C4:GetDevices(filter)
    if filter and filter.DeviceIds == "61" then
      return {}
    end
    return devices(self, filter)
  end
  function C4:GetDeviceData(id, key)
    if tonumber(id) == 61 then
      return nil
    end
    return data(self, id, key)
  end
  f.wizard:destination(f.record)
  C4.GetDevices, C4.GetDeviceData = devices, data
  T.eq("the deleted replacement is forgotten", f.record.destination, nil)
  T.eq("a new add is attempted", { f.record.addAttempt, f.record.phase }, { 1, "adding" })

  local kept = fixture()
  kept.record.phase, kept.record.relayStarted = "attention", true
  function C4:GetDevices()
    return {}
  end
  function C4:GetDeviceData()
    return nil
  end
  kept.wizard:destination(kept.record)
  C4.GetDevices, C4.GetDeviceData = devices, data
  T.eq("one with connections already moved is kept for recovery", kept.record.destination, 61)

  local updated = fixture()
  updated.record.phase = "attention"
  function C4:GetDevices()
    return {}
  end
  function C4:GetDeviceData()
    return nil
  end
  local issue = updated.wizard:legacyStageIssue(updated.record, "2026120199")
  C4.GetDevices, C4.GetDeviceData = devices, data
  T.eq(
    "after a release update, a deleted replacement leaves nothing to recheck",
    { issue, updated.record.destination },
    { nil, nil }
  )
end

T.section("A new driver's add that times out is not repeated, and one Control4 cannot load is named")
do
  local addNamed = project.addNamed
  local function adding(result)
    local scenario = fixture()
    scenario.record.destination, scenario.record.phase = nil, "pending"
    scenario.wizard.batch.token = scenario.wizard.batch.token or "batch"
    scenario.wizard.batch.records = { scenario.record }
    scenario.adds = 0
    project.addNamed = function()
      scenario.adds = scenario.adds + 1
      local pending = deferred.new()
      if result == "timeout" then
        pending:reject("native add receipt timed out")
      else
        pending:resolve(nil)
      end
      return pending
    end
    scenario.wizard:destination(scenario.record):next(nil, function(problem)
      scenario.failure = problem
      scenario.wizard:recordFailure(scenario.record, problem)
    end)
    return scenario
  end
  local timedOut = adding("timeout")
  T.eq(
    "a timed-out add waits for Director with the original connected",
    { timedOut.record.phase, timedOut.record.destination, timedOut.link },
    { "adding", nil, gateway }
  )
  T.contains("the row says where to look for the new driver", timedOut.record.message, "Look for")
  timedOut.wizard:destination(timedOut.record)
  T.eq("reopening without the new driver does not add another", timedOut.adds, 1)
  local unloaded = adding("not loaded")
  local file = unloaded.failure and unloaded.failure.driverLoad
  T.truthy("a driver Control4 cannot load is named by its file", file)
  T.eq(
    "the original stays connected and the row names the file",
    { unloaded.record.phase, unloaded.link, unloaded.record.message },
    { "attention", gateway, fixtures.notLoaded(file) }
  )
  T.eq("the add is asked once", unloaded.adds, 1)
  project.addNamed = addNamed
end

T.section("A failed step names its cause")
do
  local failed = fixture()
  failed.record.phase = "prepared"
  failed.wizard.recordFailure = Upgrade.recordFailure
  failed.wizard.batch.records = { failed.record }
  local lines, trace = {}, require("lib.logging").trace
  require("lib.logging").trace = function(_, format, ...)
    lines[#lines + 1] = format:format(...)
  end
  failed.wizard:recordFailure(failed.record, "src/ha/x.lua:12: The replacement name is already used in this room.")
  require("lib.logging").trace = trace
  T.eq("the installer reads the cause, without where it was raised", {
    failed.record.phase,
    failed.record.message,
  }, { "attention", "The replacement name is already used in this room. The old driver remains in place." })
  T.contains("the log names the phase and the cause", lines[1], "run failed in phase prepared")
  T.contains("the log carries the cause", lines[1], "already used in this room")
  failed.record.phase = "prepared"
  failed.wizard:recordFailure(failed.record, { kind = "rejected" })
  T.eq(
    "a failure without a message keeps the general advice",
    failed.record.message,
    "The old driver remains in place. Check the Home Assistant connection and new driver."
  )
  failed.record.phase, failed.record.cutoverStep = "cutover", "read replacement feedback"
  failed.wizard.restoreControl = function(_, record)
    record.phase, record.message = "attention", "The original is connected. Retry driver setup to continue."
    return true
  end
  failed.wizard:recordFailure(failed.record, { kind = "timeout" })
  T.eq(
    "a failed cutover names the step that failed after control returns to the original",
    failed.record.message,
    "The new driver didn’t report the device’s state from Home Assistant."
      .. " The original is connected. Retry driver setup to continue."
  )
  -- The check after the switch-over raises the step it stopped at, not a sentence.
  failed.record.phase, failed.record.cutoverStep = "cutover", "driver release after cutover"
  failed.wizard:recordFailure(failed.record, "migration-cutover.lua:1031: verify project references after cutover")
  T.eq(
    "a check after the switch-over names what changed",
    failed.record.message,
    "A Home Assistant driver was updated during the switch-over."
      .. " The original is connected. Retry driver setup to continue."
  )
end

T.section("A removed original leaves the batch until control moves")
do
  local devices = C4.GetDevices
  local wizard = setmetatable({ notify = function() end }, Upgrade)
  local function record(id, phase)
    return { source = { id = id, family = "switch" }, phase = phase }
  end
  function C4:GetDevices()
    return { [903] = { driverFileName = "HA.Switch.c4z" } }
  end
  wizard.batch = {
    token = "removed",
    records = { record(901, "prepared"), record(902, "cutover"), record(903, "review"), record(904, "attention") },
  }
  wizard.batch.records[4].relayStarted = true
  wizard:dropRemovedOriginals()
  local kept = {}
  for _, row in ipairs(wizard.batch.records) do
    kept[#kept + 1] = row.source.id
  end
  T.eq("an untouched record whose original is gone leaves; moved control and present originals stay", kept, {
    902,
    903,
    904,
  })
  wizard.batch = { token = "removed", records = { record(901, "review") } }
  wizard:dropRemovedOriginals()
  T.eq("a batch with nothing left is cleared", wizard.batch, nil)
  function C4:GetDevices()
    return nil
  end
  wizard.batch = { token = "removed", records = { record(901, "review") } }
  wizard:dropRemovedOriginals()
  T.eq("an unreadable project drops nothing", #wizard.batch.records, 1)
  C4.GetDevices = devices
end

T.finish()
