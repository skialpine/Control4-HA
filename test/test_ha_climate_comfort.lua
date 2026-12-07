local T = require("testlib")
local fixtures = require("ha_fixtures")
local F = require("c4_fixtures")
local codec = require("ha.codec")
local contract = require("ha.contract")
local deferred = require("deferred")
local endpointServices = require("ha.endpoint-services")
local endpointState = require("ha.endpoint-state")
local operations = require("ha.operations")
local persist = require("lib.persist")
require("drivers-common-public.global.handlers")

local clock = F.virtualClock()
local rig, ready
function C4:UpdateProperty(name, value)
  Properties[name] = value
end
local lists = {}
function C4:UpdatePropertyList(name, value)
  lists[name] = value
end

local defaults = {
  ["Comfort Status"] = "",
  ["Scheduling Enabled"] = "False",
  ["Hold Modes Enabled"] = "False",
  ["Clear Hold Entity ID"] = "",
  ["Humidifier Entity ID"] = "",
  ["Mode States Enabled"] = "False",
  ["Mode Selection Entity ID"] = "",
  ["Home Mode Selection"] = "",
  ["Away Mode Selection"] = "",
  ["Sleep Mode Selection"] = "",
  ["Display Precision"] = "1.0",
  ["Setpoint Precision"] = "1.0",
}

local function reset(properties, keepPersisted)
  for name, value in pairs(defaults) do
    Properties[name] = value
  end
  for name, value in pairs(properties or {}) do
    Properties[name] = value
  end
  if not keepPersisted then
    for _, key in ipairs({
      "HA.Thermostat.Hold",
      "HA.Thermostat.Presets",
      "HA.Thermostat.RemoteSensor",
      "RemoteSensorInUse",
      "RemoteReading",
      "thermostat_scale",
      "Presets",
      "Schedule",
      "ScheduledPreset",
    }) do
      persist:set(key, nil)
    end
  end
  lists = {}
end

local function thermostat(properties, keepPersisted)
  reset(properties, keepPersisted)
  ready = { ["climate.hall"] = true }
  rig = fixtures.adapter("ha.climate-adapter", "climate.hall", {
    ready = function()
      return ready
    end,
    bind = false,
  })
  local owner = rig.owner
  owner.reselect = function()
    owner.reselected = (owner.reselected or 0) + 1
  end
  rig.bind()
  -- Each thermostat's report reaches that thermostat, even after another is made.
  local send = rig.send
  local function report(kind, entity, state, attributes)
    send(kind, state, attributes, entity)
  end
  return owner, report
end

local function lastNote(command)
  return rig.lastNote(command)
end

-- The XML of the last notification of a kind, as text, so a missing one fails
-- the assertion instead of aborting the run.
local function noteXml(command)
  return tostring((lastNote(command) or {}).XML)
end

local function lastRequest()
  return rig.lastRequest()
end

local function climate(overrides)
  local attrs = {
    temperature_unit = "°C",
    supported_features = 1 + 2 + 8 + 16,
    hvac_modes = codec.array({ "off", "heat", "cool", "heat_cool" }),
    hvac_action = "idle",
    fan_modes = codec.array({ "auto", "high" }),
    fan_mode = "auto",
    preset_modes = codec.array({ "eco", "comfort" }),
    preset_mode = "comfort",
    current_temperature = 21,
    min_temp = 7,
    max_temp = 35,
    target_temp_step = 0.5,
    temperature = 21,
    target_temp_low = 19,
    target_temp_high = 24,
  }
  for key, value in pairs(overrides or {}) do
    attrs[key] = value
  end
  return attrs
end

local selector = { options = codec.array({ "Home", "Away", "Sleep", "Vacation" }) }

T.section("Shared helper scope: helper domains, services and projections")
T.eq("A select helper is an auxiliary domain", contract.auxiliaryDomain("select.hall_mode"), "select")
T.eq("An input button is an auxiliary domain", contract.auxiliaryDomain("input_button.hall_clear"), "input_button")
T.eq("A climate endpoint is not a helper", contract.auxiliaryDomain("climate.hall"), nil)
T.truthy("A never-pressed button counts as available", contract.reportsAvailable("button.hall_clear", "unknown"))
T.falsy("An unknown selector is not available", contract.reportsAvailable("select.hall_mode", "unknown"))
T.falsy("An unavailable button is not available", contract.reportsAvailable("button.hall_clear", "unavailable"))
T.truthy("Selecting an option is allowed", endpointServices.allowed("select", "select_option", { option = "Away" }))
T.falsy("A select cannot be given another service", endpointServices.allowed("select", "select_next", {}))
T.truthy("A button press takes no data", endpointServices.allowed("button", "press", {}))
T.falsy("A button press with data is rejected", endpointServices.allowed("button", "press", { entity_id = "x" }))
T.truthy(
  "A temperature request may set the mode atomically",
  endpointServices.allowed("climate", "set_temperature", { temperature = 21, hvac_mode = "heat" })
)
local built = operations.build(
  "service",
  "input_select.hall_mode",
  codec.object({ action = "select_option", parameters = codec.object({ option = "Away" }) })
)
T.eq("The Coordinator builds an exact helper request", {
  built.domain,
  built.service,
  built.target.entity_id,
}, { "input_select", "select_option", "input_select.hall_mode" })
local projected = endpointState.project(
  codec.object({
    entity_id = "select.hall_mode",
    state = "Away",
    attributes = codec.object({ options = codec.array({ "Home", "Away" }), friendly_name = "Hall", icon = "mdi:x" }),
  }),
  "select"
)
T.eq("A selector crosses with only its options and choice", {
  projected.state,
  projected.attributes.icon,
  #projected.attributes.options,
}, { "Away", nil, 2 })
local strayChoice = endpointState.project(
  codec.object({
    entity_id = "select.hall_mode",
    state = "Hidden",
    attributes = codec.object({ options = codec.array({ "Home" }) }),
  }),
  "select"
)
T.eq("A choice outside the options is reported as unknown", strayChoice.state, "unknown")

T.section("Hold modes follow the installer's options and survive a reload")
local owner, report = thermostat()
report("snapshot", "climate.hall", "heat", climate())
T.eq(
  "Without holds or scheduling only Permanent is offered",
  lastNote("ALLOWED_HOLD_MODES_CHANGED"),
  { MODES = "Permanent" }
)
T.falsy("An unoffered hold is refused", ReceivedFromProxy(5001, "SET_MODE_HOLD", { MODE = "2 Hours" }))
owner:destroy()

