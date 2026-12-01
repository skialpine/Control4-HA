-- Reviewed connection moves can land on the replacement's proxy as well as the driver.
local T = require("testlib")
local relays = require("ha.migration-relays")

local original, replacement, proxy, keypad, blind = 85, 61, 62, 90, 63
-- consumer device and port -> { provider device, provider port }
local links = { [keypad .. ".1"] = { original, 200 }, [keypad .. ".2"] = { original, 1 } }
local ports = {
  [original] = { [200] = "BUTTON_LINK", [1] = "RELAY" },
  [replacement] = { [999] = "SKIALPINE_HA_SUITE_V1", [4] = "RELAY", [5001] = "BLIND" },
  [proxy] = { [300] = "BUTTON_LINK" },
  [blind] = { [999] = "HA_DEVICE", [5001] = "BLIND" },
}
-- Each replacement's Coordinator input; every other port is an output.
local inputs = { [replacement] = 999, [blind] = 999 }

function C4:GetProxyDevicesById(id)
  return id == replacement and proxy or nil
end

function C4:GetBoundProviderDevice(device, port)
  local link = links[device .. "." .. port]
  return link and link[1] or 0
end

function C4:Unbind(device, port)
  links[device .. "." .. port] = nil
end

function Bind(provider, port, device, input)
  links[device .. "." .. input] = { provider, port }
end

function GetDeviceBindings(device, _, providerOnly)
  local rows = {}
  if device == keypad then
    for _, input in ipairs({ 1, 2 }) do
      local link = links[keypad .. "." .. input]
      rows[input] = {
        deviceid = keypad,
        isbound = link ~= nil,
        boundprovider = link and { bound = { deviceid = link[1], bindingid = link[2] } } or nil,
      }
    end
    return rows
  end
  for port in pairs(ports[device] or {}) do
    local consumers = {}
    for key, link in pairs(links) do
      if link[1] == device and link[2] == port then
        local id, input = key:match("^(%d+)%.(%d+)$")
        consumers[#consumers + 1] = { deviceid = tonumber(id), bindingid = tonumber(input) }
      end
    end
    rows[port] = { deviceid = device, provider = port ~= inputs[device], boundconsumers = consumers }
  end
  return rows
end

local plan = {
  source = { id = original, family = "garage", edges = {} },
  mappedConnections = {
    { from = 200, to = 300, device = keypad, port = 1, class = "BUTTON_LINK", proxy = true },
    { from = 1, to = 4, device = keypad, port = 2, class = "RELAY" },
  },
}
local function save() end

T.section("A keypad link moves to the replacement proxy and the relay to the driver")
T.eq("the proxy role resolves to the replacement's proxy", relays.target({ proxy = true }, replacement), proxy)
T.eq("an ordinary role stays on the replacement driver", relays.target({}, replacement), replacement)
T.eq("both destination ports verify before the move", relays.destinationIssue(plan, replacement, false), nil)
T.eq("the move completes", relays.move(plan, replacement, false, save), {})
T.eq("the keypad now drives the proxy's Open link", links[keypad .. ".1"], { proxy, 300 })
T.eq("the relay now drives the garage relay", links[keypad .. ".2"], { replacement, 4 })
T.truthy("the transfer verifies against the proxy", relays.transferred(plan, replacement))

T.section("Undo returns both links to the original driver")
T.eq("the undo completes", relays.move(plan, replacement, true, save), {})
T.eq("the keypad returns to the original's link", links[keypad .. ".1"], { original, 200 })
T.eq("the relay returns to the original's relay", links[keypad .. ".2"], { original, 1 })

T.section("An unreviewed link already on the proxy's port blocks the move")
links["91.1"] = { proxy, 300 }
T.eq(
  "another keypad on the proxy's Open link must be reviewed first",
  relays.destinationIssue(plan, replacement, false),
  "Review the extra connections on the replacement in Composer, then recheck migration."
)
links["91.1"] = nil

T.section("A Blinds replacement verifies on the input it keeps from its predecessor")
T.eq(
  "the retained Coordinator input is the one checked",
  relays.destinationIssue(
    { source = { id = original, family = "blinds", edges = {} }, mappedConnections = {} },
    blind,
    false
  ),
  nil
)

T.section("A replacement without a proxy cannot receive a proxy link")
function C4:GetProxyDevicesById()
  return nil
end
T.eq("the move refuses before disconnecting anything", relays.move(plan, replacement, false, save).error ~= nil, true)
T.eq("the keypad keeps its original link", links[keypad .. ".1"], { original, 200 })

T.finish()
