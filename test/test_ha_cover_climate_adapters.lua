local T = require("testlib")
local fixtures = require("ha_fixtures")
local codec = require("ha.codec")
require("drivers-common-public.global.handlers")

local rig
function C4:UpdateProperty(name, value)
  Properties[name] = value
end

local function adapter(family, entity)
  rig = fixtures.adapter("ha." .. family .. "-adapter", entity)
  return rig.owner, rig.send, rig.consumer
end

local function lastRequest()
  return rig.lastRequest()
end

local function lastNote(command, since)
  return rig.lastNote(command, since)
end

T.section("Blind keypad, simple cover, and independent tilt")
local blind, sendBlind = adapter("blinds", "cover.study_shade")
sendBlind("snapshot", "closed", { supported_features = 3 })
T.falsy(
  "Unsupported mid-level request sends nothing",
  ReceivedFromProxy(5001, "SET_LEVEL_TARGET", { LEVEL_TARGET = 40 })
)
T.eq(
  "A cover that only opens and closes says so",
  Variables["Last Command Result"],
  "This cover only opens and closes, so it can't go to 40%. Use 0 to close it or 100 to open it."
)
T.falsy(
  "A position outside 0 to 100 sends nothing",
  ReceivedFromProxy(5001, "SET_LEVEL_TARGET", { LEVEL_TARGET = 140 })
)
T.eq(
  "A position outside 0 to 100 says what to give",
  Variables["Last Command Result"],
  "Give the cover a position from 0 to 100."
)
T.falsy("Unsupported stop sends nothing", ReceivedFromProxy(5001, "STOP", {}))
T.eq("No writes yet", #rig.requests, 0)
T.truthy("Open button runs the open service", ReceivedFromProxy(200, "DO_CLICK", {}))
T.eq("Open targets the selected cover", lastRequest().target.entity_id, "cover.study_shade")
T.eq("Open uses the native cover operation", lastRequest().service, "open_cover")
T.truthy(
  "Full open works in the discrete native editor",
  ReceivedFromProxy(5001, "SET_LEVEL_TARGET", { LEVEL_TARGET = 100 })
)
sendBlind("state", "open", { supported_features = 255, current_position = 39, current_tilt_position = 27 })
T.eq("Current lift recorded independently", Variables.Position, "39")
T.eq("Current tilt recorded independently", Variables["Tilt Position"], "27")
T.truthy("Set tilt via Programming", ExecuteCommand("Set Tilt", { Percent = "65" }))
T.eq("Only tilt is commanded", lastRequest().service_data, { tilt_position = 65 })
rig.requests[#rig.requests].promise:resolve({})
T.eq("HA acceptance reaches diagnostics", rig.results, { "accepted" })
T.eq("Accepting a tilt request retains old tilt until HA confirms", Variables["Tilt Position"], "27")
sendBlind("state", "open", { supported_features = 255, current_position = 39, current_tilt_position = 65 })
T.eq("Tilt updates with HA feedback", Variables["Tilt Position"], "65")
T.eq("Tilt feedback leaves lift unchanged", Variables.Position, "39")
T.truthy(
  "Set independent lift through the native editor",
  ReceivedFromProxy(5001, "SET_LEVEL_TARGET", { LEVEL_TARGET = "80" })
)
T.eq("Only lift is commanded", lastRequest().service_data, { position = 80 })
blind:destroy()
T.eq("Destroy releases native route", RFP[5001], nil)

T.section("Blind movement and supported Programming controls")
blind, sendBlind = adapter("blinds", "cover.study_shade")
sendBlind("snapshot", "closed", { supported_features = 255, current_position = 0, current_tilt_position = 10 })
T.eq("Native discrete position and stop are enabled", {
  lastNote("SET_HAS_LEVEL").LEVEL_DISCRETE_CONTROL,
  lastNote("SET_CAN_STOP").CAN_STOP,
}, { true, true })
local blindActions = {
  { "Open", "open_cover" },
  { "Close", "close_cover" },
  { "Stop", "stop_cover" },
  { "Open Tilt", "open_cover_tilt" },
  { "Close Tilt", "close_cover_tilt" },
  { "Stop Tilt", "stop_cover_tilt" },
}
for _, action in ipairs(blindActions) do
  T.truthy(action[1] .. " sends a request", ExecuteCommand(action[1], {}))
  T.eq(
    action[1] .. " sends its own service without extra data",
    { lastRequest().service, lastRequest().service_data },
    {
      action[2],
      {},
    }
  )
end
T.truthy("Programming can set the lift position", ExecuteCommand("Set Position", { Percent = "35" }))
T.eq("Only the requested lift is sent", lastRequest().service_data, { position = 35 })
T.truthy("Close keypad link sends close", ReceivedFromProxy(201, "DO_CLICK", {}))
T.eq("Close link uses the selected cover", lastRequest().service, "close_cover")
T.truthy("Toggle keypad link opens a confirmed closed shade", ReceivedFromProxy(202, "DO_CLICK", {}))
T.eq("Toggle selects open from the confirmed state", lastRequest().service, "open_cover")
T.truthy("The native stop controls the shade", ReceivedFromProxy(5001, "STOP", {}))
T.eq("Native stop uses the supported service", lastRequest().service, "stop_cover")
local blindRequests = #rig.requests
T.falsy(
  "A keypad press without a click does not move the shade",
  ReceivedFromProxy(202, "BUTTON_ACTION", { ACTION = 1 })
)
T.falsy("Fractional position is rejected", ExecuteCommand("Set Position", { Percent = "40.5" }))
T.falsy("Out-of-range tilt is rejected", ExecuteCommand("Set Tilt", { Percent = "101" }))
T.eq("The invalid inputs send nothing", #rig.requests, blindRequests)
sendBlind("state", "opening", { supported_features = 255, current_position = 16, current_tilt_position = 10 })
T.eq("The native proxy receives confirmed movement", lastNote("MOVING").LEVEL, 16)
local nativeNotices = #rig.notes
sendBlind("state", "opening", { supported_features = 255, current_position = 16, current_tilt_position = 10 })
T.eq("An identical report does not repeat native notifications", #rig.notes, nativeNotices)
sendBlind("state", "open", { supported_features = 255, current_position = 35, current_tilt_position = 10 })
T.eq("A settled shade reports the confirmed intermediate position", lastNote("STOPPED").LEVEL, 35)
sendBlind("state", "unavailable")
T.eq("Signal loss clears the reported positions", { Variables.Position, Variables["Tilt Position"] }, { "-1", "-1" })
T.falsy("Movement is disabled until a fresh report", ExecuteCommand("Close", {}))
T.falsy(
  "A position is refused while the cover is unavailable",
  ReceivedFromProxy(5001, "SET_LEVEL_TARGET", { LEVEL_TARGET = 50 })
)
T.falsy(
  "An unavailable cover is not told it only opens and closes",
  tostring(Variables["Last Command Result"]):find("go to 50%", 1, true)
)
sendBlind("snapshot", "closed", { supported_features = 3 })
T.eq("Recovered simple shade refreshes the closed position", Variables.Position, "0")
T.falsy("Recovered simple shade does not expose discrete position", lastNote("SET_HAS_LEVEL").LEVEL_DISCRETE_CONTROL)
T.falsy("Recovered simple shade does not expose unsupported stop", lastNote("SET_CAN_STOP").CAN_STOP)
blind:destroy()

T.section("A cover that offers only a position opens and closes by position")
blind, sendBlind = adapter("blinds", "cover.study_shade")
-- Set position (4) and set tilt position (128), with no open or close features.
sendBlind("snapshot", "open", { supported_features = 132, current_position = 50, current_tilt_position = 50 })
for _, case in ipairs({
  { "Open", "set_cover_position", { position = 100 } },
  { "Close", "set_cover_position", { position = 0 } },
  { "Open Tilt", "set_cover_tilt_position", { tilt_position = 100 } },
  { "Close Tilt", "set_cover_tilt_position", { tilt_position = 0 } },
}) do
  T.truthy(case[1] .. " is accepted", ExecuteCommand(case[1], {}))
  T.eq(case[1] .. " moves to the end position", { lastRequest().service, lastRequest().service_data }, {
    case[2],
    case[3],
  })
end
T.falsy("Stop stays unavailable without the stop feature", ExecuteCommand("Stop", {}))
blind:destroy()

T.section("A cover command it can't take sends nothing and says why")
blind, sendBlind = adapter("blinds", "cover.study_shade")
-- Open and close (3) only: no stop, position or tilt.
sendBlind("snapshot", "closed", { supported_features = 3 })
-- Runs a command that must be refused and checks the reason it gives.
local function refusal(label, run, why)
  require("lib.values"):update("Last Command Result", "", "STRING")
  T.falsy(label .. " sends nothing", run())
  T.eq(label .. " says why", Variables["Last Command Result"], why)
end
local function command(name, parameters)
  return function()
    return ExecuteCommand(name, parameters or {})
  end
end
local beforeRefusals = #rig.requests
refusal("Stop without stop support", command("Stop"), "This cover can't stop partway. Use Open or Close instead.")
refusal("Tilt without tilt support", command("Open Tilt"), "This cover can't tilt open. Use Open or Close instead.")
refusal(
  "A position on an open-and-close cover",
  command("Set Position", { Percent = "40" }),
  "This cover only opens and closes, so it can't go to 40%. Use Open or Close instead."
)
refusal(
  "A tilt position without tilt support",
  command("Set Tilt", { Percent = "40" }),
  "This cover can't tilt to 40%. Use Open Tilt or Close Tilt instead."
)
refusal(
  "A position outside 0 to 100",
  command("Set Position", { Percent = "40.5" }),
  "Give the cover a position from 0 to 100."
)
sendBlind("state", "opening", { supported_features = 3 })
refusal("Toggle while the cover moves", function()
  return ReceivedFromProxy(202, "DO_CLICK", {})
end, "The cover is moving, so Toggle can't tell which way to go. Use Open or Close.")
T.eq("None of the refusals sends a request", #rig.requests, beforeRefusals)
sendBlind("state", "unavailable")
rig.results = {}
T.falsy("A command to an unavailable cover sends nothing", ExecuteCommand("Open", {}))
T.eq("and says the cover is unavailable", rig.results, { "unavailable" })
blind:destroy()
Properties["Door status"] = "Unavailable"
local door, sendDoor = adapter("garage", "cover.test_garage")
sendDoor("snapshot", "closed", { device_class = "garage", supported_features = 3 })
refusal(
  "A door's Stop without stop support",
  command("Stop"),
  "This door can't stop partway. Use Open or Close instead."
)
refusal(
  "A door's position out of range names the door",
  command("Set Position", { Percent = "140" }),
  "Give the door a position from 0 to 100."
)
door:destroy()

T.section("Legacy cover mode and native axis settings")
Properties["Position control"], Properties["Control method"] = "Automatic", "Automatic"
blind, sendBlind = adapter("blinds", "cover.study_shade")
sendBlind("snapshot", "open", { supported_features = 255, current_position = 30, current_tilt_position = 70 })
local function selectCoverProperty(name, value)
  Properties[name] = value
  OnPropertyChanged(name)
end
T.truthy("A positional shade offers the position override", blind.definition.offersProperty(blind, "Position control"))
T.truthy("A shade with slats offers the native method", blind.definition.offersProperty(blind, "Control method"))
local priorStopNotice = lastNote("STOPPED")
local beforeMode = #rig.notes
selectCoverProperty("Position control", "Open and close")
T.falsy("Open and close removes intermediate movement", lastNote("SET_HAS_LEVEL", beforeMode).LEVEL_DISCRETE_CONTROL)
T.truthy("Stop remains available in the open and close mode", lastNote("SET_CAN_STOP", beforeMode).CAN_STOP)
T.eq("Position-mode edits do not repeat a native stop notification", lastNote("STOPPED"), priorStopNotice)
T.falsy("Intermediate target is refused", ReceivedFromProxy(5001, "SET_LEVEL_TARGET", { LEVEL_TARGET = 50 }))
T.eq(
  "The refusal names the installer's Open and close setting",
  Variables["Last Command Result"],
  "Position control is set to Open and close, so the cover can't go to 50%. Use 0 to close it or 100 to open it, or set Position control to Positional."
)
T.truthy("Full open still works", ReceivedFromProxy(5001, "SET_LEVEL_TARGET", { LEVEL_TARGET = 100 }))
T.eq("Full open uses the open service", lastRequest().service, "open_cover")
blind:destroy()
blind, sendBlind = adapter("blinds", "cover.study_shade")
sendBlind("snapshot", "open", { supported_features = 255, current_position = 30, current_tilt_position = 70 })
T.falsy("The saved position mode applies after reload", lastNote("SET_HAS_LEVEL").LEVEL_DISCRETE_CONTROL)
selectCoverProperty("Position control", "Positional")
selectCoverProperty("Control method", "Tilt")
T.eq("Selecting tilt presents the confirmed slat level", lastNote("STOPPED").LEVEL, 70)
T.truthy("Native level sets the selected tilt axis", ReceivedFromProxy(5001, "SET_LEVEL_TARGET", { LEVEL_TARGET = 82 }))
T.eq("Native level writes tilt", lastRequest().service_data, { tilt_position = 82 })
local priorMovingNotice = lastNote("MOVING")
sendBlind("state", "opening", { supported_features = 255, current_position = 46, current_tilt_position = 70 })
T.eq("Lift motion does not masquerade as tilt motion", lastNote("MOVING"), priorMovingNotice)
T.falsy("Partial tilt without direction does not guess a step", ReceivedFromProxy(203, "DO_CLICK"))
T.eq(
  "and says to open or close it",
  Variables["Last Command Result"],
  "The cover stopped partway, so the button can't tell which way to move it. Use Open or Close."
)
T.truthy("Explicit lift Programming still controls lift", ExecuteCommand("Set Position", { Percent = "40" }))
T.eq("Native axis choice leaves explicit lift Programming intact", lastRequest().service_data, { position = 40 })
selectCoverProperty("Control method", "Automatic")
local beforeReport = #rig.notes
sendBlind("state", "open", { supported_features = 3, current_position = 40 })
local readOnly = lastNote("SET_HAS_LEVEL", beforeReport)
T.truthy("Positional shows a read-only HA level", readOnly.HAS_LEVEL)
T.falsy("Read-only feedback does not enable intermediate requests", readOnly.LEVEL_DISCRETE_CONTROL)
T.falsy("Positional preserves HA capability checks", ReceivedFromProxy(5001, "SET_LEVEL_TARGET", { LEVEL_TARGET = 50 }))
T.truthy("Native LEVEL_TOGGLE routes control", ReceivedFromProxy(5001, "LEVEL_TOGGLE"))
T.eq("Native toggle requests close from open", lastRequest().service, "close_cover")
blind:destroy()
Properties["Position control"], Properties["Control method"] = nil, nil

T.section("Blind relay, limit contacts and unavailable event for relay-controller drivers")
blind, sendBlind = adapter("blinds", "cover.study_shade")
local shade = { supported_features = 15 }
local function contactNotes()
  local found = {}
  for _, note in ipairs(rig.notes) do
    if note.binding == 2 or note.binding == 3 then
      found[#found + 1] = note
    end
  end
  return found
end
sendBlind("snapshot", "closed", shade)
T.eq("No transition events on the initial read", rig.events, {})
OnBindingChanged(2, "CONTACT_SENSOR", true, 25, 1)
T.eq(
  "A newly bound closed contact initializes without a transition",
  rig.notes[#rig.notes],
  { binding = 2, command = "STATE_CLOSED", params = {}, direction = "NOTIFY" }
)
OnBindingChanged(3, "CONTACT_SENSOR", true, 25, 1)
T.eq(
  "A newly bound open contact initializes released",
  rig.notes[#rig.notes],
  { binding = 3, command = "STATE_OPENED", params = {}, direction = "NOTIFY" }
)
T.truthy("The relay Open request is explicit", ReceivedFromProxy(4, "OPEN"))
T.eq("The relay opens the selected blind", { lastRequest().target.entity_id, lastRequest().service }, {
  "cover.study_shade",
  "open_cover",
})
rig.notes = {}
sendBlind("state", "opening", shade)
T.eq(
  "Leaving the closed limit releases only the closed contact",
  contactNotes(),
  { { binding = 2, command = "OPENED", params = {}, direction = "NOTIFY" } }
)
rig.notes = {}
sendBlind("state", "open", { supported_features = 15, current_position = 60 })
T.eq("A partly open blind asserts neither contact", contactNotes(), {})
rig.notes = {}
sendBlind("state", "open", { supported_features = 15, current_position = 100 })
T.eq(
  "Reaching fully open asserts only the open contact",
  contactNotes(),
  { { binding = 3, command = "CLOSED", params = {}, direction = "NOTIFY" } }
)
T.truthy("The relay close request is explicit", ReceivedFromProxy(4, "CLOSE"))
T.eq("The relay closes the blind", lastRequest().service, "close_cover")
T.truthy("A relay pulse toggles from the confirmed open limit", ReceivedFromProxy(4, "PULSE"))
T.eq("The pulse closes the open blind", lastRequest().service, "close_cover")
sendBlind("state", "unavailable", shade)
T.eq("Loss fires the unavailable event once", rig.events, { 1004 })
sendBlind("snapshot", "closed", shade)
T.eq("Recovery fires no further event", rig.events, { 1004 })
blind:destroy()
T.eq("Destroy releases the relay and contact handlers", { RFP[4], OBC[2], OBC[3] }, {})
Properties["Position control"], Properties["Control method"] = nil, nil

T.section("Garage Door drives a relay garage door controller as the ESPHome cover does")
Properties["Door status"] = "Unavailable"
local garage, sendGarage = adapter("garage", "cover.test_garage")
local garageAttrs = { device_class = "garage", supported_features = 3 }
-- The state a contact or relay was last told, as a transition or not.
local function contact(binding)
  for i = #rig.notes, 1, -1 do
    if rig.notes[i].binding == binding then
      return (rig.notes[i].command:gsub("^STATE_", ""))
    end
  end
end
sendGarage("snapshot", "closed", garageAttrs)
T.truthy("Closed limit is confirmed", TestCondition("IS_CLOSED"))
T.eq("No transitions on initial read", rig.events, {})
OnBindingChanged(2, "CONTACT_SENSOR", true, 25, 4)
OnBindingChanged(3, "CONTACT_SENSOR", true, 25, 5)
T.eq("A newly bound contact is told the door's state without a transition", { contact(2), contact(3) }, {
  "CLOSED",
  "OPENED",
})
OnBindingChanged(5, "RELAY", true, 25, 1)
T.eq("A newly bound Open relay reads open, as it only triggers the door", contact(5), "OPENED")
OnBindingChanged(1, "RELAY", true, 25, 1)
T.eq("A newly bound Relay reads open too", contact(1), "OPENED")
local beforeRelease = #rig.requests
T.falsy("Releasing the relay sends nothing, like an ESPHome relay", ReceivedFromProxy(1, "OPEN"))
T.eq("A release makes no request", #rig.requests, beforeRelease)
T.truthy("Energizing the relay acts like Toggle on a closed door", ReceivedFromProxy(1, "CLOSE"))
T.eq("Uses HA Open", lastRequest().service, "open_cover")
sendGarage("state", "opening", garageAttrs)
T.falsy("Opening is not open", TestCondition("IS_OPEN"))
T.falsy("Opening is not closed", TestCondition("IS_CLOSED"))
T.eq("Door distinguishes opening", Properties["Door status"], "Opening")
T.eq("Neither contact is closed while the door moves", { contact(2), contact(3) }, { "OPENED", "OPENED" })
T.truthy("Relay toggle reverses an opening door, as the BP Garage Door did", ReceivedFromProxy(1, "TOGGLE"))
T.eq("Toggle while opening sends close", lastRequest().service, "close_cover")
sendGarage("state", "unavailable", garageAttrs)
T.eq("Lost feedback displayed", Properties["Door status"], "Unavailable")
T.eq("Movement and loss are separate events", rig.events, { 1002, 1004 })
T.eq("Both contacts close, which the controller shows as unknown", { contact(2), contact(3) }, { "CLOSED", "CLOSED" })
rig.requests[1].promise:resolve({})
T.eq("A service response from before signal loss is retired", rig.results, {})
sendGarage("snapshot", "open", garageAttrs)
T.eq("An open door reports its state", Properties["Door status"], "Open")
T.truthy("A door stopped open is open, as the controller reads it", TestCondition("IS_OPEN"))
T.eq("Reconnect emits no phantom endpoint event", rig.events, { 1002, 1004 })
sendGarage("state", "open", { device_class = "garage", supported_features = 3, current_position = 40 })
T.eq("Partly open is shown", Properties["Door status"], "Partly open")
T.truthy("A partly open door still reads open", TestCondition("IS_OPEN"))
T.eq("Only the open contact is closed", { contact(2), contact(3) }, { "OPENED", "CLOSED" })
T.truthy("Programming Toggle closes an open door", ExecuteCommand("Toggle", {}))
T.eq("Toggle sends close to the selected door", { lastRequest().target.entity_id, lastRequest().service }, {
  "cover.test_garage",
  "close_cover",
})
sendGarage("state", "closing", garageAttrs)
T.truthy("Toggle reverses a closing door", ExecuteCommand("Toggle", {}))
T.eq("Toggle while closing sends open", lastRequest().service, "open_cover")
sendGarage("state", "closed", garageAttrs)
sendGarage("state", "closed", garageAttrs)
T.eq("Closing and closed each emit once", rig.events, { 1002, 1004, 1003, 1001 })
T.eq("Open and closed contacts are mutually exclusive", { contact(2), contact(3) }, { "CLOSED", "OPENED" })
T.truthy("The BP relay's trigger opens a closed door", ReceivedFromProxy(1, "TRIGGER"))
T.eq("Trigger uses the HA open service", lastRequest().service, "open_cover")
local beforeRelays = #rig.requests
T.falsy("Releasing the Open relay sends no command", ReceivedFromProxy(5, "OPEN"))
T.falsy("Turning the Close relay off sends no command", ReceivedFromProxy(6, "OFF"))
T.falsy("The Stop relay is inactive without the HA Stop feature", ReceivedFromProxy(7, "PULSE"))
T.falsy("Unsupported position control sends no command", ExecuteCommand("Set Position", { Percent = "50" }))
T.eq("No writes for release or unsupported controls", #rig.requests, beforeRelays)
for _, request in ipairs({ "ON", "CLOSE", "TOGGLE", "TRIGGER", "PULSE" }) do
  T.truthy("The Open relay's " .. request .. " opens the door", ReceivedFromProxy(5, request))
  T.eq("and sends only the open service", lastRequest().service, "open_cover")
end
T.truthy("The Close relay pulse requests Close", ReceivedFromProxy(6, "PULSE"))
T.eq("The Close relay sends only the close service", lastRequest().service, "close_cover")
sendGarage("state", "opening", { device_class = "garage", supported_features = 15 })
T.truthy("The Stop relay can stop a supported door", ReceivedFromProxy(7, "ON"))
T.eq("The Stop relay sends only the stop service", lastRequest().service, "stop_cover")
T.truthy("Programming exposes Stop for the same selected door", ExecuteCommand("Stop", {}))
T.truthy("Programming accepts a supported intermediate position", ExecuteCommand("Set Position", { Percent = "50" }))
T.eq("The exact percentage goes to Home Assistant", lastRequest().service_data, { position = 50 })
T.falsy("Programming rejects a position outside the range", ExecuteCommand("Set Position", { Percent = "101" }))
sendGarage("state", "closed", { device_class = "garage", supported_features = 15 })
T.truthy("The BP Top link (200) closes the door", ReceivedFromProxy(200, "DO_CLICK"))
T.eq("Top link uses the HA close service", lastRequest().service, "close_cover")
T.truthy("The BP Bottom link (201) takes a button action", ReceivedFromProxy(201, "BUTTON_ACTION", { ACTION = 2 }))
T.eq("Bottom link uses the HA open service", lastRequest().service, "open_cover")
T.truthy(
  "Button 0 closes on any link, as on the BP Garage Door",
  ReceivedFromProxy(202, "BUTTON_ACTION", { ACTION = 2, BUTTON_ID = 0 })
)
T.eq("Button 0 uses the HA close service", lastRequest().service, "close_cover")
T.truthy("The Toggle keypad link opens a closed door", ReceivedFromProxy(202, "DO_CLICK"))
T.eq("Toggle link uses the HA open service", lastRequest().service, "open_cover")
-- Step-by-Step (link 203) for each door state: the service it sends, or none.
local stoppable = { device_class = "garage", supported_features = 15 }
for _, case in ipairs({
  { "opens a closed door", "closed", stoppable, "open_cover" },
  { "stops an opening door that can stop", "opening", stoppable, "stop_cover" },
  { "stops a closing door that can stop", "closing", stoppable, "stop_cover" },
  { "reverses an opening door that cannot stop", "opening", garageAttrs, "close_cover" },
  { "closes a door stopped open", "open", stoppable, "close_cover" },
  { "does nothing after the door becomes unavailable", "unavailable", stoppable, nil },
  { "does nothing without a confirmed garage door", "open", { device_class = "shade" }, nil },
}) do
  local label, doorState, attributes, service = unpack(case)
  sendGarage("state", doorState, attributes)
  local before = #rig.requests
  T.eq(
    "Step-by-Step " .. label,
    { ReceivedFromProxy(203, "DO_CLICK"), #rig.requests > before and lastRequest().service or nil },
    { service ~= nil, service }
  )
end
T.falsy("The driver has no Cover proxy to command", ReceivedFromProxy(5001, "LEVEL_TOGGLE", {}))
sendGarage("state", "open", { device_class = "shade", supported_features = 3, current_position = 100 })
T.falsy("A shade report cannot assert either garage limit", TestCondition("IS_AVAILABLE"))
T.falsy("Garage Programming cannot command a non-garage report", ExecuteCommand("Open", {}))
garage:destroy()
T.eq(
  "Destroy releases relay, link and condition handlers",
  { RFP[1], RFP[5], RFP[6], RFP[7], RFP[200], RFP[201], RFP[202], RFP[203], TC.IS_OPEN },
  {}
)

T.section("Thermostat native state, alternate units, and feedback")
local climate, sendClimate = adapter("climate", "climate.test_thermostat")
local attrs = {
  temperature_unit = "°C",
  supported_features = 15 + 16,
  hvac_modes = codec.array({ "off", "heat_cool", "heat", "cool", "auto" }),
  hvac_action = "heating",
  fan_mode = "auto",
  fan_modes = codec.array({ "auto", "high" }),
  preset_mode = "home",
  preset_modes = codec.array({ "home", "eco" }),
  current_temperature = 20,
  min_temp = 10,
  max_temp = 30,
  target_temp_step = 0.5,
  target_temp_low = 18,
  target_temp_high = 25,
  current_humidity = 40,
  min_humidity = 25,
  max_humidity = 70,
  humidity = 50,
}
sendClimate("snapshot", "heat_cool", attrs)
T.eq("With no scale chosen on the proxy, the display follows the project", lastNote("SCALE_CHANGED"), { SCALE = "C" })
T.eq("HVAC action readback", Variables["Current HVAC action"], "Heating")
T.eq("Humidity target readback", Variables["Target humidity"], "50")
T.truthy(
  "Fahrenheit input changes only the heating bound",
  ReceivedFromProxy(5001, "SET_SETPOINT_HEAT", { FAHRENHEIT = 68 })
)
T.eq("HA receives converted range", lastRequest().service_data, { target_temp_low = 20, target_temp_high = 25 })
T.falsy("Inverted range is rejected", ReceivedFromProxy(5001, "SET_SETPOINT_COOL", { CELSIUS = 16 }))
T.eq("Inverted range sends no write", #rig.requests, 1)
rig.requests[#rig.requests].promise:resolve({})
local before = #rig.notes
attrs.target_temp_low = 20
sendClimate("state", "heat_cool", attrs)
T.eq("One range notification follows confirmed feedback", #rig.notes, before + 1)
T.eq("Confirmation publishes the reported heating bound", rig.notes[#rig.notes], {
  binding = 5001,
  command = "HEAT_SETPOINT_CHANGED",
  params = { SETPOINT = "20", SCALE = "C" },
  direction = "NOTIFY",
})
T.truthy("Auto remains distinct from Heat/Cool", ReceivedFromProxy(5001, "SET_MODE_HVAC", { MODE = "Auto" }))
T.eq("Auto resolves to exact HA mode", lastRequest().service_data, { hvac_mode = "auto" })
T.truthy("Reported fan mode is selectable", ReceivedFromProxy(5001, "SET_MODE_FAN", { MODE = "high" }))
T.falsy("Unreported fan mode is rejected", ReceivedFromProxy(5001, "SET_MODE_FAN", { MODE = "low" }))
T.truthy("A reported HA preset is available to Programming", ExecuteCommand("Set Comfort Setting", { Mode = "eco" }))
T.eq("Preset is sent as an HA preset", lastRequest().service_data, { preset_mode = "eco" })
T.falsy("Humidity must fit the device limits", ExecuteCommand("Set Target Humidity", { Percent = "80" }))
T.truthy("Valid humidity request is sent", ExecuteCommand("Set Target Humidity", { Percent = "55" }))
T.eq("Humidity request uses HA's action", lastRequest().service_data, { humidity = 55 })
attrs.temperature_unit, attrs.temperature = nil, 21
attrs.target_temp_low, attrs.target_temp_high = nil, nil
sendClimate("state", "heat", attrs)
T.falsy(
  "Native setpoint is unavailable without authoritative units",
  ReceivedFromProxy(5001, "SET_SETPOINT_SINGLE", { CELSIUS = 22 })
)
T.truthy(
  "Missing temperature scale leaves HVAC mode control available",
  ReceivedFromProxy(5001, "SET_MODE_HVAC", { MODE = "Off" })
)
attrs.temperature_unit = "°C"
sendClimate("state", "heat", attrs)
T.truthy("Single setpoint uses scalar field", ReceivedFromProxy(5001, "SET_SETPOINT_SINGLE", { CELSIUS = 22.25 }))
T.eq("Setpoint rounds to the reported step", lastRequest().service_data, { temperature = 22.5 })
sendClimate("state", "unavailable")
T.falsy(
  "Device unavailable means native control cannot send",
  ReceivedFromProxy(5001, "SET_MODE_HVAC", { MODE = "Off" })
)
T.eq("The native thermostat is marked offline", lastNote("CONNECTION"), { CONNECTED = "false" })
T.eq("Unavailable thermostat exposes no stale comfort choices", GetCommandParamList("Set Comfort Setting", "Mode"), {})
attrs.temperature_unit, attrs.temperature = "°F", 68
attrs.current_temperature, attrs.min_temp, attrs.max_temp, attrs.target_temp_step = 69, 50, 86, 1
sendClimate("snapshot", "heat", attrs)
T.eq("Recovery marks the native thermostat online", lastNote("CONNECTION"), { CONNECTED = "true" })
T.eq("A Fahrenheit device leaves the display scale alone", lastNote("SCALE_CHANGED"), { SCALE = "C" })
T.eq("The native proxy receives the single setpoint in Fahrenheit", lastNote("SINGLE_SETPOINT_CHANGED"), {
  SETPOINT = "68",
  SCALE = "F",
})
T.eq("Recovered comfort settings use HA's reported options", GetCommandParamList("Set Comfort Setting", "Mode"), {
  "home",
  "eco",
})
T.truthy(
  "A Celsius command converts into the current Fahrenheit scale",
  ReceivedFromProxy(5001, "SET_SETPOINT_SINGLE", { CELSIUS = 21 })
)
T.eq("The Fahrenheit value is rounded to the reported step", lastRequest().service_data, { temperature = 70 })
local noticeCount = #rig.notes
sendClimate("state", "heat", attrs)
T.eq("Identical Fahrenheit feedback does not repeat notifications", #rig.notes, noticeCount)
attrs.temperature_unit, attrs.temperature = "°C", 20
attrs.current_temperature, attrs.min_temp, attrs.max_temp, attrs.target_temp_step = 21, 10, 30, 0.5
sendClimate("state", "heat", attrs)
T.eq("A device unit change leaves the display scale alone", lastNote("SCALE_CHANGED"), { SCALE = "C" })
T.eq("A device unit change refreshes the temperature in its new unit", lastNote("TEMPERATURE_CHANGED"), {
  TEMPERATURE = "21",
  SCALE = "C",
})
climate:destroy()

T.section("Thermostat custom setpoint limits and the unavailable event")
Properties["Custom setpoint limits"], Properties["Custom setpoint minimum"], Properties["Custom setpoint maximum"] =
  "On", "16", "26"
climate, sendClimate = adapter("climate", "climate.test_thermostat")
T.truthy(
  "the custom minimum is offered while the limits are On",
  climate.definition.offersProperty(climate, "Custom setpoint minimum")
)
sendClimate("snapshot", "heat_cool", attrs)
local limits = lastNote("DYNAMIC_CAPABILITIES_CHANGED")
T.eq("the custom limits narrow the range Control4 offers", {
  limits.SINGLE_SETPOINT_MIN_C,
  limits.SINGLE_SETPOINT_MAX_C,
}, { "16", "26" })
Properties["Custom setpoint maximum"] = "40"
sendClimate("state", "heat_cool", attrs)
T.eq(
  "a custom maximum never widens Home Assistant's range",
  lastNote("DYNAMIC_CAPABILITIES_CHANGED").SINGLE_SETPOINT_MAX_C,
  "30"
)
Properties["Custom setpoint limits"] = "Off"
local refreshed = 0
climate.propertiesChanged = function()
  refreshed = refreshed + 1
end
OnPropertyChanged("Custom setpoint limits")
T.eq("turning the limits off no longer offers the minimum and maximum", {
  climate.definition.offersProperty(climate, "Custom setpoint minimum"),
  climate.definition.offersProperty(climate, "Custom setpoint maximum"),
  refreshed > 0,
}, { false, false, true })
climate.propertiesChanged = nil
sendClimate("state", "heat_cool", attrs)
T.eq(
  "turning the limits off restores Home Assistant's range",
  lastNote("DYNAMIC_CAPABILITIES_CHANGED").SINGLE_SETPOINT_MIN_C,
  "10"
)
rig.events = {}
sendClimate("state", "unavailable", attrs)
T.eq("losing the thermostat fires the unavailable event once", rig.events, { 1002 })
climate:destroy()
Properties["Custom setpoint limits"], Properties["Custom setpoint minimum"], Properties["Custom setpoint maximum"] =
  nil, nil, nil

T.section("Thermostat serializes full range writes before confirmed feedback")
attrs.temperature, attrs.target_temp_low, attrs.target_temp_high = nil, 18, 25
local function reportedRange(low, high)
  local report = {}
  for key, value in pairs(attrs) do
    report[key] = value
  end
  report.target_temp_low, report.target_temp_high = low, high
  return report
end
for _, first in ipairs({ "HEAT", "COOL" }) do
  local second = first == "HEAT" and "COOL" or "HEAT"
  local edits = { HEAT = 20, COOL = 24 }
  climate, sendClimate = adapter("climate", "climate.test_thermostat")
  sendClimate("snapshot", "heat_cool", attrs)
  T.truthy(
    first .. " can be edited first",
    ReceivedFromProxy(5001, "SET_SETPOINT_" .. first, { CELSIUS = edits[first] })
  )
  T.eq(first .. " initially keeps the confirmed opposite bound", lastRequest().service_data, {
    target_temp_low = first == "HEAT" and 20 or 18,
    target_temp_high = first == "COOL" and 24 or 25,
  })
  T.truthy(
    second .. " can be edited before either result",
    ReceivedFromProxy(5001, "SET_SETPOINT_" .. second, { CELSIUS = edits[second] })
  )
  T.eq("Only one range write is in flight", #rig.requests, 1)
  rig.requests[1].promise:resolve({})
  T.eq("The next service merges both changes into the same pair", lastRequest().service_data, {
    target_temp_low = 20,
    target_temp_high = 24,
  })
  T.eq("The edits have not been published as confirmed", {
    lastNote("HEAT_SETPOINT_CHANGED").SETPOINT,
    lastNote("COOL_SETPOINT_CHANGED").SETPOINT,
  }, { "18", "25" })
  rig.requests[2].promise:resolve({})
  sendClimate("state", "heat_cool", reportedRange(20, 24))
  T.eq("Confirmed feedback updates both native bounds", {
    lastNote("HEAT_SETPOINT_CHANGED").SETPOINT,
    lastNote("COOL_SETPOINT_CHANGED").SETPOINT,
  }, { "20", "24" })
  climate:destroy()
end

T.section("Thermostat acceptance, failure and selection changes preserve the authoritative range")
local consumer
climate, sendClimate, consumer = adapter("climate", "climate.test_thermostat")
sendClimate("snapshot", "heat_cool", attrs)
T.truthy(
  "The first heat edit can be accepted before feedback",
  ReceivedFromProxy(5001, "SET_SETPOINT_HEAT", { CELSIUS = 20 })
)
rig.requests[1].promise:resolve({})
T.truthy("A cool edit before feedback is available", ReceivedFromProxy(5001, "SET_SETPOINT_COOL", { CELSIUS = 24 }))
T.eq("The accepted heat edit remains in the pending pair", lastRequest().service_data, {
  target_temp_low = 20,
  target_temp_high = 24,
})
rig.requests[2].promise:resolve({})
sendClimate("state", "heat_cool", reportedRange(20, 25))
T.truthy(
  "A delayed first acknowledgement allows another edit",
  ReceivedFromProxy(5001, "SET_SETPOINT_HEAT", { CELSIUS = 21 })
)
T.eq("The delayed first feedback cannot undo the accepted cool edit", lastRequest().service_data, {
  target_temp_low = 21,
  target_temp_high = 24,
})
T.truthy(
  "Another cool edit waits behind the active request",
  ReceivedFromProxy(5001, "SET_SETPOINT_COOL", { CELSIUS = 23 })
)
rig.requests[3].promise:reject({ kind = "rejected" })
T.eq("A rejected write discards its dependent follow-up", #rig.requests, 3)
T.eq("The original rejection still reaches command feedback", rig.results[#rig.results], "rejected")
T.truthy(
  "A subsequent cool edit can start from confirmed state",
  ReceivedFromProxy(5001, "SET_SETPOINT_COOL", { CELSIUS = 24 })
)
T.eq("A rejected heat edit cannot change the opposite bound on retry", lastRequest().service_data, {
  target_temp_low = 20,
  target_temp_high = 24,
})
T.truthy("A heat edit queues before replacement", ReceivedFromProxy(5001, "SET_SETPOINT_HEAT", { CELSIUS = 21 }))
local replacement = "climate.replacement"
function consumer.readiness:view(target)
  return { evidence_ready = target == replacement }
end
climate:bind(consumer, replacement)
rig.requests[4].promise:resolve({})
T.eq("Retired command acceptance cannot dispatch a queued edit to the replacement", #rig.requests, 4)
sendClimate("snapshot", "heat_cool", reportedRange(16, 27), replacement)
T.truthy("The new thermostat uses its own range", ReceivedFromProxy(5001, "SET_SETPOINT_COOL", { CELSIUS = 25 }))
T.eq("The retired pair cannot contaminate the new thermostat's range", lastRequest().service_data, {
  target_temp_low = 16,
  target_temp_high = 25,
})
T.eq("The new command belongs to the replacement thermostat", lastRequest().target.entity_id, replacement)
rig.requests[5].promise:resolve({})
sendClimate("state", "heat_cool", reportedRange(17, 26), replacement)
T.truthy(
  "The replacement can be controlled after an external range change",
  ReceivedFromProxy(5001, "SET_SETPOINT_HEAT", { CELSIUS = 18 })
)
T.eq("Authoritative external feedback overrides earlier accepted values", lastRequest().service_data, {
  target_temp_low = 18,
  target_temp_high = 26,
})
rig.requests[6].promise:resolve({})
sendClimate("state", "heat_cool", reportedRange(18, 26), replacement)
sendClimate("state", "heat_cool", reportedRange(17, 26), replacement)
T.truthy(
  "a cool edit starts after confirmation and a later external return to the earlier range",
  ReceivedFromProxy(5001, "SET_SETPOINT_COOL", { CELSIUS = 25 })
)
T.eq("a confirmed old intent cannot overwrite the externally changed heat bound", lastRequest().service_data, {
  target_temp_low = 17,
  target_temp_high = 25,
})
climate:destroy()

T.finish()
