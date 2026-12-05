-- Selected ordinary state on the authenticated HA WebSocket.
local codec = require("ha.codec")
local contract = require("ha.contract")
local metrics = require("ha.performance").shared
local Filtered = {}
Filtered.__index = Filtered

local GROUP_SIZE, IN_FLIGHT, MESSAGE_LIMIT = 32, 2, 64 * 1024
-- Sensors expose last_reported to Programming. HA omits it from compact state.
local ordinary = {
  light = true,
  switch = true,
  input_boolean = true,
  binary_sensor = true,
  select = true,
  input_select = true,
  fan = true,
  humidifier = true,
  cover = true,
  media_player = true,
  climate = true,
}
local sensitive = { event = true, lock = true, alarm_control_panel = true, garage = true }

local function timestamp(value)
  if type(value) ~= "number" or value ~= value or value < 0 or value >= 4102444800 then
    return nil
  end
  local micros = math.floor(value * 1000000 + 0.5)
  return os.date("!%Y-%m-%dT%H:%M:%S", math.floor(micros / 1000000)) .. string.format(".%06dZ", micros % 1000000)
end

local function copy(value)
  local result = codec.object({})
  for key, field in pairs(value or {}) do
    result[key] = field
  end
  return result
end

local function apply(entry, previous, plus, minus)
  if not codec.isObject(plus) or minus ~= nil and not codec.isObject(minus) then
    return nil
  end
  local state = copy(previous)
  state.entity_id = entry.entity
  if plus.s ~= nil then
    state.state = plus.s
  end
  if plus.lc ~= nil then
    state.last_changed = timestamp(plus.lc)
    if not state.last_changed then
      return nil
    end
    state.last_updated = state.last_changed
  end
  if plus.lu ~= nil then
    state.last_updated = timestamp(plus.lu)
    if not state.last_updated then
      return nil
    end
  end
  if plus.c ~= nil then
    local context = previous and copy(state.context) or codec.object({ parent_id = codec.null, user_id = codec.null })
    if type(plus.c) == "string" then
      context.id = plus.c
    elseif codec.isObject(plus.c) then
      for _, key in ipairs({ "id", "parent_id", "user_id" }) do
        if plus.c[key] ~= nil then
          context[key] = plus.c[key]
        end
      end
    else
      return nil
    end
    state.context = context
  end

  local removed = minus and minus.a
  if plus.a ~= nil and not codec.isObject(plus.a) or removed ~= nil and not codec.isArray(removed) then
    return nil
  end
  if plus.a or removed then
    local attributes = copy(state.attributes)
    for key, value in pairs(plus.a or {}) do
      attributes[key] = value
    end
    for _, key in ipairs(removed or {}) do
      if type(key) ~= "string" then
        return nil
      end
      attributes[key] = nil
    end
    state.attributes = attributes
  end
  if not contract.state(state, entry.entity) or state.attributes.device_class == "garage" then
    return nil
  end
  return state
end

function Filtered.new(hub)
  return setmetatable({
    hub = hub,
    groups = {},
    queued = {},
    inFlight = 0,
    timer = hub.prefix .. "filtered.queue",
  }, Filtered)
end

function Filtered:eligible(entry)
  local domain = contract.entityDomain(entry.entity)
  if entry.legacy or entry.exactFallback or self.unsupported or not ordinary[domain] then
    return false
  end
  for device in pairs(entry.members) do
    local family = self.hub.consumers[device].family
    if not family or sensitive[family] or domain == "cover" and family ~= "blinds" then
      return false
    end
  end
  return next(entry.members) ~= nil
end

function Filtered:queue(entry)
  if entry.filteredNext or self.queued[entry.entity] then
    return
  end
  self.queued[entry.entity] = entry
  self.recovery = self.recovery or metrics:start("filtered.recovery")
  self:schedule()
end

function Filtered:schedule()
  if self.scheduled or self.inFlight >= IN_FLIGHT or not next(self.queued) then
    return
  end
  self.scheduled = SetTimer(self.timer, 1, function()
    self.scheduled = nil
    self:flush()
  end)
end

function Filtered:complete(group, outcome)
  if not group.initial then
    return
  end
  group.initial = false
  self.inFlight = self.inFlight - 1
  self.recoveryFailed = self.recoveryFailed or outcome == "failed" or outcome == "timeout"
  pcall(CancelTimer, group.timer)
  metrics:finish(group.first, outcome)
  metrics:finish(group.last, outcome)
  self:schedule()
