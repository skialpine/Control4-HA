local T = require("testlib")
local codec = require("ha.codec")
local assessment = require("ha.migration-assessment")
local ids = require("ha.identities")
local fixtures = require("ha_fixtures")
local variables, property, version, link, programs
local operationMode, replacementProvider, replacementRoom, consumers
local suite = { [42] = ids.packages.coordinator, [54] = ids.packages.switch }
local roles =
  { [1] = "RELAY", [999] = "HA_DEVICE", [200] = "BUTTON_LINK", [201] = "BUTTON_LINK", [202] = "BUTTON_LINK" }
local readiness = { available = true, evidence_ready = true }
local owner = {
  consumer = {
    readiness = {
      view = function()
        return readiness
      end,
    },
  },
  mode = function()
    return "Home Assistant device"
  end,
}
local secret = "PRIVATE_TEST_PAYLOAD"
local function fixture(v)
  version, link, consumers = v, 42, nil
  replacementProvider, replacementRoom = 42, 7
  property, variables = "switch.hall", "switch.hall"
  operationMode = v == "107" and "Direct" or nil
  owner.config, owner.working, owner.pending = nil, nil, nil
  readiness.available, readiness.evidence_ready = true, true
  programs = {
    event_mgr = {
      { deviceid = 51, eventid = 100, codeitem = { device = 0, cmdcond = { xml = secret } } },
      {
        deviceid = 101,
        eventid = 2,
        codeitem = { device = 0, subitems = { { device = 51, display = secret } } },
      },
      { deviceid = 102, eventid = 3, codeitem = { device = 51, cmdcond = { xml = secret } } },
    },
  }
end
function C4:GetDeviceID()
  return 54
end
function C4:GetDevices(filter)
  local b = { deviceName = "Hall switch", roomId = 7, roomName = "Hall", driverFileName = "HA.Switch.c4z" }
  if filter.C4iNames or filter.DeviceIds == "51" then
    return { [51] = b }
  end
  if filter.DeviceIds == "54" then
    return {
      [54] = {
        deviceName = "Replacement",
        roomId = replacementRoom,
        roomName = "Hall",
        driverFileName = ids.packages.switch.file,
      },
    }
  end
  if filter.DeviceIds == "102" then
    return { [102] = { driverFileName = "agent.c4i", deviceName = "Lighting agent", roomName = "Shared" } }
  end
  if filter.DeviceIds == "101" then
    return {
      [101] = { deviceName = "Hall switch", roomId = 8, roomName = "Office", driverFileName = "light_v2.c4i" },
    }
  end
  return {}
end
function C4:GetDevicesByC4iName(file)
  for device, package in pairs(suite) do
    if file == package.file then
      return { [device] = true }
    end
  end
  return {}
end
function C4:GetDeviceData(device, tag)
  if suite[device] then
    return ({ model = suite[device].model, version = "2026111839" })[tag]
  end
  return ({ model = "HA Switch", manufacturer = "BP", version = version })[tag]
end
function C4:GetDeviceVariables()
  return { [1001] = { name = "ENTITY_ID", value = variables, type = "STRING" } }
end
function GetDeviceProperties()
  return { ["Entity ID"] = property, ["Operation Mode"] = operationMode, secret = secret }
end
function C4:GetAllCodeItems()
  return programs
end
-- The suite's GetDeviceBindings filters these as on a controller.
fixtures.deviceBindings(function(id)
  if id == 51 then
    local rows = {}
    for port, class in pairs(roles) do
      rows[port] = { class = class, provider = port ~= 999, isbound = false }
    end
    if link ~= 0 then
      rows[999].boundprovider = { bound = { deviceid = link, bindingid = 1 } }
      rows[999].isbound = true
    end
    for port, peer in pairs(consumers or {}) do
      rows[port].boundconsumers = { { deviceid = peer[1], bindingid = peer[2], boundclasses = { roles[port] } } }
      rows[port].isbound = true
    end
    return rows
  elseif id == 54 then
    return {
      [1] = {
        class = ids.coordinatorClass,
        provider = false,
        isbound = replacementProvider ~= 0,
        boundprovider = replacementProvider ~= 0 and { bound = { deviceid = replacementProvider, bindingid = 1 } }
          or nil,
      },
      [2] = { class = "RELAY", provider = true },
    }
  end
  return {}
end)
function C4:GetBoundProviderDevice(id)
  return id == 51 and link or 0
