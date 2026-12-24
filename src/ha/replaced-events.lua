-- A light's proxy has its own Button Events. Earlier versions of HA Light declared a second, named
-- event for each gesture, and for other events of the same device. One that still has a script stays in Composer, named for the event that
-- takes over, until the installer has moved the script. It no longer fires.
local events = require("lib.events")
local gestureContract = require("ha.gesture-contract")
local programming = require("extend.programming")
local Replaced = {}
Replaced.__index = Replaced

function Replaced.new()
  return setmetatable({ rows = {} }, Replaced)
end

-- `saved` holds the event IDs of the first HA Light, which kept its own table.
function Replaced:check(control, definitions, releases, saved)
  if self.control == control then
    return
  end
  self.control, self.rows = control, {}
  self.namespace = "HA Gesture " .. control
  local previous = events:getEvents()[self.namespace] or {}
  for event, definition in pairs(definitions) do
    local id = previous[event] and previous[event].eventId or saved[control .. "/" .. event]
    local native = gestureContract.lightReplacement(definition, releases)
    if id and native then
      self.rows[#self.rows + 1] = { key = event, id = id, name = definition.name, native = native }
    end
  end
  table.sort(self.rows, function(a, b)
    return a.name < b.name
  end)
  self:remaining()
end

-- The events whose scripts have to move, after removing those that are done.
function Replaced:remaining()
  if #self.rows == 0 then
    return self.rows
  end
  local device, left = tonumber(C4:GetDeviceID()), {}
  local scripts = programming.read({ [device] = true })
  for _, row in ipairs(self.rows) do
    if scripts and not scripts[device .. ":" .. row.id] then
      events:deleteEvent(self.namespace, row.key)
      C4:DeleteEvent(row.id)
    else
      left[#left + 1] = row
      if not row.shown then
        C4:AddEvent(
          row.id,
          row.name .. " (move to " .. row.native .. ")",
          "No longer runs. Use " .. row.native .. " instead"
        )
        row.shown = true
      end
    end
  end
  self.rows = left
  return left
end

return Replaced
