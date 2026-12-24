-- Maps one Home Assistant cover to Control4's blind and Programming controls.
local endpoint = require("ha.endpoint-adapter")
local cover = require("ha.cover-controls")
local native = require("ha.blind-native")
local values = require("lib.values")
local unknown = -1
local relay = 4
local contacts = { [2] = "closed", [3] = "open" }
local unavailableEvent = 1004

local programming = {
  Open = "open_cover",
  Close = "close_cover",
  Stop = "stop_cover",
  Set_Position = "set_cover_position",
  Open_Tilt = "open_cover_tilt",
  Close_Tilt = "close_cover_tilt",
  Stop_Tilt = "stop_cover_tilt",
  Set_Tilt = "set_cover_tilt_position",
}

local function install(adapter)
  local function program(action)
    return function(parameters)
      return cover.command(adapter, action, parameters.Percent)
    end
  end
  for name, action in pairs(programming) do
    adapter:handle(EC, name, program(action))
  end
  native.install(adapter)
  cover.keypad(
    adapter,
    { [200] = "open_cover", [201] = "close_cover", [202] = "toggle" },
    { [0] = "open_cover", [1] = "close_cover", [2] = "toggle" }
  )
  -- Relay and limit contacts serve Control4 relay-controller blind drivers.
  cover.installRelay(adapter, relay, contacts)
end

local function publish(state, previous, kind, adapter)
  native.publish(adapter, state, kind)
  values:update("Position", cover.level(state, cover.lift) or unknown, "NUMBER")
  values:update("Tilt Position", state and state.tilt or unknown, "NUMBER")
  cover.publishContacts(contacts, state, previous, kind == "state" and previous ~= nil)
  if kind == "lost" then
    C4:FireEventByID(unavailableEvent)
  end
end

local definition = {
  family = "blinds",
  supports = cover.supports,
  decode = function(state, attributes)
    if attributes.device_class == "garage" then
      return nil
    end
    local result = cover.decode(state, attributes)
    if result then
      result.limit = cover.limit(state, result)
    end
    return result
  end,
  install = install,
  move = native.move,
  -- Legacy Blind Control Method and Blind Type carry over during migration.
  migrationSettings = {
    domain = "cover",
    properties = {
      ["Control method"] = { Automatic = true, Lift = true, Tilt = true },
      ["Position control"] = { Automatic = true, Positional = true, ["Open and close"] = true },
    },
  },
  managedProperties = { "Position control", "Control method" },
  offersProperty = function(adapter, name)
    return cover.offersProperty(adapter, name, true)
  end,
  publish = publish,
  same = function(state, previous)
    return state.status == previous.status
      and state.flags == previous.flags
      and state.position == previous.position
      and state.tilt == previous.tilt
      and state.limit == previous.limit
  end,
}

return {
  new = function()
    return endpoint.new(definition)
  end,
}
