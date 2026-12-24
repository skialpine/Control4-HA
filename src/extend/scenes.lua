-- Discover lighting references in project snapshots and verify scene changes with the agent.
-- A move adds the replacement beside the original in every scene, checks each one, and only then
-- removes the original. A failure before that takes the replacement out again.
-- Adapted from the Control4-HA migration.
local codec = require("extend.codec")
local deferred = require("deferred")
local log = require("lib.logging")
require("lib.utils")
local M = {}
local AGENT = "control4_agent_adv_lighting.c4i"
local NATIVE_GROUP = "group_dimmer.c4i"
local LIGHT_GROUP = "light_group.c4z"
local MAX_XML = 8 * 1024 * 1024
local READBACK_CHECKS = 9
local ADD_SETTLE_CHECKS = 4

local function traceEnabled()
  return log:isEnabled() and log:getLogLevel() >= log.LogLevel.TRACE
end

local function state(item, root)
  local raw = item.state
  if type(raw) == "string" then
    return ParseXml(raw)[root]
  end
  return type(raw) == "table" and raw[root] or nil
end

local function list(value, field)
  assert(type(value) == "table", "Unrecognized lighting membership")
  local rows = value[field]
  assert(rows or not next(value), "Unrecognized lighting membership rows")
  rows = rows or {}
  return IsList(rows) and rows or { rows }
end