end
T.section("The BP Switch 106 migrates through its profile")
fixture("106")
local source = assessment.assess(51)
T.eq("a 106 is a migration source with its entity and connections", {
  source.family,
  source.origin,
  source.entity,
  source.interfaces,
  source.claims,
}, { "switch", "Legacy HA", "switch.hall", true, { "switch.hall" } })
T.eq("its programming is read", source.programs.readable, true)
local listed = assessment.sources()
T.eq("the review lists it", { #listed, listed[1] and listed[1].id }, { 1, 51 })

fixture("107")
T.eq("the never-deployed 107 is not a migration source", { assessment.assess(51), #assessment.sources() }, { nil, 0 })

fixture("106")
variables = "switch.porch"
local disagreeing = assessment.assess(51)
T.eq(
  "an Entity ID property and variable that disagree hold it",
  { disagreeing.entity, disagreeing.selection_disagrees, disagreeing.claims },
  { nil, true, { "switch.hall", "switch.porch" } }
)
property, variables = "", ""
local empty = assessment.assess(51)
T.eq("an original with no device selected claims none", { empty.entity, empty.claims }, { nil, {} })

local Upgrade = require("ha.migration")
T.section("The review plans each connection onto the suite Switch")
function C4:GetDeviceID()
  return 42
end
local plan
do
  fixture("106")
  consumers = { [1] = { 77, 2 }, [200] = { 78, 1 }, [201] = { 78, 2 }, [202] = { 78, 3 } }
  local wizard = Upgrade.new({ online = false, catalogFor = function() end }, function() end)
  local _, records = wizard:list()
  wizard:destroy()
  plan = {}
  for _, move in ipairs(records[51] and records[51].mappedConnections or {}) do
    plan[move.from] = move.to
  end
end
T.eq("the relay and the On, Off and Toggle links move; the Home Assistant link stays", plan, {
  [1] = ids.relay,
  [200] = ids.links.top,
  [201] = ids.links.bottom,
  [202] = ids.links.toggle,
})
function C4:GetDeviceID()
  return 54
end

T.section("A BP Switch on a dimmable light finds it in the light list")
function C4:GetDeviceID()
  return 42
end
do
  fixture("106")
  property, variables, programs = "light.hall", "light.hall", { event_mgr = {} }
  local asked = {}
  local catalog = {
    hasVerifiedSnapshot = function()
      return true
    end,
    exactLoadChoice = function(_, entity, family)
      asked[#asked + 1] = family
      return family == "light" and entity == "light.hall" and { name = "Hall light", area_name = "Hall" } or nil
    end,
    loadDetails = function()
      return "Hall light", "Hall", nil, true
    end,
    endpointKeys = function(_, entities)
      return { [entities[1]] = true }
    end,
  }
  local hub = {
    online = true,
    connection = { config = { origin = "https://ha.test:443" } },
    catalog = catalog,
    catalogFor = function()
      return catalog
    end,
  }
  local inventory = require("ha.commissioning-project").inventory
  require("ha.commissioning-project").inventory = function()
    return {}
  end
  local installed = require("ha.installed-suite")
  local revision = installed.upgradeRevision
  installed.upgradeRevision = function()
    return 1
  end
  local lighting = require("ha.migration-lighting")
  local read, snapshot = lighting.read, lighting.snapshot
  lighting.snapshot = function()
    return {}
  end
  lighting.read = function()
    return { version = 2, scenes = {}, groups = {}, members = { scenes = {}, groups = {} } }
  end
  local wizard = Upgrade.new(hub, function() end)
  local _, records = wizard:list()
  wizard:destroy()
  require("ha.commissioning-project").inventory, installed.upgradeRevision = inventory, revision
  lighting.read, lighting.snapshot = read, snapshot
  local record = records[51]
  T.eq("the switch list is tried first, then the light list", asked, { "switch", "light" })
  T.eq("the review offers the light", record and record.reviewedLoad and record.reviewedLoad.load, "light.hall")
end
function C4:GetDeviceID()
  return 54
end

T.section("Only the Coordinator a BP Switch uses lists it")
local function listedBy(gateway)
  fixture("106")
  link = gateway
  local hub = {
    online = false,
    catalogFor = function() end,
  }
  local wizard = Upgrade.new(hub, function() end)
  local rows, available = wizard:list(), wizard:availability()
  wizard:destroy()
  return rows, available.count
end
function C4:GetDeviceID()
  return 42
end
local here, count = listedBy(42)
T.eq("this Coordinator lists the switch it serves", { #here, here[1] and here[1].id, count }, { 1, 51, 1 })
local elsewhere, elsewhereCount = listedBy(43)
T.eq("another Coordinator's BP Switch is neither listed nor counted", { #elsewhere, elsewhereCount }, { 0, 0 })
function C4:GetDeviceID()
  return 54
end

T.section("enabled power commands are projected at any depth")
fixture("106")
local function command(name, params)
  return {
    device = 51,
    cmdcond = {
      xml = "<devicecommand><command>" .. name .. "</command>" .. (params or "<params/>") .. "</devicecommand>",
    },
  }
end
programs.event_mgr[2].codeitem.subitems = {
  command("Turn On"),
  command("Turn Off", "<params><x>" .. secret .. "</x></params>"),
  { device = 0, subitems = { command("Turn Off") } },
}
local observed = assessment.assess(51).programs.incoming[1]
T.eq("a Turn Off inside an If block verifies like a top-level one", observed.commands, {
  ["Turn On"] = 1,
  ["Turn Off"] = 1,
})
T.eq("a command with arguments stays unresolved", observed.actionCount, 3)
T.check("projected actions omit private arguments", not codec.encode(observed):find(secret, 1, true))
local disabledIf = { device = 0, enabled = false, subitems = { command("Turn Off") } }
local condition = {
  device = 51,
  cmdcond = { xml = "<devicecondition><condition>Is On</condition></devicecondition>" },
  subitems = { command("Turn On") },
}
programs.event_mgr[2].codeitem.subitems = { disabledIf, condition }
observed = assessment.assess(51).programs.incoming[1]
T.eq(
  "an action in a disabled block and an If on the original stay unresolved",
  { observed.commands, observed.actionCount },
  { { ["Turn On"] = 1 }, 3 }
)
T.finish()
