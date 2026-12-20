-- The owner stops the subscription before reusing a device/event pair.
require("drivers-common-public.global.handlers")

local function subscribe(device, keys, emit)
  local active = true
  local function observed(source, id)
    if active and source == device and keys[id] ~= nil then
      emit(keys[id])
    end
  end
  for id in pairs(keys) do
    RegisterDeviceEvent(device, id, observed)
  end
  return function()
    if active then
      active = false
      for id in pairs(keys) do
        UnregisterDeviceEvent(device, id)
      end
    end
  end
end

return { subscribe = subscribe }