end

function Filtered:close(group, outcome, unsubscribe)
  if self.groups[group.id] ~= group then
    return
  end
  self.groups[group.id] = nil
  self:complete(group, outcome)
  if unsubscribe then
    self.hub:_unsubscribe(group.id, true)
  end
end

function Filtered:detach(group, entry)
  group.entries[entry.entity], group.states[entry.entity] = nil, nil
  if entry.filteredNext == group then
    entry.filteredNext = nil
  end
  if entry.filtered == group then
    entry.filtered = nil
  end
  group.membershipChanged = true
  if not next(group.entries) and group.accepted then
    self:close(group, "retired", true)
    self:finishRecovery()
  end
end

function Filtered:remove(entry)
  self.queued[entry.entity] = nil
  if entry.filteredNext then
    self:detach(entry.filteredNext, entry)
  end
  local group = entry.filtered
  if group then
    self:detach(group, entry)
    -- Keep publication with the old group until each survivor has its new
    -- snapshot. Released IDs immediately lose their publication owner.
    for _, survivor in pairs(group.entries) do
      self:queue(survivor)
    end
  end
end

function Filtered:failEntry(group, entry, kind)
  if group ~= entry.filtered and group ~= entry.filteredNext then
    return
  end
  local waiting = group == entry.filtered and entry.filteredNext and kind ~= "permission_denied"
  if waiting then
    self:detach(group, entry)
  else
    self:remove(entry)
    entry.exactFallback = true
  end
  entry.ready, entry.state, entry.reading = false, nil, false
  entry.revision = entry.revision + 1
  self.hub.artwork:forget(entry.entity)
  if kind == "permission_denied" then
    entry.filteredDenied = true
  end
  self.hub:_members(entry, "failure", { entity_id = entry.entity, boundary = "subscription", kind = kind })
  self.hub:_readiness(entry)
  if not waiting and self.hub.entities[entry.entity] == entry then
    self.hub:_start(entry)
  end
end

function Filtered:failGroup(group, kind, cleanup)
  local entries = group.entries
  group.entries = {}
  self:close(group, kind == "timeout" and "timeout" or "failed", group.accepted or kind == "timeout" or cleanup)
  for _, entry in pairs(entries) do
    self:failEntry(group, entry, kind)
  end
  self:finishRecovery()
end

function Filtered:reject(id, kind)
  -- HA can report a failed live state diff as a result under the subscription ID.
  local group = self.groups[id]
  if group and group.accepted then
    self:failGroup(group, kind)
  end
end

