-- One Coordinator-owned read-only dataset. Template promises carry concurrent
-- callers; only metadata/pages leave this owner, never another persistent cache.
local codec = require("ha.codec")
local deferred = require("deferred")
local contract = require("ha.contract")
local Choices = require("ha.choices")
local NativeCatalog = require("ha.native-catalog")
local families = require("ha.endpoint-families")
local operations = require("ha.operations")
local metrics = require("ha.performance").shared
require("lib.utils")
local Catalog = {}
Catalog.__index = Catalog
local MAX_ROWS, MAX_BYTES, MAX_PAGES, PAGE_BYTES = contract.CATALOG_MAX_ROWS, 4194304, 256, 16384
local NATIVE_BROWSE_MS = 30000
local function integer(value, maximum)
  return type(value) == "number" and value >= 0 and value == math.floor(value) and value <= maximum
end
local revision = contract.sha256

local function copyFields(source, omitted)
  local copy = codec.object({})
  for key, value in pairs(source) do
    if key ~= omitted then
      copy[key] = value
    end
  end
  return copy
end

local function revisionRow(item, encoded)
  local choice = item.attributes.device_choice
  local load = choice and choice.source_load
  local liveLoad = codec.isObject(load) and load.available ~= nil
  if item.available == nil and not liveLoad then
    return encoded
  end
  local stable = copyFields(item, "available")
  if liveLoad then
    stable.attributes = copyFields(item.attributes)
    stable.attributes.device_choice = copyFields(choice)
    stable.attributes.device_choice.source_load = copyFields(load, "available")
  end
  return codec.encode(stable)
end

function Catalog.new(request, native, decorate, supplement, family)
  return setmetatable({
    request = request,
    native = native,
    decorate = decorate,
    supplement = supplement,
    family = family,
    generation = 0,
  }, Catalog)
end
function Catalog:invalidate(kind)
  metrics:finish(self.timing, "retired")
  self.generation = self.generation + 1
  self.verified = nil
  local pending = self.pending
  self.pending = nil
  if pending then
    pending:reject({ kind = kind or "disconnected", boundary = "catalog" })
  end
end
function Catalog:_metadata(family)
  local snapshot = self.snapshot
  return {
    revision = snapshot.revision,
    total = #snapshot.indices[family or "all"],
    source = snapshot.source,
    family = family,
  }
