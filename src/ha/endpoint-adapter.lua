-- Shared feedback and handler lifecycle for native Home Assistant endpoints.
local codec = require("ha.codec")
local commandResult = require("ha.command-result")
local contract = require("ha.contract")
local events = require("lib.events")
local loadCommand = require("ha.load-command")
local metrics = require("ha.performance").shared
local notifications = require("ha.notifications")
local persist = require("lib.persist")
local values = require("lib.values")

local Adapter = {}
Adapter.__index = Adapter

function Adapter.installHandler(owner, handlers, key, handler)
  handlers[key] = handler
  owner.owned[#owner.owned + 1] = { handlers, key, handler }
end

function Adapter.removeHandlers(owner)
  for _, entry in ipairs(owner.owned or {}) do
    local handlers, key, handler = unpack(entry)
    if handlers[key] == handler then
      handlers[key] = nil
    end
  end
  owner.owned = nil
end

-- A family supplies domain validation, state decoding and native publication.
-- Only an authenticated selected endpoint report can change published state.
-- A family that declares migrationSettings ({ domain, properties = { name =
-- { choice = true } or a validating function }, staged = optional function
-- run after the writes }) accepts a migrating driver's reviewed settings. Only
-- declared properties with declared choices are written, and only to the
-- endpoint being selected. A family that names its events after what Home
-- Assistant reports also declares events = { namespace, add } and accepts
-- PROGRAMMING_EVENTS: the original's event names, which it adds before its
-- entity is selected so Programming can move to them. It reports its event IDs
-- by name through programmingEvents.
local PROGRAMMING_EVENTS = contract.programmingEvents
local eventNames = contract.decodeEventNames

local function settingsHooks(owner, declared)
  local function eventIds()
    local ids = {}
    for name, event in pairs(declared.events and events:getEvents()[declared.events.namespace] or {}) do
      ids[name] = Select(event, "eventId")
    end
    return ids
  end
  if declared.events then
    owner.programmingEvents = eventIds
  end
  local function valid(entity, settings)
    if contract.entityDomain(entity) ~= declared.domain or type(settings) ~= "table" then
      return false
    end
    local count = 0
    for name, value in pairs(settings) do
      local choices = declared.properties[name]
      local allowed = type(choices) == "function" and choices(value) or type(choices) == "table" and choices[value]
      if name == PROGRAMMING_EVENTS then
        allowed = declared.events and eventNames(value)
      end
      if not allowed then
        return false
      end
      count = count + 1
    end
    return count > 0
  end
  function owner.verifyMigrationSettings(entity, settings)
    if not valid(entity, settings) then
      return false
    end
    for name, value in pairs(settings) do
      if name == PROGRAMMING_EVENTS then
        local declaredIds = eventIds()
        for _, event in ipairs(eventNames(value)) do
          if not declaredIds[event] then
            return false
          end
        end
      elseif Properties[name] ~= value then
        return false
      end
    end
    return true
  end
  -- The settings this driver did not take, by name, for the Coordinator to show.
  local function rejected(entity, settings, check)
    local names = {}
    for name, value in pairs(type(settings) == "table" and settings or {}) do
      if not check(entity, { [name] = value }) then
        names[#names + 1] = tostring(name)
      end
    end
    table.sort(names)
    return names
  end
  function owner.stageMigrationSettings(entity, settings, done)
    if not valid(entity, settings) then
      return done(false, rejected(entity, settings, valid))
    end
    for name, value in pairs(settings) do
      if name == PROGRAMMING_EVENTS then
        for _, event in ipairs(eventNames(value)) do
          declared.events.add(event)
        end
      else
        UpdateProperty(name, value)
      end
    end
    -- A driver's own property writes do not reach its change handlers.
    notifications.refresh()
    if declared.staged then
      declared.staged()
    end
    if owner.verifyMigrationSettings(entity, settings) then
      return done(true)
    end
    return done(false, rejected(entity, settings, owner.verifyMigrationSettings))
  end
end

function Adapter.new(definition)
  local owner = setmetatable({ definition = definition, generation = 0 }, Adapter)
  if definition.migrationSettings then
    settingsHooks(owner, definition.migrationSettings)
  end
  return owner
end

function Adapter:handle(handlers, key, handler)
  Adapter.installHandler(self, handlers, key, handler)
end

-- A command the device can't take sends nothing and says why, so Programming
-- that asks for it is never silently ignored. It uses no adapter state, so a
-- module without one calls it as endpoint.refuse(nil, why).
function Adapter:refuse(why)
  if self then
    -- The refusal is now the latest result: an earlier command still waiting
    -- on Home Assistant must not overwrite it.
    self.commandSequence = (self.commandSequence or 0) + 1
  end
  commandResult.set(why)
  return false
end

function Adapter:start()
  if self.destroyed or self.owned then
    return
  end
  self.owned = {}
  self.definition.install(self)
  self:publish(nil, nil, "initial")
end

-- Inside persist:defer, so the variable values one report changes reach
-- storage together under the write-behind the driver lifecycle turns on.
function Adapter:publish(state, previous, kind)
  persist:defer(function()
    local span = metrics:start(self.definition.family .. ".feedback")
    values:update("Available", state ~= nil, "BOOL")
    values:update("State", state and state.label or "Unavailable", "STRING")
    self.definition.publish(state, previous, kind, self)
    self:refreshProperties()
    metrics:finish(span, state and "ok" or "unavailable")
  end)
end

-- Shows or hides the family's managed settings after a report or a setting change.
function Adapter:refreshProperties()
  if self.propertiesChanged then
    self.propertiesChanged()
  end
end

-- reported: Home Assistant reported the entity unavailable, rather than the
-- connection to it being lost; a definition's publish reads it from the adapter.
function Adapter:lost(entity, reported)
  if self.destroyed or (entity and entity ~= self.entity) then
    return
  end
  self.generation = self.generation + 1
  -- Set even without earlier state, so a device first reported unavailable says so.
  self.reportedUnavailable = reported == true
  local previous = self.state
  if previous then
    self.state = nil
    self:publish(nil, previous, entity and "lost" or "reset")
  end
end

function Adapter:bind(consumer, entity, onResult, _, feedbackChanged)
  if self.destroyed then
    return
  end
  self:lost()
  self.consumer, self.onResult, self.feedbackChanged = consumer, onResult, feedbackChanged
  self.feedbackUnavailable = nil
  self.entity = self.definition.supports(entity) and entity or nil
  self:_resetHelpers()
  if self.definition.bound then
    self.definition.bound(self)
  end
end

-- Helpers are separately chosen entities with one declared role each, such as a
-- mode selector or a clear-hold button. They follow the primary selection and
-- never stand in for it: losing one disables only the feature that uses it.
function Adapter:auxiliaries()
  local list, seen = {}, {}
  if not self.entity or not self.definition.auxiliaries then
    return list
  end
  for role, entity in pairs(self.definition.auxiliaries(self) or {}) do
    if contract.auxiliaryDomain(entity) and entity ~= self.entity and not seen[entity] then
      seen[entity] = role
      list[#list + 1] = entity
    end
  end
  table.sort(list)
  return list, seen
end

function Adapter:_resetHelpers()
  local previous = self.helpers or {}
  local _, roles = self:auxiliaries()
  self.helperRoles, self.helpers = roles or {}, {}
  self.helperGeneration = (self.helperGeneration or 0) + 1
  if self.definition.helper then
    for entity, state in pairs(previous) do
      self.definition.helper(self, nil, entity, state)
    end
  end
end

-- Recompute helper roles after an installer edit and ask the owner to
-- resubscribe. The primary selection and its confirmed feedback are kept.
function Adapter:helpersChanged()
  if self.destroyed then
    return
  end
  self:_resetHelpers()
  if self.reselect then
    self.reselect()
  end
end

function Adapter:helper(role)
  for entity, owner in pairs(self.helperRoles or {}) do
    if owner == role then
      local consumer, state = self.consumer, self.helpers[entity]
      if state and consumer and consumer:_current() and consumer.readiness:view(entity).evidence_ready then
        return state, entity
      end
      return nil, entity
    end
  end
end

-- Without onResult, Home Assistant's answer reaches Last Command Result as a
-- command's does, unless a newer command has been sent since; onResult hears
-- the result and whether it is still the latest. A background press the user
-- didn't ask for passes false: it reports nothing and leaves the latest command
-- as it was.
function Adapter:helperCommand(role, action, parameters, onResult)
  local state, entity = self:helper(role)
  if self.destroyed or not state then
    return false
  end
  local generation = self.helperGeneration
  local sequence
  if onResult ~= false then
    self.commandSequence = (self.commandSequence or 0) + 1
    sequence = self.commandSequence
  end
  return loadCommand.send(self.consumer, entity, action, parameters, function(result)
    if onResult then
      onResult(result, self.commandSequence == sequence)
    elseif onResult == nil and self.onResult and self.commandSequence == sequence then
      self.onResult(result)
    end
  end, function()
    return not self.destroyed and self.helperGeneration == generation and self.consumer:_current()
  end, self.definition.family .. ".helper")
end

function Adapter:_helperMessage(kind, data)
  local entity = data.entity_id
  local previous = self.helpers[entity]
  local current
  if (kind == "snapshot" or kind == "state") and contract.state(data, entity) then
    current = contract.reportsAvailable(entity, data.state) and data or nil
  elseif
    kind ~= "failure"
    and not (kind == "readiness" and not (data.transport and data.subscription and data.snapshot and data.available))
  then
    return
  end
  self.helpers[entity] = current
  if self.definition.helper then
    local span = metrics:start(self.definition.family .. ".helper_feedback")
    self.definition.helper(self, current, entity, previous)
    metrics:finish(span, current and "ok" or "unavailable")
  end
end

function Adapter:unbind()
  self:bind(nil)
end

function Adapter:destroy()
  if self.destroyed then
    return
  end
  self:unbind()
  self.destroyed = true
  if self.definition.destroy then
    self.definition.destroy(self)
  end
  Adapter.removeHandlers(self)
end

function Adapter:confirmed()
  local consumer, entity = self.consumer, self.entity
  if
    not self.destroyed
    and self.state
    and consumer
    and entity
    and consumer:_current()
    and consumer.readiness:view(entity).evidence_ready
  then
    return self.state
  end
end

-- Declines a command the device cannot take now, saying why in Last Command
-- Result: Home Assistant reports it unavailable, or the connection is down.
-- Returns false, as a declined command does.
function Adapter:unready()
  self.commandSequence = (self.commandSequence or 0) + 1
  if self.onResult and not self.destroyed then
    self.onResult(self.reportedUnavailable and "unavailable" or "disconnected")
  end
  return false
end

function Adapter:command(action, parameters, onResult)
  if not self:confirmed() then
    return self:unready()
  end
  local generation = self.generation
  self.commandSequence = (self.commandSequence or 0) + 1
  local sequence = self.commandSequence
  return loadCommand.send(self.consumer, self.entity, action, parameters, function(result)
    local latest = self.commandSequence == sequence
    if self.onResult and latest then
      self.onResult(result)
    end
    if onResult then
      onResult(result, latest)
    end
  end, function()
    return not self.destroyed and self.generation == generation and self.consumer:_current()
  end, self.definition.family .. ".dispatch")
end

-- Run one of the reads in ha.data-reads on this device's entity. Returns a
-- promise for the reassembled result; it rejects with { kind } on failure.
function Adapter:read(name, parameters)
  return self.consumer:request(
    "data",
    self.entity,
    codec.object({ read = name, parameters = codec.object(parameters or {}) })
  )
end

function Adapter:message(kind, data)
  local entity = self.entity
  if self.destroyed or not entity then
    return
  end
  if data.entity_id ~= entity then
    if self.helperRoles and self.helperRoles[data.entity_id] then
      self:_helperMessage(kind, data)
    end
    return
  end
  if kind == "failure" then
    self:lost(entity)
    return
  end
  if kind == "notice" then
    if self.definition.notice then
      self.definition.notice(self, data)
    end
    return
  end
  if kind == "readiness" and not (data.transport and data.subscription and data.snapshot and data.available) then
    -- Readiness follows the state report it summarizes: with the connection
    -- and state intact, keep that report's reason; otherwise the link is down.
    self:lost(entity, data.transport and data.subscription and data.snapshot and self.reportedUnavailable)
    return
  end
  if (kind ~= "snapshot" and kind ~= "state") or not contract.state(data, entity) then
    return
  end
  if self.definition.observe then
    self.definition.observe(data)
  end
  local current
  if data.state ~= "unavailable" and data.state ~= "unknown" then
    current = self.definition.decode(data.state, data.attributes)
  end
  self.feedbackUnavailable = current == nil
  if not current then
    self:lost(entity, data.state == "unavailable")
    return
  end
  local previous = self.state
  self.state = current
  if not previous or not self.definition.same(current, previous) then
    self:publish(current, previous, kind)
  end
end

return Adapter