local function items(xml)
  assert(type(xml) == "string" and #xml > 0 and #xml <= MAX_XML, "Unavailable project items")
  local parsed = ParseXml(xml)
  local container = parsed.systemitems or Select(parsed, "currentstate", "systemitems")
  assert(type(container) == "table", "Unrecognized project items")
  local rows, index = {}, 1
  local function append(entries)
    for _, item in ipairs(entries) do
      assert(type(item) == "table" and #rows < 15000, "Unrecognized project device")
      rows[#rows + 1] = item
    end
  end
  append(list(container, "item"))
  while rows[index] do
    local children = rows[index].subitems
    if children then
      append(list(children, "item"))
    end
    index = index + 1
  end
  return rows
end

local function numeric(value, minimum)
  local n = tonumber(value)
  assert(n and n >= (minimum or 1) and n <= 2147483647 and n == math.floor(n), "Invalid lighting ID")
  return n
end

local function settings(member)
  local copy = {}
  for field, value in pairs(member) do
    if field ~= "device_id" then
      copy[field] = value
    end
  end
  return codec.encode(codec.object(copy))
end

local function sceneDefinition(scene)
  local id = numeric(scene.scene_id, 0)
  assert(type(scene.name) == "string" and #scene.name > 0, "Missing Advanced Lighting scene name")
  local saved = {}
  for _, member in ipairs(list(scene.all_members, "AdvSceneMember")) do
    local device = numeric(member.device_id)
    assert(not saved[device], "Duplicate scene member")
    saved[device] = settings(member)
  end
  return id, { name = scene.name, members = saved }
end

local function sceneDefinitions(xml)
  local definitions = {}
  local found
  for _, item in ipairs(items(xml)) do
    if item.c4i == AGENT then
      assert(not found, "Ambiguous Advanced Lighting agent")
      found = true
      local lighting = state(item, "State")
      assert(type(lighting) == "table" and type(lighting.all_scenes) == "table", "Unreadable Advanced Lighting state")
      for _, collection in ipairs({ lighting.all_scenes, lighting.all_off_toggle_scenes or {} }) do
        for _, scene in ipairs(list(collection, "AdvScene")) do
          local id, definition = sceneDefinition(scene)
          assert(not definitions[id], "Duplicate Advanced Lighting scene ID")
          definitions[id] = definition
        end
      end
    end
  end
  return definitions
end

local function readScene(agent, id)
  local sent, reply = pcall(SendUIRequest, agent, "GET_SCENE", { SCENE_ID = id })
  if not sent then
    return nil, "scene request raised an error"
  end
  if type(reply) ~= "string" then
    return nil, "scene reply type: " .. type(reply)
  end
  if #reply == 0 or #reply > MAX_XML then
    return nil, ("scene reply size invalid (%d bytes)"):format(#reply)
  end
  -- The project XML can lag the edits accepted by the agent.
  local parsed, document = pcall(ParseXml, reply)
  if not parsed then
    return nil, ("scene reply XML invalid (%d bytes)"):format(#reply)
  end
  if type(document.AdvScene) ~= "table" then
    return nil, ("scene reply invalid: missing AdvScene root (%d bytes)"):format(#reply)
  end
  local ok, sceneId, definition = pcall(sceneDefinition, document.AdvScene)
  if not ok then
    return nil, ("scene reply settings invalid (%d bytes)"):format(#reply)
  end
  if sceneId ~= id then
    return nil, "scene reply ID differs"
  end
  return definition
end

local function liveScene(agent, id)
  if not agent then
    return nil, "scene agent unavailable"
  end
  return readScene(agent, id)
end

local function storedMembers(members, encode)
  local saved = codec.object({})
  for id, member in pairs(members) do
    saved[tostring(id)] = encode and codec.encode(codec.object(member)) or member
  end
  return saved
end

local function projectScenes(definitions, members)
  local byMember, complete = {}, codec.object({})
  for id, scene in pairs(definitions) do
    for member in pairs(members) do
      local saved = scene.members[member]
      if saved then
        byMember[member] = byMember[member] or {}
        byMember[member][id] = { id = id, name = scene.name, saved = saved }
        complete[tostring(id)] = complete[tostring(id)] or storedMembers(scene.members)
      end
    end
  end
  return byMember, complete
end

function M.scenes(xml, members)
  return projectScenes(sceneDefinitions(xml), members)
end

local function configuredLights(item)
  local configuration = state(item, "lua_gen_persisting")
  assert(type(configuration) == "table", "Unreadable Light Group state")
  local lights, tracked
  for _, property in ipairs(list(configuration.properties, "property")) do
    if property.name == "Lights" then
      lights = property.value
    elseif property.name == "Tracked Light" then
      tracked = property.value
    end
  end
  assert(type(lights) == "string" or type(lights) == "table" and not next(lights), "Unreadable Light Group targets")
  local members = {}
  for id in (type(lights) == "string" and lights or ""):gmatch("[^,]+") do
    local member = numeric(id)
    assert(not members[member], "Duplicate Light Group member")
    members[member] = { member = true, tracking = false }
  end
  if type(tracked) == "string" and tracked:match("%S") then
    local id = numeric(tracked)
    members[id] = members[id] or { member = false }
    members[id].tracking = true
  else
    assert(
      tracked == nil or tracked == "" or type(tracked) == "table" and not next(tracked),
      "Unreadable tracked light"
    )
  end
  return members
end

local function groupDefinitions(xml)
  local definitions, seen = {}, {}
  for _, item in ipairs(items(xml)) do
    if item.c4i == NATIVE_GROUP or item.c4i == LIGHT_GROUP then
      local id, groupMembers = numeric(item.id), {}
      assert(not seen[id], "Duplicate load group ID")
      seen[id] = true
      assert(type(item.name) == "string" and #item.name > 0, "Missing load group name")
      if item.c4i == LIGHT_GROUP then
        groupMembers = configuredLights(item)
      else
        local configuration = state(item, "State")
        assert(type(configuration) == "table", "Unreadable Control4 load group state")
        for _, entry in ipairs(list(configuration.ALL_MEMBERS, "MEMBER")) do
          assert(type(entry) == "table", "Unrecognized native load group member")
          local member = numeric(entry.DEVICE_ID)
          assert(not groupMembers[member], "Duplicate native load group member")
          local saved = codec.object({})
          for field, value in pairs(entry) do
            if field ~= "DEVICE_ID" then
              saved[field] = value
            end
          end
          groupMembers[member] = { member = true, tracking = false, saved = saved }
        end
        if tonumber(configuration.SPECIFIC_LOAD) and tonumber(configuration.SPECIFIC_LOAD) > 0 then
          local member = numeric(configuration.SPECIFIC_LOAD)
          groupMembers[member] = groupMembers[member] or { member = false }
          groupMembers[member].tracking = true
        end
      end
      local proxies = {}
      if item.subitems then
        for _, child in ipairs(list(item.subitems, "item")) do
          if child.c4i == "light_v2.c4i" then
            proxies[#proxies + 1] = numeric(child.id)
          end
        end
      end
      definitions[#definitions + 1] = {
        id = id,
        name = item.name,
        kind = item.c4i,
        members = groupMembers,
        proxies = proxies,
        saved = storedMembers(groupMembers, true),
      }
    end
  end
  return definitions
end

local function projectGroups(definitions, members)
  local result, scope, complete = {}, {}, codec.object({})
  for member in pairs(members) do
    scope[member] = true
  end
  local changed = true
  while changed do
    changed = false
    for _, group in ipairs(definitions) do
      for member, role in pairs(group.members) do
        if scope[member] then
          result[member] = result[member] or {}
          result[member][group.id] = { id = group.id, name = group.name, kind = group.kind, role = role }
          complete[tostring(group.id)] = group.saved
          if not scope[group.id] then
            scope[group.id], changed = true, true
            for _, proxy in ipairs(group.proxies) do
              scope[proxy] = true
            end
          end
        end
      end
    end
  end
  return result, scope, complete
end

function M.groups(xml, members)
  return projectGroups(groupDefinitions(xml), members)
end

function M.snapshot()
  local okGroups, groups = pcall(function()
    return groupDefinitions(C4:GetProjectItems("DEVICES"))
  end)
  local okScenes, scenes = pcall(function()
    return sceneDefinitions(C4:GetProjectItems("AGENTS"))
  end)
  if not (okGroups and okScenes) then
    -- A part that can't be read stays unknown; the trace says why.
    log:trace(
      "Lighting snapshot unreadable: groups %s, scenes %s",
      tostring(okGroups or groups),
      tostring(okScenes or scenes)
    )
  end
  return { scenes = okScenes and scenes or nil, groups = okGroups and groups or nil }
end

function M.read(members, snapshot, savedScenes, verifyAllScenes)
  snapshot = snapshot or M.snapshot()
  local groups, scope, groupMembers
  local scenes, sceneMembers, nativeScenes
  if snapshot.groups then
    groups, scope, groupMembers = projectGroups(snapshot.groups, members)
  end
  if snapshot.scenes then
    local definitions = snapshot.scenes
    if savedScenes then
      local ids = {}
      nativeScenes = {}
      for id in pairs(savedScenes) do
        local sceneId = tonumber(id)
        if not sceneId or sceneId < 0 or sceneId > 2147483647 or sceneId ~= math.floor(sceneId) then
          return { version = 2, groups = groups, members = { groups = groupMembers } }
        end
        ids[sceneId] = true
      end
      for id, definition in pairs(definitions) do
        if verifyAllScenes then
          ids[id] = true
        elseif not ids[id] then
          for member in pairs(scope or members) do
            if definition.members[member] then
              ids[id] = true
              break
            end
          end
        end
      end
      if next(ids) then
        local projected = {}
        for id, definition in pairs(definitions) do
          projected[id] = definition
        end
        local agent = GetAgentId(AGENT)
        -- A single native read per scene in this verification boundary.
        for id in pairs(ids) do
          local scene, reason = liveScene(agent, id)
          if not scene then
            pcall(log.trace, log, "Lighting verification failed reading current scene: %s", reason)
            projected = nil
            break
          end
          projected[id], nativeScenes[id] = scene, scene
        end
        definitions = projected
      end
    end
    if definitions then
      scenes, sceneMembers = projectScenes(definitions, scope or members)
    end
  end
  return {
    version = 2,
    scenes = scenes,
    groups = groups,
    members = { scenes = sceneMembers, groups = groupMembers },
    nativeScenes = nativeScenes,
  }
end

-- Persist stable object keys even when IDs happen to form a Lua array.
function M.checkpoint(snapshot)
  local result = { version = snapshot.version, members = snapshot.members }
  for _, kind in ipairs({ "scenes", "groups" }) do
    if snapshot[kind] then
      result[kind] = codec.object({})
      for member, references in pairs(snapshot[kind]) do
        local rows = codec.object({})
        for id, reference in pairs(references) do
          rows[tostring(id)] = reference
        end
        result[kind][tostring(member)] = rows
      end
    end
  end
  return result
end

function M.complete(snapshot)
  return type(snapshot) == "table"
    and snapshot.version == 2
    and type(snapshot.scenes) == "table"
    and type(snapshot.groups) == "table"
    and type(snapshot.members) == "table"
    and type(snapshot.members.scenes) == "table"
    and type(snapshot.members.groups) == "table"
end

local function sceneSteps(member)
  local elements = Select(member, "all_elements", "element")
  if codec.isObject(elements) and next(elements) then
    return { elements }
  elseif codec.isArray(elements) and #elements > 0 then
    return elements
  end
end

local function colorDisabled(step)
  if codec.isObject(step) then
    local enabled = step.colorEnabled
    return enabled == false or type(enabled) == "string" and enabled:lower() == "false"
  end
end

local function inactiveColorStep(member)
  local steps = sceneSteps(member)
  if steps and #steps == 1 and tonumber(member.track_color_tracking) == 0 and colorDisabled(steps[1]) then
    return steps[1]
  end
end

local function validTrackingCoordinates(member)
  local x, y = tonumber(member.track_color_x), tonumber(member.track_color_y)
  return x and y and x >= 0 and x <= 1 and y >= 0 and y <= 1
end

local function normalizeSteps(member, steps)
  if validTrackingCoordinates(member) then
    member.track_color_x, member.track_color_y = tonumber(member.track_color_x), tonumber(member.track_color_y)
  end
  for _, step in ipairs(steps) do
    if codec.isObject(step) then
      for _, field in ipairs({ "levelEnabled", "colorEnabled" }) do
        local value = step[field]
        if type(value) == "string" then
          value = value:lower()
          if value == "true" or value == "false" then
            step[field] = value == "true"
          end
        end
      end
      for field, limit in pairs({ level = 100, delay = 2147483647, levelRate = 2147483647, colorRate = 2147483647 }) do
        local value = tonumber(step[field])
        if value and value >= 0 and value <= limit and value == math.floor(value) then
          step[field] = value
        end
      end
    end
  end
end

-- Native readback can supply color values the project projection omitted.
-- Keeps any value explicitly saved.
local function dropReadbackColor(sourceStep, currentStep)
  for _, field in ipairs({ "colorHue", "colorSaturation", "colorTemperature" }) do
    local value = tonumber(currentStep[field])
    if sourceStep[field] == nil and value and value >= 0 and value < math.huge then
      currentStep[field] = nil
    end
  end
end

local function sceneSettingsForComparison(expected, observed, exact)
  local saved, actual = codec.storedObject(expected), codec.storedObject(observed)
  local savedSteps, actualSteps = sceneSteps(saved), sceneSteps(actual)
  if not savedSteps or not actualSteps or #savedSteps ~= #actualSteps then
    return saved, actual
  end
  normalizeSteps(saved, savedSteps)
  normalizeSteps(actual, actualSteps)
  for index, sourceStep in ipairs(savedSteps) do
    local currentStep = actualSteps[index]
    -- An action that keeps its color as X and Y, still compared, has hue,
    -- saturation and temperature derived from them.
    if sourceStep.colorX and sourceStep.colorY and currentStep.colorX and currentStep.colorY then
      dropReadbackColor(sourceStep, currentStep)
    end
  end
  local cached = validTrackingCoordinates(saved) and validTrackingCoordinates(actual)
  if cached then
    -- Director caches these per light: every scene on the light holds the same
    -- values, and loading a project resets them to zero.
    saved.track_color_x, saved.track_color_y = nil, nil
    actual.track_color_x, actual.track_color_y = nil, nil
  end
  if tonumber(saved.track_color_tracking) ~= 0 or tonumber(actual.track_color_tracking) ~= 0 then
    return saved, actual
  end

  local allColorDisabled = true
  for index, sourceStep in ipairs(savedSteps) do
    local currentStep = actualSteps[index]
    local disabled = colorDisabled(sourceStep) and colorDisabled(currentStep)
    if disabled then
      dropReadbackColor(sourceStep, currentStep)
    end
    allColorDisabled = allColorDisabled and disabled
  end
  if allColorDisabled and cached then
    -- An edit always overwrites the color fade of a single action that leaves color alone.
    local sourceStep, replacementStep = savedSteps[1], actualSteps[1]
    local colorRate, levelRate = tonumber(replacementStep.colorRate), tonumber(replacementStep.levelRate)
    local flash = saved.flash
    if
      not exact
      and #savedSteps == 1
      and (flash == nil or flash == false or type(flash) == "string" and flash:lower() == "false")
      -- Director emits either 0 or the level fade for this disabled action.
      -- The template's scene reader resolves a zero color fade to the level fade.
      and (colorRate ~= nil and (colorRate == levelRate or (colorRate == 0 and levelRate and levelRate > 0)))
      and tonumber(sourceStep.colorRate)
    then
      replacementStep.colorRate = sourceStep.colorRate
    end
  end
  return saved, actual
end

local function sameSceneSettings(expected, observed, exact)
  if expected == observed then
    return true
  end
  local saved, actual = sceneSettingsForComparison(expected, observed, exact)
  return saved ~= nil and actual ~= nil and codec.encode(saved) == codec.encode(actual)
end

local function sameReference(kind, saved, current, exact)
  if not current then
    return false
  end
  if kind == "scenes" then
    return current.id == saved.id
      and current.name == saved.name
      and sameSceneSettings(saved.saved, current.saved, exact)
  end
  return codec.encode(current) == codec.encode(saved)
end

local function canReuseStagedSettings(expected, observed)
  if sameSceneSettings(expected, observed) then
    return true
  end
  local saved, actual = sceneSettingsForComparison(expected, observed)
  local off, staged = inactiveColorStep(saved), inactiveColorStep(actual)
  if
    not off
    or not staged
    or tonumber(off.level) ~= 0
    or not tonumber(off.levelPresetID)
    or tonumber(staged.level) ~= 100
    or tonumber(staged.levelPresetID) ~= 1
  then
    return false
  end
  -- Resume an unfinished ADD_MEMBERS that left Director's default On step.
  -- Match every other field before editing, then verify the actual Off readback.
  staged.level, staged.levelPresetID = off.level, off.levelPresetID
  return codec.encode(saved) == codec.encode(actual)
end

local function differingFields(expected, observed, exact)
  local saved, actual = sceneSettingsForComparison(expected, observed, exact)
  if not saved or not actual then
    return nil
  end
  local changes = {}
  local function compare(before, after, path, remainingDepth)
    if before == after or #changes >= 12 then
      return
    end
    if remainingDepth == 0 or type(before) ~= "table" or type(after) ~= "table" then
      local field = path:gsub("^all_elements%.", "")
      if before == nil then
        field = field .. " (readback only)"
      elseif after == nil then
        field = field .. " (saved only)"
      elseif type(before) ~= type(after) then
        field = field .. (" (%s to %s)"):format(type(before), type(after))
      end
      changes[#changes + 1] = field
      return
    end
    local keys = {}
    for key in pairs(before) do
      keys[key] = true
    end
    for key in pairs(after) do
      keys[key] = true
    end
    for key in pairs(keys) do
      local name = tostring(key)
      if #name > 32 or not name:match("^[%w_]+$") then
        name = "[field]"
      end
      compare(before[key], after[key], (path == "" and "" or path .. ".") .. name, remainingDepth - 1)
    end
  end
  compare(saved, actual, "", 6)
  table.sort(changes)
  return #changes > 0 and table.concat(changes, ", "):sub(1, 384) or nil
end

local function resolvedMember(member, after, approved)
  local replacement = not after[member] and approved and approved[tonumber(member)]
  return replacement and tostring(replacement) or member
end

local function sameMembers(before, after, moves, approved, scenes, describe)
  if type(before) ~= "table" or type(after) ~= "table" or not next(before) then
    return false, "missing complete membership data"
  end
  local used = {}
  for member, saved in pairs(before) do
    local target = moves[member] or resolvedMember(member, after, approved)
    local matches = saved == after[target] or (scenes and sameSceneSettings(saved, after[target], target == member))
    if used[target] then
      return false, "two saved members resolve to the same current member"
    end
    if not matches then
      if not after[target] then
        return false, "expected member missing"
      end
      local fields = describe and scenes and differingFields(saved, after[target], target == member)
      return false, fields and ("member settings differ (%s)"):format(fields) or "member settings differ"
    end
    used[target] = true
  end
  for member in pairs(after) do
    if not used[member] then
      return false, "unexpected current member"
    end
  end
  return true
end

local function isTrue(value)
  return tostring(value):lower() == "true"
end

-- Director's scene commands can't write these, so a copy would never match.
local function hasOtherSettings(member, element)
  return isTrue(member.flash)
    or isTrue(member.ignore_ramp)
    or (tonumber(element.delay) or 0) ~= 0
    or element.levelEnabled ~= nil and not isTrue(element.levelEnabled)
end

local function singleElement(saved)
  local member = type(saved) == "string" and codec.storedObject(saved)
  local element = Select(member, "all_elements", "element")
  if type(element) == "table" and hasOtherSettings(member, element) then
    return
  end
  local level = type(element) == "table" and tonumber(element.level)
  if level and level >= 0 and level <= 100 and level == math.floor(level) then
    local args = { level = level }
    for field, argument in pairs({ levelRate = "level_rate", colorRate = "color_rate" }) do
      if element[field] ~= nil then
        local rate = tonumber(element[field])
        if not rate or rate < 0 or rate > 2147483647 or rate ~= math.floor(rate) then
          return
        end
        args[argument] = rate
      end
    end
    -- Composer's On and Off buttons save a preset with the level. A level written without it clears it.
    if element.levelPresetID ~= nil then
      local preset = tonumber(element.levelPresetID)
      if not preset or preset < 0 or preset > 2147483647 or preset ~= math.floor(preset) then
        return
      end
      args.level_preset_id = preset > 0 and preset or nil
    end
    local enabled = element.colorEnabled ~= nil and tostring(element.colorEnabled):lower()
    if enabled == "false" then
      args.color_enabled = "False"
    elseif enabled == "true" then
      -- A color action is copied by its X and Y and the mode they were set in.
      local x, y, mode = tonumber(element.colorX), tonumber(element.colorY), tonumber(element.colorMode)
      if not (x and y and mode and x >= 0 and x <= 1 and y >= 0 and y <= 1) then
        return
      end
      args.color_enabled, args.color_x, args.color_y, args.color_mode = "True", x, y, mode
    end
    return args
  end
end

-- Returns nil unless every scene of the light can be moved. With `partial`, it plans the scenes that
-- can be moved and leaves the others, and any load group, to the caller.
function M.directScenePlan(snapshot, proxy, approvedMoves, partial)
  if not M.complete(snapshot) or not partial and next(snapshot.groups) then
    return
  end
  -- A fresh read has numeric keys and a saved one has strings.
  snapshot = M.checkpoint(snapshot)
  local old = tostring(proxy)
  local references = snapshot.scenes[old]
  if not references or not next(references) then
    return
  end
  local plans = {}
  for member in pairs(snapshot.scenes) do
    if member ~= old and not partial then
      return
    end
  end
  for id, reference in pairs(references) do
    local members = snapshot.members.scenes[id]
    local element = singleElement(reference.saved)
    if members and members[old] == reference.saved and element then
      plans[#plans + 1] = {
        id = reference.id,
        name = reference.name,
        original = old,
        saved = reference.saved,
        element = element,
        members = members,
        approvedMoves = approvedMoves,
      }
    elseif not partial then
      return
    end
  end
  if #plans == 0 then
    return
  end
  table.sort(plans, function(a, b)
    return a.id < b.id
  end)
  return plans
end

local function currentScene(agent, plan, nativeScenes)
  local scene, status
  if nativeScenes then
    scene, status = nativeScenes[plan.id], "scene readback unavailable"
  else
    scene, status = liveScene(agent, plan.id)
  end
  if not scene then
    return nil, status
  end
  if scene.name ~= plan.name then
    return nil, "scene name changed"
  end
  return storedMembers(scene.members)
end

local function addedOnly(plan, current, replacement)
  if not current or not current[replacement] then
    return false
  end
  local source = CopyTable(current, true)
  source[replacement] = nil
  return sameMembers(plan.members, source, {}, plan.approvedMoves, true)
end

local function memberReadback(expected, observed, exact)
  if not observed then
    return "missing"
  end
  if sameSceneSettings(expected, observed, exact) then
    return "matches"
  end
  return "changed (" .. (differingFields(expected, observed, exact) or "other fields") .. ")"
end

local function readbackSummary(plan, current, old, new)
  local missing, changed, extra, fields, accounted = 0, 0, 0, {}, { [old] = true, [new] = true }
  for id, saved in pairs(plan.members) do
    if id ~= old then
      local target = resolvedMember(id, current, plan.approvedMoves)
      accounted[target] = true
      if not current[target] then
        missing = missing + 1
      elseif not sameSceneSettings(saved, current[target], target == id) then
        changed = changed + 1
        local diff = differingFields(saved, current[target], target == id) or "other fields"
        fields[diff] = true
      end
    end
  end
  for id in pairs(current) do
    if not accounted[id] then
      extra = extra + 1
    end
  end
  local changedFields = {}
  for field in pairs(fields) do
    changedFields[#changedFields + 1] = field
  end
  table.sort(changedFields)
  return ("original: %s, replacement: %s, other members missing: %d, changed: %d, unexpected: %d%s"):format(
    memberReadback(plan.saved, current[old], true),
    memberReadback(plan.saved, current[new], false),
    missing,
    changed,
    extra,
    #changedFields > 0 and " (" .. table.concat(changedFields, " / "):sub(1, 384) .. ")" or ""
  )
end

local function fadeReadback(saved)
  local member = saved and codec.storedObject(saved)
  local steps = member and sceneSteps(member)
  local step = steps and #steps == 1 and steps[1]
  if not codec.isObject(step) then
    return "single action unavailable"
  end
  local function integer(value, maximum)
    value = tonumber(value)
    return value and value >= 0 and value <= maximum and value == math.floor(value) and tostring(value) or "unknown"
  end
  local function flag(value)
    local representation = type(value) == "string" and value:lower() or tostring(value)
    return (representation == "true" or representation == "false") and representation or "unknown"
  end
  return ("level %s, levelRate %s ms, colorRate %s ms, colorEnabled %s, tracking %s, tracking XY valid %s, flash %s"):format(
    integer(step.level, 100),
    integer(step.levelRate, 2147483647),
    integer(step.colorRate, 2147483647),
    flag(step.colorEnabled),
    integer(member.track_color_tracking, 2147483647),
    tostring(not not validTrackingCoordinates(member)),
    flag(member.flash)
  )
end

local function traceScene(action, index, plan, current, replacement, detail)
  if traceEnabled() then
    pcall(function()
      log:trace(
        "Scene %d %s: %s%s",
        index,
        action,
        detail,
        current and ". " .. readbackSummary(plan, current, plan.original, replacement) or ""
      )
    end)
  end
end

function M.intactSceneStage(plans, destination, evidence)
  if evidence then
    if not M.complete(evidence) or next(evidence.groups) then
      return false
    end
    local planned = {}
    for _, plan in ipairs(plans) do
      planned[plan.id] = true
    end
    for _, references in pairs(evidence.scenes) do
      for id in pairs(references) do
        if not planned[tonumber(id)] then
          return false
        end
      end
    end
  end
  local replacement = tostring(destination)
  local nativeScenes = evidence and evidence.nativeScenes
  local agent = not nativeScenes and GetAgentId(AGENT)
  local hasAddition, compatible = false, true
  for index, plan in ipairs(plans) do
    local current, reason = currentScene(agent, plan, nativeScenes)
    if sameMembers(plan.members, current, {}, plan.approvedMoves, true) then
      traceScene("saved-stage check", index, plan, current, replacement, "original membership verified")
    elseif addedOnly(plan, current, replacement) then
      hasAddition = true
      local reusable = canReuseStagedSettings(plan.saved, current[replacement])
      compatible = compatible and reusable
      traceScene(
        "saved-stage check",
        index,
        plan,
        current,
        replacement,
        reusable and "staged member reusable" or "staged settings differ"
      )
    else
      traceScene("saved-stage check rejected", index, plan, current, replacement, reason or "saved membership differs")
      return false
    end
  end
  return true, hasAddition, compatible
end

local function readbackTime()
  local ok, now = pcall(C4.GetTickCount or C4.GetTime, C4)
  return ok and type(now) == "number" and now or nil
end

-- A scene move keeps its state in one run table:
--   plans, agent, source, destination, old and new (the ids as strings),
--   active, adopt, beforeRemoval and mayRemove (the caller's hooks),
--   tracing and order (each plan's position, for trace lines),
--   staged and added (plans staged, and plans whose replacement this run added),
--   removalStarted (once true, a failure keeps the staged replacements).
local function stopScene(plan, reason, observed)
  error({ scene = plan.name, reason = reason, fields = observed and differingFields(plan.saved, observed) }, 0)
end

local function traceReadback(run, plan, read)
  local elapsed = read.now and read.started and math.max(read.now - read.started, 0)
  local duration = read.now and read.readAt and math.max(read.now - read.readAt, 0)
  pcall(function()
    local order, current, delay = run.order[plan], read.current, read.delay
    local detail = current and readbackSummary(plan, current, run.old, run.new) or read.sceneStatus or "retired"
    log:trace(
      "Scene %d %s check %d (%s ms elapsed, %s ms read): %s%s",
      order,
      read.action,
      read.count,
      elapsed and tostring(elapsed) or "unknown",
      duration and tostring(duration) or "unknown",
      detail,
      delay and (", next read in " .. delay .. " ms") or ""
    )
    if not delay then
      local status = read.verified and "verified" or detail
      log:trace("Scene %d %s readback: %s after %d checks", order, read.action, status, read.count)
    end
    local replacement = current and current[run.new]
    if read.command == "EDIT_ELEMENT" and not read.verified and replacement and (read.count == 1 or not delay) then
      log:trace(
        "Scene %d edit fade readback: saved [%s], replacement [%s]",
        order,
        fadeReadback(plan.saved),
        fadeReadback(replacement)
      )
    end
  end)
end

local function sendScene(run, plan, command, args, expected)
  local receipt = deferred.new()
  local tracing = run.tracing
  local started = tracing and readbackTime()
  local action = command
  if tracing and command == "DELETE_MEMBER" then
    action = args.MEMBER_ID == run.source and "remove original member" or "discard staged replacement"
  end
  local function check(count)
    local running = run.active()
    local current, sceneStatus
    local readAt = tracing and readbackTime()
    if running then
      current, sceneStatus = currentScene(run.agent, plan)
    end
    local now = tracing and readbackTime()
    local verified = running and expected(current)
    local delay
    if running and not verified then
      if count < READBACK_CHECKS then
        delay = 125
      elseif
        command == "ADD_MEMBERS"
        and count < READBACK_CHECKS + ADD_SETTLE_CHECKS
        and sameMembers(plan.members, current, {}, plan.approvedMoves, true)
      then
        -- Director can accept an add before publishing the updated scene.
        -- Re-read only while the original and all siblings still match.
        delay = 1000
      end
    end
    if tracing then
      traceReadback(run, plan, {
        action = action,
        command = command,
        count = count,
        started = started,
        readAt = readAt,
        now = now,
        current = current,
        sceneStatus = sceneStatus,
        verified = verified,
        delay = delay,
      })
    end
    if delay then
      local scheduled, timer = pcall(C4.SetTimer, C4, delay, function()
        check(count + 1)
      end)
      if not scheduled or not timer then
        receipt:reject({ scene = plan.name, reason = "scene_readback_timer_unavailable" })
      end
    else
      receipt:resolve(current or nil)
    end
  end
  if run.active() then
    args.SCENE_ID = plan.id
    local sent, response = pcall(SendUIRequest, run.agent, command, args)
    if tracing then
      local reply = not sent and "error" or type(response) == "string" and (#response .. " bytes") or type(response)
      pcall(
        log.trace,
        log,
        "Scene %d %s request: %s (reply: %s)",
        run.order[plan],
        action,
        sent and "dispatched" or "failed",
        reply
      )
    end
  end
  check(1)
  return receipt
end

local function stageScene(run, plan, current)
  local new = run.new
  if not addedOnly(plan, current, new) then
    stopScene(plan, "scene_add_not_verified")
  end
  run.staged[#run.staged + 1] = plan
  if sameSceneSettings(plan.saved, current[new]) then
    if run.tracing then
      pcall(log.trace, log, "Scene %d staged settings verified", run.order[plan])
    end
    return
  end
  local actual, expected = singleElement(current[new]), plan.element
  local editable = false
  for argument, value in pairs(expected) do
    editable = editable or actual and actual[argument] ~= value
  end
  -- Director adds a light with the On preset. An edit without a preset clears it.
  editable = editable or actual ~= nil and actual.level_preset_id ~= expected.level_preset_id
  if not editable then
    traceScene(
      "staged settings rejected",
      run.order[plan],
      plan,
      current,
      new,
      actual and "non-editable settings differ" or "replacement action unreadable"
    )
    stopScene(plan, "scene_settings_differ", current[new])
  end
  local args = CopyTable(expected, true)
  args.MEMBER_ID, args.ELEMENT_ID = run.destination, 0
  local function matches(snapshot)
    return addedOnly(plan, snapshot, new) and sameSceneSettings(plan.saved, snapshot[new])
  end
  return sendScene(run, plan, "EDIT_ELEMENT", args, matches):next(function(snapshot)
    if not matches(snapshot) then
      stopScene(plan, "scene_edit_not_verified", snapshot and snapshot[new])
    end
  end)
end

-- Add the replacement to one scene beside the original, or adopt one already staged.
local function transferScene(run, index, plan)
  local old, new = run.old, run.new
  local current, reason
  if run.active() then
    current, reason = currentScene(run.agent, plan)
  end
  if sameMembers(plan.members, current, { [old] = new }, plan.approvedMoves, true) then
    traceScene("transfer preflight", index, plan, current, new, "replacement already verified")
    return
  end
  if
    run.adopt
    and addedOnly(plan, current, new)
    and (run.adopt == "own" or canReuseStagedSettings(plan.saved, current[new]))
  then
    if run.tracing then
      pcall(log.trace, log, "Scene %d reusing the staged replacement", run.order[plan])
    end
    return stageScene(run, plan, current)
  end
  if not sameMembers(plan.members, current, {}, plan.approvedMoves, true) then
    traceScene(
      "transfer preflight rejected",
      index,
      plan,
      current,
      new,
      reason or (current and "original membership differs" or "operation retired")
    )
    stopScene(plan, "scene_members_changed")
  end
  return sendScene(
    run,
    plan,
    "ADD_MEMBERS",
    { members = ("<MEMBER_ID>%d</MEMBER_ID>"):format(run.destination) },
    function(snapshot)
      return addedOnly(plan, snapshot, new)
    end
  ):next(function(snapshot)
    if addedOnly(plan, snapshot, new) then
      run.added[#run.added + 1] = plan
    end
    return stageScene(run, plan, snapshot)
  end)
end

local function removeOriginal(run, plan)
  local new = run.new
  local current, reason
  if run.active() then
    current, reason = currentScene(run.agent, plan)
  end
  if not addedOnly(plan, current, new) or not sameSceneSettings(plan.saved, current[new]) then
    traceScene(
      "pre-removal check rejected",
      run.order[plan],
      plan,
      current,
      new,
      reason or (current and "staged membership or settings differ" or "operation retired")
    )
    stopScene(plan, "scene_stage_changed", current and current[new])
  end
  local function matches(snapshot)
    return sameMembers(plan.members, snapshot, { [run.old] = new }, plan.approvedMoves, true)
  end
  if run.mayRemove and not run.mayRemove() then
    stopScene(plan, "replacement_feedback_lost")
  end
  run.removalStarted = true
  return sendScene(run, plan, "DELETE_MEMBER", { MEMBER_ID = run.source }, matches):next(function(snapshot)
    if not matches(snapshot) then
      stopScene(plan, "scene_removal_not_verified", snapshot and snapshot[new])
    end
  end)
end

-- Remove the originals only after every scene's replacement has been verified.
local function removeOriginals(run)
  local removal = deferred.new()
  removal:resolve()
  if #run.staged > 0 then
    removal = removal:next(run.beforeRemoval)
  end
  for _, plan in ipairs(run.staged) do
    removal = removal:next(function()
      return removeOriginal(run, plan)
    end)
  end
  return removal
end

local function discardAddition(run, plan)
  if not run.active() then
    return
  end
  local current, reason = currentScene(run.agent, plan)
  if addedOnly(plan, current, run.new) then
    return sendScene(run, plan, "DELETE_MEMBER", { MEMBER_ID = run.destination }, function(snapshot)
      return sameMembers(plan.members, snapshot, {}, plan.approvedMoves, true)
    end)
  end
  traceScene("cleanup skipped", run.order[plan], plan, current, run.new, reason or "staged addition no longer matches")
end

local function failMove(run, problem)
  local failure = { moved = false, reason = "scene_operation_failed" }
  if type(problem) == "table" and problem.reason then
    failure.scene, failure.reason, failure.fields = problem.scene, problem.reason, problem.fields
  end
  -- A delayed original removal could still land, so leave its replacement in the scene.
  if run.removalStarted then
    pcall(log.trace, log, "Scene migration stopped during original removal. Staged members retained.")
    return failure
  end
  local cleanup = deferred.new()
  cleanup:resolve()
  for _, plan in ipairs(run.added) do
    cleanup = cleanup:next(function()
      return discardAddition(run, plan)
    end)
  end
  return cleanup:next(function()
    if run.active() then
      local intact, added, compatible = M.intactSceneStage(run.plans, run.destination)
      failure.originalScenesVerified = intact and (not added or run.adopt == "own" or run.adopt and compatible)
      failure.stagedAddition = failure.originalScenesVerified and added
      pcall(
        log.trace,
        log,
        "Scene migration cleanup: original scenes %s",
        failure.originalScenesVerified and "verified" or "unverified"
      )
    end
    return failure
  end)
end

-- `adopt` continues an earlier move that stopped after adding the replacement to a scene. True takes
-- over an addition that has the original's settings or can only be Director's default. "own" takes over
-- any, for a caller that created the replacement: Director adds a member before its settings are written.
function M.moveDirectScenes(plans, source, destination, active, adopt, beforeRemoval, mayRemove)
  local agent = GetAgentId(AGENT)
  local chain = deferred.new()
  chain:resolve()
  if not agent or source == destination then
    return chain:next(function()
      return { moved = false, reason = "scene_agent_or_replacement_unavailable" }
    end)
  end
  local run = {
    plans = plans,
    agent = agent,
    source = source,
    destination = destination,
    old = tostring(source),
    new = tostring(destination),
    active = active,
    adopt = adopt,
    beforeRemoval = beforeRemoval,
    mayRemove = mayRemove,
    tracing = traceEnabled(),
    order = {},
    staged = {},
    added = {},
    removalStarted = false,
  }
  if run.tracing then
    for index, plan in ipairs(plans) do
      run.order[plan] = index
    end
    pcall(log.trace, log, "Scene migration started: %d scenes", #plans)
  end
  for index, plan in ipairs(plans) do
    chain = chain:next(function()
      return transferScene(run, index, plan)
    end)
  end
  return chain
    :next(function()
      return removeOriginals(run)
    end)
    :next(function()
      if run.tracing then
        pcall(log.trace, log, "Scene migration verified")
      end
      return { moved = true }
    end, function(problem)
      return failMove(run, problem)
    end)
end

function M.compare(before, after, original, replacement, originalProtocol, replacementProtocol, approvedMoves)
  local function reject(check, message)
    pcall(log.trace, log, "Lighting comparison: %s", check)
    return false, message
  end
  if not M.complete(before) then
    return reject(
      "saved references incomplete",
      "The saved migration cannot verify the full lighting settings. Restore the project backup before trying again."
    )
  end
  if not M.complete(after) then
    return reject("current references incomplete", "Read the current lighting references again.")
  end
  before, after = M.checkpoint(before), M.checkpoint(after)
  local moves = {}
  if original and replacement then
    moves[tostring(original)] = tostring(replacement)
  end
  if originalProtocol then
    moves[tostring(originalProtocol)] = tostring(replacementProtocol)
  end
  local destinations = {}
  for _, target in pairs(moves) do
    destinations[target] = true
  end
  for _, kind in ipairs({ "scenes", "groups" }) do
    local changed = after[kind]
    local affected = {}
    for old, new in pairs(moves) do
      local expected, found = before[kind][old] or {}, changed[new] or {}
      if next(changed[old] or {}) then
        return reject(kind .. " still reference original", "A lighting reference still uses the original driver.")
      end
      for id, reference in pairs(expected) do
        local moved = found[id]
        if not sameReference(kind, reference, moved) then
          return reject(
            kind .. (moved and " replacement settings differ" or " replacement reference missing"),
            "Check the saved settings of " .. reference.name .. "."
          )
        end
        affected[id] = reference.name
      end
      for id in pairs(found) do
        if not expected[id] then
          return reject(
            kind .. " contains unreviewed replacement reference",
            "The replacement has an unreviewed lighting reference."
          )
        end
      end
    end
    -- Group-owned scenes remain on the same group proxy throughout cutover.
    for member, references in pairs(before[kind]) do
      if not moves[member] and not destinations[member] then
        local current = changed[member] or {}
        for id, reference in pairs(references) do
          if not sameReference(kind, reference, current[id], true) then
            return reject(
              kind .. " group-owned reference missing or changed",
              "Check the lighting references on " .. reference.name .. "."
            )
          end
          affected[id] = reference.name
        end
        for id in pairs(current) do
          if not references[id] then
            return reject(kind .. " gained a group-owned reference", "A related lighting reference changed.")
          end
        end
      end
    end
    for member in pairs(changed) do
      if not moves[member] and not destinations[member] and not before[kind][member] then
        return reject(
          kind .. " contains an unreviewed related reference",
          "The replacement has an unreviewed related lighting reference."
        )
      end
    end
    for id, name in pairs(affected) do
      local same, difference = sameMembers(
        before.members[kind][id],
        after.members[kind][id],
        moves,
        approvedMoves,
        kind == "scenes",
        traceEnabled()
      )
      if not same then
        return reject(
          kind .. " complete membership differs: " .. difference,
          "Check the other members and saved settings of " .. name .. "."
        )
      end
    end
  end
  pcall(log.trace, log, "Lighting comparison: current references verified")
  return true
end

return M
