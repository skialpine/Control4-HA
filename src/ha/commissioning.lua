-- Explicit selected-device commissioning on the shared Coordinator provider.
local codec = require("ha.codec")
local contract = require("ha.contract")
local ids = require("ha.identities")
local project = require("ha.commissioning-project")
local companions = require("ha.selected-companions")
local persist = require("lib.persist")
local log = require("lib.logging")
local deferred = require("deferred")
local metrics = require("ha.performance").shared
local choices = require("ha.choices")
local endpointKeys = choices.endpointKeys
local identity = require("ha.migration-selection")
local setup = require("extend.setup")
local Commissioning = {}
Commissioning.__index = Commissioning
local KEY, MAX_BATCH, MAX_RECORDS = "HA.Commissioning", 16, 1000

local function failure(kind, family)
  local work = deferred.new()
  work:reject({ kind = kind, family = family })
  return work
end

local function failureKind(value)
  return type(value) == "table" and value.kind or "project_unavailable"
end

local function attention(kind)
  return { status = "needs_attention", reason = kind }
end

local function validName(value)
  return type(value) == "string" and #value <= 128 and value:match("%S") ~= nil and not value:find("%c")
end

local function buttonChoice(row, gesture)
  local choice = row.attributes.device_choice
  return row.domain == "event"
      and gesture
      and choice
      and choice.kind == "remote"
      and contract.registryId(choice.device_id)
      and choice
    or nil
end

local function requested(input)
  if type(input) ~= "table" or not contract.catalogQuery(codec.object({ revision = input.revision })) then
    return nil
  end
  local requestedChoices = input.choices
  if
    not input.revision
    or type(requestedChoices) ~= "table"
    or #requestedChoices < 1
    or #requestedChoices > MAX_BATCH
  then
    return nil
  end
  local result = { revision = input.revision, choices = {} }
  for index in pairs(requestedChoices) do
    if not contract.integer(index) or index > #requestedChoices then
      return nil
    end
  end
  for _, choice in ipairs(requestedChoices) do
    if
      type(choice) ~= "table"
      or type(choice.choice_id) ~= "string"
      or #choice.choice_id < 1
      or #choice.choice_id > 255
      or choice.choice_id:find("%c")
      or not project.file(choice.family)
      or (choice.revision ~= nil and not contract.catalogQuery(codec.object({ revision = choice.revision })))
      or not contract.integer(choice.room_id)
      or (choice.name ~= nil and not validName(choice.name))
    then
      return nil
    end
    result.choices[#result.choices + 1] = {
      choice_id = choice.choice_id,
      family = choice.family,
      revision = choice.revision or input.revision,
      room_id = choice.room_id,
      name = choice.name,
    }
  end
  return result
end

local function receipts()
  local raw = persist:get(KEY, nil, true)
  local saved = raw == nil and codec.object({}) or codec.storedObject(raw)
  assert(saved, "Invalid commissioning receipts")
  for endpoint, row in pairs(saved) do
    assert(
      #endpoint <= 255
        and codec.isObject(row)
        and type(row.operation) == "string"
        and (row.phase == "pending" or row.phase == "added" or row.phase == "complete")
        and (row.phase == "pending" or contract.integer(row.device_id))
        and project.file(row.family)
        and contract.integer(row.room_id)
        and validName(row.name),
      "Invalid commissioning receipt"
    )
  end
  return saved
end

local function save(saved)
  persist:set(KEY, codec.encode(saved), true)
  persist:flush(KEY)
end

function Commissioning.new(catalog, configure, installation, scopedCatalog)
  assert(type(configure) == "function", "A commissioning configuration adapter is required")
  return setmetatable(
    { catalog = catalog, configure = configure, installation = installation, scopedCatalog = scopedCatalog, serial = 0 },
    Commissioning
  )
end

function Commissioning:_catalog(family)
  return self.scopedCatalog and self.scopedCatalog(family) or self.catalog
end

