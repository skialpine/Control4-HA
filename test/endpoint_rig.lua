-- A suite driver for a template conformance rig (test/thermostat_rigs.lua, test/lock_rigs.lua): the real driver
-- chunk and its Coordinator connection, with only Director's binding lookup and the Coordinator's replies faked.
-- The Coordinator selects the entity, reports it ready, carries out a service 10 ms after accepting it, and
-- answers data reads through the family's `read`. Each family gives only its state, attributes and replies.
local codec = require("ha.codec")
local ids = require("ha.identities")
local Peer = require("coordinator_peer")
local persist = require("lib.persist")

local M = {}

--- @class EndpointRigOptions
--- @field family string The suite family, as ha.identities names it.
--- @field folder string The driver's folder under drivers/.
--- @field entity string The entity the rig selects.
--- @field drivers table The conformance kit's driver loader (lock_drivers, thermostat_drivers).
--- @field observe fun(): string, table The entity's state and attributes now.
--- @field apply fun(arguments: table) Carries out a service Home Assistant accepted.
--- @field read? fun(arguments: table, answer: fun(value: any)) Answers a data read; none expected without it.
--- @field fresh boolean Whether this load starts afresh: forgets the selection and selects the entity again.
--- @field forget? string[] More persisted keys a fresh load forgets.
--- @field prepare? fun() Runs after the driver chunk loads, before OnDriverInit.

--- Loads the driver for harness `h`, with its Coordinator faked as `options` says.
--- @param h table The conformance harness.
--- @param options EndpointRigOptions
--- @return { driver: any, report: fun(), drop: fun(), back: fun() }
function M.load(h, options)
  local entity = options.entity
  local previousProperty = C4.UpdateProperty
  local transport, peer = true, nil
  function C4:UpdateProperty(name, value)
    Properties[name] = value
  end

  local function emit(kind, data)
    peer.emit(kind, data)
  end
  local function readiness(snapshotted)
    emit("readiness", {
      entity_id = entity,
      transport = transport,
      subscription = transport,
      snapshot = transport and snapshotted,
      available = transport and snapshotted,
    })
  end
  local function report()
    if not peer.lease or not transport then
      return
    end
    local state, attributes = options.observe()
    emit("state", { entity_id = entity, state = state, attributes = codec.object(attributes) })
    readiness(true)
  end
  -- A read's answer, as the Coordinator gives it: one page of JSON.
  local function answer(data, value)
    emit("result", {
      entity_id = entity,
      request_id = data.request_id,
      operation = "data",
      status = "data",
      page = { index = 1, count = 1, chunk = codec.encode(value) },
    })
  end

  local function receive(data)
    if data.op == "select" then
      emit("selected", codec.object({}))
      if data.entities[1] == entity then
        readiness(false)
        report()
      end
    elseif data.op == "request" and transport then
      assert(data.entity_id == entity)
      if data.operation == "data" then
        assert(options.read, "Unexpected data read")
        return options.read(data.arguments, function(value)
          answer(data, value)
        end)
      end
      assert(data.operation == "service" or data.operation == "verify_target")
      if data.operation == "service" then
        h.clock.at(10, function()
          options.apply(data.arguments)
          report()
        end)
      end
      emit("result", {
        entity_id = entity,
        request_id = data.request_id,
        operation = data.operation,
        status = data.operation == "service" and "accepted" or "verified",
      })
    end
  end
  peer = Peer.new({ input = ids.coordinatorInput(options.family), receive = receive })
  local restoreClock = h.clock.restore
  local destroy
  h.clock.restore = function()
    if destroy then
      destroy()
    end
    peer.restore()
    C4.UpdateProperty = previousProperty
    restoreClock()
  end
  if options.fresh then
    persist:delete("HA.DeviceSelection")
    for _, key in ipairs(options.forget or {}) do
      persist:delete(key)
    end
    ShimPersistLand()
  end
  local D = options.drivers
  local sharedProperties = assert(io.open(D.root() .. "/src/ha/endpoint-properties.xml"))
  D.seedProperties(sharedProperties:read("*a"))
  sharedProperties:close()
  local driver = assert(D.load(D.root(), options.folder))
  destroy = OnDriverDestroyed
  if options.prepare then
    options.prepare()
  end
  OnDriverInit()
  OnDriverLateInit()
  if options.fresh then
    UpdateProperty("Manual entity ID", entity, true)
  end
  return {
    driver = driver,
    report = report,
    drop = function()
      transport, peer.epoch = false, peer.epoch + 1
      readiness(false)
    end,
    back = function()
      transport, peer.epoch = true, peer.epoch + 1
      readiness(false)
      report()
    end,
  }
end

return M
