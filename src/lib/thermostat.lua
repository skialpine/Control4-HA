--- The thermostat library: one thermostatV2 thermostat over a driver's adapter. lib.thermostat.types is the
--- contract.
---
--- Each part owns its state and its timers: Display (the display scale), Ledger (reports against commands),
--- Sensors (the outputs and the remote sensor) and ThermostatProxy (what the proxy was told). Thermostat
--- routes each event to its part, then runs the one follow-up: send the commands, record them in the
--- Ledger, tell the proxy what changed.
---
--- A connection's states, and what moves it:
---   made      --start-->                        offline (CONNECTION false, the display scale, the device asked)
---   offline   --a report, after declare-->      online (everything told, then CONNECTION true)
---   online    --lost(), reset-->                offline (the windows end)
---   offline   --declare-->                      offline, with the facts stored for the next report
--- Commands reach the adapter only while online, except an action on the driver's own Extras sections. A report
--- before start, or one made inside send or refresh, waits and is taken in order once the library is free.

require("drivers-common-public.global.timer")

local log = require("lib.logging")
local Types = require("lib.thermostat.types")
local Caps = require("lib.thermostat.caps")
local Scale = require("lib.thermostat.scale")
local Holds = require("lib.thermostat.holds")
local Display = require("lib.thermostat.display")
local Ledger = require("lib.thermostat.ledger")
local Sensors = require("lib.thermostat.sensors")
local Extras = require("lib.thermostat.extras")
local Presets = require("lib.thermostat.presets")
local Events = require("lib.thermostat.events")
local Entries = require("lib.thermostat.entries")
local ThermostatProxy = require("lib.thermostat.proxy")
local Handlers = require("lib.thermostat.handlers")
local ProxyCapabilities = require("lib.proxy-capabilities")

local ADAPTER_METHODS = { "send", "refresh" }
local REPORT_KINDS = { push = true, final = true }

--- The report's numbers and the range each must lie in: temperatures in Celsius, humidity in percent.
local NUMBERS = {
  temperature = { Caps.TEMPERATURE_MIN, Caps.TEMPERATURE_MAX },
  outdoor = { Caps.TEMPERATURE_MIN, Caps.TEMPERATURE_MAX },
  heat = { Caps.TEMPERATURE_MIN, Caps.TEMPERATURE_MAX },
  cool = { Caps.TEMPERATURE_MIN, Caps.TEMPERATURE_MAX },
  single = { Caps.TEMPERATURE_MIN, Caps.TEMPERATURE_MAX },
  humidity = { 0, 100 },
  humidify = { 0, 100 },
  dehumidify = { 0, 100 },
}

--- The report's names.
local NAMES = {
  "hvacMode",
  "fanMode",
  "holdMode",
  "humidityMode",
  "hvacState",
  "fanState",
  "humidityState",
}

--- The profile's static list each state must be in.
local STATE_LISTS = { hvacState = "hvacStates", fanState = "fanStates", humidityState = "humidityStates" }

--- The readings the thermostat shows but never commands.
local READINGS = { "temperature", "outdoor", "humidity", "hvacState", "fanState", "humidityState" }

local HUMIDITY_KINDS = { humidify = true, dehumidify = true }

--- The device list each mode aspect is chosen from.
local MODE_LISTS = {
  hvacMode = "hvacModes",
  fanMode = "fanModes",
  holdMode = "holdModes",
  humidityMode = "humidityModes",
}

--- @class ThermostatReadings
--- @field temperature number|nil The device's own room temperature.
--- @field outdoor number|nil
--- @field humidity number|nil
--- @field hvacState string|nil
--- @field fanState string|nil
--- @field humidityState string|nil

--- @class Thermostat
--- @field adapter ThermostatAdapter
--- @field given ThermostatProfile What the driver gave, checked.
--- @field profile ThermostatCaps|nil The proxy surface, checked, with its defaults filled; nil until the first load.
--- @field broken boolean|nil driver.xml's capabilities leave no thermostat to run.
--- @field capErrors string[] What the load found wrong with driver.xml's capabilities.
--- @field device ThermostatDevice|nil The facts in force, checked; nil before the first declare.
--- @field started boolean
--- @field online boolean The connection has reported since start or its last loss.
--- @field inside boolean The library is in a follow-up or a refresh: a report made now waits.
--- @field dirty boolean Something changed while inside: the proxy is told once the library is free.
--- @field waiting ThermostatReport[] Reports given before start or inside a follow-up, in order.
--- @field nextId integer
--- @field readings ThermostatReadings
--- @field extraState table<string, string> Extras object values by id.
--- @field extraHidden table<string, boolean> Extras objects hidden by id.
--- @field message string|nil
--- @field fields table<string, string> The device's presetFields values by id.
--- @field presets ThermostatPresets|nil With profile.presets.
--- @field events ThermostatEvents|nil With profile.schedule "presets".
--- @field schedule ThermostatEntries|nil With profile.schedule "entries".
--- @field display ThermostatDisplay
--- @field ledger ThermostatLedger
--- @field sensors ThermostatSensors|nil From the first load.
--- @field proxy ThermostatProxy|nil From the first load.
local Thermostat = {}
Thermostat.__index = Thermostat