function Commissioning:_refreshChoices(input)
  local catalogs, revisions = {}, {}
  for _, choice in ipairs(input.choices) do
    local catalog = self:_catalog(choice.family)
    if not revisions[catalog] then
      catalogs[#catalogs + 1] = { catalog = catalog, family = choice.family }
      revisions[catalog] = choice.revision
    elseif revisions[catalog] ~= choice.revision then
      return deferred.new():resolve({ choice.family })
    end
  end
  return deferred.map(catalogs, function(entry)
    return entry.catalog:refresh(true):next(function(metadata)
      return metadata.revision == revisions[entry.catalog] or entry.family
    end)
  end)
end

function Commissioning:rooms()
  return project.rooms()
end

function Commissioning:existingChoices(page, devices)
  if #page.entities == 0 then
    return {}, {}
  end
  local index = self.browseIndex
  if page.cursor == 1 or not index or index.revision ~= page.revision then
    local coordinator = tonumber(C4:GetDeviceID())
    devices = devices or project.inventory(true)
    local byId, named, endpoints = {}, {}, {}
    for _, device in ipairs(devices) do
      local key = project.roomAndName(device)
      if key then
        if named[key] == nil then
          named[key] = device
        else
          named[key] = false
        end
      end
      local provider = device.legacy and device.legacy_provider or device.provider
      if not device.other_installation and (provider == coordinator or provider == 0 or device.same_installation) then
        byId[device.id] = device
        for _, claimed in ipairs(project.claims(device)) do
          endpoints[claimed] = true
        end
      end
    end
    index = {
      revision = page.revision,
      coordinator = coordinator,
      devices = devices,
      endpoints = endpoints,
      buttons = {},
      byId = byId,
      named = named,
      saved = receipts(),
    }
    self.browseIndex = index
  end
  local existing, staged = {}, {}
  for _, row in ipairs(page.entities) do
    local _, keys = endpointKeys(row)
    local gesture = choices.gestureEntity(row)
    local gestureMatch = gesture and self.catalog:gestureChoice(gesture, row) == row.entity_id and gesture or nil
    if gestureMatch and index.endpoints[gestureMatch] then
      existing[row.entity_id] = true
    end
    local pending, ambiguous
    for key in pairs(keys) do
      if index.endpoints[key] then
        existing[row.entity_id] = true
      end
      if index.saved[key] then
        ambiguous = pending ~= nil
        pending = index.saved[key]
      end
    end
    local buttons = buttonChoice(row, gestureMatch)
    if not existing[row.entity_id] and buttons then
      if index.buttons[row.entity_id] == nil then
        index.buttons[row.entity_id] = false
        for _, device in pairs(index.byId) do
          if project.buttonMatch(device, buttons, index.coordinator) then
            index.buttons[row.entity_id] = true
            break
          end
        end
      end
      existing[row.entity_id] = index.buttons[row.entity_id] or nil
    end
    if pending and not ambiguous then
      local candidate = pending.phase == "added" and index.byId[pending.device_id]
        or pending.phase == "pending" and index.named[project.roomAndName(pending)]
      if project.unfinished(candidate, pending, index.coordinator, keys) then
        for _, family in ipairs(row.families) do
          if family == pending.family then
            local item = {
              family = family,
              name = pending.name,
              room_id = pending.room_id,
              keys = keys,
              legacy_gesture = gesture,
              gesture_match = gestureMatch,
              button_choice = buttons,
            }
            local decision, id = project.decide(item, index.devices, pending, index.coordinator)
            if decision == "resume" and id == candidate.id then
              existing[row.entity_id] = nil
              staged[row.entity_id] = { name = pending.name, room_id = pending.room_id, family = family }
            end
            break
          end
        end
      end
    end
  end
  return existing, staged
end

-- The selection owner must also report a missing snapshot. An unavailable
-- device or a filtered page alone is never evidence of removal.
function Commissioning:missing(catalog, revision, devices, family)
  local result = codec.array({})
  if not catalog:hasVerifiedSnapshot(revision) then
    return result
  end
  local coordinator = tonumber(C4:GetDeviceID())
  for _, device in ipairs(devices) do
    local key = device.selected
    if
      device.provider == coordinator
      and (family == nil or family == device.family or family == "lighting" and not contract.endpointFamily(
        device.family
      ))
      and not device.legacy
      and key
      and key ~= ""
      and not catalog:choice(key, device.family, revision)
    then
      local saved = identity.read(device.id)
      if saved and saved.stable and saved.key == key and saved.missing == true then
        result[#result + 1] = {
          device = device.id,
          old = key,
          family = device.family,
          name = device.name,
          room = device.room,
          previous = saved.previous or device.name,
          capability = saved.gesture and (saved.source and "combined" or "buttons") or "load",
        }
      end
    end
  end
  return result
end

function Commissioning:repair(p)
  if self.running or self.destroyed or not project.file(p.family) or p.confirmed ~= true then
    return failure("project_changed")
  end
  local catalog = self:_catalog(p.family)
  self.running = true
  local function apply(devices)
    if self.destroyed then
      return failure("retired")
    end
    local item = setup.reviewedRepair(p, p.revision, self:missing(catalog, p.revision, devices, p.family))
    local row = item and catalog:choice(p.id, item.family, p.revision)
    if not row or row.available == false or choices.repairCapability(row) ~= item.capability then
      return failure("project_changed")
    end
    local existing, staged = self:existingChoices({ cursor = 1, revision = p.revision, entities = { row } }, devices)
    if existing[p.id] or staged[p.id] then
      return failure("project_changed")
    end
    return self
      .configure(item.device, { choice_id = p.id, family = item.family, revision = p.revision, prepare = true }, item.old)
      :next(function()
        local current = project.device(item.device)
        local saved = identity.read(item.device, nil, true)
        if
          not current
          or current.selected ~= p.id
          or current.provider ~= tonumber(C4:GetDeviceID())
          or not saved
          or saved.key ~= p.id
          or not saved.saved
        then
          return failure("repair_unconfirmed")
        end
        return { repaired = true }
      end)
  end
  return catalog
    :refresh(true)
    :next(function(meta)
      if meta.revision ~= p.revision then
        return failure("revision_changed")
      end
      return self:_inventory():next(apply)
    end)
    :next(function(result)
      self.running = nil
      return result
    end, function(err)
      self.running = nil
      return failure(failureKind(err))
    end)
end

function Commissioning:browseChoices(page, catalog, family)
  local function match(devices)
    if self.destroyed then
      return failure("retired")
    end
    local existing, staged = self:existingChoices(page, devices)
    local missing = catalog and devices and page.cursor == 1 and self:missing(catalog, page.revision, devices, family)
      or nil
    return { existing = existing, staged = staged, missing = missing }
  end
  local index = self.browseIndex
  return deferred.new():resolve():next(function()
    if (not catalog and #page.entities == 0) or (page.cursor ~= 1 and index and index.revision == page.revision) then
      return match()
    end
    return self:_inventory(true):next(match)
  end)
end

function Commissioning:_item(choice, rooms, devices, saved)
  local catalog = self:_catalog(choice.family)
  local row = catalog:choice(choice.choice_id, choice.family)
  if not row then
    return nil, "unsupported_endpoint"
  end
  local roomName = project.roomName(rooms, choice.room_id)
  if not roomName then
    return nil, "room_changed"
  end
  local physical = row.attributes.device_choice
  local name = choice.name or (physical and physical.name) or row.name
  if not validName(name) then
    return nil, "name_required"
  end
  local canonical, keys = endpointKeys(row)
  local gesture = choices.gestureEntity(row)
  local gestureMatch = gesture and catalog:gestureChoice(gesture, row) == row.entity_id and gesture or nil
  local item = {
    choice = choice,
    domain = row.domain,
    endpoint = canonical,
    ha_device = (physical and physical.device_id) or row.device_id,
    ha_registry = (physical and physical.source_load and physical.source_load.registry_id)
      or choices.standaloneRegistry(row),
    keys = keys,
    legacy_gesture = gesture,
    gesture_match = gestureMatch,
    button_choice = buttonChoice(row, gestureMatch),
    source_name = (physical and physical.name) or row.name,
    name = name,
    room_id = choice.room_id,
    room_name = roomName,
    family = choice.family,
    file = project.fileFor(choice.family, row.attributes),
  }
  for key in pairs(keys) do
    if saved[key] then
      if item.receipt_key then
        return nil, "multiple_receipts"
      end
      item.receipt_key = key
    end
  end
  item.receipt_key = item.receipt_key or canonical
  item.decision, item.device_id, item.reason =
    project.decide(item, devices, saved[item.receipt_key], tonumber(C4:GetDeviceID()))
  item.display_name, item.display_family = name, choice.family
  item.display_room_id, item.display_room_name = choice.room_id, roomName
  if item.decision == "keep" or (item.decision == "review" and item.device_id) then
    for _, device in ipairs(devices) do
      if device.id == item.device_id then
        item.display_name = device.name or name
        item.display_family = device.family or choice.family
        item.display_room_id = device.room_id or choice.room_id
        item.display_room_name = project.roomName(rooms, device.room_id) or ""
        break
      end
    end
  end
  return item
end

local function view(item)
  return {
    choice_id = item.choice.choice_id,
    source_name = item.source_name,
    family = item.display_family,
    name = item.display_name,
    room_id = item.display_room_id,
    room_name = item.display_room_name,
    decision = item.decision,
    device_id = item.device_id,
    reason = item.reason,
  }
end

function Commissioning:_inventory(browsing)
  local work = deferred.new()
  local devices = project.inventory(true)
  if not self.installation then
    work:resolve(devices)
    return work
  end
  return self.installation:prepare(devices):next(function(evidence)
    -- Browse is read-only. Preview and apply re-read after async route evidence
    -- so project changes cannot invalidate a check before a write.
    local current = not browsing and evidence.requested and project.inventory(true) or devices
    return self.installation:classify(current, evidence)
  end)
end

function Commissioning:_items(input, devices)
  local rooms, saved = self:rooms(), receipts()
  local items, selected, proposed = {}, {}, {}
  for _, choice in ipairs(input.choices) do
    local item, problem = self:_item(choice, rooms, devices, saved)
    if not item then
      return nil, problem
    end
    for key in pairs(item.keys) do
      if selected[key] then
        return nil, "duplicate_selection"
      end
      selected[key] = true
    end
    local label = tostring(item.display_room_id) .. "\0" .. item.display_name:lower()
    if proposed[label] and (item.decision == "add" or proposed[label] == "add") then
      return nil, "duplicate_name"
    end
    proposed[label] = item.decision
    items[#items + 1] = item
  end
  return items
end

function Commissioning:preview(input)
  local safe = requested(input)
  if not safe or self.destroyed or self.running then
    return failure(not safe and "invalid_request" or self.destroyed and "retired" or "busy")
  end
  self.plan = nil
  self.serial = self.serial + 1
  local sequence = self.serial
  local span = metrics:start("commissioning.preview")
  local pending = self:_refreshChoices(safe):next(function(verified)
    if self.destroyed or self.serial ~= sequence then
      return failure("retired")
    end
    for _, current in ipairs(verified) do
      if current ~= true then
        return failure("revision_changed", current)
      end
    end
    return self:_inventory():next(function(devices)
      if self.destroyed or self.serial ~= sequence then
        return failure("retired")
      end
      local items, problem = self:_items(safe, devices)
      if not items then
        return failure(problem)
      end
      local id = C4:Hash("SHA256", tostring(self) .. ":" .. C4:GetTime() .. ":" .. sequence)
      local rows = {}
      for _, item in ipairs(items) do
        rows[#rows + 1] = view(item)
      end
      self.plan = { id = id, input = safe, items = items }
      return { id = id, items = rows }
    end)
  end)
  return pending:next(function(result)
    metrics:finish(span, "ok")
    return result
  end, function(err)
    metrics:finish(span, "failed")
    return failure(failureKind(err), type(err) == "table" and err.family or nil)
  end)
end

local function sameSelection(approved, actual)
  return actual
    and approved.endpoint == actual.endpoint
    and approved.ha_device == actual.ha_device
    and approved.ha_registry == actual.ha_registry
    and approved.domain == actual.domain
    and approved.source_name == actual.source_name
    and approved.legacy_gesture == actual.legacy_gesture
    and approved.receipt_key == actual.receipt_key
    and approved.room_name == actual.room_name
    and approved.file == actual.file
    and codec.encode(approved.keys) == codec.encode(actual.keys)
end

local function same(approved, actual)
  return sameSelection(approved, actual) and codec.encode(view(approved)) == codec.encode(view(actual))
end

-- Director connects a new driver to a Coordinator on its own, which may be
-- another Home Assistant Connection. A driver this Quick Setup added, now or
-- by a receipt it saved, is this connection's, so it moves here before
-- anything is set up.
local function claim(deviceId)
  local device = project.device(deviceId)
  local coordinator = tonumber(C4:GetDeviceID())
  if device and device.selected == "" and device.provider ~= 0 and device.provider ~= coordinator then
    C4:Unbind(deviceId, device.input)
  end
end

function Commissioning:_bind(item, need, deviceId, revision)
  if self.destroyed then
    return attention("retired")
  end
  local device = project.device(deviceId)
  if not device or not project.matches(device, item) or device.selected == nil then
    return attention("project_changed")
  end
  local coordinator = tonumber(C4:GetDeviceID())
  if
    not (device.provider == 0 or device.provider == coordinator)
    or (device.selected ~= "" and not item.keys[device.selected])
  then
    return attention("project_changed")
  end
  local fresh = item.decision == "add"
  if device.provider == 0 then
    need.consumer = device.input
    local span = metrics:start("commissioning.bind")
    local ok, bound = pcall(companions.bindSelected, companions, need, deviceId, function()
      return contract.provider(deviceId) == coordinator
    end, fresh)
    metrics:finish(span, ok and bound and "ok" or "failed")
    if not ok or not bound then
      return attention("bind_unconfirmed")
    end
  elseif fresh then
    companions:finishSelected(need, deviceId, fresh)
  end
  if item.keys[device.selected] then
    return { device_id = deviceId }
  end
  local work = self.configure(deviceId, {
    choice_id = item.choice.choice_id,
    family = item.family,
    revision = revision,
    prepare = true,
  })
  if type(work) ~= "table" or type(work.next) ~= "function" then
    return attention("configuration_unconfirmed")
  end
  return work:next(function()
    if self.destroyed then
      return attention("retired")
    end
    local confirmed = project.device(deviceId)
    if
      not confirmed
      or not project.matches(confirmed, item)
      or confirmed.provider ~= coordinator
      or confirmed.selected ~= item.choice.choice_id
    then
      return attention("configuration_unconfirmed")
    end
    return { device_id = deviceId }
  end, function(err)
    return attention(failureKind(err))
  end)
end

-- `item` was just checked against the approved plan with a fresh catalog and
-- inventory, and `revision` is that catalog's. A driver already in the project
-- binds on that check. An add takes time and changes the project, so a new
-- driver binds only after both are read again.
function Commissioning:_deploy(item, operation, revision)
  if item.decision == "keep" then
    return { status = "kept", device_id = item.device_id }
  end
  local key, saved = item.receipt_key, receipts()
  if not saved[key] then
    local count = 0
    for _ in pairs(saved) do
      count = count + 1
    end
    if count >= MAX_RECORDS then
      return attention("receipt_limit")
    end
  end
  local need = {
    binding = ids.coordinatorBinding,
    class = ids.coordinatorClass,
    file = item.file,
    name = item.name,
    room = item.room_id,
  }
  local record = codec.object({
    operation = operation,
    phase = item.device_id and "added" or "pending",
    name = item.name,
    family = item.family,
    room_id = item.room_id,
    device_id = item.device_id,
  })
  saved[key] = record
  save(saved)
  local function remember(added)
    local current = receipts()
    local receipt = current[key]
    if receipt and receipt.operation == operation and receipt.phase == "pending" then
      if added and contract.integer(added.id) then
        receipt.device_id, receipt.phase = added.id, "added"
      elseif not added then
        -- Callback ID zero is an affirmative failure. Missing callbacks never
        -- enter this branch and leave the persisted request unresolved.
        current[key] = nil
      end
      save(current)
    end
  end
  local function complete(outcome)
    if outcome.reason then
      return outcome
    end
    local deviceId = outcome.device_id
    local current = receipts()
    local receipt = current[key]
    if not receipt or receipt.operation ~= operation or receipt.device_id ~= deviceId then
      return attention("project_changed")
    end
    receipt.phase = "complete"
    save(current)
    return { status = item.decision == "resume" and "resumed" or "added", device_id = deviceId }
  end
  if item.device_id then
    claim(item.device_id)
    return deferred
      .new()
      :resolve()
      :next(function()
        return self:_bind(item, need, item.device_id, revision)
      end)
      :next(complete)
  end
  local function bindAdded(deviceId)
    return self
      :_catalog(item.family)
      :refresh(true)
      :next(function(metadata)
        if project.requiresPackageCheck(item.family) then
          local added = project.device(deviceId)
          if not added or added.file ~= need.file then
            return attention(item.family == "light" and "light_add_unverified" or "retained_add_unverified")
          end
        end
        claim(deviceId)
        return self:_inventory():next(function(devices)
          local current = self:_item(item.choice, self:rooms(), devices, receipts())
          if not sameSelection(item, current) or current.decision ~= "resume" or current.device_id ~= deviceId then
            return attention("preview_changed")
          end
          return self:_bind(item, need, deviceId, metadata.revision)
        end)
      end, function(err)
        return attention(failureKind(err))
      end)
      :next(complete)
  end
  local span = metrics:start("commissioning.add")
  local ok, work = pcall(project.addNamed, need, function(added)
    -- A late receipt only records evidence. A retired operation never binds
    -- or initializes that device; the next approved preview reconciles it.
    pcall(remember, added)
  end)
  if not ok then
    metrics:finish(span, "failed")
    return attention("add_unconfirmed")
  end
  return work:next(function(added)
    metrics:finish(span, added and "ok" or "rejected")
    remember(added)
    if not added then
      return attention("add_rejected")
    end
    if self.destroyed then
      return attention("retired")
    end
    return bindAdded(added.id):next(function(result)
      if result.reason then
        return result
      end
      return companions:afterAdd():next(function()
        return result
      end)
    end)
  end, function()
    metrics:finish(span, "timeout")
    return attention("add_unconfirmed")
  end)
end

function Commissioning:execute(id)
  local plan = self.plan
  if self.destroyed or self.running or not plan or id ~= plan.id then
    return failure(self.destroyed and "retired" or self.running and "busy" or "preview_required")
  end
  for _, item in ipairs(plan.items) do
    if item.decision == "review" then
      return failure("review_required")
    end
  end
  self.plan, self.running = nil, true
  local span = metrics:start("commissioning.execute")
  local function deployVerified(devices)
    if self.destroyed then
      return failure("retired")
    end
    local actual = self:_items(plan.input, devices)
    for index, approved in ipairs(plan.items) do
      if not actual or not same(approved, actual[index]) then
        return failure("preview_changed")
      end
    end
    local stopped, index = false, 0
    return deferred
      .map(plan.items, function(approved)
        index = index + 1
        if stopped then
          local skipped = deferred.new()
          skipped:resolve({ choice_id = approved.choice.choice_id, status = "not_started" })
          return skipped
        end
        -- The first item can use the preflight snapshot, whose catalog
        -- revision is the approved one. Director callbacks and preparation can
        -- change eligibility by the time we start others.
        local verified, revision
        if index == 1 then
          verified, revision = deferred.new(), approved.choice.revision
          verified:resolve(actual[1])
        else
          verified = self
            :_catalog(approved.family)
            :refresh(true)
            :next(function(metadata)
              revision = metadata.revision
              return self:_inventory()
            end)
            :next(function(refreshedDevices)
              return self:_item(approved.choice, self:rooms(), refreshedDevices, receipts())
            end)
        end
        return verified
          :next(function(item)
            if self.destroyed then
              return attention("retired")
            end
            if not same(approved, item) then
              return attention("preview_changed")
            end
            if item.decision == "add" then
              local install = metrics:start("commissioning.package_install")
              return require("lib.embedded"):prepare({ item.file }):next(function()
                metrics:finish(install, "ok")
                if self.destroyed then
                  return attention("retired")
                end
                return self:_deploy(item, id, revision)
              end, function(err)
                metrics:finish(install, "failed")
                if C4:FileSetDir("C4Z", "c4z") ~= false and not C4:FileExists(item.file) then
                  log:warn("Quick Setup: this Home Assistant Connection does not carry %s", item.file)
                  return attention("driver_not_carried")
                end
                -- Printed whatever the Log Mode: the page sends the installer here for the reason.
                log:print("Quick Setup could not save %s in the driver store: %s", item.file, tostring(err))
                return attention("driver_install_failed")
              end)
            end
            return self:_deploy(item, id, revision)
          end)
          :next(function(result)
            result.choice_id = approved.choice.choice_id
            stopped = result.status == "needs_attention"
            return result
          end, function(err)
            stopped = true
            return { choice_id = approved.choice.choice_id, status = "needs_attention", reason = failureKind(err) }
          end)
      end)
      :next(function(result)
        return { items = result, complete = not stopped }
      end)
  end
  local pending = self:_refreshChoices(plan.input):next(function(verified)
    if self.destroyed then
      return failure("retired")
    end
    for _, current in ipairs(verified) do
      if current ~= true then
        return failure("revision_changed", current)
      end
    end
    return self:_inventory():next(deployVerified)
  end)
  return pending:next(function(result)
    self.running = false
    metrics:finish(span, result.complete and "ok" or "failed")
    return result
  end, function(err)
    self.running = false
    metrics:finish(span, "failed")
    return failure(failureKind(err), type(err) == "table" and err.family or nil)
  end)
end

-- True while an approved plan is adding drivers. A suite update waits, since
-- it records the exact drivers it will update before it starts.
function Commissioning:busy()
  return self.running == true
end

function Commissioning:destroy()
  self.destroyed, self.plan = true, nil
end

return Commissioning
