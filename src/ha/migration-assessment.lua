-- Read-only Director assessment. Keep private script bodies and settings inside Director.
local codec = require("ha.codec")
local contract = require("ha.contract")
local ids = require("ha.identities")
require("lib.utils")
local prototypeSelection = require("ha.prototype-selection")
local legacyProfile = require("ha.legacy-driver-profile")
local lighting = require("ha.migration-lighting")
local states = require("ha.migration-states")
local deviceData = require("ha.device-data")
local M = {}
local roles = {
  [999] = { class = "HA_DEVICE", name = "Home Assistant connection", provider = false, new = ids.coordinatorBinding },
  [1] = { class = "RELAY", name = "Relay", provider = true, new = ids.relay },
  [200] = { class = "BUTTON_LINK", name = "On button", provider = true, new = ids.links.top },
  [201] = { class = "BUTTON_LINK", name = "Off button", provider = true, new = ids.links.bottom },
  [202] = { class = "BUTTON_LINK", name = "Toggle button", provider = true, new = ids.links.toggle },
}
local function sourceRoles(report)
  local profile = legacyProfile.forSource(report)
  if profile then
    return profile.bindings
  end
  if report.family == "switch" then
    return roles
  end
  local supported = {
    [999] = roles[999],
    [200] = roles[200],
    [201] = roles[201],
    [202] = roles[202],
    [5001] = { class = "LIGHT_V2", provider = true },
  }
  if report.version == "1" then
    for _, id in ipairs({ 203, 204, 205 }) do
      supported[id] = { class = "BUTTON_LINK", provider = false }
    end
  end
  return supported
end
local function numeric(value)
  local n = tonumber(value)
  return contract.integer(n) and n or nil
end

function M.deviceLabel(name, room)
  return name .. (type(room) == "string" and room:match("%S") and (" in " .. room) or " in an unknown room")
end

function M.deviceLocation(id, fallbackName, fallbackRoom)
  local rows = C4:GetDevices({ DeviceIds = tostring(id) }) or {}
  local device = rows[id] or rows[tostring(id)]
  -- A room, such as the one a player's room output selects in, is its own place.
  local rooms = not device and C4:GetDevicesByC4iName("roomdevice.c4i") or {}
  if rooms[id] or rooms[tostring(id)] then
    return C4:GetDeviceDisplayName(id) or fallbackName or "Unknown room"
  end
  local name = device and device.deviceName or fallbackName or "Unknown device"
  local room = device and device.roomName or fallbackRoom
  return M.deviceLabel(name, room), device
end

local lightEvents = { [5100] = "Turned On", [5101] = "Turned Off" }
-- The roles of the devices a migration moves, as members of one driver.
local DRIVER, PROXY = "driver", "proxy"

-- How many proxies a family's suite driver has: the Alarm Panel two, every
-- other one (a driver with no separate proxy reports itself as its proxy).
function M.proxyCount(family)
  local package = ids.packages[family]
  local count = 0
  for _ in pairs(package and package.proxies or {}) do
    count = count + 1
  end
  return math.max(count, 1)
end

-- How an action on one of a driver's proxies counts in a script fingerprint:
-- as its proxy, or by proxy type when the suite family has several, so an
-- action moves only to the replacement's proxy of the same type.
local function proxyRole(family, file)
  return M.proxyCount(family) > 1 and PROXY .. ":" .. tostring(file) or PROXY
end

-- The names a legacy Event or Select published for its events, by event ID:
-- event n carries the name in variable `prefix .. n`. nil when unreadable.
function M.legacyEventNames(id, prefix)
  local got, variables = pcall(C4.GetDeviceVariables, C4, id)
  if not got or type(variables) ~= "table" then
    return nil
  end
  local names = {}
  for _, item in pairs(variables) do
    local event = type(item) == "table"
      and type(item.name) == "string"
      and numeric(item.name:match("^" .. prefix .. "(%d+)$"))
    if event then
      names[event] = contract.eventName(item.value)
      if not names[event] then
        return nil
      end
    end
  end
  return names
end

