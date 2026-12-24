-- Shared Experience Button commands and confirmed state notifications.
-- `ids` names the driver's bindings. Leave out `proxy` for a relay without an app button, and `links`
-- for a driver without Button Links.
require("lib.utils")
local values = require("lib.values")
local Relay = require("extend.relay")
local M = {}

local presentation = {
  on = { label = "On", relay = "CLOSED" },
  off = { label = "Off", relay = "OPENED" },
  buttons = { label = "Buttons only" },
  unavailable = { label = "Unavailable" },
}
local relayActions = { CLOSE = "on", OPEN = "off", TOGGLE = "toggle" }
local buttonActions = { ["0"] = "on", ["1"] = "off" }

local function clickAction(params)
  if type(params) ~= "table" or (params.ACTION ~= 2 and params.ACTION ~= "2") then
    return nil
  end
  local button = params.BUTTON_ID
  if
    type(button) == "number" and (button == 0 or (button > 0 and button < 2147483648 and button == math.floor(button)))
  then
    button = tostring(button)
  end
  if type(button) == "string" and (button == "" or button:match("^%d+$")) then
    return buttonActions[button] or "toggle"
  end
end

function M.publish(ids, icon, event)
  local definition = presentation[icon]
  values:update("State", definition.label, "STRING")
  values:update("Available", definition.relay ~= nil, "BOOL")
  if ids.proxy then
    C4:SendToProxy(ids.proxy, "ICON_CHANGED", { icon = icon, icon_description = definition.label })
  end
  if definition.relay then
    Relay.notify(ids.relay, definition.relay == "CLOSED", event)
  end
  if event then
    C4:FireEventByID(event)
  end
end

function M.bind(self, ids, install)
  -- The template dispatcher normalizes spaces. Keep the compact names for saved scripts.
  for command, action in pairs({ Turn_On = "on", Turn_Off = "off", TurnOn = "on", TurnOff = "off", Toggle = "toggle" }) do
    install(EC, command, function()
      return self:command(action)
    end)
  end
  if ids.proxy then
    install(RFP, ids.proxy, function(_, command)
      return command == "SELECT" and self:command("toggle")
    end)
  end
  install(RFP, ids.relay, function(_, command, params)
    return self:command(command == "BUTTON_ACTION" and clickAction(params) or relayActions[command])
  end)
  local function link(id, action)
    install(RFP, id, function(_, command, params)
      if command == "BUTTON_ACTION" then
        return self:command(clickAction(params))
      end
      return command == "DO_CLICK" and self:command(action)
    end)
  end
  if ids.links then
    link(ids.links.top, "on")
    link(ids.links.bottom, "off")
    link(ids.links.toggle, "toggle")
  end
  install(TC, "IS_ON", function()
    return self:confirmed() == "on"
  end)
  install(TC, "IS_OFF", function()
    return self:confirmed() == "off"
  end)
  install(TC, "IS_AVAILABLE", function()
    return self:confirmed() ~= nil
  end)
end

return M
