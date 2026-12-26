-- The HA Lock for the lock conformance run, through test/endpoint_rig.lua, with Lock Code Manager's users and
-- History answered as the Coordinator reads them.
local D = require("lock_drivers")
local codec = require("ha.codec")
local endpointRig = require("endpoint_rig")

local ENTITY = "lock.fixture"

local function rig()
  return {
    name = "HA Lock",
    settleMs = 100,
    load = function(h, initial)
      local state = initial or { status = "locked" }
      -- Lock Code Manager's users on the lock: slot, name, PIN, on or off.
      local users = { { slot = 1, name = "Guest", pin = "4821", active = true } }
      local function listed(withPins)
        local list = {}
        for i, user in ipairs(users) do
          list[i] = codec.object({
            slot = user.slot,
            name = user.name,
            active = user.active,
            in_sync = true,
            pin = withPins and user.pin or nil,
          })
        end
        return codec.object({ managed = true, shared = codec.array({}), users = codec.array(list) })
      end
      local function change(p)
        if p.action == "add" then
          users[#users + 1] = { slot = #users + 1, name = p.name, pin = p.pin, active = p.enabled ~= false }
          return
        end
        for i, user in ipairs(users) do
          if user.slot == p.slot then
            if p.action == "delete" then
              table.remove(users, i)
            elseif p.action == "rename" then
              user.name = p.name
            elseif p.action == "pin" then
              user.pin = p.pin
            else
              user.active = p.action == "enable"
            end
          end
        end
      end
      local function read(args, answer)
        local p = args.parameters or {}
        if args.read == "lock_users" then
          answer(listed(p.pins == true))
        elseif args.read == "lock_history" then
          answer(codec.object({ changes = codec.array({}) }))
        elseif args.read == "lock_user_change" then
          change(p)
          answer(codec.object({ done = true }))
        else
          error("Unexpected read " .. tostring(args.read))
        end
      end

      -- The kit's start state is where the device begins, not a reload: every load selects the lock afresh.
      local device = endpointRig.load(h, {
        family = "lock",
        folder = "lock",
        entity = ENTITY,
        drivers = D,
        observe = function()
          return state.status, { battery_level = 80 }
        end,
        apply = function(args)
          state.status = args.action == "lock" and "locked" or "unlocked"
        end,
        read = read,
        fresh = true,
      })
      h.lock = device.driver
      return {
        state = function()
          return { status = state.status }
        end,
        set = function(changes)
          state.status = changes.status
          device.report()
        end,
        drop = device.drop,
        back = device.back,
      }
    end,
  }
end

return {
  version = require("lock_rig").VERSION,
  rigs = { lock = { rig() } },
}