local function eventName(device, reference, original)
  if device and device.driverFileName == "light_v2.c4i" and lightEvents[reference.event] then
    return lightEvents[reference.event]
  end
  local profile = legacyProfile.forSource(original)
  if profile and profile.eventVariable and reference.device == original.id then
    -- The original clears its names once its gateway is released, so later
    -- checks use the ones saved when the migration was assessed.
    local live = M.legacyEventNames(original.id, profile.eventVariable)
    local name = live and live[reference.event]
    if not name and type(original.eventNames) == "table" then
      name = original.eventNames[tostring(reference.event)]
    end
    return name
  end
  local got, xml = pcall(C4.GetDeviceData, C4, reference.device, "events")
  if not got or type(xml) ~= "string" or #xml > 65536 then
    return
  end
  local parsed, tree = pcall(ParseXml, "<root>" .. xml .. "</root>")
  local root = parsed and Select(tree, "root")
  local events = Select(root, "events", "event") or Select(root, "event")
  if type(events) ~= "table" then
    return
  end
  for _, event in pairs(events.id and { events } or events) do
    if type(event) == "table" and tonumber(event.id) == reference.event then
      return contract.eventName(event.name)
    end
  end
end

-- The replacement Event or Select's event IDs by name, as it reports them, or
-- nil when it cannot answer.
function M.replacementEvents(id)
  local got, body = pcall(SendUIRequest, id, "HA_PROGRAMMING_EVENTS", {})
  local payload = got
    and type(body) == "string"
    and #body <= 65536
    and body:match("^<events>([A-Za-z0-9+/]+=*)</events>$")
  local events = payload and codec.storedObject(C4:Base64Decode(payload))
  if type(events) ~= "table" then
    return nil
  end
  for name, event in pairs(events) do
    if not contract.eventName(name) or not numeric(event) then
      return nil
    end
  end
  return events
end

-- Where a saved program is, and for the original's own events where it
-- belongs on the replacement (target, see legacyProfile.replacementEvent) and
-- the name of that event when it is known (moveTo).
function M.programReference(reference, original)
  local location, device = M.deviceLocation(reference.device, original and original.name, original and original.room)
  local available, timer = pcall(GetAgentId, "control4_agent_timer.c4i")
  if available and reference.device == timer then
    location = "Timer Agent"
  end
  local name = eventName(device, reference, original)
  local target = original and legacyProfile.replacementEvent(original, reference, name)
  local moveTo = target and (target.name or target.onProxy and name) or nil
  return {
    location = location,
    event = name,
    eventId = reference.event,
    target = target,
    moveTo = moveTo,
  }
end

-- Whether a Home Assistant entity belongs to a suite family, for a legacy
-- driver whose profile serves more than one (a legacy Blind on a garage door).
-- The Coordinator sets it from its Home Assistant device lists when it loads.
-- Until those lists are verified it finds nothing, so such a driver keeps its
-- own family (a Blind) until then.
local belongsTo

function M.setFamilyCheck(check)
  belongsTo = check
end

function M.source(id, row)
  local package = row and ids.legacyPrototypes[row.driverFileName]
  if row and not package and legacyProfile.contains(row.driverFileName) then
    local installedVersion = tostring(deviceData.get(id, "version"))
    local profile = legacyProfile.identify(
      row.driverFileName,
      deviceData.get(id, "model"),
      deviceData.get(id, "manufacturer"),
      installedVersion
    )
    if profile then
      local proxyId, proxy = next(row.proxies or {})
      local name = proxy and not next(row.proxies, proxyId) and proxy.deviceName or row.deviceName
      return {
        id = id,
        file = row.driverFileName,
        model = profile.model,
        family = profile.family,
        origin = states.origin.legacy,
        version = installedVersion,
        room = row.roomName,
        room_id = numeric(row.roomId),
        name = name,
      }
    end
  end
  if not package or deviceData.get(id, "model") ~= package.model or deviceData.get(id, "manufacturer") ~= "BP" then
    return nil
  end
  local version = tostring(deviceData.get(id, "version"))
  local origin = version == package.version and states.origin.prototype or version == "106" and states.origin.bp or nil
  if not origin then
    return nil
  end
  return {
    id = id,
    file = row.driverFileName,
    model = package.model,
    family = package.family,
    origin = origin,
    version = version,
    room = row.roomName,
    room_id = numeric(row.roomId),
    name = row.deviceName,
  }
end

