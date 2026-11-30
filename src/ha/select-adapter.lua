-- Programming for a selected Home Assistant select entity: one event per
-- option, fired when that option becomes the confirmed selection, and a Set
-- Option command limited to the current options.
local Adapter = require("ha.endpoint-adapter")
local codec = require("ha.codec")
local contract = require("ha.contract")
local events = require("lib.events")
local log = require("lib.logging")
local values = require("lib.values")

local NAMESPACE = "HA.Select"
local UNAVAILABLE = 1000
local definition = { family = "select" }

function definition.supports(entity)
  return contract.entityDomain(entity) == "select"
end

-- The projection reports a selection outside the options as unknown, so a
-- decoded option is always one of them.
function definition.decode(raw, attributes)
  if not codec.isArray(attributes.options) then
    return nil
  end
  local options = {}
  for _, option in ipairs(attributes.options) do
    options[#options + 1] = option
  end
  return { option = raw, options = options, label = raw }
end

function definition.same(current, previous)
  return current.option == previous.option
    and table.concat(current.options, "\n") == table.concat(previous.options, "\n")
end

local function offered(state, option)
  for _, item in ipairs(state and state.options or {}) do
    if item == option then
      return true
    end
  end
  return false
end

-- An option keeps its event once added, so saved Programming survives the
-- entity no longer offering it.
local function addEvent(option)
  events:getOrAddEvent(NAMESPACE, option, option, "When NAME selects " .. option)
end

-- A migrating legacy Select's options arrive before the entity is selected.
definition.migrationSettings = {
  domain = "select",
  properties = {},
  events = { namespace = NAMESPACE, add = addEvent },
}

function definition.install(adapter)
  -- Programming can use these before the first report.
  for _, name in ipairs({ "Selected Option", "Options" }) do
    if not values:getValue(name) then
      values:update(name, "", "STRING")
    end
  end
  adapter:handle(TC, "IS_AVAILABLE", function()
    return adapter:confirmed() ~= nil
  end)
  adapter:handle(GCPL, "Set_Option", function(parameter)
    local state = adapter:confirmed()
    return parameter == "Option" and state and state.options or {}
  end)
  adapter:handle(EC, "Set_Option", function(params)
    local state = adapter:confirmed()
    if not offered(state, params.Option) then
      local current = state and table.concat(state.options, ", ") or "unavailable"
      local message = ("%s is not a current option. Current options: %s."):format(tostring(params.Option), current)
      values:update("Last Command Result", message, "STRING")
      log:warn("Set Option: %s", message)
      return false
    end
    return adapter:command("select_option", { option = params.Option })
  end)
end

function definition.publish(state, previous, kind)
  if not state then
    if kind == "lost" then
      C4:FireEventByID(UNAVAILABLE)
    end
    return
  end
  for _, option in ipairs(state.options) do
    addEvent(option)
  end
  values:update("Selected Option", state.option, "STRING")
  values:update("Options", table.concat(state.options, ", "), "STRING")
  if kind == "state" and previous and state.option ~= previous.option then
    events:fire(NAMESPACE, state.option)
  end
end

return {
  new = function()
    return Adapter.new(definition)
  end,
}