owner, report = thermostat({ ["Hold Modes Enabled"] = "True", ["Clear Hold Entity ID"] = "button.hall_clear" })
ready["button.hall_clear"] = true
T.eq("The clear-hold button joins the driver's scope", owner:auxiliaries(), { "button.hall_clear" })
report("snapshot", "climate.hall", "heat", climate())
report("snapshot", "button.hall_clear", "unknown")
T.eq("Hold modes are offered", lastNote("ALLOWED_HOLD_MODES_CHANGED"), { MODES = "Off,Permanent,2 Hours,4 Hours" })
T.truthy("A two-hour hold is accepted", ReceivedFromProxy(5001, "SET_MODE_HOLD", { MODE = "2 Hours" }))
T.eq("The native hold mode follows", lastNote("HOLD_MODE_CHANGED"), { MODE = "2 Hours" })
T.eq("A timed hold presses nothing yet", #rig.requests, 0)
clock.run(3600000)
owner:destroy()
-- Reload halfway through the hold.
owner, report = thermostat({ ["Hold Modes Enabled"] = "True", ["Clear Hold Entity ID"] = "button.hall_clear" }, true)
ready["button.hall_clear"] = true
T.eq("The reloaded driver resumes the timed hold", lastNote("HOLD_MODE_CHANGED"), { MODE = "2 Hours" })
report("snapshot", "climate.hall", "heat", climate())
report("snapshot", "button.hall_clear", "2026-11-27T10:00:00+00:00")
clock.run(3599000)
T.eq("The hold has not expired early", #rig.requests, 0)
clock.run(2000)
T.eq("Expiry presses the selected clear-hold button", {
  lastRequest().domain,
  lastRequest().service,
  lastRequest().target.entity_id,
}, { "button", "press", "button.hall_clear" })
T.eq("Expiry returns the hold to Off", lastNote("HOLD_MODE_CHANGED"), { MODE = "Off" })
rig.results = {}
rig.requests[#rig.requests].promise:resolve({})
T.eq("The automatic press reports nothing to Last Command Result", rig.results, {})
local presses = #rig.requests
T.truthy("A manual setpoint is sent", ReceivedFromProxy(5001, "SET_SETPOINT_SINGLE", { CELSIUS = 22 }))
T.eq(
  "Without scheduling a manual change becomes a permanent hold",
  lastNote("HOLD_MODE_CHANGED"),
  { MODE = "Permanent" }
)
T.eq("The manual change does not press clear hold", #rig.requests, presses + 1)
owner:destroy()

T.section("The library migrates an existing preset and skips its scheduled event during a timed hold")
persist:set("HA.Thermostat.Presets", codec.encode({ Night = { single_setpoint_c = "19" } }))
owner, report = thermostat({ ["Scheduling Enabled"] = "True" }, true)
report("snapshot", "climate.hall", "heat", climate())
T.eq("The old preset is read into the library", owner.thermostat.presets:get("Night"), { single_setpoint_c = "19" })
T.truthy("Start a two-hour hold", ReceivedFromProxy(5001, "SET_MODE_HOLD", { MODE = "2 Hours" }))
T.falsy("A held schedule event is skipped", ReceivedFromProxy(5001, "SET_EVENT", { PRESET = "Night" }))
clock.run(7200001)
T.eq("Expiry does not replay the skipped event", #rig.requests, 0)
T.truthy("The next event is accepted", ReceivedFromProxy(5001, "SET_EVENT", { PRESET = "Night" }))
T.eq("It applies the migrated setpoint", lastRequest().service_data, { temperature = 19 })
local revisedPreset = '<presets><preset name="Night" preset_fields="'
  .. "&lt;field id=&quot;single_setpoint_c&quot; value=&quot;22&quot;/&gt;"
  .. '"/></presets>'
local requestsBeforeSave = #rig.requests
T.truthy("The active preset can be edited", ReceivedFromProxy(5001, "SET_PRESETS", { XML = revisedPreset }))
T.eq("Saving the active preset does not change the HA setpoint", #rig.requests, requestsBeforeSave)
T.eq("The prior driver can read the saved edit", codec.storedObject(persist:get("HA.Thermostat.Presets")).Night, {
  single_setpoint_c = "22",
})
owner:destroy()

T.section("A missing clear-hold button leaves holds working and retries")
owner, report = thermostat({ ["Hold Modes Enabled"] = "True", ["Clear Hold Entity ID"] = "button.hall_clear" })
report("snapshot", "climate.hall", "heat", climate())
T.truthy("Off is still accepted", ReceivedFromProxy(5001, "SET_MODE_HOLD", { MODE = "Off" }))
T.eq("No press is sent to an unavailable button", #rig.requests, 0)
T.truthy("The installer sees why", Properties["Comfort Status"]:find("clear%-hold button is unavailable") ~= nil)
T.truthy("Thermostat control still works", ReceivedFromProxy(5001, "SET_MODE_HVAC", { MODE = "Cool" }))
ready["button.hall_clear"] = true
report("snapshot", "button.hall_clear", "unknown")
T.eq("The deferred clear is pressed when the button reports", lastRequest().service, "press")
T.eq("The status clears", Properties["Comfort Status"], "")
owner:destroy()

T.section("The mode selector maps Home, Away and Sleep and refuses ambiguity")
local modeProperties = {
  ["Mode States Enabled"] = "True",
  ["Mode Selection Entity ID"] = "select.hall_mode",
  ["Home Mode Selection"] = "Home",
  ["Away Mode Selection"] = "Away",
  ["Sleep Mode Selection"] = "Sleep",
}
owner, report = thermostat(modeProperties)
ready["select.hall_mode"] = true
report("snapshot", "climate.hall", "heat", climate())
T.eq("Before the helper reports only HA presets are offered", GetCommandParamList("Set Comfort Setting", "Mode"), {
  "eco",
  "comfort",
})
report("snapshot", "select.hall_mode", "Home", selector)
T.eq("Mapped names come first in BP's order", GetCommandParamList("Set Comfort Setting", "Mode"), {
  "Away",
  "Home",
  "Sleep",
  "eco",
  "comfort",
})
T.eq("Each mapping lists the helper's options", lists["Away Mode Selection"], "Home,Away,Sleep,Vacation")
T.truthy("A saved BP script selects Away", ExecuteCommand("Set Comfort Setting", { Mode = "Away" }))
T.eq("Away selects the mapped option on the helper only", {
  lastRequest().domain,
  lastRequest().service_data,
  lastRequest().target.entity_id,
}, { "select", { option = "Away" }, "select.hall_mode" })
T.truthy("A preset name still sets the HA preset", ExecuteCommand("Set Comfort Setting", { Mode = "eco" }))
T.eq("The preset goes to the thermostat", { lastRequest().domain, lastRequest().service_data }, {
  "climate",
  { preset_mode = "eco" },
})
local extras = lastNote("EXTRAS_SETUP_CHANGED").XML
T.contains("Navigator offers the comfort list", extras, 'command="THERMOSTAT_EXTRA_comfortSwitch"')
T.contains("Navigator offers HA presets", extras, 'value="eco"')
T.truthy(
  "The current helper option shows as Home",
  lastNote("EXTRAS_STATE_CHANGED").XML:find('id="comfortSwitch" value="Home"', 1, true) ~= nil
)
T.truthy("Navigator can choose Sleep", ReceivedFromProxy(5001, "EXTRAS_CHANGE_COMFORT", { value = "Sleep" }))
T.eq("Sleep selects its option", lastRequest().service_data, { option = "Sleep" })
T.truthy("Navigator can choose a preset", ReceivedFromProxy(5001, "SELECT_HA_PRESET_MODE", { value = "eco" }))
local beforeUnknown = #rig.requests
T.falsy(
  "A name that is neither mapped nor a preset is refused",
  ExecuteCommand("Set Comfort Setting", { Mode = "turbo" })
)
T.eq(
  "and lists the thermostat's presets",
  Variables["Last Command Result"],
  "turbo is not a preset this thermostat offers. Choose one of: eco, comfort."
)
T.falsy(
  "An unknown comfort setting is refused",
  ReceivedFromProxy(5001, "EXTRAS_CHANGE_COMFORT", { value = "Vacation" })
)
T.eq(
  "and lists the mapped settings",
  Variables["Last Command Result"],
  "Vacation is not a comfort setting this thermostat offers. Choose one of: Away, Home, Sleep."
)
T.eq("Neither refusal sends anything", #rig.requests, beforeUnknown)
report("state", "select.hall_mode", "unavailable", selector)
T.eq("A lost helper withdraws only its comfort names", GetCommandParamList("Set Comfort Setting", "Mode"), {
  "eco",
  "comfort",
})
T.falsy(
  "The lost helper cannot be commanded",
  ExecuteCommand("Set Comfort Setting", { Mode = "Away" }) == true and lastRequest().domain == "select"
)
T.truthy(
  "The status names the affected feature",
  Properties["Comfort Status"]:find("mode selection helper is unavailable") ~= nil
)
T.falsy("Navigator's comfort choice is refused", ReceivedFromProxy(5001, "EXTRAS_CHANGE_COMFORT", { value = "Away" }))
T.eq(
  "and says the helper is unavailable",
  Variables["Last Command Result"],
  "The mode selection helper is unavailable. Check it in Home Assistant, then try again."
)
T.truthy("Setpoints still work without the helper", ReceivedFromProxy(5001, "SET_SETPOINT_SINGLE", { CELSIUS = 22 }))
T.eq("The setpoint reaches the thermostat", lastRequest().service_data, { temperature = 22 })
report("state", "select.hall_mode", "Away", selector)
Properties["Sleep Mode Selection"] = "Away"
OnPropertyChanged("Sleep Mode Selection")
T.eq("Two names on one option are refused", GetCommandParamList("Set Comfort Setting", "Mode"), { "eco", "comfort" })
T.truthy("The installer is asked to fix the mapping", Properties["Comfort Status"]:find("same helper option") ~= nil)
Properties["Mode Selection Entity ID"] = "select.other_mode"
OnPropertyChanged("Mode Selection Entity ID")
T.eq("Changing the helper resubscribes without rebinding", owner.reselected, 1)
T.eq("The new helper is in scope", owner:auxiliaries(), { "select.other_mode" })
report("state", "select.hall_mode", "Home", selector)
T.eq("The previous helper's reports are ignored", lastNote("EXTRAS_STATE_CHANGED").XML:find("Home", 1, true), nil)
Properties["Mode Selection Entity ID"] = "light.hall"
OnPropertyChanged("Mode Selection Entity ID")
T.eq("A helper outside the selector domains is never used", owner:auxiliaries(), {})
owner:destroy()

T.section("Schedule preset limits stay inside the thermostat's range")
do
  local fieldsXml = require("ha.climate-comfort").presetFieldsXml({
    unit = "C",
    minimum = 7,
    maximum = 35,
    canSingle = true,
    hvac = { keys = {} },
    fans = { keys = {} },
    presets = { keys = {} },
    swings = { keys = {} },
  }, {
    convert = function(value, from, to)
      return from == to and value or value * 9 / 5 + 32
    end,
    resolution = function()
      return 1
    end,
  })
  -- 7 °C is 44.6 °F and 35 °C is 95 °F.
  T.truthy(
    "the Fahrenheit field rounds the minimum up, never below 7 °C",
    fieldsXml:find('id="single_setpoint_f" type="number" label="Setpoint" min="45" max="95"', 1, true)
  )
  T.truthy(
    "an exact limit is kept",
    fieldsXml:find('id="single_setpoint_c" type="number" label="Setpoint" min="7" max="35"', 1, true)
  )
end

T.section("Schedule presets apply as one exact request and respect holds")
owner, report = thermostat({ ["Scheduling Enabled"] = "True", ["Hold Modes Enabled"] = "True" })
report("snapshot", "climate.hall", "heat", climate())
T.eq("Scheduling is advertised", lastNote("DYNAMIC_CAPABILITIES_CHANGED").CAN_PRESET_SCHEDULE, "true")
local fields = lastNote("PRESET_FIELDS_CHANGED").XML
T.contains("Preset fields include the HA modes", fields, 'value="heat_cool"')
T.contains("Preset fields include both bounds", fields, 'id="heat_setpoint_f"')
T.contains("Preset fields include the fan", fields, 'id="fan_mode"')
T.truthy(
  "Preset fields use the thermostat's step",
  fields:find('res="0.5"', 1, true) == nil and fields:find('res="1"', 1, true) ~= nil
)
local presetXml = '<presets><preset name="Morning &amp; Day" preset_fields="'
  .. "&lt;field id=&quot;hvac_mode&quot; value=&quot;heat_cool&quot;/&gt;"
  .. "&lt;field id=&quot;heat_setpoint_f&quot; value=&quot;68&quot;/&gt;"
  .. "&lt;field id=&quot;cool_setpoint_f&quot; value=&quot;77&quot;/&gt;"
  .. "&lt;field id=&quot;fan_mode&quot; value=&quot;high&quot;/&gt;"
  .. "&lt;field id=&quot;script&quot; value=&quot;rm&quot;/&gt;"
  .. '"/></presets>'
T.truthy("The proxy's presets are saved", ReceivedFromProxy(5001, "SET_PRESETS", { XML = presetXml }))
T.eq("Unknown preset fields are dropped", owner.thermostat.presets:get("Morning & Day").script, nil)
T.truthy("A Permanent hold blocks scheduled events", lastNote("HOLD_MODE_CHANGED").MODE ~= "Off")
T.falsy(
  "A scheduled event during a hold is skipped",
  ReceivedFromProxy(5001, "SET_EVENT", { PRESET = "Morning & Day" })
)
T.eq("Nothing is sent during the hold", #rig.requests, 0)
ReceivedFromProxy(5001, "SET_MODE_HOLD", { MODE = "Off" })
T.truthy(
  "The schedule applies once the hold is off",
  ReceivedFromProxy(5001, "SET_EVENT", { PRESET = "Morning & Day" })
)
T.eq("Mode and converted bounds go in one request", { rig.requests[1].rpc.service, rig.requests[1].rpc.service_data }, {
  "set_temperature",
  { hvac_mode = "heat_cool", target_temp_low = 20, target_temp_high = 25 },
})
T.eq("The fan mode waits for Home Assistant to accept the temperature", #rig.requests, 1)
rig.requests[1].promise:resolve({})
T.eq("The preset's fan mode follows", { rig.requests[2].rpc.service, rig.requests[2].rpc.service_data }, {
  "set_fan_mode",
  { fan_mode = "high" },
})
T.eq("The native preset name is confirmed", lastNote("PRESET_CHANGED"), { NAME = "Morning & Day" })
T.truthy(
  "A manual change under a schedule keeps hold Off",
  ReceivedFromProxy(5001, "SET_SETPOINT_SINGLE", { CELSIUS = 21 }) and lastNote("HOLD_MODE_CHANGED").MODE == "Off"
)
T.falsy("An unknown preset is refused", ReceivedFromProxy(5001, "SET_PRESET", { NAME = "Missing" }))
local beforeRejected = #rig.requests
rig.results = {}
T.truthy("The preset applies again", ReceivedFromProxy(5001, "SET_EVENT", { PRESET = "Morning & Day" }))
rig.requests[beforeRejected + 1].promise:reject({ kind = "rejected" })
for index = beforeRejected + 2, #rig.requests do
  rig.requests[index].promise:resolve({})
end
T.eq("A refused temperature stops the preset", #rig.requests, beforeRejected + 1)
T.eq("and Last Command Result keeps the refusal", rig.results, { "rejected" })
owner:destroy()
owner, report = thermostat({ ["Scheduling Enabled"] = "True" }, true)
T.truthy("Saved presets survive a reload", owner.thermostat.presets:get("Morning & Day") ~= nil)
owner:destroy()

T.section("Disabling scheduling stops automatic preset repeats")
owner, report = thermostat({ ["Scheduling Enabled"] = "True", ["Hold Modes Enabled"] = "True" })
report("snapshot", "climate.hall", "heat", climate())
ReceivedFromProxy(5001, "SET_MODE_HOLD", { MODE = "Off" })
ReceivedFromProxy(5001, "SET_PRESETS", { XML = presetXml })
T.truthy(
  "An explicit schedule event applies the preset",
  ReceivedFromProxy(5001, "SET_EVENT", {
    PRESET = "Morning & Day",
  })
)
local date = os.date
local due = os.time() + 60
local boundary = date("*t", due)
ReceivedFromProxy(5001, "SET_EVENTS", {
  XML = ('<events><event preset="Morning &amp; Day" weekday="%d" hour="%d" minute="%d"/></events>'):format(
    boundary.wday - 1,
    boundary.hour,
    boundary.min
  ),
})
Properties["Scheduling Enabled"] = "False"
OnPropertyChanged("Scheduling Enabled")
local requests = #rig.requests
os.date = function(format)
  return date(format, due)
end
clock.run(60000)
os.date = date
T.eq("The stored boundary sends nothing while disabled", #rig.requests, requests)
T.falsy("The disabled boundary timer is stopped", owner.thermostat.events.polling)
ReceivedFromProxy(5001, "SET_PRESET", { NAME = "Morning & Day" })
T.truthy("Manual selection remains available", #rig.requests > requests)
Properties["Scheduling Enabled"] = "True"
OnPropertyChanged("Scheduling Enabled")
ReceivedFromProxy(5001, "SET_MODE_HOLD", { MODE = "Off" })
requests = #rig.requests
os.date = function(format)
  return date(format, due)
end
clock.run(60000)
os.date = date
T.truthy("Re-enabling scheduling restores automatic repeats", #rig.requests > requests)
owner:destroy()

T.section("Saving a corrected preset does not replay a refused schedule event")
owner, report = thermostat({ ["Scheduling Enabled"] = "True", ["Hold Modes Enabled"] = "True" })
report("snapshot", "climate.hall", "heat", climate())
ReceivedFromProxy(5001, "SET_MODE_HOLD", { MODE = "Off" })
local invalid = presetXml:gsub("heat_cool", "unsupported")
ReceivedFromProxy(5001, "SET_PRESETS", { XML = invalid })
T.falsy("The invalid preset is refused", ReceivedFromProxy(5001, "SET_EVENT", { PRESET = "Morning & Day" }))
T.eq("The invalid event sends nothing", #rig.requests, 0)
ReceivedFromProxy(5001, "SET_PRESETS", { XML = presetXml })
T.eq("Correcting the stored preset sends nothing", #rig.requests, 0)
T.truthy(
  "A fresh event can use the corrected preset",
  ReceivedFromProxy(5001, "SET_EVENT", {
    PRESET = "Morning & Day",
  })
)
owner:destroy()

T.section("Swing modes appear only when the thermostat reports them")
T.truthy(
  "Setting a swing mode is an allowed climate action",
  endpointServices.allowed("climate", "set_swing_mode", { swing_mode = "vertical" })
)
owner, report = thermostat({ ["Scheduling Enabled"] = "True" })
report("snapshot", "climate.hall", "heat", climate())
T.eq("Without swing support Programming offers no swing modes", GetCommandParamList("Set Swing Mode", "Mode"), {})
T.falsy("Without swing support a swing request is refused", ExecuteCommand("Set Swing Mode", { Mode = "on" }))
T.eq("Without swing support nothing is sent", #rig.requests, 0)
T.excludes("Without swing support Navigator has no swing list", noteXml("EXTRAS_SETUP_CHANGED"), "swingMode")
T.excludes("Without swing support schedule presets have no swing field", noteXml("PRESET_FIELDS_CHANGED"), "swing")
T.eq("Without swing support the swing variable is empty", Variables["Swing mode"], "")
report(
  "state",
  "climate.hall",
  "heat",
  climate({ swing_modes = codec.array({ "off", "vertical" }), swing_mode = "vertical" })
)
T.eq("Swing modes reported without feature 32 offer nothing", GetCommandParamList("Set Swing Mode", "Mode"), {})
T.falsy("Swing modes without feature 32 cannot be set", ExecuteCommand("Set Swing Mode", { Mode = "off" }))
T.excludes("Swing modes without feature 32 add no Navigator list", noteXml("EXTRAS_SETUP_CHANGED"), "swingMode")
T.eq("Swing modes without feature 32 leave the variable empty", Variables["Swing mode"], "")
T.eq("Swing modes without feature 32 send nothing", #rig.requests, 0)
report(
  "state",
  "climate.hall",
  "heat",
  climate({
    supported_features = 1 + 2 + 8 + 16 + 32,
    swing_modes = codec.array({ "off", "vertical", "both" }),
    swing_mode = "vertical",
  })
)
T.eq("Programming lists the reported swing modes", GetCommandParamList("Set Swing Mode", "Mode"), {
  "off",
  "vertical",
  "both",
})
T.eq("The swing variable shows the current mode", Variables["Swing mode"], "vertical")
T.truthy("Programming sets a reported swing mode", ExecuteCommand("Set Swing Mode", { Mode = "both" }))
T.eq("The swing mode goes to the thermostat", { lastRequest().service, lastRequest().service_data }, {
  "set_swing_mode",
  { swing_mode = "both" },
})
local swingRequests = #rig.requests
T.falsy("An unreported swing mode is refused", ExecuteCommand("Set Swing Mode", { Mode = "horizontal" }))
T.eq(
  "and lists the swing modes",
  Variables["Last Command Result"],
  "horizontal is not a swing mode this thermostat offers. Choose one of: off, vertical, both."
)
T.eq("A refused swing mode sends nothing", #rig.requests, swingRequests)
T.contains("Navigator offers the swing list", noteXml("EXTRAS_SETUP_CHANGED"), 'command="THERMOSTAT_EXTRA_swingMode"')
T.contains("Navigator shows the current swing mode", noteXml("EXTRAS_STATE_CHANGED"), 'id="swingMode" value="vertical"')
T.truthy("Navigator can choose a swing mode", ReceivedFromProxy(5001, "SELECT_HA_SWING_MODE", { value = "off" }))
T.eq("Navigator's choice reaches the thermostat", lastRequest().service_data, { swing_mode = "off" })
T.contains("Schedule presets can set the swing mode", noteXml("PRESET_FIELDS_CHANGED"), 'id="swing_mode"')
report(
  "state",
  "climate.hall",
  "heat",
  climate({
    supported_features = 1 + 2 + 8 + 16 + 32,
    swing_modes = codec.array({ "off", "Up/Down (30°)" }),
    swing_mode = "off",
  })
)
T.truthy("A punctuated swing mode can be set", ExecuteCommand("Set Swing Mode", { Mode = "Up/Down (30°)" }))
T.eq("The exact swing name reaches the thermostat", lastRequest().service_data, { swing_mode = "Up/Down (30°)" })
owner:destroy()

T.section("Home Assistant option names keep their punctuation")
owner, report = thermostat({ ["Scheduling Enabled"] = "True" })
report(
  "snapshot",
  "climate.hall",
  "heat",
  climate({
    preset_modes = codec.array({
      "Eco+",
      "Home (weekend)",
      "heat/cool",
      "Eco & Comfort",
      'Say "hi" <now>',
      "a,b",
      string.rep("x", 65),
      "tab\there",
    }),
  })
)
T.eq("Punctuated names are offered and a comma is refused", GetCommandParamList("Set Comfort Setting", "Mode"), {
  "Eco+",
  "Home (weekend)",
  "heat/cool",
  "Eco & Comfort",
  'Say "hi" <now>',
})
T.truthy("A punctuated preset can be selected", ExecuteCommand("Set Comfort Setting", { Mode = "Eco+" }))
T.eq("The exact name reaches the thermostat", lastRequest().service_data, { preset_mode = "Eco+" })
local optionRequests = #rig.requests
T.falsy("A name with a comma cannot be selected", ExecuteCommand("Set Comfort Setting", { Mode = "a,b" }))
T.eq("A refused name sends nothing", #rig.requests, optionRequests)
T.falsy(
  "A name over 64 characters cannot be selected",
  ExecuteCommand("Set Comfort Setting", { Mode = string.rep("x", 65) })
)
T.falsy(
  "A name with a control character cannot be selected",
  ExecuteCommand("Set Comfort Setting", { Mode = "tab\there" })
)
T.eq("Dropped names send nothing", #rig.requests, optionRequests)
local optionExtras = noteXml("EXTRAS_SETUP_CHANGED")
T.contains("Navigator receives an escaped ampersand", optionExtras, 'value="Eco &amp; Comfort"')
T.contains("Navigator receives escaped quotes and brackets", optionExtras, 'value="Say &quot;hi&quot; &lt;now&gt;"')
T.excludes("Navigator never receives a raw quote in a value", optionExtras, 'Say "hi"')
local escapedPreset = '<presets><preset name="Weekend" preset_fields="'
  .. "&lt;field id=&quot;preset_mode&quot; value=&quot;Eco &amp;amp; Comfort&quot;/&gt;"
  .. "&lt;field id=&quot;fan_mode&quot; value=&quot;a,b&quot;/&gt;"
  .. '"/></presets>'
ReceivedFromProxy(5001, "SET_PRESETS", { XML = escapedPreset })
T.eq(
  "A saved schedule preset keeps the exact name",
  owner.thermostat.presets:get("Weekend").preset_mode,
  "Eco & Comfort"
)
T.eq("A saved preset drops a value no thermostat list can hold", owner.thermostat.presets:get("Weekend").fan_mode, nil)
owner:destroy()

T.section("A remote temperature sensor replaces only the displayed temperature")
owner, report = thermostat()
report("snapshot", "climate.hall", "heat", climate())
T.eq(
  "The thermostat's own reading is shown first",
  lastNote("TEMPERATURE_CHANGED"),
  { TEMPERATURE = "21", SCALE = "C" }
)
T.truthy("The proxy can select the remote sensor", ReceivedFromProxy(5001, "SET_REMOTE_SENSOR", { IN_USE = "True" }))
T.eq("The selection is confirmed", lastNote("REMOTE_SENSOR_CHANGED"), { IN_USE = "true" })
T.eq(
  "The prior driver can read the selection",
  codec.storedObject(persist:get("HA.Thermostat.RemoteSensor")).inUse,
  true
)
ReceivedFromProxy(1, "VALUE_CHANGED", { FAHRENHEIT = 68 })
T.eq("The sensor reading is converted to the thermostat's scale", lastNote("TEMPERATURE_CHANGED"), {
  TEMPERATURE = "20",
  SCALE = "C",
})
report("state", "climate.hall", "heat", climate({ current_temperature = 23 }))
T.eq("The thermostat's reading no longer replaces the sensor", lastNote("TEMPERATURE_CHANGED").TEMPERATURE, "20")
ReceivedFromProxy(1, "VALUE_UNAVAILABLE", {})
T.eq("Losing the sensor falls back to the thermostat", lastNote("TEMPERATURE_CHANGED").TEMPERATURE, "23")
local noTemperature = climate()
noTemperature.current_temperature = nil
report("state", "climate.hall", "heat", noTemperature)
T.eq(
  "Without a reading the temperature display is hidden",
  lastNote("DYNAMIC_CAPABILITIES_CHANGED").HAS_TEMPERATURE,
  "false"
)
ReceivedFromProxy(1, "VALUE_CHANGED", { FAHRENHEIT = 68 })
T.eq("A remote-only reading enables the display", lastNote("DYNAMIC_CAPABILITIES_CHANGED").HAS_TEMPERATURE, "true")
ReceivedFromProxy(1, "VALUE_CHANGED", { CELSIUS = 32767 })
T.eq("A sensor placeholder cannot replace the last reading", lastNote("TEMPERATURE_CHANGED").TEMPERATURE, "20")
ReceivedFromProxy(1, "VALUE_UNAVAILABLE", {})
T.eq("Losing the sole reading hides the display", lastNote("DYNAMIC_CAPABILITIES_CHANGED").HAS_TEMPERATURE, "false")
owner:destroy()
owner, report = thermostat(nil, true)
local asked = {}
for _, note in ipairs(rig.notes) do
  if note.command == "GET_SENSOR_VALUE" then
    asked[#asked + 1] = note.binding
  end
end
T.eq("A reload asks the saved remote sensor for its reading", asked, { 1 })
owner:destroy()

T.section("Fahrenheit and Celsius: readings keep the thermostat's unit, the display scale is the user's")
local function fahrenheitClimate(overrides)
  local attrs = climate({
    temperature_unit = "°F",
    current_temperature = 72,
    min_temp = 45,
    max_temp = 95,
    target_temp_step = 1,
    target_temp_low = 68,
    target_temp_high = 76,
  })
  for key, value in pairs(overrides or {}) do
    attrs[key] = value
  end
  return attrs
end
-- A US project with an untouched proxy: the display follows the project scale.
ShimSetTemperatureScale("FAHRENHEIT")
owner, report = thermostat()
report("snapshot", "climate.hall", "heat_cool", fahrenheitClimate())
T.eq("A Fahrenheit project displays in Fahrenheit", lastNote("SCALE_CHANGED"), { SCALE = "F" })
T.eq("A Fahrenheit reading stays in Fahrenheit", lastNote("TEMPERATURE_CHANGED"), { TEMPERATURE = "72", SCALE = "F" })
T.eq("Fahrenheit setpoints stay in Fahrenheit", {
  lastNote("HEAT_SETPOINT_CHANGED"),
  lastNote("COOL_SETPOINT_CHANGED"),
}, { { SETPOINT = "68", SCALE = "F" }, { SETPOINT = "76", SCALE = "F" } })
report("state", "climate.hall", "heat_cool", fahrenheitClimate({ current_temperature = 71.5 }))
T.eq("A fractional Fahrenheit reading is never rounded through Celsius", lastNote("TEMPERATURE_CHANGED"), {
  TEMPERATURE = "71.5",
  SCALE = "F",
})
T.truthy("A Fahrenheit command is accepted", ReceivedFromProxy(5001, "SET_SETPOINT_HEAT", { FAHRENHEIT = 70 }))
T.eq("A Fahrenheit command reaches a Fahrenheit thermostat exactly", lastRequest().service_data, {
  target_temp_low = 70,
  target_temp_high = 76,
})
rig.requests[#rig.requests].promise:resolve({})
report("state", "climate.hall", "heat_cool", fahrenheitClimate({ target_temp_low = 70 }))
T.truthy("A Celsius command is accepted", ReceivedFromProxy(5001, "SET_SETPOINT_COOL", { CELSIUS = 25 }))
T.eq("A Celsius command is converted and stepped for a Fahrenheit thermostat", lastRequest().service_data, {
  target_temp_low = 70,
  target_temp_high = 77,
})
rig.requests[#rig.requests].promise:resolve({})
owner:destroy()
ShimResetTemperatureScale()

-- A Celsius thermostat shown in Fahrenheit because the user chose it on the proxy.
local proxyId = 12346
C4:Bind(C4:GetDeviceID(), 5001, proxyId, 5001, "THERMOSTAT")
ShimSetDevices({ [proxyId] = { variables = { ["1100"] = { name = "SCALE", value = "FAHRENHEIT" } } } })
owner, report = thermostat()
report("snapshot", "climate.hall", "heat", climate())
T.eq("The scale chosen on the proxy outranks the project", lastNote("SCALE_CHANGED"), { SCALE = "F" })
T.eq("A Celsius reading stays in Celsius", lastNote("TEMPERATURE_CHANGED"), { TEMPERATURE = "21", SCALE = "C" })
T.eq(
  "The proxy keeps its existing upper reading limit",
  lastNote("DYNAMIC_CAPABILITIES_CHANGED").TEMPERATURE_MAX_C,
  "150"
)
local highReading = climate()
highReading.current_temperature = 110
report("snapshot", "climate.hall", "heat", highReading)
T.eq("A reading within the existing limit is still published", lastNote("TEMPERATURE_CHANGED"), {
  TEMPERATURE = "110",
  SCALE = "C",
})
local scaleNotes = #rig.notes
OnWatchedVariableChanged(proxyId, 1100, "CELSIUS")
T.eq("An unchanged proxy scale sends nothing", #rig.notes, scaleNotes)
ShimSetDevices({ [proxyId] = { variables = { ["1100"] = { name = "SCALE", value = "CELSIUS" } } } })
OnWatchedVariableChanged(proxyId, 1100, "CELSIUS")
T.eq("The driver follows a scale chosen in Navigator", lastNote("SCALE_CHANGED"), { SCALE = "C" })
T.truthy("Navigator can switch the display scale", ReceivedFromProxy(5001, "SET_SCALE", { SCALE = "FAHRENHEIT" }))
T.eq("The display switches to Fahrenheit", lastNote("SCALE_CHANGED"), { SCALE = "F" })
T.falsy("An unknown scale is refused", ReceivedFromProxy(5001, "SET_SCALE", { SCALE = "KELVIN" }))
owner:destroy()
ShimSetDevices({ [proxyId] = { variables = { ["1100"] = { name = "SCALE", value = "F" } } } })
owner, report = thermostat()
report("snapshot", "climate.hall", "heat", climate())
T.eq("An untouched proxy's bare letter is not a choice", lastNote("SCALE_CHANGED"), { SCALE = "C" })
owner:destroy()
ShimResetDevices()
ShimResetBindings()

T.section("Precision, forced state and capability publication")
owner, report = thermostat({ ["Display Precision"] = "0.1", ["Setpoint Precision"] = "0.5" })
report("snapshot", "climate.hall", "heat", climate({ target_temp_step = 0.1 }))
local caps = lastNote("DYNAMIC_CAPABILITIES_CHANGED")
T.eq("Display precision reaches the proxy, with 0.2 in Fahrenheit", {
  caps.TEMPERATURE_RESOLUTION_C,
  caps.TEMPERATURE_RESOLUTION_F,
}, { "0.1", "0.2" })
T.eq("The setpoint resolution honors the installer's coarser choice", caps.SINGLE_SETPOINT_RESOLUTION_C, "0.5")
owner:destroy()
for _, case in ipairs({ { "0.5", 0.5, 1 }, { "1.0", 0.5, 1 } }) do
  owner, report = thermostat({ ["Display Precision"] = case[1] })
  report("snapshot", "climate.hall", "heat", climate())
  caps = lastNote("DYNAMIC_CAPABILITIES_CHANGED")
  T.eq(
    "Display precision " .. case[1] .. " never sends a whole Celsius degree, which shows 0 after a reload",
    { caps.TEMPERATURE_RESOLUTION_C, caps.TEMPERATURE_RESOLUTION_F },
    { tostring(case[2]), tostring(case[3]) }
  )
  owner:destroy()
end
owner, report = thermostat({ ["Display Precision"] = "0.1", ["Setpoint Precision"] = "0.5" })
report("snapshot", "climate.hall", "heat", climate({ target_temp_step = 0.1 }))
T.eq("Presets are available on the native thermostat", lastNote("DYNAMIC_CAPABILITIES_CHANGED").CAN_PRESET, "true")
Variables.FORCED_STATE = "Heating"
OnVariableChanged("FORCED_STATE")
T.eq("Programming can force the displayed HVAC state", lastNote("HVAC_STATE_CHANGED"), { STATE = "Heating" })
local before = #rig.notes
report("state", "climate.hall", "heat", climate({ target_temp_step = 0.1 }))
T.eq("Identical feedback publishes nothing", #rig.notes, before)
report("state", "climate.hall", "heat", climate({ target_temp_step = 0.1, hvac_action = "heating" }))
T.eq("A reported action reaches the thermostat", lastNote("HVAC_STATE_CHANGED"), { STATE = "Heating" })
report("state", "climate.hall", "heat", climate({ target_temp_step = 0.1, hvac_action = "unexpected" }))
T.eq("A dropped action shows idle, not still heating", lastNote("HVAC_STATE_CHANGED"), { STATE = "Idle" })
report("state", "climate.hall", "off", climate({ target_temp_step = 0.1, hvac_action = "unexpected" }))
T.eq("Turning off without an action shows off", lastNote("HVAC_STATE_CHANGED"), { STATE = "Off" })
report("state", "climate.hall", "heat", climate({ target_temp_step = 0.1, hvac_action = "heating" }))
owner:lost("climate.hall")
report("snapshot", "climate.hall", "heat", climate({ target_temp_step = 0.1, hvac_action = "unexpected" }))
T.eq("After a lost connection, a report without an action clears heating", lastNote("HVAC_STATE_CHANGED"), {
  STATE = "Idle",
})
T.eq("The fan mode reaches the thermostat", lastNote("FAN_MODE_CHANGED"), { MODE = "auto" })
report("state", "climate.hall", "heat", climate({ target_temp_step = 0.1, fan_mode = "low" }))
T.eq("A mode outside the allowed list clears the shown fan mode", lastNote("FAN_MODE_CHANGED"), { MODE = "" })
report("state", "climate.hall", "heat", climate({ target_temp_step = 0.1, fan_mode = "auto" }))
T.eq("The available fan modes were published", lastNote("ALLOWED_FAN_MODES_CHANGED"), { MODES = "auto,high" })
local noFanOrStep = climate({ supported_features = 1 + 2 + 16 })
noFanOrStep.target_temp_step = nil
report("state", "climate.hall", "heat", noFanOrStep)
T.eq("Withdrawing fan support clears Navigator's choices", lastNote("ALLOWED_FAN_MODES_CHANGED"), { MODES = "" })
T.truthy(
  "An explicit temperature works without an advertised step",
  ReceivedFromProxy(5001, "SET_SETPOINT_SINGLE", {
    CELSIUS = 22.3,
  })
)
T.eq("The unstepped temperature arrives unchanged", lastRequest().service_data, { temperature = 22.3 })
report("state", "climate.hall", "heat", climate({ target_temp_step = 0.1, fan_mode = "auto" }))
T.eq("It shows again once Home Assistant reports it", lastNote("FAN_MODE_CHANGED"), { MODE = "auto" })
owner:destroy()
T.eq("Destroy removes the hold timer and handlers", { RFP[5001], RFP[1], OBC[1] }, { nil, nil, nil })
-- Like the predecessor, the package does not declare the reading absent.
local xml = io.open("drivers/climate/driver.xml") or io.open("../drivers/climate/driver.xml")
local declared = xml and xml:read("*a")
if xml then
  xml:close()
end
T.truthy(
  "The package declares a temperature reading statically",
  declared and declared:find("<has_temperature>true</has_temperature>", 1, true) ~= nil
)

T.section("A linked humidifier puts its humidity controls on the thermostat")
do
  local values = require("lib.values")
  local humidifierState = {
    min_humidity = 30,
    max_humidity = 60,
    current_humidity = 35,
    humidity = 45,
    action = "humidifying",
    device_class = "humidifier",
    supported_features = 1,
    available_modes = codec.array({ "auto", "manual" }),
    mode = "auto",
  }
  local metrics = require("ha.performance").shared
  metrics:reset()
  metrics:setEnabled(true)
  owner, report = thermostat({ ["Humidifier Entity ID"] = "humidifier.hall" })
  ready["humidifier.hall"] = true
  T.eq("The humidifier joins the driver's scope", owner:auxiliaries(), { "humidifier.hall" })
  report("snapshot", "climate.hall", "heat", climate())
  T.eq("Before the humidifier reports no humidity control is offered", {
    lastNote("DYNAMIC_CAPABILITIES_CHANGED").CAN_HUMIDIFY,
    lastNote("DYNAMIC_CAPABILITIES_CHANGED").HAS_HUMIDITY,
  }, { "false", "false" })
  report("snapshot", "humidifier.hall", "on", humidifierState)
  local capabilities = lastNote("DYNAMIC_CAPABILITIES_CHANGED")
  T.eq("The thermostat can humidify within the humidifier's range", {
    capabilities.CAN_HUMIDIFY,
    capabilities.HUMIDIFY_SETPOINT_MIN,
    capabilities.HUMIDIFY_SETPOINT_MAX,
    capabilities.HAS_HUMIDITY,
  }, { "true", "30", "60", "true" })
  T.eq("Its modes follow Off", lastNote("ALLOWED_HUMIDITY_MODES_CHANGED"), { MODES = "Off,Auto,Manual" })
  T.eq("The current mode shows", lastNote("HUMIDITY_MODE_CHANGED"), { MODE = "Auto" })
  T.eq("It shows humidifying", lastNote("HUMIDITY_STATE_CHANGED"), { STATE = "Humidifying" })
  T.eq("The target shows", lastNote("HUMIDIFY_SETPOINT_CHANGED"), { SETPOINT = "45" })
  T.eq("The room humidity comes from the humidifier", lastNote("HUMIDITY_CHANGED"), { HUMIDITY = "35" })
  T.eq("Programming sees the target", values:getValue("Target humidity").value, 45)
  T.truthy("A target in range is sent", ReceivedFromProxy(5001, "SET_SETPOINT_HUMIDIFY", { SETPOINT = "50" }))
  T.eq("to the humidifier", {
    lastRequest().domain,
    lastRequest().service,
    lastRequest().service_data,
    lastRequest().target.entity_id,
  }, { "humidifier", "set_humidity", { humidity = 50 }, "humidifier.hall" })
  T.eq("Its commands and reports are timed", {
    metrics:report().operations["climate.helper"].count,
    metrics:report().operations["climate.helper_feedback"].count,
  }, { 1, 1 })
  metrics:setEnabled(false)
  local count = #rig.requests
  T.falsy("A target above the range is refused", ReceivedFromProxy(5001, "SET_SETPOINT_HUMIDIFY", { SETPOINT = "70" }))
  T.eq("and nothing is sent", #rig.requests, count)
  T.eq(
    "Programming sees the accepted range",
    values:getValue("Last Command Result").value,
    "70% is outside the accepted range 30–60%."
  )
  T.truthy(
    "The saved Programming command uses the humidifier too",
    ExecuteCommand("Set Target Humidity", {
      Percent = "40",
    })
  )
  T.eq("as its target", lastRequest().target.entity_id, "humidifier.hall")
  T.truthy(
    "The legacy Humidify mode still turns on the linked humidifier",
    ReceivedFromProxy(5001, "SET_MODE_HUMIDITY", { MODE = "Humidify" })
  )
  T.eq("The linked humidifier receives turn_on", lastRequest().service, "turn_on")
  T.falsy("An unsupported humidity mode is refused", ReceivedFromProxy(5001, "SET_MODE_HUMIDITY", { MODE = "Boost" }))
  T.eq(
    "Programming gets the mode error",
    values:getValue("Last Command Result").value,
    "Boost is not a current mode. Current modes: Off,Auto,Manual."
  )
  T.truthy("Off turns the humidifier off", ReceivedFromProxy(5001, "SET_MODE_HUMIDITY", { MODE = "Off" }))
  T.eq("with its own service", { lastRequest().domain, lastRequest().service }, { "humidifier", "turn_off" })
  rig.requests[#rig.requests].promise:reject({ kind = "rejected" })
  T.eq("The humidifier's refusal is reported like the thermostat's own", rig.results[#rig.results], "rejected")
  report("state", "humidifier.hall", "unavailable", humidifierState)
  T.eq("A lost humidifier withdraws humidity control", lastNote("DYNAMIC_CAPABILITIES_CHANGED").CAN_HUMIDIFY, "false")
  T.truthy("The installer sees why", Properties["Comfort Status"]:find("humidifier is unavailable") ~= nil)
  T.truthy("Thermostat control still works", ReceivedFromProxy(5001, "SET_SETPOINT_SINGLE", { CELSIUS = 22 }))
  T.eq("The setpoint reaches the thermostat", lastRequest().service_data, { temperature = 22 })
  Properties["Humidifier Entity ID"] = "light.hall"
  OnPropertyChanged("Humidifier Entity ID")
  T.eq("Only a humidifier can be linked", owner:auxiliaries(), {})
  T.truthy("The installer is told what to enter", Properties["Comfort Status"]:find("humidifier's entity ID") ~= nil)
  owner:destroy()

  owner, report = thermostat({ ["Humidifier Entity ID"] = "humidifier.hall" })
  ready["humidifier.hall"] = true
  report("snapshot", "climate.hall", "heat", climate({ supported_features = 1 + 4, humidity = 40 }))
  report("snapshot", "humidifier.hall", "on", humidifierState)
  T.eq("The linked humidifier's modes show", lastNote("ALLOWED_HUMIDITY_MODES_CHANGED"), { MODES = "Off,Auto,Manual" })
  Properties["Humidifier Entity ID"] = ""
  OnPropertyChanged("Humidifier Entity ID")
  report("state", "climate.hall", "heat", climate({ supported_features = 1 + 4, humidity = 41 }))
  T.eq("Removing the link withdraws its modes", lastNote("ALLOWED_HUMIDITY_MODES_CHANGED"), { MODES = "" })
  T.eq("and the thermostat's own target takes over", lastNote("HUMIDIFY_SETPOINT_CHANGED"), { SETPOINT = "41" })
  owner:destroy()

  owner, report = thermostat()
  report("snapshot", "climate.hall", "heat", climate({ supported_features = 1 + 4, humidity = 40, min_humidity = 20 }))
  T.eq("A thermostat that sets humidity humidifies on its own", {
    lastNote("DYNAMIC_CAPABILITIES_CHANGED").CAN_HUMIDIFY,
    lastNote("HUMIDIFY_SETPOINT_CHANGED"),
  }, { "true", { SETPOINT = "40" } })
  T.eq("It offers no humidity modes", lastNote("ALLOWED_HUMIDITY_MODES_CHANGED"), nil)
  report(
    "state",
    "climate.hall",
    "heat",
    climate({ supported_features = 1 + 4, humidity = 40, target_humidity_step = 5 })
  )
  T.eq(
    "Its own humidity step is the resolution",
    lastNote("DYNAMIC_CAPABILITIES_CHANGED").HUMIDIFY_SETPOINT_RESOLUTION,
    "5"
  )
  T.truthy("Its target is set on the thermostat", ReceivedFromProxy(5001, "SET_SETPOINT_HUMIDIFY", { SETPOINT = "35" }))
  T.eq("with set_humidity", { lastRequest().domain, lastRequest().service_data }, { "climate", { humidity = 35 } })
  T.falsy("It has no humidity modes", ReceivedFromProxy(5001, "SET_MODE_HUMIDITY", { MODE = "Off" }))
  owner:destroy()
end

T.eq("No timer errors", clock.errors, {})
T.finish()