function M.sources(family, includeAdditional)
  local names = family == "switch" and "HA.Switch.c4z" or "HA.Switch.c4z,HA.Light.c4z"
  if includeAdditional then
    names = names .. "," .. legacyProfile.files()
  end
  local found = C4:GetDevices({ C4iNames = names })
  assert(type(found) == "table")
  local list = {}
  for key, row in pairs(found) do
    local id = numeric(key)
    if id and type(row) == "table" and not next(row.protocol or {}) then
      local candidate = M.source(id, row)
      if candidate and (not family or candidate.family == family) then
        list[#list + 1] = candidate
      end
    end
  end
  table.sort(list, function(a, b)
    return a.id < b.id
  end)
  return list
end

local function lookup(id)
  local items = C4:GetDevices({ DeviceIds = tostring(id) })
  return type(items) == "table" and (items[id] or items[tostring(id)]) or nil
end

local function endpoints(sourceId, bindingId, row, list)
  local function add(peer, direction)
    if #list >= 256 then
      return false
    end
    if type(peer) ~= "table" or not numeric(peer.deviceid) or not numeric(peer.bindingid) then
      return false
    end
    -- The class the connection is bound with, when Director names one: the
    -- value in its boundclasses, as ha.contract and ha.media-apps-setup read it.
    local _, class = next(type(peer.boundclasses) == "table" and peer.boundclasses or {})
    list[#list + 1] = {
      owner = sourceId,
      binding = bindingId,
      device = tonumber(peer.deviceid),
      port = tonumber(peer.bindingid),
      direction = direction,
      class = type(class) == "string" and class or nil,
    }
    return true
  end
  local count = #list
  for _, peer in pairs(row.boundconsumers or {}) do
    if not add(peer, "output") then
      return false
    end
  end
  local peer = Select(row, "boundprovider", "bound")
  if peer and not add(peer, "input") then
    return false
  end
  return not row.isbound or #list ~= count
end

local function bindings(report, owner)
  local items = GetDeviceBindings(owner)
  local known, seen = true, {}
  local expected = owner == report.id and sourceRoles(report) or {}
  for bindingId, row in pairs(items) do
    local id = numeric(bindingId)
    local role = expected[id]
    if not id or type(row) ~= "table" then
      return false
    end
    if role then
      local matches = false
      for _, class in pairs(row.bindingclasses or {}) do
        if class.class == role.class then
          matches = true
        end
      end
      if row.provider ~= role.provider or not matches then
        known = false
      else
        seen[id] = true
      end
    elseif owner == report.id then
      known = false
    end
    if not endpoints(owner, id, row, report.edges) then
      known = false
    end
  end
  if owner == report.id then
    -- A dynamic connection exists only once the original has added it.
    for id, role in pairs(expected) do
      if not seen[id] and not role.dynamic then
        known = false
      end
    end
  end
  return known
end

local powerCommands = { ["Turn On"] = true, ["Turn Off"] = true, TurnOn = true, TurnOff = true }

-- Family commands whose replacement takes the same name and arguments.
local argumentCommands = { select = { ["Set Option"] = true }, lock = { ["Set Lock State"] = true } }

-- The commands each member carries over with their arguments: the family's
-- own on the driver and, when the replacement has each of the original's
-- proxy types (as the Alarm Panel has its panel and partition), the commands
-- the replacement carries out on each. proxies maps each proxy ID to its file.
local function argumentsFor(id, family, proxies)
  local result = { [id] = argumentCommands[family] }
  local package = ids.packages[family]
  if M.proxyCount(family) > 1 then
    for proxy, file in pairs(proxies) do
      result[proxy] = { sameProxy = file, commands = package.proxyCommands and package.proxyCommands[file] or {} }
    end
  end
  return result
end

-- The command's fixed arguments as one string, or nil when any argument is
-- not a plain value, such as a variable. With only, just the arguments it
-- names count.
local function fixedArguments(params, only)
  local list = Select(params, "param")
  if type(list) ~= "table" then
    return nil
  end
  local parts = {}
  for _, param in ipairs(list.name and { list } or list) do
    if type(param) ~= "table" or type(param.name) ~= "string" then
      return nil
    end
    if not only or only[param.name] then
      local value = param.value
      local fixed = type(value) == "table" and value.static
      if type(fixed) ~= "string" then
        return nil
      end
      for key in pairs(value) do
        if key ~= "static" and key ~= "_attr" then
          return nil
        end
      end
      parts[#parts + 1] = param.name .. "=" .. fixed
    end
  end
  table.sort(parts)
  return codec.encode(parts)
end

-- Only single, unconditional actions have a verified mapping: power commands
-- with empty arguments, and the family's commands that carry their arguments
-- over unchanged, named with them. On a proxy the replacement has of the same
-- type (withArguments.sameProxy), only the commands the replacement carries
-- out count, by the settings that identify them.
local function mappedCommand(node, depth, nativePower, withArguments)
  local xml = type(node.cmdcond) == "table" and node.cmdcond.xml
  if depth ~= 1 or node.enabled == false or type(xml) ~= "string" or #xml > 2048 then
    return
  end
  local ok, parsed = pcall(ParseXml, xml)
  local command = ok and Select(parsed, "devicecommand")
  if type(command) ~= "table" or type(command.command) ~= "string" then
    return
  end
  if withArguments and withArguments.sameProxy then
    local settings = withArguments.commands[command.command]
    local empty = command.params == nil or type(command.params) == "table" and not next(command.params)
    local arguments = settings and (empty and codec.encode({}) or fixedArguments(command.params, settings))
    return arguments and withArguments.sameProxy .. " " .. command.command .. " " .. arguments or nil
  end
  if command.params == nil or type(command.params) == "table" and not next(command.params) then
    return powerCommands[command.command] and command.command or nativePower and nativePower[command.command]
  end
  local arguments = withArguments and withArguments[command.command] and fixedArguments(command.params)
  return arguments and command.command .. " " .. arguments or nil
end

-- A fingerprint of an event's whole script that survives copying it to another
-- driver in Composer. Item IDs, creators and display text are left out, and an
-- action on one of `members` counts by its role, the driver or its proxy, so
-- the same action on the replacement's driver or proxy matches.
local function scriptFingerprint(code, members)
  local remaining = 25000
  local function text(value)
    value = tostring(value == nil and "" or value)
    return #value .. ":" .. value
  end
  local function normal(node)
    remaining = remaining - 1
    if remaining < 0 or type(node) ~= "table" then
      error("unsupported program structure")
    end
    local target = numeric(node.device)
    local slots = {}
    for slot in pairs(node.subitems or {}) do
      slots[#slots + 1] = slot
    end
    table.sort(slots, function(a, b)
      return tonumber(a) < tonumber(b)
    end)
    local parts = {
      text(node.type),
      text(target and members[target] or node.device),
      text(type(node.cmdcond) == "table" and node.cmdcond.xml),
      text(node.enabled ~= false),
    }
    for _, slot in ipairs(slots) do
      parts[#parts + 1] = normal(node.subitems[slot])
    end
    return "(" .. table.concat(parts, "|") .. ")"
  end
  return C4:Hash("SHA256", normal(code))
end

-- The published GetAllCodeItems schema separates structural targets from private cmdcond XML.
local function timerScript(code, agent)
  if not agent or code.enabled == false or (type(code.cmdcond) == "table" and (code.cmdcond.xml or "") ~= "") then
    return
  end
  local actions = code.subitems or {}
  local first = next(actions)
  if first ~= 1 or next(actions, first) then
    return
  end
  local action = actions[1]
  local xml = type(action.cmdcond) == "table" and action.cmdcond.xml
  if
    numeric(action.device) ~= agent
    or action.enabled == false
    or next(action.subitems or {})
    or type(xml) ~= "string"
    or #xml > 2048
  then
    return
  end
  local ok, parsed = pcall(ParseXml, xml)
  local command = ok and Select(parsed, "devicecommand")
  local parameter = type(command) == "table" and Select(command, "params", "param")
  local value = type(parameter) == "table" and parameter.value
  if
    type(value) == "table"
    and parameter.name == "id"
    and Select(value, "_attr", "type") == "INTEGER"
    and numeric(value.static)
    and (command.command == "StartTimer" or command.command == "StopTimer")
  then
    return C4:Hash("SHA256", codec.encode({ agent = agent, action = command, kind = action.type }))
  end
end

local function programming(members, programs, nativePower, ignoreEmpty, lightProxy, withArguments)
  local summary = { readable = false, attached = {}, incoming = {}, opaque = false }
  if type(programs) ~= "table" or type(programs.event_mgr) ~= "table" then
    return summary
  end
  local remaining = 25000
  local function visit(node, depth, location, active, position)
    remaining = remaining - 1
    if remaining < 0 or depth > 64 or type(node) ~= "table" then
      error("unsupported program structure")
    end
    local target = numeric(node.device)
    if target and members[target] then
      location.actionCount = location.actionCount + 1
      local command = active
        and mappedCommand(node, depth, nativePower and nativePower[target], withArguments and withArguments[target])
      if command then
        location.commands[command] = (location.commands[command] or 0) + 1
        if ignoreEmpty and type(position) == "number" and position >= 1 and position == math.floor(position) then
          location.positions[tostring(position)] = command
        end
      end
    end
    if type(node.cmdcond) == "table" and node.cmdcond.xml ~= nil and node.cmdcond.xml ~= "" then
      summary.opaque = true
    end
    if node.subitems ~= nil and type(node.subitems) ~= "table" then
      error("unsupported branch structure")
    end
    for slot, child in pairs(node.subitems or {}) do
      visit(child, depth + 1, location, active, slot)
    end
  end
  for _, event in pairs(programs.event_mgr) do
    local id, trigger = numeric(event.deviceid), tonumber(event.eventid)
    if not id or not trigger or trigger < 0 or trigger ~= math.floor(trigger) then
      return summary
    end
    local location = { device = id, event = trigger, actionCount = 0, commands = {} }
    if ignoreEmpty then
      location.positions = codec.object({})
    end
    visit(event.codeitem, 0, location, event.codeitem.enabled ~= false)
    local triggerCode = type(event.codeitem.cmdcond) == "table" and event.codeitem.cmdcond.xml
    local owned = members[id]
      and (not ignoreEmpty or triggerCode and triggerCode ~= "" or next(event.codeitem.subitems or {}))
    if owned then
      location.script = scriptFingerprint(event.codeitem, members)
    end
    if owned and id == lightProxy and lightEvents[trigger] then
      location.timerScript = timerScript(event.codeitem, GetAgentId("control4_agent_timer.c4i"))
    end
    local locations = owned and summary.attached or location.actionCount > 0 and summary.incoming
    if locations then
      if #locations >= 128 then
        summary.truncated = true
      else
        locations[#locations + 1] = location
      end
    end
  end
  local function order(a, b)
    return a.device == b.device and a.event < b.event or a.device < b.device
  end
  table.sort(summary.attached, order)
  table.sort(summary.incoming, order)
  summary.readable = true
  return summary
end

function M.programmingSnapshot()
  local ok, programs = pcall(C4.GetAllCodeItems, C4)
  return ok and programs or false
end

local function readProgramming(members, snapshot, nativePower, ignoreEmpty, lightProxy, withArguments)
  if snapshot == nil then
    snapshot = M.programmingSnapshot()
  end
  local safe, programs = pcall(programming, members, snapshot, nativePower, ignoreEmpty, lightProxy, withArguments)
  return safe and programs or { readable = false, attached = {}, incoming = {} }
end

function M.deviceProgramming(id, family)
  local row = lookup(id)
  if not row or next(row.protocol or {}) then
    return { readable = false, attached = {}, incoming = {} }
  end
  local members, nativePower = { [id] = DRIVER }, {}
  if family == "switch" then
    nativePower[id] = { Toggle = "Toggle" }
  end
  for key, entry in pairs(row.proxies or {}) do
    local proxy = numeric(key)
    if not proxy then
      return { readable = false, attached = {}, incoming = {} }
    end
    members[proxy] = proxyRole(family, type(entry) == "table" and entry.driverFileName)
    if family == "light" then
      nativePower[proxy] = { ON = "TurnOn", OFF = "TurnOff" }
    elseif family == "switch" then
      nativePower[proxy] = { Select = "Toggle" }
    elseif family == "lock" then
      -- The legacy Lock's Set Lock State steps become the lock proxy's own
      -- Lock, Unlock and Toggle.
      nativePower[proxy] = {
        LOCK = 'Set Lock State ["State=Lock"]',
        UNLOCK = 'Set Lock State ["State=Unlock"]',
        TOGGLE = 'Set Lock State ["State=Toggle"]',
      }
    end
  end
  local first, proxy = next(row.proxies or {})
  local lightProxy = family == "light"
      and first
      and type(proxy) == "table"
      and proxy.driverFileName == "light_v2.c4i"
      and not next(row.proxies, first)
      and numeric(first)
    or nil
  local files = {}
  for key, entry in pairs(row.proxies or {}) do
    files[numeric(key)] = type(entry) == "table" and entry.driverFileName or nil
  end
  local withArguments = argumentsFor(id, family, files)
  return readProgramming(members, nil, family and nativePower, family ~= nil, lightProxy, withArguments)
end

function M.assess(requested, options)
  local id = numeric(requested)
  if not id then
    return nil
  end
  local row = lookup(id)
  if row and type(row.protocol) == "table" and next(row.protocol) then
    local first = next(row.protocol)
    if next(row.protocol, first) then
      return nil
    end
    id = numeric(first)
    row = id and lookup(id)
  end
  local report = M.source(id, row)
  if not report then
    return nil
  end
  local members = { [id] = DRIVER }
  report.proxies, report.edges = {}, {}
  for key, proxy in pairs(row.proxies or {}) do
    local proxyId = numeric(key)
    if not proxyId then
      return nil
    end
    members[proxyId] = proxyRole(report.family, proxy.driverFileName)
    report.proxies[#report.proxies + 1] = { id = proxyId, file = proxy.driverFileName, name = proxy.deviceName }
  end
  table.sort(report.proxies, function(a, b)
    return a.id < b.id
  end)
  report.interfaces = true
  for member in pairs(members) do
    local ok, valid = pcall(bindings, report, member)
    if not ok or not valid then
      report.interfaces = false
    end
  end
  report.bindingsVerified = report.interfaces
  local profile = legacyProfile.forSource(report)
  if profile then
    if #report.proxies ~= #profile.proxies then
      report.interfaces = false
    else
      for index, file in ipairs(profile.proxies) do
        if report.proxies[index].file ~= file then
          report.interfaces = false
        end
      end
    end
  elseif report.family == "switch" and #report.proxies > 0 then
    report.interfaces = false
  elseif report.family == "light" and (#report.proxies ~= 1 or report.proxies[1].file ~= "light_v2.c4i") then
    report.interfaces = false
  end
  table.sort(report.edges, function(a, b)
    if a.owner ~= b.owner then
      return a.owner < b.owner
    end
    if a.binding ~= b.binding then
      return a.binding < b.binding
    end
    if a.device ~= b.device then
      return a.device < b.device
    end
    return a.port < b.port
  end)
  local ok, props = pcall(GetDeviceProperties, id)
  if profile then
    report.entity, report.selection_disagrees, report.selectedName = legacyProfile.selection(ok and props, profile)
    report.claims = legacyProfile.claims(ok and props)
    for family, variant in pairs(profile.variants or {}) do
      if report.entity and belongsTo and belongsTo(report.entity, family) then
        report.family, profile = family, variant
      end
    end
    local eventNames = profile.eventVariable and M.legacyEventNames(id, profile.eventVariable) or nil
    if eventNames then
      -- Saved with the migration, which stores the source as JSON.
      local saved = {}
      for event, name in pairs(eventNames) do
        saved[tostring(event)] = name
      end
      report.eventNames = codec.object(saved)
    end
    report.settings, report.settingsMapped, report.settingsOriginal, report.settingsIssue =
      legacyProfile.familySettings(ok and props, profile, report.entity, eventNames)
    if not (options and options.skipPrograms) then
      local proxy = #report.proxies == 1 and report.proxies[1].id
      local proxyFiles = {}
      for _, entry in ipairs(report.proxies) do
        proxyFiles[entry.id] = entry.file
      end
      local nativePower = proxy and profile.nativePower and { [proxy] = profile.nativePower }
      report.programs = readProgramming(
        members,
        options and options.programming,
        nativePower,
        true,
        profile.scenes and proxy and report.proxies[1].file == "light_v2.c4i" and proxy or nil,
        argumentsFor(id, profile.family, proxyFiles)
      )
      if not (options and options.skipLighting) then
        report.lighting = lighting.checkpoint(
          options and options.lighting or lighting.read(members, options and options.lightingSnapshot)
        )
      end
    end
    return report
  end
  local got, vars = pcall(C4.GetDeviceVariables, C4, id)
  local entity, variable, count = ok and type(props) == "table" and props["Entity ID"], nil, 0
  for key, item in pairs(got and type(vars) == "table" and vars or {}) do
    if item.name == "ENTITY_ID" then
      count = count + 1
      variable, report.variable_id = item.value, numeric(item.id or key)
    end
  end
  report.empty = entity == "" and count == 1 and variable == ""
  if count == 1 and entity == variable and contract.entity(entity) then
    report.entity = entity
  elseif count == 1 and contract.entity(entity) and contract.entity(variable) then
    report.selection_disagrees = true
  elseif (entity == nil or entity == false) and count == 1 and contract.entity(variable) then
    report.candidate_entity = variable
  elseif count == 0 and contract.entity(entity) then
    report.candidate_entity = entity
  end
  report.mode = ok and type(props) == "table" and prototypeSelection.mode(props["Operation Mode"]) or nil
  if report.family == "switch" and prototypeSelection.switchButtonBehavior(report.mode) and type(props) == "table" then
    local name = props["Selected Device"]
    if
      type(name) == "string"
      and #name <= 160
      and name:match("%S")
      and not name:find("%c")
      and name ~= "Not selected"
    then
      report.selectedName = name
    end
    report.ledBehavior = prototypeSelection.ledBehavior(props["LED Behavior"])
  end
  if not (options and options.skipPrograms) then
    report.programs = readProgramming(members, options and options.programming)
  end
  return report
end

function M.switchSelectionIssue(source)
  if source.selection_disagrees then
    return "Re-enter the correct Entity ID in the original switch’s Properties in Composer, then refresh the list."
  end
end

-- The suite role of one of the original's connections. `owner` is the device
-- it is on, when that is one of the original's proxies.
function M.destination(sourceBinding, source, owner)
  local profile = legacyProfile.forSource(source)
  if profile and owner and owner ~= source.id then
    for _, proxy in ipairs(source.proxies or {}) do
      if proxy.id == owner then
        local proxyRoles = profile.proxyBindings and profile.proxyBindings[proxy.file]
        return proxyRoles and proxyRoles[sourceBinding]
      end
    end
    return nil
  elseif profile then
    return profile.bindings[sourceBinding]
  end
  return roles[sourceBinding]
end

-- Return the exact connected item, including a proxy's underlying driver.
function M.connectionPeer(id)
  local label, row = M.deviceLocation(id)
  if not row then
    return label
  end
  local protocol = row.protocol or {}
  local child = next(protocol)
  if child then
    if next(protocol, child) then
      return label
    end
    id = numeric(child)
    row = id and lookup(id) or nil
  end
  if row and type(row.driverFileName) == "string" then
    if legacyProfile.contains(row.driverFileName) then
      return label, false, "legacy"
    end
    if not ids.legacyPrototypes[row.driverFileName] then
      return label, true
    end
    if M.source(id, row) then
      return label, false, "legacy"
    end
    local light = ids.packages.light
    return label,
      row.driverFileName == light.file and deviceData.get(id, "model") == light.model and tostring(
        deviceData.get(id, "version")
      ):match("^%d%d%d%d%d%d%d%d%d%d$") ~= nil
  end
  return label
end

function M.legacyCoordinator(source)
  if not source or not source.interfaces then
    return nil
  end
  local provider = numeric(C4:GetBoundProviderDevice(source.id, ids.lightCoordinatorBinding))
  if provider then
    for _, edge in ipairs(source.edges) do
      if
        edge.owner == source.id
        and edge.binding == ids.lightCoordinatorBinding
        and edge.direction == "input"
        and edge.device == provider
        and edge.port == ids.coordinatorBinding
      then
        return provider
      end
    end
  end
end

function M.switchMigrationModeIssue(source)
  if source.mode == "direct" or (source.version == "106" and source.mode == nil) then
    return nil
  end
  if source.mode == "bridge" or source.mode == "buttons" then
    return "This switch uses button events. Open Quick Setup on Home Assistant Connection and go to Migrate older drivers."
  end
  return "Check Operation Mode in the original switch’s Properties in Composer, then refresh or reopen this review."
end

return M
