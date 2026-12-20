-- Drive both products through the Finite Labs proxy fake. Assert the adapter's
-- actual outbound request in the consumer, where units and services differ.
local Contracts = {}

function Contracts.switch(proxy, state, count, check)
  proxy:send("ON")
  assert(count() == 0, "No control before the first snapshot")
  state("off")
  proxy:send("ON")
  assert(count() == 1)
  check(true)
  state("on")
  proxy:send("OFF")
  assert(count() == 2)
  check(false)
end

function Contracts.levels(proxy, check)
  proxy:send("SET_LEVEL", { LEVEL = 100 })
  check(100)
  proxy:send("SET_MAX_ON_LEVEL", { LEVEL = 80 })
  proxy:send("SET_LEVEL", { LEVEL = 100 })
  check(80)
  proxy:send("SET_MAX_ON_LEVEL", { LEVEL = 100 })
end

function Contracts.relay(state, last)
  state("snapshot", "off")
  assert(last() == "STATE_OPENED", "Startup must report idle without firing Open")
  state("state", "on")
  assert(last() == "CLOSED", "Live closure must be an event")
  state("snapshot", "off")
  assert(last() == "STATE_OPENED", "Resynchronization must not replay Open")
end

return Contracts
