-- A Home Assistant Coordinator at Director's boundary, for a child driver under
-- test: the binding between them, the child's HA_SUITE_V1 messages to the
-- Coordinator and the Coordinator's replies in its envelope. It needs only
-- ha.codec and ha.identities, so a packaged driver's own bundle can run it.
local codec = require("ha.codec")
local ids = require("ha.identities")

local P = {}

--- The envelope ha.hub's Hub:_emit wraps around each message to a child.
--- `lease` is the child's select message, whose session and selection it answers.
function P.envelope(coordinator, boot, epoch, lease, kind, data)
  return {
    version = ids.api,
    coordinator = coordinator,
    boot = boot,
    epoch = epoch,
    session = lease and lease.session,
    selection = lease and lease.selection,
    kind = kind,
    data = data,
  }
end

local function declared(classes)
  local rows = {}
  for index, class in ipairs(classes) do
    rows[index] = { class = class }
  end
  return rows
end

--- Director's binding from the Coordinator's output to the child's Coordinator
--- input, added to what C4:GetBindingsByDevice and C4:GetBoundProviderDevice
--- answered before. The Coordinator's output declares both classes, as its
--- driver.xml does.
---   link.device, link.coordinator  the two device IDs
---   link.input    the child's Coordinator input (default ids.coordinatorBinding)
---   link.classes  the classes that input declares (default the suite class)
---   link.class    the class the binding was made with (default the suite class)
--- Returns a function that removes the binding again.
function P.link(link)
  local device, coordinator = link.device, link.coordinator
  local input = link.input or ids.coordinatorBinding
  local class = link.class or ids.coordinatorClass
  local previousProvider, previousBindings = C4.GetBoundProviderDevice, C4.GetBindingsByDevice
  local rows = {
    [device] = {
      bindingid = input,
      deviceid = device,
      provider = false,
      isbound = true,
      bindingclasses = declared(link.classes or { ids.coordinatorClass }),
      boundprovider = {
        bound = { deviceid = coordinator, bindingid = ids.coordinatorBinding, boundclasses = { class } },
      },
    },
    [coordinator] = {
      bindingid = ids.coordinatorBinding,
      deviceid = coordinator,
      provider = true,
      isbound = true,
      bindingclasses = declared({ ids.legacyCoordinatorClass, ids.coordinatorClass }),
      boundconsumers = { { deviceid = device, bindingid = input, boundclasses = { class } } },
    },
  }
  function C4:GetBoundProviderDevice(target, binding)
    if tonumber(target) == device and tonumber(binding) == input then
      return coordinator
    end
    return previousProvider(self, target, binding)
  end
  function C4:GetBindingsByDevice(target)
    local answer = previousBindings(self, target)
    local added = rows[tonumber(target)]
    if not added then
      return answer
    end
    local bindings = {}
    for _, existing in ipairs(answer and answer.bindings or {}) do
      if existing.bindingid ~= added.bindingid then
        bindings[#bindings + 1] = existing
      end
    end
    bindings[#bindings + 1] = added
    return { bindings = bindings }
  end
  return function()
    C4.GetBoundProviderDevice, C4.GetBindingsByDevice = previousProvider, previousBindings
  end
end

--- A Coordinator bound to the child (P.link) that takes the child's HA_SUITE_V1
--- messages and answers in its envelope. It takes them at SendSecretToDevice, the
--- suite's private Director boundary, so C4:SendToDevice still sees only the
--- driver's other device commands, as a light group's harness expects.
---   opts.device       the child (default C4:GetDeviceID())
---   opts.coordinator  the Coordinator's device ID (default the child's plus one)
---   opts.input, opts.classes, opts.class  passed to P.link
---   opts.receive(message, peer)  handles each message the child sends the
---                 Coordinator, decoded; a select is peer.lease by then
--- The peer has device, coordinator, boot and epoch (both 1: a test raises epoch
--- for a new Home Assistant connection) and lease, the child's latest select.
---   peer.emit(kind, data, lease)  delivers kind and data to the child through
---                 EC.HA_SUITE_V1, answering lease (default peer.lease)
---   peer.restore()  removes the binding and gives SendSecretToDevice back
function P.new(opts)
  local device = opts.device or C4:GetDeviceID()
  local peer = { device = device, coordinator = opts.coordinator or device + 1, boot = 1, epoch = 1 }
  local unlink = P.link({
    device = device,
    coordinator = peer.coordinator,
    input = opts.input,
    classes = opts.classes,
    class = opts.class,
  })
  local previousSend = SendSecretToDevice
  function SendSecretToDevice(target, command, params, ...)
    if tonumber(target) ~= peer.coordinator or command ~= "HA_SUITE_V1" then
      return previousSend(target, command, params, ...)
    end
    local message = codec.decode(params.PAYLOAD)
    if message.op == "select" then
      peer.lease = message
    end
    if opts.receive then
      opts.receive(message, peer)
    end
  end
  function peer.emit(kind, data, lease)
    local envelope = P.envelope(peer.coordinator, peer.boot, peer.epoch, lease or peer.lease, kind, data)
    EC.HA_SUITE_V1({ PAYLOAD = codec.encode(envelope) })
  end
  function peer.restore()
    SendSecretToDevice = previousSend
    unlink()
  end
  return peer
end

return P