function Filtered:flush()
  while self.hub.online and self.inFlight < IN_FLIGHT and next(self.queued) do
    local group = {
      entries = {},
      states = {},
      initial = true,
      first = metrics:start("filtered.first_ready", self.recovery),
      last = metrics:start("filtered.last_ready", self.recovery),
    }
    local entityIds = codec.array({})
    for entity, entry in pairs(self.queued) do
      self.queued[entity] = nil
      if self:eligible(entry) then
        entityIds[#entityIds + 1] = entity
        group.entries[entity], entry.filteredNext = entry, group
        if #entityIds == GROUP_SIZE then
          break
        end
      else
        self.hub:_start(entry)
      end
    end
    if #entityIds > 0 then
      self.inFlight = self.inFlight + 1
      self.hub:_request({ type = "subscribe_entities", entity_ids = entityIds }, function(ok, result)
        if self.groups[group.id] ~= group then
          return
        end
        if not ok then
          self.unsupported = result.kind == "unsupported" or self.unsupported
          return self:failGroup(group, result.kind)
        end
        group.accepted = true
        if not next(group.entries) then
          self:close(group, "retired", true)
          return self:finishRecovery()
        end
        if group.early then
          local early = group.early
          group.early = nil
          return self:event(group.id, early)
        end
        SetTimer(group.timer, 5000, function()
          if self.groups[group.id] == group and group.initial then
            self:failGroup(group, "timeout")
          end
        end)
      end, function(id)
        group.id, group.timer = id, self.hub.prefix .. "filtered." .. id
        self.groups[id] = group
      end, 5000, "filtered.subscribe")
    end
  end
  self:finishRecovery()
end

function Filtered:finishRecovery()
  if self.inFlight == 0 and not next(self.queued) then
    metrics:finish(self.recovery, self.recoveryFailed and "failed" or "ok")
    self.recovery, self.recoveryFailed = nil, nil
  end
end

function Filtered:begin(group, event)
  if not codec.isObject(event.a) or event.c ~= nil or event.r ~= nil then
    return self:failGroup(group, "invalid_state")
  end
  -- An entity missing from the first state is one Home Assistant has not
  -- loaded yet, as while it starts: it stays in the group, whose events add
  -- it once it appears, and is read like an exact subscription's entity so
  -- one that is gone reports it. A state kept from a previous group is
  -- dropped first, since that group's removal may never reach it. Only a
  -- malformed state falls back.
  local failed, absent = {}, {}
  for entity, entry in pairs(group.entries) do
    local add = event.a[entity]
    local state = add ~= nil and apply(entry, nil, add)
    if state or add == nil then
      local prior = entry.filtered
      if prior then
        self:detach(prior, entry)
      end
      if self.groups[group.id] ~= group then
        return
      end
      entry.filtered, entry.filteredNext, entry.ready = group, nil, true
      if state then
        group.states[entity] = state
        self.hub:_publishState(entry, state, true)
        metrics:finish(group.first, "ok")
      else
        absent[#absent + 1] = entry
      end
    else
      failed[#failed + 1] = entry
    end
  end
  self:complete(group, #failed > 0 and "failed" or #absent > 0 and "unavailable" or "ok")
  for _, entry in ipairs(failed) do
    self:failEntry(group, entry, "invalid_state")
  end
  for _, entry in ipairs(absent) do
    if entry.state then
      self.hub:_publishState(entry, codec.null)
    end
    self.hub:_readiness(entry)
    self.hub:_read(entry)
  end
  if group.membershipChanged then
    for _, entry in pairs(group.entries) do
      self:queue(entry)
    end
  end
  self:finishRecovery()
end

function Filtered:event(id, event, bytes)
  local group = self.groups[id]
  if not group then
    return false
  end
  if bytes and bytes > MESSAGE_LIMIT or not codec.isObject(event) then
    self:failGroup(group, "invalid_state", true)
  elseif not group.accepted then
    if group.early then
      self:failGroup(group, "invalid_state", true)
    else
      group.early = event
    end
  elseif group.initial then
    self:begin(group, event)
  else
    if
      event.a ~= nil and not codec.isObject(event.a)
      or event.c ~= nil and not codec.isObject(event.c)
      or event.r ~= nil and not codec.isArray(event.r)
    then
      self:failGroup(group, "invalid_state")
      return true
    end
    for entity, entry in pairs(group.entries) do
      local add, diff = event.a and event.a[entity], event.c and event.c[entity]
      if add ~= nil or diff ~= nil then
        local previous = group.states[entity]
        local state = add ~= nil and diff == nil and apply(entry, nil, add)
          or add == nil and previous and codec.isObject(diff) and apply(entry, previous, diff["+"], diff["-"])
        if state then
          group.states[entity] = state
          self.hub:_publishState(entry, state)
        else
          self:failEntry(group, entry, "invalid_state")
        end
      end
    end
    for _, entity in ipairs(event.r or {}) do
      local entry = group.entries[entity]
      if entry then
        group.states[entity] = nil
        self.hub:_publishState(entry, codec.null)
      end
    end
  end
  return true
end

function Filtered:discardMessage(raw, invalid)
  if not invalid and #raw <= MESSAGE_LIMIT then
    return false
  end
  -- HA's initial packet prefixes the ID. Cached live diffs append it. Limit
  -- inspection to the two fixed-size boundaries before invoking the decoder.
  local id = raw:sub(1, 80):match('^{"id":(%d+),"type":"event","event":')
    or raw:sub(1, 32):match('^{"type":"event","event":') and raw:sub(-32):match(',"id":(%d+)}$')
  local group = self.groups[tonumber(id)]
  if group then
    self:failGroup(group, "invalid_state", true)
    return true
  end
  return false
end

function Filtered:reset()
  pcall(CancelTimer, self.timer)
  self.scheduled = nil
  for _, group in pairs(self.groups) do
    pcall(CancelTimer, group.timer)
    metrics:finish(group.first, "disconnected")
    metrics:finish(group.last, "disconnected")
  end
  self.groups, self.queued, self.inFlight, self.unsupported = {}, {}, 0, nil
  for _, entry in pairs(self.hub.entities) do
    entry.filtered, entry.filteredNext, entry.exactFallback, entry.filteredDenied = nil, nil, nil, nil
  end
  metrics:finish(self.recovery, "disconnected")
  self.recovery, self.recoveryFailed = nil, nil
end

return Filtered
