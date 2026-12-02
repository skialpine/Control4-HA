-- Automatic notifications: a push notification, an email, or both, sent when
-- something the installer chose happens, with no Programming. They go through
-- the Push Notification and Email Notification agents every Control4 project
-- has, with the same commands their Programming actions send. Control4's cloud
-- delivers them, which needs a 4Sight or Connect subscription.
local log = require("lib.logging")

local M = {}

local PUSH_AGENT = "control4_agent_notification.c4i"
local EMAIL_AGENT = "control4_agent_emailnotification.c4i"

M.EMAIL = "Notification email"
M.STATUS = "Notification status"
local PUSH, EMAIL = { Push = true, ["Push and email"] = true }, { Email = true, ["Push and email"] = true }

local function agent(file)
  local ok, found = pcall(C4.GetDevicesByC4iName, C4, file)
  local id = ok and type(found) == "table" and next(found)
  return tonumber(id)
end

local function escape(text)
  return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
end

-- An address the Email Notification agent can take: one address, no spaces.
local function address(value)
  return type(value) == "string" and #value <= 254 and value:match("^[^%s@,;<>]+@[^%s@,;<>]+%.[^%s@,;<>]+$")
end

-- The name the homeowner knows the device by: its proxy's when it has one.
function M.deviceName()
  local me = C4:GetDeviceID()
  local ok, proxies = pcall(C4.GetProxyDevicesById, C4, me)
  -- Director answers a driver's proxy IDs as numbers, the first being the
  -- device the homeowner sees.
  local proxy = ok and tonumber(proxies)
  local named, name = pcall(C4.GetDeviceDisplayName, C4, proxy or me)
  return named and type(name) == "string" and name ~= "" and name or "Home Assistant device"
end

-- Sends one notification as the setting `choice` asks: Off, Push, Email or
-- Push and email.
function M.send(choice, subject, message)
  if PUSH[choice] then
    local push = agent(PUSH_AGENT)
    if push then
      C4:SendToDevice(push, "SEND_NOTIFICATION", {
        SUBJECT = subject,
        MESSAGE = message,
        SEVERITY = 2,
        CATEGORY = 2,
        ADD_TIMESTAMP = 1,
      })
    else
      log:warn("No Push Notification agent in the project: %s was not sent", subject)
    end
  end
  if EMAIL[choice] then
    local to, email = address(Properties[M.EMAIL]), agent(EMAIL_AGENT)
    if not to then
      log:warn("Enter a valid address in %s to email notifications: %s was not sent", M.EMAIL, subject)
    elseif not email then
      log:warn("No Email Notification agent in the project: %s was not emailed", subject)
    else
      C4:SendToDevice(email, "SEND_EMAIL", {
        TO = to,
        SUBJECT = subject,
        EMAIL_XML = "<template><templateid>0</templateid><name /><email><timestamp>1</timestamp><to>"
          .. escape(to)
          .. "</to><subject>"
          .. escape(subject)
          .. "</subject><body>"
          .. escape(message)
          .. "</body></email></template>",
      })
    end
  end
end

-- Sends the notification a "Notify when ..." setting chooses.
function M.notify(setting, subject, message)
  local choice = Properties[setting]
  if choice and choice ~= "Off" then
    M.send(choice, subject, message)
  end
end

-- What the driver's Notify settings can send now, shown in Notification status
-- so a setting that cannot be delivered is visible in Properties.
function M.status()
  local push, email, on = false, false, false
  for name, choice in pairs(Properties) do
    if type(name) == "string" and name:match("^Notify when ") then
      push, email = push or PUSH[choice] == true, email or EMAIL[choice] == true
      on = on or choice ~= "Off"
    end
  end
  if email and not address(Properties[M.EMAIL]) then
    return "Enter a valid Notification email to send email notifications"
  elseif email and not agent(EMAIL_AGENT) then
    return "This project has no Email Notification agent"
  elseif push and not agent(PUSH_AGENT) then
    return "This project has no Push Notification agent"
  end
  return on and "Ready" or "Off"
end

-- Whether a migrating driver's saved address can be carried over. The legacy
-- drivers took any address; the status check flags a bad one.
function M.carriedEmail(value)
  return type(value) == "string" and #value <= 254 and not value:find("%c")
end

-- The Notify settings and address a migrating driver's alerts may set, as
-- endpoint migrationSettings properties.
function M.migrationProperties(names)
  local choices = { Off = true, Push = true, Email = true, ["Push and email"] = true }
  local properties = { [M.EMAIL] = M.carriedEmail }
  for _, name in ipairs(names) do
    properties[name] = choices
  end
  return properties
end

function M.refresh()
  if Properties[M.STATUS] ~= nil then
    UpdateProperty(M.STATUS, M.status())
  end
end

-- Keeps Notification status current as the address and Notify settings change.
function M.install()
  if Properties[M.EMAIL] == nil then
    return
  end
  for name in pairs(Properties) do
    if type(name) == "string" and (name == M.EMAIL or name:match("^Notify when ")) then
      OPC[name:gsub("%W+", "_")] = M.refresh
    end
  end
  M.refresh()
end

-- The Coordinator's "Notify when disconnected" or "Notify when reconnected"
-- notification, for a connection to Home Assistant that went down or came back.
function M.connection(online)
  local name = M.deviceName()
  if online then
    M.notify("Notify when reconnected", "Home Assistant reconnected", name .. " is connected to Home Assistant again.")
  else
    M.notify(
      "Notify when disconnected",
      "Home Assistant disconnected",
      name .. " lost its connection to Home Assistant."
    )
  end
end

-- The "Notify when unavailable" notification, for when Home Assistant reports
-- the device unavailable (not when the connection to it is lost).
function M.unavailable()
  local name = M.deviceName()
  M.notify(
    "Notify when unavailable",
    name .. " is unavailable",
    "Home Assistant reports " .. name .. " as unavailable."
  )
end

return M
