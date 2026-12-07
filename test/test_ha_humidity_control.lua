local T = require("testlib")
local root = require("c4_fixtures").repoRoot()
local codec = require("ha.codec")
local contract = require("ha.contract")
local endpointServices = require("ha.endpoint-services")
local humidity = require("ha.humidity-control")

-- The Home Assistant Demo's three humidifiers.
local function demo(state, attributes)
  return codec.object({ state = state, attributes = codec.object(attributes) })
end
local humidifier = demo("on", {
  min_humidity = 0,
  max_humidity = 100,
  target_humidity_step = 5,
  action = "humidifying",
  current_humidity = 45,
  humidity = 65,
  device_class = "humidifier",
  supported_features = 0,
})
local dehumidifier = demo("on", {
  min_humidity = 30,
  max_humidity = 80,
  action = "drying",
  current_humidity = 59.4,
  humidity = 54,
  device_class = "dehumidifier",
  supported_features = 0,
})
local hygrostat = demo("off", {
  min_humidity = 0,
  max_humidity = 100,
  available_modes = codec.array({ "home", "eco" }),
  humidity = 50,
  mode = "home",
  supported_features = 1,
})

local function sender()
  local sent = {}
  return sent,
    function(action, parameters, onResult)
      sent[#sent + 1] = { action, parameters, onResult }
      return true
    end
end

T.section("A Home Assistant humidifier becomes native humidity controls")
local control = humidity.fromHumidifier(humidifier)
T.eq("A humidifier humidifies", { control.role, control.on, control.target, control.current }, {
  "humidify",
  true,
  65,
  45,
})
local humidifierDevice = humidity.describe(control, control.current)
T.eq("Its step and bounds reach the profile", {
  humidifierDevice.humidity.step,
  humidifierDevice.humidityRanges.humidify,
}, { 5, { min = 0, max = 100 } })
T.eq("Without modes the list is Off and Humidify", control.modes.csv, "Off,Humidify")
local dry = humidity.fromHumidifier(dehumidifier)
local dryDevice = humidity.describe(dry, dry.current)
T.eq("A dehumidifier dehumidifies within its range", dryDevice.humidityRanges, {
  dehumidify = { min = 30, max = 80 },
})
local modes = humidity.fromHumidifier(hygrostat)
T.eq("Reported modes follow Off", modes.modes.csv, "Off,Home,Eco")
T.eq("No controls without a state", humidity.fromHumidifier(demo("unavailable", {})), nil)
local noDevice = humidity.describe(nil)
T.eq("No humidity setpoint without controls", noDevice.humidity.setpoints, nil)
local climateOnly = humidity.fromClimate({
  canSetHumidity = true,
  targetHumidity = 40,
  minimumHumidity = 20,
  maximumHumidity = 60,
})
local climateDevice, climateReport = humidity.describe(climateOnly)
T.eq("A climate target humidity offers the setpoint only", {
  climateDevice.humidityModes,
  climateDevice.humidity.setpoints,
  climateReport,
}, { {}, "humidify", { humidify = 40 } })
T.eq(
  "and refuses modes",
  { humidity.command(climateOnly, "SET_MODE_HUMIDITY", { MODE = "Off" }, error) },
  { false, "This device has no humidity modes." }
)
T.eq(
  "An unavailable device says so",
  { humidity.command(nil, "SET_SETPOINT_HUMIDIFY", { SETPOINT = "40" }, error) },
  { false, "Humidity control is unavailable." }
)

T.section("Setpoints stay inside the reported range")
local sent, send = sender()
local ok, reason = humidity.command(dry, "SET_SETPOINT_DEHUMIDIFY", { SETPOINT = "90" }, send)
T.eq("A target above the maximum sends nothing and names the range", { ok, reason, #sent }, {
  false,
  "90% is outside the accepted range 30–80%.",
  0,
})
T.falsy(
  "A humidify setpoint is refused by a dehumidifier",
  humidity.command(dry, "SET_SETPOINT_HUMIDIFY", {
    SETPOINT = "50",
  }, send)
)
T.truthy("A target in range is sent", humidity.command(dry, "SET_SETPOINT_DEHUMIDIFY", { SETPOINT = "45" }, send))
T.eq("as Home Assistant's set_humidity", { sent[1][1], sent[1][2] }, { "set_humidity", { humidity = 45 } })
humidity.command(control, "SET_SETPOINT_HUMIDIFY", { SETPOINT = "62" }, send)
T.eq("A target rounds to the device's step", sent[2][2], { humidity = 60 })
humidity.command(control, "INC_SETPOINT_HUMIDIFY", {}, send)
T.eq("Increment adds one step", sent[3][2], { humidity = 70 })
humidity.command(humidity.fromHumidifier(dehumidifier), "DEC_SETPOINT_DEHUMIDIFY", {}, send)
T.eq("Decrement subtracts one step", sent[4][2], { humidity = 53 })

T.section("Humidity modes switch power and Home Assistant's mode")
sent, send = sender()
humidity.command(control, "SET_MODE_HUMIDITY", { MODE = "Off" }, send)
T.eq("Off turns the humidifier off", sent[1][1], "turn_off")
local off = humidity.fromHumidifier(hygrostat)
humidity.command(off, "SET_MODE_HUMIDITY", { MODE = "Eco" }, send)
T.eq("A mode on an off humidifier turns it on first", { sent[2][1], #sent }, { "turn_on", 2 })
sent[2][3]("accepted")
T.eq("then sets the mode", { sent[3][1], sent[3][2] }, { "set_mode", { mode = "eco" } })
local onHygrostat = humidity.fromHumidifier(demo("on", hygrostat.attributes))
humidity.command(onHygrostat, "SET_MODE_HUMIDITY", { MODE = "home" }, send)
T.eq("A mode on a running humidifier is set directly", { sent[4][1], sent[4][2] }, { "set_mode", { mode = "home" } })
ok, reason = humidity.command(onHygrostat, "SET_MODE_HUMIDITY", { MODE = "Boost" }, send)
T.eq("A mode it does not offer is refused", { ok, reason }, {
  false,
  "Boost is not a current mode. Current modes: Off,Home,Eco.",
})
humidity.command(humidity.fromHumidifier(demo("off", humidifier.attributes)), "SET_MODE_HUMIDITY", {
  MODE = "Humidify",
}, send)
T.eq("Humidify turns a modeless humidifier on", sent[5][1], "turn_on")

T.section("A humidifier is a helper with exact services")
T.eq("A humidifier is an auxiliary domain", contract.auxiliaryDomain("humidifier.hall"), "humidifier")
T.truthy("Setting humidity is allowed", endpointServices.allowed("humidifier", "set_humidity", { humidity = 45 }))
T.falsy("A fractional humidity is refused", endpointServices.allowed("humidifier", "set_humidity", { humidity = 45.5 }))
T.truthy("Setting a mode is allowed", endpointServices.allowed("humidifier", "set_mode", { mode = "eco" }))
T.truthy("Power takes no data", endpointServices.allowed("humidifier", "turn_on", {}))

T.section("The Humidifier driver shows only humidity and controls its entity")
do
  local fixtures = require("ha_fixtures")
  local values = require("lib.values")
  require("drivers-common-public.global.handlers")
  ShimSetTemperatureScale("FAHRENHEIT")
  local rig = fixtures.adapter("ha.humidifier-adapter", "humidifier.hall")
  rig.send("snapshot", "on", dehumidifier.attributes)
  T.eq("It connects to the proxy", rig.lastNote("CONNECTION"), { CONNECTED = "true" })
  local capabilities = rig.lastNote("DYNAMIC_CAPABILITIES_CHANGED")
  T.eq("A dehumidifier has humidity controls and the opening dial", {
    capabilities.CAN_DEHUMIDIFY,
    capabilities.CAN_HUMIDIFY,
    capabilities.HAS_HUMIDITY,
    capabilities.HAS_TEMPERATURE,
    capabilities.DEHUMIDIFY_SETPOINT_MAX,
  }, { "true", "false", "true", "true", "80" })
  T.eq("The dial leaves heat, cool and single setpoints disabled", {
    capabilities.CAN_HEAT,
    capabilities.CAN_COOL,
    capabilities.HAS_SINGLE_SETPOINT,
  }, { "false", "false", "false" })
  T.eq("The room humidity shows", rig.lastNote("HUMIDITY_CHANGED"), { HUMIDITY = "59" })
  T.eq("The opening dial shows the humidity number in Fahrenheit projects", rig.lastNote("TEMPERATURE_CHANGED"), {
    TEMPERATURE = "59",
    SCALE = "F",
  })
  T.eq("The opening dial is labeled as humidity", rig.lastNote("MESSAGE_CHANGED"), { MESSAGE = "% Humidity" })
  T.eq("It shows dehumidifying", rig.lastNote("HUMIDITY_STATE_CHANGED"), { STATE = "Dehumidifying" })
  T.eq("The target shows", rig.lastNote("DEHUMIDIFY_SETPOINT_CHANGED"), { SETPOINT = "54" })
  T.truthy("A target in range is sent", ReceivedFromProxy(5001, "SET_SETPOINT_DEHUMIDIFY", { SETPOINT = "40" }))
  T.eq("to its own entity", {
    rig.lastRequest().domain,
    rig.lastRequest().service,
    rig.lastRequest().service_data,
  }, { "humidifier", "set_humidity", { humidity = 40 } })
  local count = #rig.requests
  T.falsy(
    "A target below the range is refused",
    ReceivedFromProxy(5001, "SET_SETPOINT_DEHUMIDIFY", { SETPOINT = "10" })
  )
  T.eq("and nothing is sent", #rig.requests, count)
  T.eq(
    "Programming sees the accepted range",
    values:getValue("Last Command Result").value,
    "10% is outside the accepted range 30–80%."
  )
  T.truthy("Off turns it off", ReceivedFromProxy(5001, "SET_MODE_HUMIDITY", { MODE = "Off" }))
  T.eq("with turn_off", rig.lastRequest().service, "turn_off")
  T.truthy(
    "The legacy role mode turns on the dehumidifier",
    ReceivedFromProxy(5001, "SET_MODE_HUMIDITY", { MODE = "Dehumidify" })
  )
  T.eq("with turn_on", rig.lastRequest().service, "turn_on")
  T.falsy("An unknown mode is refused by the adapter", ReceivedFromProxy(5001, "SET_MODE_HUMIDITY", { MODE = "Boost" }))
  T.eq(
    "Programming gets the current modes",
    values:getValue("Last Command Result").value,
    "Boost is not a current mode. Current modes: Off,Dehumidify."
  )
  T.eq(
    "The target changes only after confirmed HA state",
    rig.lastNote("DEHUMIDIFY_SETPOINT_CHANGED"),
    { SETPOINT = "54" }
  )
  T.eq("The mirrored dial does not enable scale or HVAC controls", {
    rig.lastNote("SCALE_CHANGED"),
    rig.lastNote("ALLOWED_HVAC_MODES_CHANGED"),
  }, {})
  local notes = #rig.notes
  rig.send("state", "on", dehumidifier.attributes)
  T.eq("An unchanged report sends nothing", #rig.notes, notes)
  rig.send("state", "unavailable", dehumidifier.attributes)
  T.eq("A lost entity disconnects and runs its event", { rig.lastNote("CONNECTION"), rig.events[#rig.events] }, {
    { CONNECTED = "false" },
    1000,
  })
  local withdrawn = rig.lastNote("DYNAMIC_CAPABILITIES_CHANGED")
  T.eq(
    "and withdraws its humidity controls",
    { withdrawn.CAN_DEHUMIDIFY, withdrawn.CAN_HUMIDIFY, withdrawn.HAS_HUMIDITY },
    { "false", "false", "false" }
  )
  T.eq("An unavailable humidifier clears the dial label", rig.lastNote("MESSAGE_CHANGED"), { MESSAGE = "" })
  T.eq("An unavailable humidifier hides the opening dial reading", withdrawn.HAS_TEMPERATURE, "false")
  local file = assert(io.open(root .. "/drivers/humidifier/driver.xml"))
  local xml = file:read("*a")
  file:close()
  T.contains("A new driver starts without humidity controls", xml, "<can_humidify>false</can_humidify>")
  ShimSetTemperatureScale("CELSIUS")
  rig.send("state", "on", dehumidifier.attributes)
  T.eq("Its return sends the controls again", rig.lastNote("DEHUMIDIFY_SETPOINT_CHANGED", notes), { SETPOINT = "54" })
  T.eq("The opening dial uses the same number in Celsius projects", rig.lastNote("TEMPERATURE_CHANGED"), {
    TEMPERATURE = "59",
    SCALE = "C",
  })
  T.eq("The label returns with current humidity", rig.lastNote("MESSAGE_CHANGED"), { MESSAGE = "% Humidity" })
  rig.owner:destroy()
  ShimResetTemperatureScale()
end
T.finish()