end
-- A refresh's context, shared by the functions from here to Catalog:refresh:
--   catalog     the Catalog being refreshed
--   pending     the deferred returned to callers; its refresh_native field asks
--               for a native reread even when the companion reports no change
--   generation  the catalog generation the refresh started under
--   active      isActive(run) as a closure, for the decorate hook
--   rows        rows accepted so far (on an unchanged reply, the snapshot's)
--   seen        entity IDs already in rows
--   bytes       encoded size of rows
--   expected, total, pages, eligibilityVersion, nativeRevision
--               the companion's page 1 header, which later pages must match
local function isActive(run)
  return run.catalog.pending == run.pending and run.catalog.generation == run.generation
end
local function fail(run, kind)
  if isActive(run) then
    local self = run.catalog
    self.verified = nil
    self.pending = nil
    metrics:finish(self.timing, kind == "timeout" and "timeout" or "failed")
    run.pending:reject({ kind = kind, boundary = "catalog" })
  end
end
local function append(run, values, limit)
  if not codec.isArray(values) then
    return false
  end
  for _, value in ipairs(values) do
    if not contract.catalogRow(value) or run.seen[value.entity_id] then
      return false
    end
    local size = #codec.encode(value)
    if size > PAGE_BYTES - 512 then
      return false
    end
    run.bytes = run.bytes + size
    if #run.rows >= (limit or MAX_ROWS) or run.bytes > MAX_BYTES then
      return false
    end
    run.seen[value.entity_id] = true
    run.rows[#run.rows + 1] = value
  end
  return true
end
local function complete(run)
  local self = run.catalog
  self.verified, self.pending = run.generation, nil
  self.snapshot.checkedAt = C4:GetTime()
  metrics:finish(self.timing, "ok")
  run.pending:resolve(self:_metadata())
end
local function readNative(run, callback)
  local ok, work = pcall(run.catalog.native)
  if not ok or type(work) ~= "table" or type(work.next) ~= "function" then
    fail(run, "filtered_read_failed")
    return
  end
  work:next(function(values)
    if not isActive(run) then
      return
    end
    if not codec.isArray(values) or #values > NativeCatalog.maxCandidates then
      fail(run, "invalid_filtered_catalog")
      return
    end
    local seen = {}
    for _, row in ipairs(values) do
      if not contract.catalogRow(row) or seen[row.entity_id] then
        fail(run, "invalid_filtered_catalog")
        return
      end
      seen[row.entity_id] = true
    end
    callback(values)
  end, function(error)
    fail(run, error.kind or "filtered_read_failed")
  end)
end
local function decorate(run, values, callback, native, preferred)
  local ok, work = pcall(run.catalog.decorate, values, run.active, native, preferred)
  if not ok or type(work) ~= "table" or type(work.next) ~= "function" then
    fail(run, "invalid_endpoint_metadata")
    return
  end
  work:next(callback, function(failure)
    fail(run, failure.kind or "filtered_registry_failed")
  end)
end
local function requestPage(run, index, known, callback)
  local sent = pcall(run.catalog.request, {
    type = "call_service",
    domain = "ha_gesture_bridge",
    service = "get_devices",
    service_data = { page = index, revision = known or nil },
    return_response = true,
  }, callback)
  if not sent then
    fail(run, "request_failed")
  end
end

-- Records item as the choice for its gesture, or marks the gesture ambiguous
-- (false) when two rows that are not one control claim it.
local function addGestureChoice(choices, gesture, item)
  local previous = choices[gesture]
  if previous == nil then
    choices[gesture] = item
  elseif previous then
    local canonical = Choices.endpointKeys(item)
    local _, keys = Choices.endpointKeys(previous)
    if not keys[canonical] then
      choices[gesture] = false
    elseif item.attributes.device_choice and not previous.attributes.device_choice then
      choices[gesture] = item
    end
  end
end

-- Sorts values and indexes them by family. Fails the refresh and returns nil
-- when the rows exceed the size or row limits.
local function indexValues(run, values)
  local indices = { all = {}, light = {}, switch = {}, quick_lighting = {}, quick_light = {}, quick_switch = {} }
  for _, family in ipairs(families.order) do
    indices[family], indices["quick_" .. family] = {}, {}
  end
  table.sort(values, function(a, b)
    return a.entity_id < b.entity_id
  end)
  local bytes, revisionRows, gestureChoices, buttonChoices, byId = 0, {}, {}, {}, {}
  for index, item in ipairs(values) do
    byId[item.entity_id] = index
    local encoded = codec.encode(item)
    local size = #encoded
    bytes = bytes + size
    if size > PAGE_BYTES - 512 or bytes > MAX_BYTES then
      fail(run, "invalid_endpoint_metadata")
      return nil
    end
    local registry = run.catalog.family and Choices.standaloneRegistry(item)
    revisionRows[index] = revisionRow(item, encoded) .. (registry and "|" .. registry or "")
    for _, family in ipairs(item.families) do
      indices[family][#indices[family] + 1] = index
    end
    if #item.families > 0 then
      if #indices.all == MAX_ROWS then
        fail(run, "invalid_endpoint_metadata")
        return nil
      end
      indices.all[#indices.all + 1] = index
      local gesture = Choices.gestureEntity(item)
      if gesture then
        -- A button-only companion row and a native load are two ways to
        -- find one control, even when the companion hides its load.
        addGestureChoice(item.domain == "event" and buttonChoices or gestureChoices, gesture, item)
      end
      local preferred = Choices.suggestedFamily(item)
      if preferred == "light" or preferred == "switch" then
        indices.quick_lighting[#indices.quick_lighting + 1] = index
      end
      local category = indices["quick_" .. preferred]
      category[#category + 1] = index
    end
  end
  return {
    indices = indices,
    revisionRows = revisionRows,
    gestureChoices = gestureChoices,
    buttonChoices = buttonChoices,
    byId = byId,
  }
end

-- A publication is what one publish call was given: source, upstreamRevision,
-- pages, eligibilityVersion and nativeRevision.
local function publishValues(run, publication, values, nativeValues)
  if not isActive(run) then
    return
  end
  local index = indexValues(run, values)
  if not index then
    return
  end
  local self = run.catalog
  -- The companion's transfer revision includes load availability. Keep it
  -- for coherent paging, and hash the local draft from structural data.
  local prefix = (self.family or "")
    .. ":"
    .. publication.source
    .. ":"
    .. tostring(publication.eligibilityVersion or 0)
  local fingerprint = C4:Hash("SHA256", prefix .. "[" .. table.concat(index.revisionRows, ",") .. "]")
  if not self.snapshot or self.snapshot.revision ~= fingerprint then
    self.snapshot = {
      source = publication.source,
      gestureChoices = index.gestureChoices,
      buttonChoices = index.buttonChoices,
      revision = fingerprint,
      indices = index.indices,
      byId = index.byId,
      eligibilityVersion = publication.eligibilityVersion,
    }
  end
  self.snapshot.rows, self.snapshot.upstreamRows, self.snapshot.pages =
    values, publication.upstreamRevision and run.rows or nil, publication.pages
  local hiddenLoads = {}
  for _, item in ipairs(nativeValues or {}) do
    if Choices.hiddenMigrationLoad(item) then
      hiddenLoads[item.entity_id] = item
    end
  end
  self.snapshot.hiddenLoads = hiddenLoads
  self.snapshot.upstreamRevision = publication.upstreamRevision
  self.snapshot.nativeRevision = publication.nativeRevision
  complete(run)
end
-- The helper's proof must surround the native state and registry reads.
local function confirmProof(run, publication, finish)
  requestPage(run, 1, publication.upstreamRevision, function(ok, result)
    if not isActive(run) then
      return
    end
    if not ok then
      return fail(run, result.kind or "rejected")
    end
    local proof = codec.isObject(result) and result.response
    if
      not codec.isObject(proof)
      or proof.version ~= 1
      or proof.eligibility_version ~= publication.eligibilityVersion
      or proof.page ~= 1
      or proof.revision ~= publication.upstreamRevision
      or proof.native_revision ~= publication.nativeRevision
      or proof.pages ~= publication.pages
      or proof.total ~= #run.rows
      or proof.unchanged ~= true
      or proof.entities ~= nil
    then
      return fail(run, "revision_changed")
    end
    finish()
  end)
end
local function supplement(run, publication, values)
  readNative(run, function(nativeRows)
    decorate(run, nativeRows, function(filtered)
      if not isActive(run) then
        return
      end
      local function finish()
        publishValues(run, publication, Choices.merge(values, filtered), filtered)
      end
      if not publication.nativeRevision then
        return finish()
      end
      confirmProof(run, publication, finish)
    end, true, publication.eligibilityVersion == 1 and publication.nativeRevision and values or nil)
  end)
end
local function ready(run, publication, values)
  if not isActive(run) then
    return
  end
  if publication.source == "companion" and run.catalog.supplement then
    supplement(run, publication, values)
  else
    publishValues(run, publication, values, publication.source == "native" and values or nil)
  end
end
local function publish(run, source, upstreamRevision, pages, eligibilityVersion, nativeRevision)
  if not isActive(run) then
    return
  end
  local publication = {
    source = source,
    upstreamRevision = upstreamRevision,
    pages = pages,
    eligibilityVersion = eligibilityVersion,
    nativeRevision = nativeRevision,
  }
  if eligibilityVersion == 1 then
    local ok, values = pcall(Choices.apply, run.rows)
    if ok and values then
      ready(run, publication, values)
    else
      fail(run, "invalid_endpoint_metadata")
    end
    return
  end
  decorate(run, run.rows, function(values)
    ready(run, publication, values)
  end, source == "native")
end
local function readNativeCatalog(run)
  readNative(run, function(values)
    if not append(run, values, NativeCatalog.maxCandidates) then
      fail(run, "invalid_filtered_catalog")
      return
    end
    publish(run, "native")
  end)
end

local function validPage(response, index)
  return codec.isObject(response)
    and response.version == 1
    and revision(response.revision)
    and response.page == index
    and integer(response.total, MAX_ROWS)
    and integer(response.pages, MAX_PAGES)
    and type(response.unchanged) == "boolean"
    and (response.eligibility_version == nil or contract.integer(response.eligibility_version))
    and (response.native_revision == nil or revision(response.native_revision))
end
local requestCatalogPage
-- The companion says its rows still match the snapshot's upstream revision.
local function confirmUnchanged(run, response, index, known)
  local self = run.catalog
  if
    index ~= 1
    or not known
    or response.revision ~= known
    or response.entities ~= nil
    or response.total ~= #(self.snapshot.upstreamRows or self.snapshot.rows)
    or response.pages ~= self.snapshot.pages
  then
    fail(run, "invalid_revision_confirmation")
    return
  end
  if response.eligibility_version ~= self.snapshot.eligibilityVersion then
    -- A producer upgrade or downgrade may preserve its row hash. Do not
    -- reuse descriptors accepted under a different eligibility contract.
    self.verified = nil
    requestCatalogPage(run, 1, true)
    return
  end
  if
    response.eligibility_version == 1
    and (
      not self.supplement
      or (
        self.verified == run.generation
        and (
          (response.native_revision ~= nil and response.native_revision == self.snapshot.nativeRevision)
          or (
            response.native_revision == nil
            and self.snapshot.nativeRevision == nil
            and not run.pending.refresh_native
          )
        )
      )
    )
  then
    complete(run)
    return
  end
  run.rows = self.snapshot.upstreamRows or self.snapshot.rows
  publish(run, "companion", known, self.snapshot.pages, response.eligibility_version, response.native_revision)
end
local function acceptPage(run, response, index)
  local self = run.catalog
  if index == 1 then
    if
      self.snapshot
      and (
        response.revision ~= self.snapshot.upstreamRevision
        or response.eligibility_version ~= self.snapshot.eligibilityVersion
      )
    then
      self.verified = nil
    end
    run.expected, run.total, run.pages, run.eligibilityVersion, run.nativeRevision =
      response.revision, response.total, response.pages, response.eligibility_version, response.native_revision
  end
  local total, pages = run.total, run.pages
  if
    response.revision ~= run.expected
    or response.total ~= total
    or response.pages ~= pages
    or response.eligibility_version ~= run.eligibilityVersion
    or response.native_revision ~= run.nativeRevision
    or (total == 0 and (pages ~= 0 or index ~= 1))
    or (total > 0 and (pages < 1 or pages > total))
    or not append(run, response.entities)
    or #run.rows > total
    or (total > 0 and #response.entities == 0)
  then
    fail(run, "invalid_catalog")
    return
  end
  if index < pages then
    requestCatalogPage(run, index + 1)
  elseif #run.rows ~= total then
    fail(run, "incomplete_catalog")
  else
    publish(run, "companion", run.expected, pages, run.eligibilityVersion, run.nativeRevision)
  end
end
local function receivePage(run, index, known, ok, result)
  if not isActive(run) then
    return
  end
  if not ok then
    if index == 1 and result.kind == "not_found" then
      readNativeCatalog(run)
    else
      fail(run, result.kind or "rejected")
    end
    return
  end
  local response = codec.isObject(result) and result.response
  if codec.isObject(response) and response.version ~= nil and response.version ~= 1 then
    fail(run, "unsupported_catalog_version")
    return
  end
  if not validPage(response, index) then
    fail(run, "invalid_catalog")
    return
  end
  if response.unchanged then
    confirmUnchanged(run, response, index, known)
  else
    acceptPage(run, response, index)
  end
end
function requestCatalogPage(run, index, full)
  if not isActive(run) then
    return
  end
  local snapshot = run.catalog.snapshot
  local known = not full and index == 1 and snapshot and snapshot.source == "companion" and snapshot.upstreamRevision
    or run.expected
  requestPage(run, index, known, function(ok, result)
    receivePage(run, index, known, ok, result)
  end)
end

function Catalog:refresh(force)
  if self.pending then
    self.pending.refresh_native = self.pending.refresh_native or force == true
    return self.pending
  end
  local pending = deferred.new()
  if not force and self.snapshot and self.snapshot.source == "native" and self.verified == self.generation then
    local age = C4:GetTime() - self.snapshot.checkedAt
    if age >= 0 and age < NATIVE_BROWSE_MS then
      pending:resolve(self:_metadata())
      return pending
    end
  end
  pending.refresh_native = force == true
  self.pending = pending
  self.timing = metrics:start(self.snapshot and "catalog.refresh" or "catalog.cold")
  local run =
    { catalog = self, pending = pending, generation = self.generation, rows = codec.array({}), seen = {}, bytes = 0 }
  run.active = function()
    return isActive(run)
  end
  if self.family then
    readNativeCatalog(run)
  else
    requestCatalogPage(run, 1)
  end
  return pending
end
function Catalog:hasVerifiedSnapshot(expectedRevision)
  return self.snapshot ~= nil
    and self.verified == self.generation
    and (expectedRevision == nil or self.snapshot.revision == expectedRevision)
end

function Catalog:verifiedMetadata(expectedRevision, family)
  if self:hasVerifiedSnapshot(expectedRevision) then
    return self:_metadata(family)
  end
end

function Catalog:gestureChoice(gesture, row)
  if self:hasVerifiedSnapshot() then
    local match = self.snapshot.gestureChoices[gesture]
    if row and row.domain == "event" or not row and match == nil then
      local buttons = self.snapshot.buttonChoices
      match = buttons and buttons[gesture]
    end
    if match and not row then
      return match.entity_id
    elseif match then
      local canonical = Choices.endpointKeys(row)
      local _, keys = Choices.endpointKeys(match)
      return keys[canonical] and row.entity_id or nil
    end
  end
end

function Catalog:read(rev, cursor, family)
  if not self:hasVerifiedSnapshot() then
    return nil, "catalog_unverified"
  end
  if rev ~= self.snapshot.revision then
    return nil, "revision_changed"
  end
  local indices = self.snapshot.indices[family or "all"]
  if not indices then
    return nil, "invalid_family"
  end
  cursor = cursor or 1
  if not integer(cursor, #indices + 1) or cursor < 1 then
    return nil, "invalid_cursor"
  end
  local values, bytes, index = codec.array({}), 512, cursor
  while indices[index] and #values < 50 do
    local value = self.snapshot.rows[indices[index]]
    local size = #codec.encode(value)
    if bytes + size > PAGE_BYTES then
      break
    end
    values[#values + 1] = value
    bytes, index = bytes + size, index + 1
  end
  local result = self:_metadata(family)
  result.entities = values
  result.cursor, result.next_cursor = cursor, indices[index] and index or codec.null
  return result
end
function Catalog:choice(id, family, expectedRevision)
  if not self:hasVerifiedSnapshot() then
    return nil, "catalog_unverified"
  end
  if expectedRevision and expectedRevision ~= self.snapshot.revision then
    return nil, "revision_changed"
  end
  local row = self.snapshot.rows[self.snapshot.byId[id]]
  if row then
    for _, eligible in ipairs(row.families) do
      if eligible == family then
        return row
      end
    end
  end
  return nil, "unsupported_endpoint"
end

-- Resolve a saved legacy target using the same verified visible light wrapper
-- preferred by discovery when it fits the installed driver's family. Any
-- family's entity resolves, so Blind, Sensor, Fan and Garage Door migrations
-- find their targets too.
function Catalog:exactLoadChoice(entity, family)
  if not self:hasVerifiedSnapshot() or not contract.endpointDomain(entity) then
    return
  end
  local hidden = self.snapshot.hiddenLoads[entity]
  local eligibility = hidden and Choices.hiddenMigrationLoad(hidden)
  if eligibility and eligibility[family] then
    local wrapper = eligibility.wrappers and eligibility.wrappers[family]
    if wrapper then
      return wrapper, wrapper.entity_id, Choices.standaloneRegistry(wrapper)
    end
    return hidden
  end
  local match
  for _, index in ipairs(self.snapshot.indices[family] or {}) do
    local row = self.snapshot.rows[index]
    local device = row.attributes.device_choice
    local load = device and device.source_load
    if (load and load.entity_id == entity) or (not device and row.entity_id == entity) then
      if match then
        return
      end
      match = row
    end
  end
  return match
end

function Catalog:legacySwitchChoice(device, event, expectedRevision)
  if not self:hasVerifiedSnapshot() or expectedRevision ~= self.snapshot.revision then
    return nil
  end
  local match
  for _, index in ipairs(self.snapshot.indices.switch) do
    local row = self.snapshot.rows[index]
    local choice = row.attributes.device_choice
    if
      choice
      and choice.device_id == device
      and (not choice.gesture_entity_id or choice.gesture_entity_id == event)
    then
      if match then
        return nil
      end
      match = row.entity_id
    end
  end
  return match
end

function Catalog:endpointKeys(identities)
  if not self:hasVerifiedSnapshot() then
    return nil
  end
  local keys = {}
  for _, value in ipairs(identities) do
    keys[value] = true
  end
  -- Discovery has already resolved same-entity aliases. Match against the
  -- input identities so related choices cannot authorize an unrelated load.
  for _, row in ipairs(self.snapshot.rows) do
    local _, aliases = Choices.endpointKeys(row)
    for _, value in ipairs(identities) do
      if aliases[value] then
        for alias in pairs(aliases) do
          keys[alias] = true
        end
        break
      end
    end
  end
  return keys
end

-- Use the exact load. The fourth result distinguishes a registry miss from
-- a row without verified registry evidence.
function Catalog:loadDetails(entity, includeHidden)
  if not self:hasVerifiedSnapshot() then
    return
  end
  local hidden = includeHidden and self.snapshot.hiddenLoads[entity]
  if hidden then
    local registry, observed = Choices.standaloneRegistry(hidden)
    return hidden.name, hidden.area_name, registry, observed
  end
  for _, row in ipairs(self.snapshot.rows) do
    local choice = row.attributes.device_choice
    local source = choice and choice.source_load
    if row.entity_id == entity and not choice then
      local registry, observed = Choices.standaloneRegistry(row)
      return row.name, row.area_name, registry, observed
    elseif source and source.entity_id == entity then
      local registry = contract.registryId(source.registry_id) and source.registry_id or nil
      return source.name, choice.area, registry, registry ~= nil
    end
  end
end

-- Confirms the registry entry of a migration's entity. A light wrapper's
-- source is always a load; the entity itself is any supported endpoint.
function Catalog:verifyEndpointRegistry(entity, registry, unregistered, sourceEntity, sourceRegistry)
  local result = deferred.new()
  local generation = self.generation
  if
    not contract.endpointDomain(entity)
    or (unregistered == true and registry ~= nil)
    or (unregistered ~= true and not contract.registryId(registry))
    or (
      sourceEntity
      and (unregistered or not contract.loadDomain(sourceEntity) or not contract.registryId(sourceRegistry))
    )
  then
    result:resolve(false)
    return result
  end
  local args = { registry_id = registry, source_entity = sourceEntity, source_registry_id = sourceRegistry }
  self.request(
    { type = "config/entity_registry/get_entries", entity_ids = codec.array({ entity, sourceEntity }) },
    function(ok, response)
      local match = false
      if ok and generation == self.generation and codec.isObject(response) then
        if unregistered == true then
          match = response[entity] == codec.null
        else
          match = operations.registryMatches(response, entity, args)
            and (not sourceEntity or Choices.matchesLightWrapper(response[entity], sourceEntity, sourceRegistry))
        end
      end
      result:resolve(match)
    end
  )
  return result
end

return Catalog
