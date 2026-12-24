-- Shared picker policy; metadata is never load/gesture authority. The template
-- provides promises and table helpers; only exact registry IDs are inspected.
local codec = require("ha.codec")
local contract = require("ha.contract")
local lightCapabilities = require("ha.light-capabilities")
local families = require("ha.endpoint-families")
local deferred = require("deferred")
require("lib.utils")
local M = {}
local companionEligibility = {}
-- Registry evidence travels with the in-memory row without changing its wire format.
local registryByRow = setmetatable({}, { __mode = "k" })
local hiddenMigrationByRow = setmetatable({}, { __mode = "k" })
M.setupTypes = {
  { id = "lighting", name = "Lights and switches" },
  { id = "light", name = "Lights" },
  { id = "switch", name = "Switches" },
}
for _, family in ipairs(families.order) do
  M.setupTypes[#M.setupTypes + 1] = { id = family, name = families[family].name }
end

-- A binary light can use either driver. Its Home Assistant domain decides
-- where it appears in Quick Setup; eligibility decides which driver can run it.
function M.suggestedFamily(row)
  local preferred = row.domain == "light" and "light" or "switch"
  for _, family in ipairs(row.families or {}) do
    if family == preferred then
      return preferred
    end
  end
  return row.families and row.families[1]
end

-- Home Assistant can't tell a relay from any other switch, so the installer chooses. Call this once
-- the row's other families are settled.
function M.offerRelay(row)
  if row.domain ~= "switch" and row.domain ~= "input_boolean" then
    return
  end
  local switch, relay = false, false
  for _, family in ipairs(row.families) do
    switch, relay = switch or family == "switch", relay or family == "relay"
  end
  if switch and not relay then
    row.families[#row.families + 1] = "relay"
  end
end

function M.repairCapability(row)
  local choice = row.attributes.device_choice
  if choice then
    return choice.source_load and "combined" or "buttons"
  end
  -- A standalone Event is saved as a controlled endpoint, like other loads.
  return "load"
end

function M.endpointKeys(row)
  local choice = row.attributes.device_choice
  local load = choice and choice.source_load
  local canonical = load and load.entity_id or row.entity_id
  local keys = { [canonical] = true, [row.entity_id] = true }
  for _, alias in ipairs(row.entity_aliases or {}) do
    keys[alias] = true
  end
  return canonical, keys
end

function M.gestureEntity(row)
  local physical = row.attributes.device_choice
  local gesture = physical and physical.gesture_entity_id or row.inferred_gesture_entity_id
  return contract.entity(gesture) and gesture:match("^event%.") and gesture or nil
end

function M.standaloneRegistry(row)
  local observed = registryByRow[row]
  return observed or nil, observed ~= nil
end

function M.hiddenMigrationLoad(row)
  return hiddenMigrationByRow[row]
end

local function entity(value)
  return contract.entityDomain(value) ~= nil
end
local registryId = contract.registryId
local function wrapperTarget(entry)
  if not codec.isObject(entry) or entry.platform ~= "switch_as_x" then
    return
  end
  local options = codec.isObject(entry.options) and (entry.options.switch_as_x or entry.options.light)
  if codec.isObject(options) and type(options.entity_id) == "string" then
    return options.entity_id, options.invert
  end
end

local function source(row)
  local choice = row.attributes.device_choice
  if choice then
    if choice.source_load then
      return codec.isObject(choice.source_load) and choice.source_load.entity_id or false
    end
    return choice.gesture_entity_id
  end
  return row.entity_id
end
-- allowHidden also admits an entity Home Assistant hides or files under
-- diagnostic or configuration, which only a migration may reach.
local function enabled(entry, allowHidden)
  return codec.isObject(entry)
    and entry.disabled_by == codec.null
    and (entry.hidden_by == codec.null or allowHidden and (entry.hidden_by == "user" or entry.hidden_by == "integration"))
    and (entry.entity_category == codec.null or allowHidden and (entry.entity_category == "diagnostic" or entry.entity_category == "config"))
    and (entry[companionEligibility] == true or (type(entry.platform) == "string" and entry.platform ~= "control4"))
end
function M.matchesLightWrapper(entry, entityId, registry)
  local target, invert = wrapperTarget(entry)
  return enabled(entry) == true and target ~= nil and invert == false and (target == entityId or target == registry)
end
-- M.apply passes one context table to the helpers below:
--   entries, native: M.apply's arguments (entries defaults to {});
--   projected: true when entries was nil (the companion already filtered);
--   result: the picker rows in input order; byEntity: entity_id -> row;
--   byRegistry: registry ID -> entity_id from entries;
--   wrappers, candidates: "family:base entity" -> preferred wrapper row, and
--     every wrapper row proven to alias that base;
--   nativeGestures: device_id -> bridge gesture entity for native loads;
--   loadByDevice: device_id -> the one eligible load row, or false if several.

-- Returns valid, eligible, dims for a companion device choice; valid is false
-- when the metadata is malformed and the whole list must be rejected.
local function choiceEligibility(ctx, item, choice, id, entry)
  local projected = ctx.projected
  local eligible
  if choice.kind ~= "switch" and choice.kind ~= "dimmer" and choice.kind ~= "remote" then
    return false
  end
  if choice.source_load then
    local load = choice.source_load
    if
      not codec.isObject(load)
      or not entity(load.entity_id)
      or not registryId(load.registry_id)
      or load.domain ~= load.entity_id:match("^([^.]+)")
      or (load.domain ~= "light" and load.domain ~= "switch")
    then
      return false
    end
    if
      projected
      and (item.entity_id ~= "device:" .. choice.device_id .. ":" .. load.registry_id or item.domain ~= load.domain)
    then
      return false
    end
    eligible = projected or (enabled(entry) and entry.id == load.registry_id)
  elseif id then
    if not entity(id) or not id:match("^event%.") then
      return false
    end
    eligible = projected or (enabled(entry) and entry.platform == "ha_gesture_bridge")
  else
    eligible = choice.kind == "remote"
  end
  if
    projected
    and not choice.source_load
    and (
      choice.kind ~= "remote"
      or item.domain ~= "event"
      or item.entity_id ~= "device:" .. choice.device_id .. ":none"
    )
  then
    return false
  end
  return true, eligible, choice.kind == "dimmer"
end

-- Returns valid, eligible, dims for a standalone entity row and records its
-- registry evidence, hidden-migration state and native gesture.
local function standaloneEligibility(ctx, row, item, id, entry)
  local projected, native = ctx.projected, ctx.native
  if projected and (item.is_group ~= true or item.domain == "event") then
    return false
  end
  local eligible = (
    projected
    or enabled(entry)
    or (native and entry == codec.null and contract.endpointDomain(item.entity_id))
  )
    and item.c4_exported ~= true
    and item.device_disabled ~= true
  local modes = item.attributes.supported_color_modes
    or (codec.isObject(entry) and codec.isObject(entry.capabilities) and entry.capabilities.supported_color_modes)
  local dims = lightCapabilities.fromModes(modes)
  if
    native
    and not eligible
    and enabled(entry, true)
    and entry.entity_id == id
    and registryId(entry.id)
    and item.available == true
    and item.c4_exported ~= true
    and item.device_disabled ~= true
    and contract.endpointDomain(id)
  then
    -- A hidden light or switch is also an installer fallback. Any other
    -- entity Quick Setup does not offer, such as a diagnostic one, is only
    -- found by the migration of an original that already uses it.
    if contract.loadDomain(id) and entry.entity_category == codec.null then
      hiddenMigrationByRow[item] = { light = true, switch = not dims }
      eligible = true
    else
      local eligibility = {}
      for _, family in ipairs(families.order) do
        eligibility[family] = families.eligible(family, item.domain, item.attributes) or nil
      end
      if contract.loadDomain(id) then
        eligibility.light, eligibility.switch = true, not dims
      end
      hiddenMigrationByRow[item], registryByRow[item] = eligibility, entry.id
    end
  end
  if eligible and codec.isObject(entry) and entry.entity_id == id and registryId(entry.id) then
    registryByRow[item] = entry.id
    local gesture = row.bridge_gesture_entity_id
    if
      native
      and registryId(entry.device_id)
      and entry.device_id == item.device_id
      and contract.entity(gesture)
      and gesture:match("^event%.")
    then
      ctx.nativeGestures[item.device_id] = gesture
    end
  elseif eligible and entry == codec.null then
    registryByRow[item] = false
  end
  return true, eligible, dims
end

-- Builds one picker row, or returns nil when the metadata is malformed.
local function pickerRow(ctx, row)
  -- CopyTable strips nested codec identities; keep immutable descriptor
  -- containers and allocate only this record's derived picker fields.
  local item = codec.object(CopyTable(row, true))
  item.attributes = row.attributes
  item.entity_aliases, item.families, item.source_entity_id = codec.array({}), codec.array({}), nil
  item.bridge_gesture_entity_id, item.inferred_gesture_entity_id = nil, nil
  local choice, id = item.attributes.device_choice, source(item)
  local entry = id and ctx.entries[id]
  local valid, eligible, dims
  if choice then
    valid, eligible, dims = choiceEligibility(ctx, item, choice, id, entry)
    if not valid then
      return nil
    end
    item.source_entity_id = id
  else
    valid, eligible, dims = standaloneEligibility(ctx, row, item, id, entry)
    if not valid then
      return nil
    end
  end
  -- Metadata is projected to explicit family eligibility, not whole-device
  -- equality. A dimmer does not appear as a normal Switch choice.
  if eligible then
    -- A device choice is a Light or Switch device, even when its domain is event.
    if families.domains[item.domain] and not choice then
      for _, family in ipairs(families.order) do
        if families.eligible(family, item.domain, item.attributes) then
          item.families[#item.families + 1] = family
        end
      end
    else
      item.families[#item.families + 1] = "light"
      if not dims then
        item.families[#item.families + 1] = "switch"
      end
    end
  end
  return item
end

local function has(item, family)
  for _, value in ipairs(item.families) do
    if value == family then
      return true
    end
  end
  return false
end
local function remove(item, family)
  for index = #item.families, 1, -1 do
    if item.families[index] == family then
      table.remove(item.families, index)
    end
  end
end

-- Records item as a wrapper candidate for base in each family both offer, and
-- keeps the preferred wrapper per family: visible first, then lowest entity ID.
local function addWrapperCandidate(ctx, item, base, baseEntry)
  local hiddenBase = codec.isObject(baseEntry)
    and baseEntry.disabled_by == codec.null
    and baseEntry.hidden_by ~= codec.null
    and baseEntry.entity_category == codec.null
  for _, family in ipairs({ "light", "switch" }) do
    if has(item, family) and (has(base, family) or hiddenBase) then
      local key = family .. ":" .. base.entity_id
      ctx.candidates[key] = ctx.candidates[key] or {}
      ctx.candidates[key][#ctx.candidates[key] + 1] = item
      local previous = ctx.wrappers[key]
      local hidden, previousHidden = hiddenMigrationByRow[item] ~= nil, hiddenMigrationByRow[previous] ~= nil
      if
        not previous
        or (previousHidden and not hidden)
        or (hidden == previousHidden and item.entity_id < previous.entity_id)
      then
        ctx.wrappers[key] = item
      end
    end
  end
end

-- A non-inverted switch-as-light registry link proves one alias. Names,
-- source-device IDs and separately linked loads never prove equivalence.
local function linkWrapper(ctx, item)
  local entries = ctx.entries
  local entry = entries[item.entity_id]
  if item.domain == "light" and not item.is_group and codec.isObject(entry) and entry.platform == "switch_as_x" then
    local target, invert = wrapperTarget(entry)
    local base = target and ctx.byEntity[ctx.byRegistry[target] or target]
    if base and (base.domain == "switch" or base.domain == "input_boolean") and not base.is_group then
      local baseEntry = entries[base.entity_id]
      if base.c4_exported == true or (codec.isObject(baseEntry) and baseEntry.platform == "control4") then
        item.families = codec.array({})
        hiddenMigrationByRow[item], registryByRow[item] = nil, nil
      elseif invert == false and hiddenMigrationByRow[base] and item.available ~= true then
        item.families = codec.array({})
      elseif invert == false and hiddenMigrationByRow[item] and not hiddenMigrationByRow[base] then
        for _, family in ipairs({ "light", "switch" }) do
          if has(base, family) then
            remove(item, family)
          end
        end
      elseif invert == false and (not hiddenMigrationByRow[item] or hiddenMigrationByRow[base]) then
        addWrapperCandidate(ctx, item, base, baseEntry)
      end
    elseif ctx.native then
      -- A loaded Switch as X on supported HA publishes its target in the
      -- entity registry. An unproven wrapper cannot establish eligibility.
      item.families = codec.array({})
      hiddenMigrationByRow[item], registryByRow[item] = nil, nil
    end
  end
end

-- Moves family from the base and duplicate wrappers to the preferred wrapper,
-- which then carries their entity IDs as aliases.
local function resolveWrapper(ctx, key, preferred)
  local family, id = key:match("^([^:]+):(.+)$")
  local base = ctx.byEntity[id]
  local uniqueVisible = not hiddenMigrationByRow[preferred]
  remove(base, family)
  for _, duplicate in ipairs(ctx.candidates[key]) do
    if duplicate ~= preferred then
      uniqueVisible = uniqueVisible and hiddenMigrationByRow[duplicate] ~= nil
      remove(duplicate, family)
      preferred.entity_aliases[#preferred.entity_aliases + 1] = duplicate.entity_id
    end
  end
  local hidden = hiddenMigrationByRow[base]
  if hidden and uniqueVisible and preferred.available == true and registryByRow[preferred] then
    hidden.wrappers = hidden.wrappers or {}
    hidden.wrappers[family] = preferred
  end
  local seen = false
  for _, alias in ipairs(preferred.entity_aliases) do
    if alias == id then
      seen = true
    end
  end
  if not seen then
    preferred.entity_aliases[#preferred.entity_aliases + 1] = id
  end
end

-- Adds exact device-load aliases (native only), then sorts and dedupes aliases.
local function finishAliases(ctx, item)
  local byEntity, loadByDevice = ctx.byEntity, ctx.loadByDevice
  if ctx.native then
    -- A prepared device and a native choice can represent the same exact
    -- registry load even when only the native choice is currently offered.
    for index = 0, #item.entity_aliases do
      local id = item.entity_aliases[index] or item.entity_id
      local candidate = byEntity[id]
      local registry = candidate and registryByRow[candidate]
      local entry = ctx.entries[id]
      if registryId(registry) and registryId(candidate.device_id) and entry.device_id == candidate.device_id then
        item.entity_aliases[#item.entity_aliases + 1] = "device:" .. candidate.device_id .. ":" .. registry
        if #item.families > 0 and item.is_group ~= true then
          local existing = loadByDevice[candidate.device_id]
          loadByDevice[candidate.device_id] = (existing == nil or existing == item) and item or false
        end
      end
    end
  end
  table.sort(item.entity_aliases)
  for index = #item.entity_aliases, 2, -1 do
    if item.entity_aliases[index] == item.entity_aliases[index - 1] then
      table.remove(item.entity_aliases, index)
    end
  end
end

-- A nil registry map means the supported companion projection already applied
-- eligibility and alias policy. Family capability rules remain shared.
function M.apply(rows, entries, native)
  local ctx = {
    entries = entries or {},
    native = native,
    projected = entries == nil,
    result = codec.array({}),
    byEntity = {},
    byRegistry = {},
    wrappers = {},
    candidates = {},
    nativeGestures = {},
    loadByDevice = {},
  }
  for id, entry in pairs(ctx.entries) do
    if codec.isObject(entry) and registryId(entry.id) then
      ctx.byRegistry[entry.id] = id
    end
  end
  for _, row in ipairs(rows) do
    local item = pickerRow(ctx, row)
    if not item then
      return nil
    end
    ctx.result[#ctx.result + 1] = item
    ctx.byEntity[item.entity_id] = item
  end
  if ctx.projected then
    return ctx.result
  end
  for _, item in ipairs(ctx.result) do
    linkWrapper(ctx, item)
  end
  for key, preferred in pairs(ctx.wrappers) do
    resolveWrapper(ctx, key, preferred)
  end
  for _, item in ipairs(ctx.result) do
    finishAliases(ctx, item)
  end
  -- A button event accounts for a device in the installer list only when the
  -- registered source has one eligible load after resolving exact aliases.
  for device, gesture in pairs(ctx.nativeGestures) do
    local item = ctx.loadByDevice[device]
    if item then
      local existing = item.inferred_gesture_entity_id
      item.inferred_gesture_entity_id = (existing == nil or existing == gesture) and gesture or false
    end
  end
  return ctx.result
end

-- The companion supplies the richer physical choice. Native discovery fills
-- independent loads and attaches aliases only when registry evidence proves
-- equivalence for this family.
function M.merge(preferred, native)
  local result, owners, byId = codec.array({}), {}, {}
  local function key(family, entityId)
    return family .. ":" .. entityId
  end
  local function names(row)
    local entities = { row.source_entity_id or row.entity_id }
    for _, id in ipairs(row.entity_aliases or {}) do
      entities[#entities + 1] = id
    end
    return entities
  end
  for _, row in ipairs(preferred) do
    local item = codec.object(CopyTable(row, true))
    item.attributes = row.attributes
    item.families, item.entity_aliases = row.families, codec.array({})
    registryByRow[item] = registryByRow[row]
    for _, id in ipairs(row.entity_aliases or {}) do
      item.entity_aliases[#item.entity_aliases + 1] = id
    end
    byId[item.entity_id] = item
    result[#result + 1] = item
    for _, family in ipairs(item.families) do
      for _, entityId in ipairs(names(item)) do
        owners[key(family, entityId)] = item
      end
    end
  end
  for _, row in ipairs(native) do
    if #row.families > 0 then
      local entities, unmatchedFamilies = names(row), codec.array({})
      for _, family in ipairs(row.families) do
        local matched
        for _, entityId in ipairs(entities) do
          matched = owners[key(family, entityId)]
          if matched then
            break
          end
        end
        if matched then
          matched.inferred_gesture_entity_id = matched.inferred_gesture_entity_id or row.inferred_gesture_entity_id
          if type(row.available) == "boolean" and not matched.attributes.device_choice then
            matched.available = row.available
          end
          if matched.entity_id == row.entity_id and not matched.attributes.device_choice then
            registryByRow[matched] = registryByRow[row]
          end
          local have = { [matched.entity_id] = true }
          for _, entityId in ipairs(names(matched)) do
            have[entityId] = true
          end
          for _, entityId in ipairs(entities) do
            if not have[entityId] then
              matched.entity_aliases[#matched.entity_aliases + 1] = entityId
              have[entityId] = true
            end
          end
        else
          unmatchedFamilies[#unmatchedFamilies + 1] = family
        end
      end
      if #unmatchedFamilies > 0 and not byId[row.entity_id] then
        row.families = unmatchedFamilies
        result[#result + 1] = row
      end
    end
  end
  for _, row in ipairs(result) do
    table.sort(row.entity_aliases)
  end
  return result
end

-- An eligibility-v1 physical switch choice supplies exactly the registry facts
-- used by native switch policy. Keep the native row as a possible wrapper target.
local function companionSwitches(choices)
  local switches = {}
  for _, row in ipairs(choices or {}) do
    local choice = row.attributes.device_choice
    local load = choice and choice.source_load
    if load and load.domain == "switch" then
      -- Ambiguous identities still need their real registry record.
      if switches[load.entity_id] ~= nil then
        switches[load.entity_id] = false
      else
        switches[load.entity_id] = { id = load.registry_id, device_id = choice.device_id }
      end
    end
  end
  return switches
end

function M.enrich(rows, request, active, native, preferred)
  local pending, ids, wanted, entries = deferred.new(), {}, {}, {}
  local switches = companionSwitches(preferred)
  for _, row in ipairs(rows) do
    local id = source(row)
    local proof = id and switches[id]
    if
      proof
      and row.domain == "switch"
      and row.entity_id == id
      and row.device_id == proof.device_id
      and row.is_group ~= true
      and row.c4_exported == false
      and row.device_disabled == false
      and codec.isObject(row.attributes)
      and codec.isArray(row.attributes.supported_color_modes)
    then
      entries[id] = codec.object({
        [companionEligibility] = true,
        entity_id = id,
        id = proof.id,
        device_id = proof.device_id,
        disabled_by = codec.null,
        hidden_by = codec.null,
        entity_category = codec.null,
      })
    elseif id then
      if not entity(id) then
        pending:reject({ kind = "invalid_endpoint_metadata" })
        return pending
      end
      if not wanted[id] then
        wanted[id] = true
        ids[#ids + 1] = id
      end
    end
  end
  table.sort(ids)
  local offset = 1
  local function fail(kind)
    pending:reject({ kind = kind or "filtered_registry_failed" })
  end
  local function batch()
    if not active() then
      fail("retired")
      return
    end
    if offset > #ids then
      local result = M.apply(rows, entries, native)
      if result then
        pending:resolve(result)
      else
        fail("invalid_endpoint_metadata")
      end
      return
    end
    local selected, permitted = codec.array({}), {}
    for _ = 1, 50 do
      local id = ids[offset]
      if not id then
        break
      end
      selected[#selected + 1] = id
      permitted[id] = true
      offset = offset + 1
    end
    local sent = pcall(
      request,
      { type = "config/entity_registry/get_entries", entity_ids = selected },
      function(ok, value)
        if not active() then
          fail("retired")
          return
        end
        if not ok then
          fail(value.kind)
          return
        end
        if not codec.isObject(value) or #codec.encode(value) > 1048576 then
          fail("invalid_endpoint_metadata")
          return
        end
        for id in pairs(value) do
          if not permitted[id] then
            fail("invalid_endpoint_metadata")
            return
          end
        end
        for id in pairs(permitted) do
          local entry = value[id]
          if entry ~= codec.null and (not codec.isObject(entry) or entry.entity_id ~= id) then
            fail("invalid_endpoint_metadata")
            return
          end
          entries[id] = entry
        end
        batch()
      end
    )
    if not sent then
      fail("filtered_registry_failed")
    end
  end
  batch()
  return pending
end
return M
