local T = require("testlib")
local fixtures = require("ha_fixtures")
local clock = require("c4_fixtures").virtualClock()
local codec = require("ha.codec")
local values = require("lib.values")
local metrics = require("ha.performance").shared

-- `entity` follows a reselection, so readiness and reports track it.
local rig, entity
local function begin(module, target)
  if rig then
    rig.owner:destroy()
  end
  entity = target
  rig = fixtures.adapter(module, target, {
    unchecked = true,
    ready = function()
      return entity
    end,
  })
end

local function report(kind, state, attributes, target, updated)
  rig.send(kind, state, attributes, target or entity, updated)
end

local function value(name)
  local entry = values:getValue(name)
  return entry and entry.value
end

T.section("Binary contact initializes without replay and keeps loss separate from a closed contact")
begin("ha.binary-sensor-adapter", "binary_sensor.entry")
T.eq("no contact feedback before a snapshot", #rig.notes, 0)
T.eq("Signal Active exists before the first report, for an Alarm Panel zone", value("Signal Active"), false)
report("snapshot", "on", { device_class = "door" }, "binary_sensor.alternate")
T.eq("a foreign contact cannot publish", #rig.notes, 0)
report("snapshot", "off", { device_class = "door" })
T.eq("the existing contact polarity initializes closed", rig.notes[1], {
  binding = 1,
  command = "STATE_CLOSED",
  params = {},
  direction = "NOTIFY",
})
T.eq("a door reports a closed signal", value("State"), "Closed")
T.eq("startup leaves programming events untouched", rig.events, {})
report("state", "on", { device_class = "door" })
T.eq("transition command reaches the linked contact", rig.notes[2].command, "OPENED")
T.eq("one transition event", rig.events, { 1000 })
T.eq("active condition tests confirmed state", TestCondition("IS_ACTIVE"), true)
report("state", "on", { device_class = "occupancy" })
T.eq("an occupancy state is described by class", value("State"), "Occupied")
T.eq("class update repeats neither contact nor event", { #rig.notes, #rig.events }, { 2, 1 })
report("state", "unavailable")
T.eq("loss emits its own event without closing the contact", { #rig.notes, rig.events }, { 2, { 1000, 1002 } })
T.eq(
  "loss satisfies neither signal condition",
  { TestCondition("IS_ACTIVE"), TestCondition("IS_INACTIVE") },
  { false, false }
)
report("snapshot", "off", { device_class = "occupancy" })
T.eq(
  "reconnect sends state without replaying an edge",
  { rig.notes[3].command, #rig.events, value("State") },
  { "STATE_CLOSED", 2, "Unoccupied" }
)
OnBindingChanged(1, "CONTACT_SENSOR", true)
T.eq("a linked contact can receive current feedback on bind", rig.notes[4].command, "STATE_CLOSED")

T.section("Generic sensor infers its native connection and retains explicitly saved unit fallback")
Properties["Sensor Type"], Properties["Unit Fallback"], Properties["Reading"] = "Automatic", "None", ""
Properties["Value"], Properties["Last Updated"] = "", ""
local seconds, stamp = 1730000000, "2024-10-27T03:33:20.000+00:00"
function C4:ParseIso8601DateTime(raw, strict)
  if raw == stamp and strict then
    return {}, seconds, 0
  end
end
begin("ha.sensor-adapter", "sensor.indoor")
report("snapshot", "0", { device_class = "temperature", unit_of_measurement = "°C" }, nil, stamp)
T.eq(
  "numeric zero stays a typed value",
  { value("Numeric Reading"), value("Reading"), value("Reading Unit") },
  { 0, "0 °C", "°C" }
)
T.eq("native sensor initialization", { rig.notes[1].binding, rig.notes[1].command }, { 500, "VALUE_INITIALIZED" })
T.eq("native temperature units", { rig.notes[2].params.CELSIUS, rig.notes[2].params.FAHRENHEIT }, { 0, 32 })
T.eq(
  "legacy numeric and text variables remain typed",
  { value("SENSOR_STATE"), value("SENSOR_STATE_INT"), value("SENSOR_STATE_FLOAT") },
  { "0", 0, 0 }
)
T.eq(
  "legacy timestamp uses the reported measurement time",
  value("SENSOR_LAST_UPDATED"),
  os.date("%Y-%m-%d %H:%M:%S", seconds)
)
ReceivedFromProxy(500, "GET_SENSOR_VALUE")
T.eq("native readback resends the measured value", { rig.notes[4].binding, rig.notes[4].params.CELSIUS }, { 500, 0 })
report("state", "unknown")
T.eq(
  "unknown keeps last numeric value and clears availability",
  { value("Numeric Reading"), value("Available"), value("Reading"), value("Reading Is Numeric") },
  { 0, false, "Unavailable", false }
)
T.eq("temperature consumer sees an unavailable reading", rig.notes[5].command, "VALUE_UNAVAILABLE")
T.eq(
  "legacy text goes unknown while the previous numeric reading is retained",
  { value("SENSOR_STATE"), value("SENSOR_STATE_INT"), value("SENSOR_STATE_FLOAT") },
  { "unknown", 0, 0 }
)
T.eq("native unknown is a distinct event", rig.events, { 1002 })
report("snapshot", "68", { device_class = "temperature" })
T.eq("no guessed temperature unit", { #rig.notes, value("Reading") }, { 5, "68" })
T.eq(
  "unit fallback is offered for a confirmed temperature without units",
  rig.owner.definition.offersProperty(rig.owner, "Unit Fallback"),
  true
)
Properties["Unit Fallback"] = "Fahrenheit"
OnPropertyChanged("Unit Fallback")
T.eq(
  "setting fallback reprojects latest confirmed reading",
  { value("Reading"), rig.notes[7].params.CELSIUS },
  { "68 °F", 20 }
)
report("state", "20", { device_class = "temperature", unit_of_measurement = "°C" })
T.eq("reported unit wins over configured fallback", { value("Reading"), rig.notes[8].params.CELSIUS }, { "20 °C", 20 })
T.eq("a reported unit hides the fallback", rig.owner.definition.offersProperty(rig.owner, "Unit Fallback"), false)
T.eq("changed value or unit signals programming", rig.events, { 1002, 1000 })
report("state", "42", { device_class = "humidity", unit_of_measurement = "%" })
T.eq(
  "role change retires the old native reading",
  { rig.notes[9].binding, rig.notes[9].command },
  { 500, "VALUE_UNAVAILABLE" }
)
T.eq("humidity publication has percentage value", { rig.notes[11].binding, rig.notes[11].params.VALUE }, { 600, 42 })
T.eq(
  "the legacy reading variables follow every reading",
  { value("Sensor Value"), value("Sensor String") },
  { 42, "42" }
)
report("state", "Comfortable")
T.eq("text readings stay strings", { value("Reading"), value("Reading Is Numeric") }, { "Comfortable", false })
T.eq("a text reading updates the legacy string variable", value("Sensor String"), "Comfortable")
do
  local shown = {}
  local savedUpdate = C4.UpdateProperty
  function C4:UpdateProperty(name, text)
    shown[name] = text
  end
  report("state", "Comfortable")
  report("state", "unavailable")
  T.eq("an unavailable sensor no longer shows its last reading in Value", shown.Value, "unavailable")
  report("state", "Comfortable")
  rig.owner:lost(entity)
  T.eq("a lost connection clears Value too", shown.Value, "unavailable")
  report("state", "unknown")
  T.eq("an unknown sensor shows unknown in Value", shown.Value, "unknown")
  report("state", "Comfortable")
  C4.UpdateProperty = savedUpdate
end
T.eq("legacy Refresh Sensor requests only selected feedback", { EC.REFRESH(), rig.consumer.refreshes }, { true, 1 })
clock.run(31000)
T.eq("a fresh sensor does not poll", rig.consumer.refreshes, 1)
rig.owner:unbind()
T.eq("refresh without an endpoint is inert", { EC.REFRESH(), rig.consumer.refreshes }, { false, 1 })

T.section("Every Generic Sensor offers the legacy sensor's STATUS_SENSOR_* variables")
begin("ha.sensor-adapter", "sensor.head_temp")
rig.owner:message(
  "state",
  codec.object({
    entity_id = "sensor.head_temp",
    state = "93.5",
    last_changed = "2026-11-30T15:00:00+00:00",
    last_updated = "2026-11-30T15:00:01+00:00",
    last_reported = "2026-11-30T15:00:02+00:00",
    context = codec.object({ id = "01ABC", user_id = codec.null }),
    attributes = codec.object({
      unit_of_measurement = "°C",
      device_class = "temperature",
      friendly_name = "Head Temp",
      restored = true,
      supported_features = 0,
      options = codec.array({ "low", "high" }),
      entity_picture = "/api/sensor_proxy/head?token=secret",
      access_token = "abc123",
      ["not a name"] = "x",
    }),
  })
)
T.eq("the state, entity and times keep their legacy names and text", {
  value("STATUS_SENSOR_STATE"),
  value("STATUS_SENSOR_ENTITY_ID"),
  value("STATUS_SENSOR_LAST_CHANGED"),
  value("STATUS_SENSOR_LAST_UPDATED"),
  value("STATUS_SENSOR_LAST_REPORTED"),
  value("STATUS_SENSOR_CONTEXT_ID"),
}, {
  "93.5",
  "sensor.head_temp",
  "2026-11-30T15:00:00+00:00",
  "2026-11-30T15:00:01+00:00",
  "2026-11-30T15:00:02+00:00",
  "01ABC",
})
T.eq("each attribute keeps its legacy name and type", {
  value("STATUS_SENSOR_ATTRIBUTES_UNIT_OF_MEASUREMENT"),
  value("STATUS_SENSOR_ATTRIBUTES_DEVICE_CLASS"),
  value("STATUS_SENSOR_ATTRIBUTES_FRIENDLY_NAME"),
  value("STATUS_SENSOR_ATTRIBUTES_RESTORED"),
  value("STATUS_SENSOR_ATTRIBUTES_SUPPORTED_FEATURES"),
}, { "°C", "temperature", "Head Temp", true, 0 })
T.eq(
  "a list attribute is numbered",
  { value("STATUS_SENSOR_ATTRIBUTES_OPTIONS_1"), value("STATUS_SENSOR_ATTRIBUTES_OPTIONS_2") },
  { "low", "high" }
)
T.eq("a link that can carry a token and a credential-named attribute are left out", {
  value("STATUS_SENSOR_ATTRIBUTES_ENTITY_PICTURE"),
  value("STATUS_SENSOR_ATTRIBUTES_ACCESS_TOKEN"),
}, { nil, nil })
T.eq("a null context field reads empty", value("STATUS_SENSOR_CONTEXT_USER_ID"), "")

-- The shared driver lifecycle turns write-behind on for every family; this rig skips it.
values:setWriteBehind(60000)
local writes, persistSet = 0, PersistSetValue
PersistSetValue = function(...)
  writes = writes + 1
  return persistSet(...)
end
local function stateWith(context, attributes)
  rig.owner:message(
    "state",
    codec.object({
      entity_id = "sensor.head_temp",
      state = "94",
      last_reported = "2026-11-30T15:01:00+00:00",
      context = codec.object(context),
      attributes = codec.object(attributes or {}),
    })
  )
end
stateWith({ id = "01DEF", user_id = "u1" })
T.eq("a user's context ID is published", value("STATUS_SENSOR_CONTEXT_USER_ID"), "u1")
writes = 0
stateWith({ id = "01GHI", user_id = codec.null })
T.eq("and cleared when the next state has none", value("STATUS_SENSOR_CONTEXT_USER_ID"), "")
T.eq("a report's changed status values wait for one deferred write", writes, 0)
PersistSetValue = persistSet

local many = {}
for index = 70, 1, -1 do
  many[("a%02d"):format(index)] = index
end
stateWith({ id = "01JKL" }, many)
T.eq("beyond 64 attributes, the first 64 by name are kept", {
  value("STATUS_SENSOR_ATTRIBUTES_A01"),
  value("STATUS_SENSOR_ATTRIBUTES_A64"),
  value("STATUS_SENSOR_ATTRIBUTES_A65"),
}, { 1, 64, nil })
report("state", "unavailable")
T.eq("an unavailable sensor says so, as the legacy sensor did", value("STATUS_SENSOR_STATE"), "unavailable")

T.section("Fan power and nine discrete speeds use native commands and confirmed feedback")
ShimSetCapabilities({ discrete_levels = "9" })
begin("ha.fan-adapter", "fan.workshop")
metrics:setEnabled(true)
T.eq("fan has no control authority before the snapshot", ReceivedFromProxy(5001, "ON"), false)
local earlier = rig.results
rig.results = {}
T.eq("Cycle Up is refused before the snapshot", ReceivedFromProxy(5001, "CYCLE_SPEED_UP"), false)
T.eq("Oscillate is refused before the snapshot", ExecuteCommand("Oscillate", { Oscillation = "True" }), false)
T.eq("Set Speed is refused before the snapshot", ReceivedFromProxy(5001, "SET_SPEED", { SPEED = "2" }), false)
T.eq("and each says why in Last Command Result", rig.results, { "disconnected", "disconnected", "disconnected" })
rig.results = earlier
report("snapshot", "on", { supported_features = 48 })
T.eq(
  "a fan without speed control shows speed 1 without a percentage",
  { rig.notes[#rig.notes].params.SPEED, value("Speed Reported") },
  { 1, false }
)
T.check(
  "native fan setup reports the package's nine speeds",
  ReceivedFromProxy(5001, "GET_SETUP"):find("<speeds_count>9</speeds_count>", 1, true)
)
T.eq(
  "no runtime speed count is sent, which the fan proxy ignores",
  (function()
    for _, note in ipairs(rig.notes) do
      if note.command == "DYNAMIC_CAPABILITIES_CHANGED" then
        return note
      end
    end
  end)(),
  nil
)
ReceivedFromProxy(200, "DO_CLICK")
ReceivedFromProxy(201, "BUTTON_ACTION", { ACTION = "2" })
ReceivedFromProxy(202, "DO_RELEASE")
ReceivedFromProxy(202, "DO_CLICK")
T.eq("binary keypad routes one request per click", #rig.requests, 3)
T.eq(
  "buttons map to the supported power actions",
  { rig.requests[1].arguments.action, rig.requests[2].arguments.action, rig.requests[3].arguments.action },
  { "turn_on", "turn_off", "toggle" }
)
rig.requests[3].promise:resolve({})
rig.requests[2].promise:reject({ kind = "timeout" })
-- The click sent before the fan reported its state said why it was declined.
T.eq("an older completion cannot replace the latest request result", rig.results, { "disconnected", "accepted" })
rig.results = {}
local attributes = { supported_features = 49, percentage_step = 100 / 9, percentage = 22 }
report("state", "on", attributes)
T.check(
  "native fan setup reports nine speeds",
  ReceivedFromProxy(5001, "GET_SETUP"):find("<speeds_count>9</speeds_count>", 1, true)
)
T.eq(
  "native feedback maps percentage to reported level",
  { rig.notes[#rig.notes].params.SPEED, value("Speed Percent") },
  { 2, 22 }
)
local noteCount = #rig.notes
ReceivedFromProxy(5001, "SET_SPEED", { SPEED = "8" })
T.eq("native speed uses the HA percentage step boundary", rig.requests[4].arguments.parameters.percentage, 88)
T.eq("exact target", rig.requests[4].target, entity)
rig.requests[4].promise:resolve({})
T.eq(
  "acceptance has no immediate effect on feedback",
  { #rig.notes, value("Speed Percent"), rig.results },
  { noteCount, 22, { "accepted" } }
)
attributes.percentage = 66
report("state", "on", attributes)
T.eq(
  "device reports a different speed from the command",
  { rig.notes[#rig.notes].params.SPEED, value("Speed Percent") },
  { 6, 66 }
)
ReceivedFromProxy(5001, "CYCLE_SPEED_DOWN")
T.eq("cycle uses last confirmed speed", rig.requests[5].arguments.parameters.percentage, 55)
T.eq("optional direction is unavailable", ReceivedFromProxy(5001, "SET_DIRECTION"), nil)
T.eq("out-of-range speed is rejected locally", ReceivedFromProxy(5001, "SET_SPEED", { SPEED = "10" }), false)
T.eq("and names the fan's speeds", value("Last Command Result"), "Choose a fan speed from 0 to 9.")
-- Many fans report no percentage in a preset mode such as auto.
noteCount = #rig.notes
report("state", "on", { supported_features = 49, percentage_step = 100 / 9 })
T.eq("a fan on with no percentage keeps showing its last speed", #rig.notes, noteCount)
report("state", "off", { supported_features = 49, percentage_step = 100 / 9 })
T.eq("off shows speed zero", rig.notes[#rig.notes].params.SPEED, 0)
report("state", "on", { supported_features = 49, percentage_step = 100 / 9 })
T.eq("turned on with no percentage, it shows the preset speed, not off", rig.notes[#rig.notes].params.SPEED, 9)
T.check(
  "and reports that speed when asked",
  ReceivedFromProxy(5001, "GET_STATE"):find("<current_speed>9</current_speed>", 1, true)
)
T.truthy("Cycle Down starts from the shown speed", ReceivedFromProxy(5001, "CYCLE_SPEED_DOWN"))
T.eq("so it asks for one speed lower", rig.requests[#rig.requests].arguments.parameters.percentage, 88)
report("state", "unavailable")
rig.requests[5].promise:resolve({})
T.eq("late acceptance cannot survive endpoint loss", rig.results, { "accepted" })
T.eq("loss does not report an off speed", { value("Available"), rig.notes[#rig.notes].params.STATE }, { false, false })
T.eq("dispatch and feedback timing are distinct", {
  metrics:report().operations["fan.dispatch"].count,
  metrics:report().operations["fan.feedback"].count,
}, { 6, 7 })
rig.owner:destroy()
T.eq("destroy removes native handler", RFP[5001], nil)

T.section("Fan Programming options require relevant confirmed device capabilities")
metrics:setEnabled(false)
begin("ha.fan-adapter", "fan.workshop")
local function fanOptions()
  return GetCommandParamList("Set Fan Option", "Option")
end
local function chooseOption(option)
  return ExecuteCommand("Set Fan Option", { Option = option })
end
local reported = {
  supported_features = 48,
  oscillating = false,
  preset_modes = codec.array({ "sleep", "breeze", "sleep", false }),
  preset_mode = "sleep",
}
report("snapshot", "on", reported)
T.eq("a power-only fan offers no optional choices", fanOptions(), {})
T.eq("a stale program cannot enable an unsupported option", chooseOption("Oscillation on"), false)
T.eq("and is told the fan can't oscillate", value("Last Command Result"), "This fan can't oscillate.")
T.falsy("the legacy Oscillate command is refused too", ExecuteCommand("Oscillate", { Oscillation = "True" }))
T.eq("with the same reason", value("Last Command Result"), "This fan can't oscillate.")
T.falsy("a preset on a fan without presets is refused", chooseOption("Preset · sleep"))
T.eq("and says the fan has none", value("Last Command Result"), "This fan has no presets.")
reported.supported_features = 58
report("state", "on", reported)
T.eq(
  "optional settings are enumerated from verified state",
  fanOptions(),
  { "Oscillation on", "Oscillation off", "Preset · breeze", "Preset · sleep" }
)
T.eq(
  "confirmed optional state is available to Programming",
  { value("Oscillation state"), value("Fan preset") },
  { "Off", "sleep" }
)
T.eq("a preset outside the current list is rejected", chooseOption("Preset · unknown"), false)
T.eq(
  "and lists the presets the fan offers",
  value("Last Command Result"),
  "unknown is not a preset this fan offers. Choose one of: breeze, sleep."
)
T.falsy(
  "a legacy Oscillate value other than True or False is refused",
  ExecuteCommand("Oscillate", { Oscillation = "Yes" })
)
T.eq("and names the values", value("Last Command Result"), "Choose True or False for Oscillation.")
chooseOption("Oscillation on")
chooseOption("Preset · breeze")
T.eq(
  "exact HA oscillation request",
  { rig.requests[1].target, rig.requests[1].arguments.action, rig.requests[1].arguments.parameters },
  { entity, "oscillate", { oscillating = true } }
)
T.eq(
  "exact HA preset request",
  { rig.requests[2].target, rig.requests[2].arguments.action, rig.requests[2].arguments.parameters },
  { entity, "set_preset_mode", { preset_mode = "breeze" } }
)
rig.requests[2].promise:resolve({})
T.eq("acceptance leaves the confirmed preset alone", value("Fan preset"), "sleep")
reported.oscillating, reported.preset_mode = true, "breeze"
report("state", "on", reported)
T.eq(
  "new feedback publishes the actual settings",
  { value("Oscillation state"), value("Fan preset") },
  { "On", "breeze" }
)
report("state", "unavailable")
T.eq("an unavailable fan offers no optional choices", fanOptions(), {})
T.eq(
  "loss retires cached optional feedback",
  { value("Oscillation state"), value("Fan preset") },
  { "Unavailable", "" }
)
rig.owner:destroy()

T.section("Binary Sensor preserves contact polarity and both transitions through loss and reselection")
begin("ha.binary-sensor-adapter", "binary_sensor.window")
report("snapshot", "on", { device_class = "window" })
T.eq("initial active feedback is state only", { rig.notes[1].command, value("State"), #rig.events }, {
  "STATE_OPENED",
  "Open",
  0,
})
report("state", "off", { device_class = "window" })
report("state", "off", { device_class = "window" })
T.eq("duplicate inactive feedback cannot repeat an edge", { #rig.notes, rig.notes[2].command, rig.events }, {
  2,
  "CLOSED",
  { 1001 },
})
T.eq("closed contact is confirmed and inactive", { TestCondition("IS_AVAILABLE"), TestCondition("IS_INACTIVE") }, {
  true,
  true,
})
rig.owner:message("readiness", { entity_id = entity, transport = true, subscription = false })
rig.owner:message("failure", { entity_id = entity })
T.eq("loss is reported once without changing the contact", { TestCondition("IS_AVAILABLE"), #rig.notes, rig.events }, {
  false,
  2,
  { 1001, 1002 },
})
report("snapshot", "on", { device_class = "window" })
T.eq("reconnection initializes even if the contact moved offline", { rig.notes[3].command, #rig.events }, {
  "STATE_OPENED",
  2,
})
local retiredContact = entity
entity = "binary_sensor.leak"
rig.bind(entity)
report("state", "off", { device_class = "window" }, retiredContact)
T.eq(
  "feedback from the previous selection cannot publish",
  { value("Available"), #rig.notes, #rig.events },
  { false, 3, 2 }
)
report("snapshot", "off", { device_class = "moisture" })
T.eq("new selection initializes its class and contact", { value("State"), rig.notes[4].command }, {
  "Dry",
  "STATE_CLOSED",
})
report("state", "on", { device_class = "moisture" })
T.eq("the selected contact publishes the active edge once", { value("State"), rig.notes[5].command, rig.events }, {
  "Wet",
  "OPENED",
  { 1001, 1002, 1000 },
})
rig.owner:destroy()
T.falsy("teardown removes the contact binding callback", OBC[1])

T.section("Generic Sensor overrides, native humidity readback and malformed measurements")
Properties["Sensor Type"], Properties["Unit Fallback"] = "Humidity", "None"
begin("ha.sensor-adapter", "sensor.reading")
report("snapshot", "0", {})
T.eq("explicit humidity makes an untyped zero routable", {
  value("Reading"),
  rig.notes[2].binding,
  rig.notes[2].params.SCALE,
  rig.notes[2].params.VALUE,
}, {
  "0 %",
  600,
  "PERCENT",
  0,
})
ReceivedFromProxy(500, "GET_SENSOR_VALUE")
T.eq("an incompatible temperature readback produces no feedback", #rig.notes, 2)
ReceivedFromProxy(600, "GET_SENSOR_VALUE")
T.eq("the humidity consumer can request the current reading", { rig.notes[3].command, rig.notes[4].params.VALUE }, {
  "VALUE_INITIALIZED",
  0,
})
OnBindingChanged(600, "HUMIDITY", true)
T.eq(
  "a new humidity binding receives the current value",
  { rig.notes[5].binding, rig.notes[6].params.VALUE },
  { 600, 0 }
)
report("state", "101", { unit_of_measurement = "%" })
T.eq("out-of-range humidity retires the native reading but preserves the typed state", {
  rig.notes[7].command,
  value("Numeric Reading"),
  TestCondition("HAS_NUMERIC_READING"),
}, { "VALUE_UNAVAILABLE", 101, true })
report("state", "90", { unit_of_measurement = "ppm" })
T.eq("an incompatible unit remains a generic reading", { #rig.notes, value("Reading") }, { 7, "90 ppm" })
Properties["Sensor Type"] = "Generic"
OnPropertyChanged("Sensor Type")
report("state", "50", { device_class = "humidity", unit_of_measurement = "%" })
T.eq("an explicit Generic choice suppresses inferred humidity", { #rig.notes, value("Reading") }, { 7, "50 %" })
Properties["Sensor Type"] = "Temperature"
OnPropertyChanged("Sensor Type")
report("state", "273.15", { unit_of_measurement = "K" })
T.eq("Kelvin conversion preserves the source scale while publishing native temperature", {
  rig.notes[9].binding,
  rig.notes[9].params.CELSIUS,
  rig.notes[9].params.FAHRENHEIT,
  rig.notes[9].params.SCALE,
  rig.notes[9].params.VALUE,
}, { 500, 0, 32, "KELVIN", 273.15 })
report("state", "1e999", { unit_of_measurement = "K" })
T.eq("a non-finite measurement cannot become native feedback", {
  rig.notes[10].command,
  value("Numeric Reading"),
  TestCondition("IS_AVAILABLE"),
  TestCondition("HAS_NUMERIC_READING"),
}, { "VALUE_UNAVAILABLE", 273.15, false, false })
report("state", "broken\nreading")
T.eq("a malformed report cannot repeat a loss event", { #rig.notes, rig.events[#rig.events] }, { 10, 1002 })
report("snapshot", "18", { unit_of_measurement = "°C" })
T.eq("a fresh reading recovers the selected sensor", { rig.notes[11].command, rig.notes[12].params.CELSIUS }, {
  "VALUE_INITIALIZED",
  18,
})

T.section("Fan speed control rejects invalid requests and restores authority after reselection")
ShimSetCapabilities({ discrete_levels = "6" })
begin("ha.fan-adapter", "fan.workshop")
local speedFeature = { supported_features = 49, percentage_step = 1, percentage = 42 }
report("snapshot", "on", speedFeature)
T.check(
  "a fan with a fine percentage scale shows the package's six speeds",
  ReceivedFromProxy(5001, "GET_SETUP"):find("<speeds_count>6</speeds_count>", 1, true)
)
T.eq(
  "the native query reports the speed covering the percentage",
  ReceivedFromProxy(5001, "GET_STATE"),
  "<fan_state><current_speed>3</current_speed></fan_state>"
)
T.eq("fractional and excessive speed are refused without dispatch", {
  ReceivedFromProxy(5001, "SET_SPEED", { SPEED = "2.5" }),
  ReceivedFromProxy(5001, "SET_SPEED", { SPEED = 7 }),
  #rig.requests,
}, { false, false, 0 })
T.truthy("a valid native speed is accepted for dispatch", ReceivedFromProxy(5001, "SET_SPEED", { SPEED = 2 }))
T.eq("the speed passes as its Home Assistant percentage", rig.requests[1].arguments.parameters, {
  percentage = 33,
})
rig.requests[1].promise:reject({ kind = "rejected" })
T.eq("a rejected command leaves confirmed feedback intact", { rig.results, value("Speed Percent") }, {
  { "rejected" },
  42,
})
ExecuteCommand("Toggle")
rig.requests[2].promise:reject({ kind = "timeout" })
T.eq("Programming toggle reports timeout without moving speed", { rig.requests[2].arguments.action, rig.results }, {
  "toggle",
  { "rejected", "timeout" },
})
ReceivedFromProxy(5001, "SET_SPEED", { SPEED = 0 })
T.eq("speed zero maps to off", rig.requests[3].arguments.action, "turn_off")
local retiredFan = entity
entity = "fan.replacement"
rig.bind(entity)
rig.requests[3].promise:resolve({})
report("state", "on", speedFeature, retiredFan)
-- Turn On before the new fan reports is declined, and says so.
T.eq("changing the selection invalidates pending results and feedback", {
  rig.results,
  value("Available"),
  ExecuteCommand("Turn On"),
}, { { "rejected", "timeout", "disconnected" }, false, false })
report("snapshot", "off", { supported_features = 48 })
T.truthy("power-only fan is ready for the first command", TestCondition("IS_AVAILABLE"))
ReceivedFromProxy(5001, "SET_SPEED", { SPEED = 3 })
T.eq("any speed only turns on a fan without speed control", {
  rig.requests[4].target,
  rig.requests[4].arguments.action,
  rig.requests[4].arguments.parameters,
}, { entity, "turn_on", {} })
rig.requests[4].promise:resolve({})
T.eq("fresh acceptance stays separate from the replacement's confirmed off state", {
  rig.results[#rig.results],
  value("State"),
}, { "accepted", "Off" })
rig.owner:destroy()
T.section("A BP Fan variant keeps its speed count and full-speed buttons after an in-place update")
local persist = require("lib.persist")
local updateProperty = C4.UpdateProperty
function C4:UpdateProperty(name, value)
  Properties[name] = value
end
-- A fan on the package declaring `speeds`, first started with `entityId` saved.
local function freshFan(speeds, entityId)
  ShimSetCapabilities({ discrete_levels = tostring(speeds) })
  persist:delete("HA.Fan.SpeedsSeeded")
  Properties["Toggle and button speed"] = "Power on speed"
  Properties["Power on speed"], Properties["Speed thresholds"] = "Previous speed", ""
  Properties["Entity ID"] = entityId or ""
  begin("ha.fan-adapter", "fan.porch")
end
freshFan(3, "fan.porch")
T.eq("an updated BP fan keeps full-speed buttons", Properties["Toggle and button speed"], "Full speed")
report("snapshot", "on", { supported_features = 49, percentage_step = 100 / 6, percentage = 66 })
T.check(
  "the native setup keeps the variant's three speeds",
  ReceivedFromProxy(5001, "GET_SETUP"):find("<speeds_count>3</speeds_count>", 1, true)
)
T.eq("feedback maps to the variant's speed", rig.notes[#rig.notes].params.SPEED, 2)
ReceivedFromProxy(5001, "SET_SPEED", { SPEED = "1" })
T.eq(
  "saved speed 1 sets the same percentage the BP driver did",
  rig.requests[#rig.requests].arguments.parameters.percentage,
  33
)
ReceivedFromProxy(200, "DO_CLICK")
T.eq("the Top link turns the fan on at full speed", {
  rig.requests[#rig.requests].arguments.action,
  rig.requests[#rig.requests].arguments.parameters.percentage,
}, { "set_percentage", 100 })
ReceivedFromProxy(5001, "TOGGLE")
T.eq("Toggle turns a running fan off", rig.requests[#rig.requests].arguments.action, "turn_off")
report("state", "off", { supported_features = 49, percentage_step = 100 / 6, percentage = 0 })
ReceivedFromProxy(202, "DO_CLICK")
T.eq(
  "the Toggle link starts a stopped fan at full speed",
  rig.requests[#rig.requests].arguments.parameters.percentage,
  100
)
ReceivedFromProxy(5001, "ON")
T.eq("the proxy On still lets Home Assistant resume", rig.requests[#rig.requests].arguments.action, "turn_on")

T.section("The default package shows six speeds whatever Home Assistant reports")
freshFan(6, "fan.porch")
report("snapshot", "on", { supported_features = 49, percentage_step = 100 / 3, percentage = 66 })
T.check(
  "the native setup reports six speeds",
  ReceivedFromProxy(5001, "GET_SETUP"):find("<speeds_count>6</speeds_count>", 1, true)
)
T.eq("a percentage maps to the speed whose boundary covers it", rig.notes[#rig.notes].params.SPEED, 4)
report("state", "on", { supported_features = 49, percentage_step = 100 / 3, percentage = 40 })
T.eq("and follows a new report", rig.notes[#rig.notes].params.SPEED, 3)
T.eq("it shows the speed settings", {
  rig.owner.definition.offersProperty(rig.owner, "Speed thresholds"),
  rig.owner.definition.offersProperty(rig.owner, "Power on speed"),
  rig.owner.definition.offersProperty(rig.owner, "Toggle and button speed"),
}, { true, true, true })

T.section("Only a BP predecessor is seeded")
freshFan(6, "")
T.eq("a new suite Fan keeps the Power on speed buttons", Properties["Toggle and button speed"], "Power on speed")
Properties["Entity ID"] = "fan.porch"
begin("ha.fan-adapter", "fan.porch")
T.eq("seeding runs once, on the first start", Properties["Toggle and button speed"], "Power on speed")

T.section("An on/off package shows power only")
freshFan(1, "")
report("snapshot", "on", { supported_features = 48 })
T.check(
  "the native setup reports one speed",
  ReceivedFromProxy(5001, "GET_SETUP"):find("<speeds_count>1</speeds_count>", 1, true)
)
T.falsy("a second speed is refused", ReceivedFromProxy(5001, "SET_SPEED", { SPEED = "2" }))
T.eq("and names the one speed", value("Last Command Result"), "Choose a fan speed from 0 to 1.")
T.eq("and hides the speed settings, which one speed doesn't use", {
  rig.owner.definition.offersProperty(rig.owner, "Speed thresholds"),
  rig.owner.definition.offersProperty(rig.owner, "Power on speed"),
  rig.owner.definition.offersProperty(rig.owner, "Toggle and button speed"),
}, { false, false, false })
ReceivedFromProxy(5001, "SET_SPEED", { SPEED = "1" })
T.eq("speed 1 turns the fan on", rig.requests[#rig.requests].arguments.action, "turn_on")

T.section("A fan with a fine percentage scale cycles and presets by the package's speeds")
freshFan(6, "")
local continuous = { supported_features = 49, percentage_step = 1, percentage = 47 }
report("snapshot", "on", continuous)
ReceivedFromProxy(203, "DO_CLICK")
T.eq("Cycle Up raises it one speed", rig.requests[#rig.requests].arguments.parameters.percentage, 66)
ReceivedFromProxy(204, "DO_CLICK")
T.eq("Cycle Down lowers it one speed", rig.requests[#rig.requests].arguments.parameters.percentage, 33)
ReceivedFromProxy(205, "DO_CLICK")
T.eq(
  "the Cycle Button steps a running fan up instead of turning it off",
  rig.requests[#rig.requests].arguments.parameters,
  {
    percentage = 66,
  }
)
T.truthy("a preset speed can be designated", ReceivedFromProxy(5001, "DESIGNATE_PRESET", { PRESET = "5" }))
T.falsy("a preset above the top speed is refused", ReceivedFromProxy(5001, "DESIGNATE_PRESET", { PRESET = "7" }))
T.eq("and names the preset speeds", value("Last Command Result"), "Choose a preset speed from 1 to 6.")
report("state", "off", { supported_features = 49, percentage_step = 1, percentage = 0 })
Properties["Power on speed"] = "Preset speed"
ReceivedFromProxy(5001, "ON")
T.eq("Preset speed starts at the preset's percentage", rig.requests[#rig.requests].arguments.parameters.percentage, 83)
Properties["Power on speed"] = "Previous speed"
persist:delete("HA.Fan.PresetSpeed")

T.section("Legacy fan thresholds, preset power-on, cycle links and Programming commands")
freshFan(6, "")
Properties["Speed thresholds"] = "15,30,45,60,75"
local legacy =
  { supported_features = 59, percentage = 40, oscillating = false, preset_modes = codec.array({ "breeze", "sleep" }) }
report("snapshot", "on", legacy)
T.eq("a reported percentage maps through the thresholds", rig.notes[#rig.notes].params.SPEED, 3)
ReceivedFromProxy(5001, "SET_SPEED", { SPEED = "2" })
T.eq("a speed below the top one sets its threshold", rig.requests[#rig.requests].arguments.parameters.percentage, 30)
ReceivedFromProxy(5001, "SET_SPEED", { SPEED = "6" })
T.eq("the top speed sets full speed", rig.requests[#rig.requests].arguments.parameters.percentage, 100)
Properties["Speed thresholds"] = "15,30,30,60,75"
T.eq(
  "thresholds that do not rise fall back to even steps",
  (function()
    ReceivedFromProxy(5001, "SET_SPEED", { SPEED = "3" })
    return rig.requests[#rig.requests].arguments.parameters.percentage
  end)(),
  50
)
OnPropertyChanged("Speed thresholds")
T.contains(
  "the installer is told what Speed thresholds needs",
  Variables["Last Command Result"],
  "needs 5 whole numbers from 1 to 99, each higher than the one before, such as 16,33,50,66,83."
)
Properties["Speed thresholds"] = "10,20,30,35,50"
OnPropertyChanged("Speed thresholds")
T.eq("changed thresholds apply to the reported speed at once", rig.notes[#rig.notes].params.SPEED, 5)
Properties["Speed thresholds"] = "15,30,45,60,75"
OnPropertyChanged("Speed thresholds")
ReceivedFromProxy(203, "DO_CLICK")
T.eq("the Cycle Up link raises the speed by one", rig.requests[#rig.requests].arguments.parameters.percentage, 60)
ReceivedFromProxy(204, "DO_CLICK")
T.eq("the Cycle Down link lowers it by one", rig.requests[#rig.requests].arguments.parameters.percentage, 30)
report("state", "off", legacy)
ReceivedFromProxy(205, "DO_CLICK")
T.eq("the Cycle link turns a stopped fan on", rig.requests[#rig.requests].arguments.action, "turn_on")
report("state", "on", legacy)
ReceivedFromProxy(205, "DO_CLICK")
T.eq("the next press steps up one speed", rig.requests[#rig.requests].arguments.parameters.percentage, 60)
report("state", "on", { supported_features = 59, percentage = 100, oscillating = false })
ReceivedFromProxy(205, "DO_CLICK")
T.eq("a press at the top speed turns the fan off", rig.requests[#rig.requests].arguments.action, "turn_off")
report("state", "on", legacy)
T.truthy("the fan control can designate a preset", ReceivedFromProxy(5001, "DESIGNATE_PRESET", { PRESET = "4" }))
T.eq("the preset is reported to the proxy", { rig.notes[#rig.notes].command, rig.notes[#rig.notes].params.SPEED }, {
  "PRESET_SPEED",
  4,
})
T.check(
  "setup reports the preset",
  ReceivedFromProxy(5001, "GET_SETUP"):find("<preset_speed>4</preset_speed>", 1, true)
)
T.falsy("a preset above the speed count is refused", ReceivedFromProxy(5001, "DESIGNATE_PRESET", { PRESET = "7" }))
report("state", "off", legacy)
ReceivedFromProxy(5001, "ON")
T.eq("Previous speed lets Home Assistant resume", rig.requests[#rig.requests].arguments.action, "turn_on")
Properties["Power on speed"] = "Preset speed"
ReceivedFromProxy(5001, "ON")
T.eq("Preset speed starts at the preset", rig.requests[#rig.requests].arguments.parameters.percentage, 60)
ExecuteCommand("Toggle", {})
T.eq("Toggle from off also starts at the preset", rig.requests[#rig.requests].arguments.parameters.percentage, 60)
report("state", "on", legacy)
ExecuteCommand("Oscillate", { Oscillation = "True" })
T.eq("Oscillate uses the legacy command and value", {
  rig.requests[#rig.requests].arguments.action,
  rig.requests[#rig.requests].arguments.parameters.oscillating,
}, { "oscillate", true })
T.eq("Set Preset lists the device presets", GetCommandParamList("Set Preset", "Preset"), { "breeze", "sleep" })
ExecuteCommand("Set Preset", { Preset = "sleep" })
T.eq("Set Preset sends the chosen preset", rig.requests[#rig.requests].arguments.parameters.preset_mode, "sleep")
T.falsy("an unknown preset sends nothing", ExecuteCommand("Set Preset", { Preset = "turbo" }))
Properties["Power on speed"], Properties["Speed thresholds"] = nil, nil
T.section("Cycle turns a running power-only fan off on a package with more speeds")
freshFan(6, "fan.porch")
report("snapshot", "on", { supported_features = 48 })
ReceivedFromProxy(205, "DO_CLICK")
T.eq("the click turns it off", rig.requests[#rig.requests].arguments.action, "turn_off")

rig.owner:destroy()
C4.UpdateProperty = updateProperty
Properties["Toggle and button speed"], Properties["Entity ID"] = nil, nil
ShimSetCapabilities({})

T.finish()
