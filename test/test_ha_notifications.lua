local T = require("testlib")
local fixtures = require("ha_fixtures")
local notifications = require("ha.notifications")

local PUSH, EMAIL, ME = 8, 100113, C4:GetDeviceID()
local function devices(withAgents)
  local registry = { [ME] = { deviceName = "Basement Floor", protocol = true } }
  if withAgents then
    registry[PUSH] = { driverFileName = "control4_agent_notification.c4i", deviceName = "Push Notification" }
    registry[EMAIL] = { driverFileName = "control4_agent_emailnotification.c4i", deviceName = "Email Notification" }
  end
  ShimSetDevices(registry)
end

local sent = {}
local sendToDevice = C4.SendToDevice
function C4:SendToDevice(device, command, params, ...)
  if device == PUSH or device == EMAIL then
    sent[#sent + 1] = { device = device, command = command, params = params }
    return
  end
  return sendToDevice(self, device, command, params, ...)
end
local function take()
  local taken = sent
  sent = {}
  return taken
end
local function subjects()
  local list = {}
  for _, message in ipairs(take()) do
    list[#list + 1] = message.params.SUBJECT
  end
  return list
end

T.section("A notification goes to the project's Push and Email Notification agents")
devices(true)
Properties[notifications.EMAIL] = "owner@example.com"
notifications.send("Push", "Basement Floor: Wet", "Basement Floor changed to Wet.")
T.eq("a push goes to the Push Notification agent", take(), {
  {
    device = PUSH,
    command = "SEND_NOTIFICATION",
    params = {
      SUBJECT = "Basement Floor: Wet",
      MESSAGE = "Basement Floor changed to Wet.",
      SEVERITY = 2,
      CATEGORY = 2,
      ADD_TIMESTAMP = 1,
    },
  },
})
notifications.send("Email", "Tom & Jerry <door>", "Opened.")
local email = take()[1]
T.eq("an email goes to the Email Notification agent", { email.device, email.command, email.params.TO }, {
  EMAIL,
  "SEND_EMAIL",
  "owner@example.com",
})
T.contains("its template escapes the text", email.params.EMAIL_XML, "<subject>Tom &amp; Jerry &lt;door&gt;</subject>")
notifications.send("Push and email", "Both", "Both.")
T.eq("Push and email sends both", #take(), 2)
notifications.send("Off", "Nothing", "Nothing.")
T.eq("Off sends nothing", #take(), 0)
Properties[notifications.EMAIL] = "not an address"
notifications.send("Email", "No address", "No address.")
T.eq("an invalid address sends no email", #take(), 0)
devices(false)
notifications.send("Push and email", "No agents", "No agents.")
T.eq("a project without the agents sends nothing", #take(), 0)
devices(true)
Properties[notifications.EMAIL] = "owner@example.com"

T.section("A notification names the device by its proxy, which the homeowner sees")
ShimSetDevices({
  [ME] = { deviceName = "HA Binary Sensor", protocol = true, proxies = { [900] = {} } },
  [900] = { deviceName = "Basement Floor", protocol = { [ME] = true } },
  [PUSH] = { driverFileName = "control4_agent_notification.c4i" },
  [EMAIL] = { driverFileName = "control4_agent_emailnotification.c4i" },
})
T.eq("the proxy's name, not the driver's", notifications.deviceName(), "Basement Floor")
devices(true)

T.section("Notification status says whether the chosen notifications can be delivered")
local shown
local updateProperty = C4.UpdateProperty
function C4:UpdateProperty(name, value, ...)
  if name == notifications.STATUS then
    shown = value
  end
  return updateProperty(self, name, value, ...)
end
Properties[notifications.STATUS] = ""
Properties["Notify when active"] = "Off"
notifications.install()
T.eq("nothing chosen", shown, "Off")
Properties["Notify when active"] = "Push"
OPC.Notify_when_active("Push")
T.eq("a push with its agent is ready", shown, "Ready")
Properties[notifications.EMAIL] = ""
Properties["Notify when active"] = "Push and email"
OPC.Notify_when_active("Push and email")
T.eq("email without an address asks for one", shown, "Enter a valid Notification email to send email notifications")
Properties[notifications.EMAIL] = "owner@example.com"
OPC.Notification_email("owner@example.com")
T.eq("entering the address makes it ready", shown, "Ready")
devices(false)
T.eq("a project without the agents says so", notifications.status(), "This project has no Email Notification agent")
devices(true)
C4.UpdateProperty = updateProperty
Properties["Notify when active"] = nil
Properties[notifications.STATUS] = nil

T.section("A Binary Sensor notifies on the changes the installer chose")
local rig = fixtures.adapter("ha.binary-sensor-adapter", "binary_sensor.basement_floor", { unchecked = true })
Properties["Notify when active"] = "Push"
Properties["Notify when inactive"] = "Push"
Properties["Notify when unavailable"] = "Push"
rig.send("snapshot", "off", { device_class = "moisture" })
T.eq("the first report is not a change", subjects(), {})
rig.send("state", "on", { device_class = "moisture" })
rig.send("state", "off", { device_class = "moisture" })
T.eq("active and inactive use the sensor's own words", subjects(), {
  "Basement Floor: Wet",
  "Basement Floor: Dry",
})
Properties["Notify when inactive"] = "Off"
rig.send("state", "on", { device_class = "moisture" })
rig.send("state", "off", { device_class = "moisture" })
T.eq("a change set to Off sends nothing", subjects(), { "Basement Floor: Wet" })
rig.send("state", "unavailable")
T.eq("Home Assistant reporting it unavailable notifies", subjects(), { "Basement Floor is unavailable" })
rig.send("snapshot", "off", { device_class = "moisture" })
rig.owner:message("readiness", { entity_id = "binary_sensor.basement_floor", available = false })
T.eq("losing the connection to Home Assistant does not", subjects(), {})
rig.owner:destroy()

T.section("An Alarm Panel notifies when armed, disarmed, set off or unavailable")
local alarm = fixtures.adapter("ha.alarm-adapter", "alarm_control_panel.security", { unchecked = true })
for _, setting in ipairs({
  "Notify when armed",
  "Notify when disarmed",
  "Notify when the alarm goes off",
  "Notify when unavailable",
}) do
  Properties[setting] = "Push"
end
local panel = { supported_features = 3, code_format = "number", code_arm_required = true }
alarm.send("snapshot", "disarmed", panel)
alarm.send("state", "arming", panel)
T.eq("the exit delay is not yet armed", subjects(), {})
alarm.send("state", "armed_away", panel)
alarm.send("state", "triggered", panel)
alarm.send("state", "disarmed", panel)
T.eq("armed, the alarm going off and disarmed notify", subjects(), {
  "Basement Floor: Armed away",
  "Basement Floor: Alarm triggered",
  "Basement Floor: Disarmed",
})
alarm.send("state", "armed_away", panel)
alarm.send("state", "triggered", panel)
alarm.send("state", "armed_away", panel)
T.eq("re-arming itself after going off is not newly armed", subjects(), {
  "Basement Floor: Armed away",
  "Basement Floor: Alarm triggered",
})
alarm.send("state", "unavailable", panel)
T.eq("unavailable notifies", subjects(), { "Basement Floor is unavailable" })
alarm.owner:destroy()

C4.SendToDevice = sendToDevice
ShimResetDevices()
T.finish()