Thermostat.API = Types.API

--- The thermostats made in this Lua process, in order.
--- @type Thermostat[]
Thermostat.made = {}

--- Create the thermostat and own its bindings. Call it once, at the driver chunk's top level. The capabilities
--- driver.xml declares are read the first time the thermostat needs them, from OnDriverInit on.
--- @param adapter ThermostatAdapter
--- @param profile ThermostatProfile What driver.xml can't hold.
--- @return Thermostat
function Thermostat.new(adapter, profile)
  for _, method in ipairs(ADAPTER_METHODS) do
    if type(adapter) ~= "table" or type(adapter[method]) ~= "function" then
      error(string.format("lib.thermostat: Thermostat.new needs an adapter with %s()", method), 2)
    end
  end
  if type(profile) ~= "table" or profile.api ~= Types.API then
    error(
      string.format(
        "lib.thermostat: the profile names API %s and this library is API %d: driver.xml declares the"
          .. " thermostat's capabilities, and the profile gives only what driver.xml can't hold",
        tostring(type(profile) == "table" and profile.api or nil),
        Types.API
      ),
      2
    )
  end
  local given, errors = Caps.given(profile)
  if #errors > 0 then
    error("lib.thermostat: " .. table.concat(errors, "; "), 2)
  end
  local self = setmetatable({
    adapter = adapter,
    given = given,
    started = false,
    online = false,
    inside = false,
    dirty = false,
    waiting = {},
    nextId = 1,
    readings = {},
    extraState = {},
    extraHidden = {},
    fields = {},
    capErrors = {},
  }, Thermostat)
  self.display = Display.new(given.proxy, function()
    if self.started then
      self:_followUp({})
    end
  end)
  self.ledger = Ledger.new(function()
    self:_followUp({})
  end, function(cmd)
    self:_resend(cmd)
  end)
  Handlers.register(self)
  Thermostat.made[#Thermostat.made + 1] = self
  return self
end

--- The profile, drawn from driver.xml's capabilities the first time the thermostat needs it. False when they
--- leave no thermostat to run: it then takes nothing. The handlers call it before each command.
--- @return boolean
function Thermostat:_load()
  if self.destroyed then
    return false
  elseif self.profile then
    return true
  elseif self.broken then
    return false
  end
  local checked, errors = Caps.load(self.given, ProxyCapabilities.reader("hvac_modes"))
  self.capErrors = errors
  for _, err in ipairs(errors) do
    log:error("lib.thermostat: %s", err)
  end
  if not checked then
    self.broken = true
    log:error("lib.thermostat: driver.xml's capabilities leave no thermostat to run; it takes nothing")
    return false
  end
  self.profile = checked
  if checked.presets then
    self.presets = Presets.new(self.adapter.presetStore, self.adapter.acceptPresetField and function(key, value)
      return self.adapter:acceptPresetField(key, value)
    end)
  end
  if checked.schedule == "entries" then
    self.schedule = Entries.new(function()
      self:_followUp({})
    end)
  end
  if checked.schedule == "presets" then
    self.events = Events.new(checked.holds == "library", {
      apply = function(name)
        return self:_apply(name)
      end,
      allowed = self.adapter.allowScheduledPreset and function()
        return self.adapter:allowScheduledPreset()
      end,
      automaticAllowed = function()
        return self.device ~= nil and self.device.schedule
      end,
      matches = function(name)
        return self:_matches(name)
      end,
      known = function(name)
        return self.presets:get(name) ~= nil
      end,
      ready = function(name)
        return self:_ready(name)
      end,
      changed = function()
        self:_followUp({})
      end,
    })
  end
  self.sensors = Sensors.new(checked, function()
    self:_followUp({})
  end, self.adapter.remoteStore)
  self.proxy = ThermostatProxy.new(checked)
  self.sections = Extras.compose(checked.extras, nil)
  return true
end

-----------------------------------------------------------------------------------------------------
-- The driver's calls
-----------------------------------------------------------------------------------------------------

--- From OnDriverLateInit: tell the proxy the thermostat is not connected and the display scale, and ask the
--- device. Reports given before it are taken then, in order.
function Thermostat:start()
  if not self:_load() then
    return
  end
  self.started = true
  self.proxy:offline()
  if not self.profile.humidityOnly then
    self.display:start()
    if self.profile.remoteSensor and self.sensors.inUse then
      self:_askRemote()
    end
  end
  self:_followUp({})
  self:_refresh()
end

--- The facts of the connection: before its first report, and on any change.
--- @param device ThermostatDevice
function Thermostat:declare(device, withReport)
  if not self:_load() then
    return
  end
  -- A whole report comes with a fresh, immutable snapshot of the device facts.
  if withReport and Caps.same(device, self.declaredFacts) then
    return
  end
  local checked, errors = Caps.device(device, self.profile)
  for _, err in ipairs(errors) do
    log:error("Thermostat:declare: %s", err)
  end
  if not checked then
    return
  end
  self.declaredFacts = withReport and device or nil
  if Caps.same(checked, self.device) then
    return
  end
  self.device = checked
  if self.events then
    self.events:updateTimer()
  end
  self.deviceCaps = Caps.dynamic(checked, self.profile)
  self.sections = Extras.compose(self.profile.extras, checked)
  self.extraDocs = nil
  self.presetFieldsXml = checked.presets and (checked.presetFieldsXml or Presets.fieldsXml(checked)) or nil
  self.ledger:declare(checked)
  if self.online and not withReport then
    self:_followUp({})
  end
end

--- @param list string[]|nil
--- @param name string
--- @return boolean
local function hasName(list, name)
  for _, v in ipairs(list or {}) do
    if v == name then
      return true
    end
  end
  return false
end

--- A report's aspects that pass their checks; each one that fails is dropped with an error.
--- @param report ThermostatReport
--- @param profile ThermostatCaps
--- @return ThermostatReport
local function checked(report, profile)
  local out = { kind = report.kind }
  for key, r in pairs(NUMBERS) do
    local v = (not profile.humidityOnly or key == "humidity" or HUMIDITY_KINDS[key]) and report[key] or nil
    if v ~= nil then
      local lo, hi = r[1], r[2]
      if key == "temperature" then
        lo, hi = profile.currentRange.min, profile.currentRange.max
      end
      if Scale.finite(v) and v >= lo and v <= hi then
        out[key] = v
      else
        log:error("Thermostat:report: %s %s is not a number from %s to %s; dropped", key, tostring(v), lo, hi)
      end
    end
  end
  for _, key in ipairs(NAMES) do
    local v = (not profile.humidityOnly or key == "humidityMode" or key == "humidityState") and report[key] or nil
    if v ~= nil then
      if type(v) == "string" and v ~= "" then
        out[key] = v
      else
        log:error("Thermostat:report: %s %s is not a name; dropped", key, tostring(v))
      end
    end
  end
  if out.holdMode then
    out.holdMode = Holds.name(out.holdMode)
  end
  -- The proxy reads the states from driver.xml only: one it was not given there shows as nothing.
  for key, list in pairs(STATE_LISTS) do
    if out[key] ~= nil and not hasName(profile[list], out[key]) then
      log:error("Thermostat:report: %s %s is not in the profile's %s; dropped", key, out[key], list)
      out[key] = nil
    end
  end
  if report.message ~= nil then
    if type(report.message) == "string" then
      out.message = report.message
    else
      log:error("Thermostat:report: message is not a string; dropped")
    end
  end
  for _, key in ipairs({ "extras", "hidden", "fields" }) do
    if report[key] ~= nil then
      if type(report[key]) == "table" then
        out[key] = report[key]
      else
        log:error("Thermostat:report: %s is not a table by object id; dropped", key)
      end
    end
  end
  if report.waits ~= nil then
    if type(report.waits) == "number" and report.waits % 1 == 0 then
      out.waits = report.waits
    else
      log:error("Thermostat:report: waits is not a command id; dropped")
    end
  end
  return out
end

--- One device state.
--- @param report ThermostatReport
function Thermostat:report(report)
  if type(report) ~= "table" or not REPORT_KINDS[report.kind] then
    log:error('Thermostat:report: the report is dropped: kind must be "push" or "final"')
    return
  elseif not self:_load() then
    return
  end
  if not self.started or self.inside then
    self.waiting[#self.waiting + 1] = report
    return
  end
  if not self.device then
    log:error("Thermostat:report: no device declared, so the report is dropped; declare comes first")
    return
  end
  local r = checked(report, self.profile)
  if r.hvacState ~= nil and r.hvacState ~= self.readings.hvacState then
    self.actionOverride = nil
  end
  if report.complete == true then
    self.readings = {}
    self.ledger.reported = {}
    self.extraState, self.extraHidden, self.fields = {}, {}, {}
  end
  self.ledger:heard(r)
  for _, key in ipairs(READINGS) do
    if r[key] ~= nil then
      self.readings[key] = r[key]
    end
  end
  for id, v in pairs(r.extras or {}) do
    self.extraState[id] = tostring(v)
  end
  for id, v in pairs(r.hidden or {}) do
    self.extraHidden[id] = v == true
  end
  if r.message ~= nil then
    self.message = r.message
  end
  for id, v in pairs(r.fields or {}) do
    self.fields[id] = tostring(v)
  end
  if not self.online then
    self.online = true
    self.proxy:forget()
    if not self.profile.humidityOnly then
      self.display:online()
    end
    if self.events then
      self.events:runPending()
    end
  end
  self:_followUp({})
end

--- @param v any
--- @param lo integer
--- @param hi integer|nil
--- @return boolean
local function whole(v, lo, hi)
  return type(v) == "number" and v % 1 == 0 and v >= lo and (hi == nil or v <= hi)
end

--- The device's weekly schedule, whole or the entries that changed. An entry that fails its check is dropped
--- with an error.
--- @param list ThermostatEntry[]
function Thermostat:entries(list)
  if not self:_load() then
    return
  elseif not self.schedule then
    log:error('Thermostat:entries: the profile has no schedule "entries"; dropped')
    return
  end
  local ok = {}
  for i, e in ipairs(type(list) == "table" and list or {}) do
    if
      type(e) == "table"
      and whole(e.day, 0, 6)
      and whole(e.index, 0)
      and whole(e.minutes, 0, 1439)
      and type(e.enabled) == "boolean"
      and (e.heat == nil or Scale.finite(e.heat))
      and (e.cool == nil or Scale.finite(e.cool))
      and (e.heat ~= nil or e.cool ~= nil)
    then
      ok[#ok + 1] =
        { day = e.day, index = e.index, minutes = e.minutes, enabled = e.enabled, heat = e.heat, cool = e.cool }
    else
      log:error("Thermostat:entries: entry %d is not { day, index, minutes, enabled, heat and/or cool }; dropped", i)
    end
  end
  self.schedule:report(ok, self:displayScale())
  if self.started and not self.inside then
    self:_followUp({})
  end
end

--- The device refused command id: the proxy is told the device's values.
--- @param id integer
function Thermostat:refused(id)
  if not self:_load() then
    return
  end
  if self.ledger:refused(id) then
    self:_changed()
  end
end

--- What the driver shows in its own Extras sections and the banner, connected or not. It never makes the
--- thermostat connected.
--- @param shown ThermostatShown
function Thermostat:show(shown)
  if not self:_load() then
    return
  end
  if type(shown) ~= "table" then
    log:error("Thermostat:show: takes { extras, hidden, message }; dropped")
    return
  end
  local own = Extras.compose(self.profile.extras, nil)
  for _, key in ipairs({ "extras", "hidden" }) do
    local t = shown[key]
    if t ~= nil and type(t) ~= "table" then
      log:error("Thermostat:show: %s is not a table by object id; dropped", key)
    else
      for id, v in pairs(t or {}) do
        if not Extras.object(own, id) then
          log:error("Thermostat:show: %s is not an object of the profile's Extras sections; dropped", tostring(id))
        elseif key == "extras" then
          self.extraState[id] = tostring(v)
        else
          self.extraHidden[id] = v == true
        end
      end
    end
  end
  if shown.message ~= nil then
    if type(shown.message) == "string" then
      self.message = shown.message
    else
      log:error("Thermostat:show: message is not a string; dropped")
    end
  end
  self:_changed()
end

--- The connection is gone. The proxy is told so and keeps the values it shows. Idempotent.
function Thermostat:lost()
  if not self.online or not self.profile then
    return
  end
  self.online = false
  self.appliedPreset, self.actionOverride = nil, nil
  self.ledger:reset()
  self.sensors:reset()
  if self.schedule then
    self.schedule:reset()
  end
  self.proxy:offline()
  self.sensors:lost()
end

--- Retire the instance and only the handlers it still owns.
function Thermostat:destroy()
  if self.destroyed then
    return
  end
  self.destroyed, self.online, self.started = true, false, false
  self.waiting = {}
  Handlers.unregister(self)
  self.display:stop()
  self.ledger:reset()
  if self.sensors then
    self.sensors:reset()
  end
  if self.schedule then
    self.schedule:reset()
  end
  if self.events then
    CancelTimer("Thermostat.boundary")
  end
  for index = #Thermostat.made, 1, -1 do
    if Thermostat.made[index] == self then
      table.remove(Thermostat.made, index)
    end
  end
end

--- Reset Driver: the windows end, the proxy is told the thermostat is not connected until the next report,
--- and the device is asked.
function Thermostat:reset()
  if not self:_load() then
    return
  end
  self.online = false
  self.ledger:reset()
  self.sensors:reset()
  if self.schedule then
    self.schedule:reset()
  end
  self.proxy:offline()
  self:_refresh()
end

-----------------------------------------------------------------------------------------------------
-- The handlers' entry points
-----------------------------------------------------------------------------------------------------

--- The scale values are told in.
--- @return "C"|"F"
function Thermostat:displayScale()
  return self.display:values()
end

--- SET_SCALE. The proxy hears the scale back even when it is the one already told.
--- @param s string
function Thermostat:scale(s)
  if self.profile.humidityOnly then
    return
  end
  local before = self.display.letter
  if not self.display:set(s) then
    return false
  end
  if self.display.letter == before then
    self:_followUp({}, { SCALE_CHANGED = true })
  end
  return true
end

--- SET_REMOTE_SENSOR.
--- @param inUse boolean
function Thermostat:_askRemote()
  C4:SendToProxy(self.profile.remoteSensor, "GET_SENSOR_VALUE", {})
end

function Thermostat:remote(inUse)
  if not self.profile.remoteSensor then
    return false
  end
  self.sensors:choose(inUse)
  self:_followUp({}, { REMOTE_SENSOR_CHANGED = true })
  if inUse then
    self:_askRemote()
  end
  return true
end

--- A reading from the remote sensor binding; nil when it is unavailable or unbound.
--- @param celsius number|nil
function Thermostat:remoteReading(celsius)
  self.sensors:read(celsius)
  self:_followUp({})
end

--- GET_SENSOR_VALUE on an output.
--- @param binding integer
function Thermostat:asked(binding)
  self.sensors:asked(binding, self.readings.temperature, self.readings.humidity)
end

--- Tell the proxy an aspect again: a command that changed nothing hears the value it changed nothing from.
--- @param aspect string|nil
function Thermostat:retell(aspect)
  local name = aspect and ThermostatProxy.ASPECT_NOTIFY[aspect]
  if name then
    self:_followUp({}, { [name] = true })
  end
end

--- The device's kind a setpoint command names: a single device takes heat and cool as its single setpoint,
--- and a device without a single setpoint takes single as its own kind, or the mode's.
--- @private
--- @param kind ThermostatSetpointKind
--- @return ThermostatSetpointKind|nil
function Thermostat:_kind(kind)
  local d = self.device
  if d.ranges[kind] then
    return kind
  end
  if d.setpoints == "single" then
    return "single"
  end
  if kind == "single" then
    local kinds = Caps.KINDS[d.setpoints]
    if #kinds == 1 then
      return kinds[1]
    end
    local mode = self.ledger:shown("hvacMode")
    if mode == "Heat" then
      return "heat"
    elseif mode == "Cool" then
      return "cool"
    end
  end
  return nil
end

--- Changes as the device takes them: each temperature on the device's step and in its range, each humidity a
--- whole percent in its range, and the other setpoint of a pair moved off the deadband.
--- @private
--- @param changes table<ThermostatAspect, string|number>
--- @return table<ThermostatAspect, string|number>
function Thermostat:_target(changes)
  local d = self.device
  local out = {}
  for aspect, v in pairs(changes) do
    if d.ranges[aspect] then
      if d.setpointOrigin ~= nil then
        local range = d.ranges[aspect]
        local stepped = d.setpointOrigin + Scale.onStep(v - d.setpointOrigin, d.step)
        out[aspect] = math.max(range.min, math.min(range.max, stepped))
      else
        out[aspect] = Scale.clamp(Scale.onStep(v, d.step), d.ranges[aspect], d.step)
      end
    elseif d.humidityRanges[aspect] then
      local r = d.humidityRanges[aspect]
      local step = d.humidity.step
      local target = r.min + math.floor((v - r.min) / step + 0.5) * step
      out[aspect] = math.max(math.ceil(r.min), math.min(math.floor(r.max), math.floor(target + 0.5)))
    elseif MODE_LISTS[aspect] then
      out[aspect] = v
    end
  end
  if d.setpoints == "dual" and d.deadband and (out.heat or out.cool) then
    local heat = out.heat or self.ledger:shown("heat")
    local cool = out.cool or self.ledger:shown("cool")
    if type(heat) == "number" and type(cool) == "number" then
      out.heat, out.cool = Scale.deadband(heat, cool, d.deadband, out.heat and "heat" or "cool", d.ranges, d.step)
    end
  end
  if d.humidityRanges.humidify and d.humidityRanges.dehumidify and (out.humidify or out.dehumidify) then
    local h = out.humidify or self.ledger:shown("humidify")
    local dh = out.dehumidify or self.ledger:shown("dehumidify")
    local db = d.humidity.deadband
    if type(h) == "number" and type(dh) == "number" and dh - h < db then
      local hr, dr = d.humidityRanges.humidify, d.humidityRanges.dehumidify
      if out.humidify then
        dh = math.min(h + db, math.floor(dr.max))
        h = math.min(h, dh - db)
      else
        h = math.max(dh - db, math.ceil(hr.min))
        dh = math.max(dh, h + db)
      end
      out.humidify, out.dehumidify = h, dh
    end
  end
  return out
end

--- A setpoint command: the kind the device has, as the device takes it.
--- @param kind ThermostatSetpointKind|ThermostatHumidityKind
--- @param value number Celsius, or percent for a humidity setpoint.
--- @param prepared boolean|nil The adapter has validated and normalized the wire temperature.
function Thermostat:setpoint(kind, value, prepared)
  if self.adapter.validateSetpoint and not self.adapter:validateSetpoint(kind, value) then
    return false
  end
  local k = HUMIDITY_KINDS[kind] and kind or self:_kind(kind)
  if not k or not Caps.hasKind(self.device, k) then
    log:debug("the device has no %s setpoint; ignored", kind)
    self:retell(kind)
    return
  end
  local changes = { [k] = value }
  return self:_change(prepared and changes or self:_target(changes))
end

--- One step of a setpoint: the next value on the device's step that the proxy shows differently, so each
--- press moves the shown value by one unit of its resolution and repeated presses do not drift.
--- @param kind ThermostatSetpointKind|ThermostatHumidityKind
--- @param dir integer 1 or -1.
function Thermostat:step(kind, dir)
  local k = HUMIDITY_KINDS[kind] and kind or self:_kind(kind)
  local base = k and self.ledger:shown(k)
  if type(base) ~= "number" then
    log:warn("%s has no value to step from; ignored", kind)
    self:retell(kind)
    return
  end
  if HUMIDITY_KINDS[k] then
    local range = self.device.humidityRanges[k]
    local value = math.max(range.min, math.min(range.max, base + dir * self.device.humidity.step))
    return self:setpoint(k, value)
  end
  local d = self.device
  local D = self:displayScale()
  local res = Scale.resolution(d.step)
  local r = d.ranges[k]
  local from = Scale.shown(base, D, res)
  local c = Scale.onStep(base, d.step)
  repeat
    c = c + dir * d.step
  until Scale.shown(c, D, res) ~= from or c < r.min or c > r.max
  return self:setpoint(k, c)
end

--- A mode: one the device offers.
--- @param aspect "hvacMode"|"fanMode"|"holdMode"|"humidityMode"
--- @param mode string|nil
function Thermostat:holdStatus(mode, modes)
  if not self:_load() then
    return
  end
  self.localHold = { mode = mode, modes = modes }
  self:_followUp({}, { HOLD_MODE_CHANGED = true })
end

function Thermostat:showAction(action)
  if self:_load() then
    self.actionOverride = action
    self:_followUp({}, { HVAC_STATE_CHANGED = true })
  end
end

function Thermostat:mode(aspect, mode)
  if aspect == "holdMode" and self.adapter.setHold then
    return self.adapter:setHold(mode)
  end
  if aspect == "holdMode" and self.profile.holds == "library" then
    local taken = self.events ~= nil and mode ~= nil and self.events:setHold(mode)
    if not taken then
      log:warn("hold %s refused", tostring(mode))
    end
    self:_followUp({}, { HOLD_MODE_CHANGED = true })
    return
  end
  if aspect == "humidityMode" and self.adapter.forwardHumidityMode then
    return self:_change({ humidityMode = mode or "" })
  end
  local list = self.device[MODE_LISTS[aspect]]
  if self.adapter.modeLabel then
    mode = self.adapter:modeLabel(aspect, mode)
  end
  local known = false
  for _, m in ipairs(list or {}) do
    if m == mode or (type(mode) == "string" and m:lower() == mode:lower()) then
      mode = m
      known = true
      break
    end
  end
  if not known then
    log:warn("%s %s is not one the device offers; refused", aspect, tostring(mode))
    self:retell(aspect)
    return
  end
  return self:_change({ [aspect] = mode })
end

--- An action on an Extras object: one of the driver's own goes to the adapter connected or not, one of the
--- device's only while connected.
--- @param id string
--- @param tParams table<string, string>
function Thermostat:extra(id, tParams)
  local own = Extras.object(Extras.compose(self.profile.extras, nil), id) ~= nil
  if not own and not self.online then
    log:debug("THERMOSTAT_EXTRA_%s refused: the thermostat is not connected", id)
    return
  end
  if not own and not Extras.object(Extras.compose(nil, self.device), id) then
    log:warn("Extras object %s is not declared; dropped", id)
    return
  end
  local cmd = { id = self:_id(), kind = "extra", extra = Extras.action(id, tParams) }
  if self.online then
    return self:_followUp({ cmd })
  end
  return self:_sendNow(cmd)
end

--- Edits from the schedule editor: shown at once, and sent as one command with the entries that changed.
--- @param edits ThermostatEntry[]
function Thermostat:editEntries(edits)
  if not self.schedule then
    return
  end
  local ranges = self.device.ranges
  local has = { heat = ranges.heat ~= nil or ranges.cool == nil, cool = ranges.cool ~= nil }
  local changed = self.schedule:edit(edits, self:displayScale(), self.device.feedback.waitMs, has)
  if #changed == 0 then
    self:_followUp({})
    return
  end
  self:_followUp({ { id = self:_id(), kind = "entries", entries = changed } })
end

--- SET_PRESETS: the proxy's whole preset list.
--- @param xmlText string|nil
function Thermostat:presetList(xmlText)
  if not self.presets then
    return
  end
  local active = self.events and self.events:active()
  local renames, before = self.presets:replace(xmlText)
  if renames and self.appliedPreset then
    local name = renames[self.appliedPreset] or self.appliedPreset
    self.appliedPreset = self.presets:get(name) and name or nil
  end
  if renames and self.events then
    local was = before[active] and Presets.signature(before[active])
    local now = Presets.signature(self.presets:get(renames[active] or active))
    -- A driver-owned preset policy decides when an edit may change the device.
    self.events:presetsReplaced(renames, self.adapter.applyPreset == nil and was ~= nil and now ~= was)
  end
  self:_followUp({})
  return renames ~= nil
end

--- SET_PRESET: a preset chosen by hand; an empty name returns to the schedule.
--- @param name string|nil
function Thermostat:preset(name)
  if self.adapter.applyPreset then
    return self:_apply(name)
  end
  if self.events then
    self.events:choose(name)
  elseif name and name ~= "" then
    self:_apply(name)
  end
  self:_followUp({}, { PRESET_CHANGED = true })
end

--- SET_EVENTS: the proxy's whole schedule.
--- @param xmlText string|nil
function Thermostat:eventList(xmlText)
  if self.events then
    self.events:replace(xmlText)
  end
end

--- SET_EVENT: the schedule's preset now.
--- @param name string|nil
function Thermostat:event(name)
  if self.events then
    local applied = self.events:event(name)
    self:_followUp({})
    return applied
  end
end

--- Whether a preset can be applied now.
--- @private
--- @param name string
--- @return boolean
function Thermostat:_ready(name)
  return self.online
    and self.device ~= nil
    and self.device.presets
    and self.presets ~= nil
    and self.presets:get(name) ~= nil
end

--- Apply a stored preset: one state command for what it asks of the device.
--- @private
--- @param name string
--- @return boolean applied
function Thermostat:_apply(name)
  if not self:_ready(name) then
    log:warn("preset %s can't be applied now", tostring(name))
    return false
  end
  local fields = self.presets:get(name)
  if self.adapter.applyPreset then
    if not self.adapter:applyPreset(name, fields) then
      return false
    end
    self.appliedPreset = name
    self:_followUp({})
    return true
  end
  local changes, own = Presets.changes(fields, self.device)
  local target = self:_target(changes)
  if next(target) == nil and next(own) == nil then
    log:warn("preset %s sets nothing this device has", name)
    return false
  end
  log:info("applying preset %s", name)
  self:_change(target, name, own)
  return true
end

--- Whether the device shows a preset: every field it sets, a setpoint within a quarter degree or half the
--- device's step.
--- @private
--- @param name string
--- @return boolean
function Thermostat:_matches(name)
  local fields = self.presets and self.presets:get(name)
  if not fields or not self.device then
    return false
  end
  local changes, own = Presets.changes(fields, self.device)
  local target = self:_target(changes)
  if next(target) == nil and next(own) == nil then
    return false
  end
  local tolerance = math.max(0.25, self.device.step / 2) + 1e-9
  for aspect, v in pairs(target) do
    local shown = self.ledger:shown(aspect)
    if type(v) == "number" then
      local tol = HUMIDITY_KINDS[aspect] and 0.5 or tolerance
      if type(shown) ~= "number" or math.abs(shown - v) > tol then
        return false
      end
    elseif shown ~= v then
      return false
    end
  end
  for id, v in pairs(own) do
    if self.fields[id] ~= v then
      return false
    end
  end
  return true
end

--- The preset the device shows: the held one, else the scheduled one, else the one setting the most fields,
--- by name; nil for none.
--- @private
--- @return string|nil
function Thermostat:_matched()
  local e = self.events
  if e and e.hold.preset and self:_matches(e.hold.preset) then
    return e.hold.preset
  end
  if e and e.scheduled and self:_matches(e.scheduled) then
    return e.scheduled
  end
  local names = {}
  for name in pairs(self.presets.list) do
    names[#names + 1] = name
  end
  local function count(name)
    local n = 0
    for _ in pairs(self.presets.list[name]) do
      n = n + 1
    end
    return n
  end
  table.sort(names, function(a, b)
    local ca, cb = count(a), count(b)
    if ca ~= cb then
      return ca > cb
    end
    return a < b
  end)
  for _, name in ipairs(names) do
    if self:_matches(name) then
      return name
    end
  end
  return nil
end

-----------------------------------------------------------------------------------------------------
-- The follow-up
-----------------------------------------------------------------------------------------------------

--- @private
--- @return integer
function Thermostat:_id()
  local id = self.nextId
  self.nextId = id + 1
  return id
end

--- Whether the aspect is one the device has.
--- @private
--- @param aspect ThermostatAspect
--- @return boolean
function Thermostat:_has(aspect)
  local d = self.device
  if MODE_LISTS[aspect] then
    if aspect == "holdMode" then
      return self.profile.holds == "device"
    end
    return aspect == "hvacMode" or #d[MODE_LISTS[aspect]] > 0
  end
  return Caps.hasKind(d, aspect)
end

--- A state command for the changes that differ from what is shown, carrying every aspect the device has; the
--- proxy hears each changed aspect back.
--- @private
--- @param changes table<ThermostatAspect, string|number>
--- @param preset string|nil The preset that made the changes.
--- @param fields table<string, string>|nil That preset's presetFields values.
function Thermostat:_change(changes, preset, fields)
  local force = {}
  local cmd = { id = 0, kind = "state", sets = {}, preset = preset, fields = fields }
  for _, aspect in ipairs(Ledger.ASPECTS) do
    if self:_has(aspect) then
      cmd[aspect] = self.ledger:shown(aspect)
    end
  end
  for aspect, v in pairs(changes) do
    if not self.device.feedback.confirmedOnly then
      force[ThermostatProxy.ASPECT_NOTIFY[aspect]] = true
    end
    if self.device.feedback.confirmedOnly or not self.ledger:agrees(aspect, v, self.ledger:shown(aspect)) then
      cmd[aspect] = v
      cmd.sets[aspect] = true
    end
  end
  local own = false
  for id, v in pairs(fields or {}) do
    own = own or self.fields[id] ~= v
  end
  if next(cmd.sets) == nil and not own then
    self:_followUp({}, force)
    return
  end
  cmd.id = self:_id()
  return self:_followUp({ cmd }, force)
end

--- The view the proxy is told.
--- @private
--- @return ThermostatView
function Thermostat:_view()
  local d = self.device
  local values = {}
  for _, aspect in ipairs(Ledger.ASPECTS) do
    if d and d.feedback.confirmedOnly then
      values[aspect] = self.ledger.reported[aspect]
    else
      values[aspect] = self.ledger:shown(aspect)
    end
  end
  if self.localHold then
    values.holdMode = self.localHold.mode
  elseif not self.profile.humidityOnly and self.profile.holds == "device" and values.holdMode == nil then
    values.holdMode = Holds.OFF
  elseif self.profile.holds == "library" then
    values.holdMode = self.events and self.events:holdMode() or Holds.OFF
  end
  local presets = d and d.presets and self.presets ~= nil
  local r = self.readings
  local docs = self.extraDocs
  if
    #self.sections > 0
    and (not docs or not Caps.same(self.extraState, docs.values) or not Caps.same(self.extraHidden, docs.hidden))
  then
    local extraValues, hidden = {}, {}
    for id, value in pairs(self.extraState) do
      extraValues[id] = value
    end
    for id, value in pairs(self.extraHidden) do
      hidden[id] = value
    end
    docs = {
      values = extraValues,
      hidden = hidden,
      setup = Extras.setup(self.sections, extraValues, hidden),
      state = Extras.state(self.sections, extraValues, hidden),
    }
    self.extraDocs = docs
  end
  return {
    online = self.online,
    scale = self.display:values(),
    tellScale = not self.profile.humidityOnly and self.display.letter ~= nil,
    device = d,
    caps = self.deviceCaps,
    holdModes = self.localHold and self.localHold.modes or (not self.profile.humidityOnly and d and Caps.holdModes(
      d,
      self.profile,
      self.events ~= nil and self.events:any()
    ) or nil),
    presetFields = self.presetFieldsXml,
    entries = d and d.schedule and self.schedule and self.schedule:shown() or nil,
    preset = presets and (self.appliedPreset or self:_matched() or "None") or nil,
    values = values,
    temperature = self.sensors:shown(d, r.temperature),
    outdoor = r.outdoor,
    humidity = r.humidity,
    hvacState = self.actionOverride or r.hvacState,
    fanState = r.fanState,
    humidityState = r.humidityState,
    remoteInUse = self.profile.remoteSensor and self.sensors.inUse,
    extrasSetup = docs and docs.setup,
    extrasState = docs and docs.state,
    message = self.message,
  }
end

--- @private
--- @param cmd ThermostatCommand
function Thermostat:_send(cmd)
  local ok, result = pcall(self.adapter.send, self.adapter, cmd)
  if not ok then
    log:error("Thermostat: adapter:send raised: %s", tostring(result))
  end
  return ok and result ~= false
end

--- The one follow-up, always in this order: each command to the adapter and into the Ledger, the remote
--- reading to a device that takes it, then what changed to the proxy and the outputs. Offline, commands are
--- dropped and the proxy hears only the scale and what `force` names. Reports the adapter makes meanwhile
--- wait until it ends.
--- @private
--- @param cmds ThermostatCommand[]
--- @param force table<string, boolean>|nil Notifies told even unchanged.
function Thermostat:_followUp(cmds, force)
  if self.destroyed then
    return false
  end
  self.inside = true
  local sent = false
  if self.online then
    -- Recorded before it is sent, so a refusal made inside send finds its windows.
    for _, cmd in ipairs(cmds) do
      if cmd.kind == "state" and not self.device.feedback.confirmedOnly then
        self.ledger:sent(cmd)
      end
      if self:_send(cmd) then
        sent = true
      elseif cmd.kind == "state" then
        self.ledger:refused(cmd.id)
      end
    end
    local d = self.device
    local due = self.sensors:due(d)
    if due then
      self:_send({ id = self:_id(), kind = "remote", remote = due })
      self.sensors:sent(d, due)
    end
    self.sensors:arm(d)
    if self.events then
      self.events:reconcile()
    end
  end
  self.dirty = false
  self.proxy:sync(self:_view(), force)
  if self.online then
    self.sensors:outputs(self.readings.temperature, self.readings.humidity)
  end
  self.inside = false
  self:_takeWaiting()
  return sent
end

--- Resend the newest command while the device has not confirmed it.
--- @private
--- @param cmd ThermostatCommand
function Thermostat:_resend(cmd)
  if self.online then
    self:_sendNow(cmd)
  end
end

--- Send one command outside a follow-up. Reports it makes meanwhile wait until it returns.
--- @private
--- @param cmd ThermostatCommand
function Thermostat:_sendNow(cmd)
  local was = self.inside
  self.inside = true
  local sent = self:_send(cmd)
  self.inside = was
  if not was then
    self:_takeWaiting()
  end
  return sent
end

--- Something the proxy shows changed: told now, or once the library is free.
--- @private
function Thermostat:_changed()
  if self.started and not self.inside then
    self:_followUp({})
  else
    self.dirty = true
  end
end

--- Ask the device for its whole state. Reports it makes meanwhile wait until it returns.
--- @private
function Thermostat:_refresh()
  local was = self.inside
  self.inside = true
  local ok, err = pcall(self.adapter.refresh, self.adapter)
  if not ok then
    log:error("Thermostat: adapter:refresh raised: %s", tostring(err))
  end
  self.inside = was
  if not was then
    self:_takeWaiting()
  end
end

--- Take the reports that waited, in order, then tell what changed meanwhile.
--- @private
function Thermostat:_takeWaiting()
  while self.started and not self.inside and #self.waiting > 0 do
    self:report(table.remove(self.waiting, 1))
  end
  if self.dirty and self.started and not self.inside then
    self:_followUp({})
  end
end

return Thermostat
