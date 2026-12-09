local T = require("testlib")
local codec = require("ha.codec")
local assessment = require("ha.migration-assessment")
local replacement = require("ha.switch-replacement")
local ids = require("ha.identities")
local fixtures = require("ha_fixtures")
local variables, property, version, link, programs
local operationMode, replacementProvider, replacementRoom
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
  version, link = v, 42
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
UIR = UIR or {}
UIR.suppressDebug = UIR.suppressDebug or {}
replacement.install(function()
  return owner
end)

T.section("a replacement copies only the original's button and LED settings, and says why when it cannot")
do
  fixture("107")
  operationMode = "Control HA Device with Button Events"
  local project = require("ha.commissioning-project")
  local getDevice, getProperties, update = project.device, GetDeviceProperties, UpdateProperty
  local oldMode, oldLED = Properties["Button behavior"], Properties["LED Behavior"]
  Properties["Button behavior"], Properties["LED Behavior"] = "Automatic", "Use Device Setting"
  project.device = function()
    return { room_id = replacementRoom, provider = replacementProvider }
  end
  GetDeviceProperties = function()
    local props = getProperties()
    props["LED Behavior"] = "Follow Load (Inverted)"
    return props
  end
  local updates = 0
  UpdateProperty = function(key, value)
    updates = updates + 1
    Properties[key] = value
  end
  local args = { SOURCE = "51" }
  local function refused(reason)
    return "<refused>" .. reason .. "</refused>"
  end
  local copy = UIR.HA_SWITCH_COPY_SETTINGS
  owner.working = true
  T.eq("a busy replacement refuses", copy(args), refused("The new driver was still starting or choosing a device."))
  owner.working = nil
  owner.config = { key = "already configured" }
  T.eq(
    "an existing selection cannot be overwritten",
    copy(args),
    refused("The new driver already has a Home Assistant device.")
  )
  owner.config = nil
  operationMode = "Direct"
  T.eq(
    "an original without button events has no button behavior to copy",
    copy(args),
    refused("The original’s Operation Mode could not be read.")
  )
  operationMode = "Control HA Device with Button Events"
  replacementProvider = 83
  T.eq(
    "a replacement on another Coordinator cannot copy settings",
    copy(args),
    refused("The new driver is not connected to the original’s Home Assistant Connection.")
  )
  replacementProvider, replacementRoom = 42, 8
  T.eq(
    "a replacement in another room cannot copy settings",
    copy(args),
    refused("The new driver is in a different room from the original.")
  )
  replacementRoom = 7
  Properties["Button behavior"] = "Load only"
  T.eq(
    "an installer's Button behavior is kept",
    copy(args),
    refused("The new driver’s Button behavior was changed to Load only, so Quick Setup left it.")
  )
  Properties["Button behavior"], Properties["LED Behavior"] = "Automatic", "Always On"
  T.eq(
    "an installer's LED Behavior is kept",
    copy(args),
    refused("The new driver’s LED Behavior was changed to Always On, so Quick Setup left it.")
  )
  Properties["LED Behavior"] = "Use Device Setting"
  T.eq("no refusal changed a setting", updates, 0)
  for setting, kept in pairs({ ["Button behavior"] = "Automatic", ["LED Behavior"] = "Use Device Setting" }) do
    UpdateProperty = function(key, value)
      Properties[key] = key == setting and kept or value
    end
    T.eq(
      "a " .. setting .. " the driver does not keep is reported",
      copy(args),
      refused("The new driver did not keep the copied settings.")
    )
    Properties["Button behavior"], Properties["LED Behavior"] = "Automatic", "Use Device Setting"
  end
  UpdateProperty = function(key, value)
    Properties[key] = value
  end
  T.eq("copies settings without selecting a target", copy(args), "<upgrade>copied</upgrade>")
  T.eq(
    "preserves the mapped button and LED modes",
    { Properties["Button behavior"], Properties["LED Behavior"], owner.config },
    { "Control device and report presses", "Follow Load (Inverted)" }
  )
  T.eq("copy can safely be repeated for the same staged replacement", copy(args), "<upgrade>copied</upgrade>")
  Properties["Button behavior"], Properties["LED Behavior"] = oldMode, oldLED
  project.device, GetDeviceProperties, UpdateProperty = getDevice, getProperties, update
end

T.section("a replacement's status comes from its own selection")
do
  fixture("106")
  local function status(entity)
    return UIR.HA_SWITCH_UPGRADE_STATUS({ ENTITY = entity })
  end
  T.eq("a blank Switch can take the original's device", status("switch.hall"), "<upgrade>blank</upgrade>")
  T.eq("an invalid device is unknown", status("not an entity"), "<upgrade>unknown</upgrade>")
  owner.pending = { key = "switch.hall" }
  T.eq("a Switch still choosing a device is unknown", status("switch.hall"), "<upgrade>unknown</upgrade>")
  owner.pending = nil
  owner.config = { key = "switch.other", controlled_load = { entity_id = "switch.other" } }
  T.eq("a Switch on another device is occupied", status("switch.hall"), "<upgrade>occupied</upgrade>")
  owner.config = { key = "event.hall", gesture_entity_id = "event.hall" }
  T.eq("a buttons-only Switch is occupied", status("switch.hall"), "<upgrade>occupied</upgrade>")
  owner.config = { key = "switch.hall", controlled_load = { entity_id = "switch.hall" } }
  T.eq("a Switch with the device and feedback is ready", status("switch.hall"), "<upgrade>ready</upgrade>")
  readiness.available = false
  T.eq("a Switch with the device but no feedback is matching", status("switch.hall"), "<upgrade>matching</upgrade>")
end

T.section("Light assessment resolves the protocol and proxy")
for _, ver in ipairs({ "106", "1" }) do
  fixture(ver)
  local oldLookup, oldData = C4.GetDevices, C4.GetDeviceData
  C4.GetDevices = function(_, filter)
    if filter.DeviceIds == "61" then
      return { [61] = { protocol = { [60] = {} } } }
    end
    return {
      [60] = {
        deviceName = "Desk light",
        roomName = "Office",
        roomId = 10,
        driverFileName = "HA.Light.c4z",
        proxies = { [61] = { driverFileName = "light_v2.c4i" } },
      },
    }
  end
  C4.GetDeviceData = function(_, _, tag)
    return ({ manufacturer = "BP", model = "HA Light", version = ver })[tag]
  end
  local restoreBindings = fixtures.deviceBindings(function(id)
    if id ~= 60 then
      return {}
    end
    local bindings = {}
    for _, port in ipairs({ 999, 5001, 200, 201, 202, 203, 204, 205 }) do
      if ver == "1" or (port ~= 203 and port ~= 204 and port ~= 205) then
        bindings[port] = {
          class = port == 999 and "HA_DEVICE" or port == 5001 and "LIGHT_V2" or "BUTTON_LINK",
          provider = port ~= 999 and not (port >= 203 and port <= 205),
        }
      end
    end
    return bindings
  end)
  local r = assessment.assess(61)
  T.eq(
    "source metadata, topology and proxy match exact Light source",
    { r.id, r.family, r.version, r.interfaces, r.proxies[1].id },
    { 60, "light", ver, true, 61 }
  )
  C4.GetDevices, C4.GetDeviceData = oldLookup, oldData
  restoreBindings()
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
