-- Security and media state crosses the consumer wire with an explicit projection.
local codec = require("ha.codec")
local M = {}
-- The states in which a media player shows what it plays, with its artwork.
M.playerActive = { playing = true, paused = true, buffering = true, on = true }
local fields = {
  lock = { "changed_by", "lock_battery", "battery_level" },
  alarm_control_panel = { "supported_features", "code_format", "code_arm_required" },
  media_player = {
    "supported_features",
    "media_title",
    "media_artist",
    "media_album_name",
    "app_name",
    "media_duration",
    "media_position",
    "media_position_updated_at",
    "volume_level",
    "is_volume_muted",
    "shuffle",
    "repeat",
    "source",
    "sound_mode",
    -- A Music Assistant player's queue, which only those players report.
    "active_queue",
  },
}
local mediaLists = { "source_list", "sound_mode_list", "group_members" }
local nativeStates = {
  lock = {
    locked = true,
    unlocked = true,
    locking = true,
    unlocking = true,
    jammed = true,
    open = true,
    opening = true,
  },
  alarm_control_panel = {
    disarmed = true,
    armed_home = true,
    armed_away = true,
    armed_night = true,
    armed_vacation = true,
    armed_custom_bypass = true,
    pending = true,
    arming = true,
    disarming = true,
    triggered = true,
  },
  media_player = {
    on = true,
    off = true,
    idle = true,
    playing = true,
    paused = true,
    buffering = true,
    standby = true,
  },
}
-- Text that may be shown in Control4: short, one line and not a link or a
-- query string, which can carry an access token.
local function safeText(value)
  return type(value) == "string"
      and #value <= 255
      and not value:find("%c")
      and not value:find("://", 1, true)
      and not value:find("%?[^%s%?=]+=")
      and not value:match("^/")
      and value
    or nil
end
-- Seconds since the epoch for an ISO 8601 time such as Home Assistant's
-- 2026-12-02T20:15:04.123456+00:00, or nil for anything else.
local function isoSeconds(value)
  if type(value) ~= "string" or #value > 40 then
    return nil
  end
  local y, mo, d, h, mi, s, frac, zone = value:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)T(%d%d):(%d%d):(%d%d)(%.?%d*)(.*)$")
  if not y then
    return nil
  end
  local offset = 0
  if zone ~= "Z" and zone ~= "" then
    local sign, oh, om = zone:match("^([+-])(%d%d):?(%d%d)$")
    if not sign then
      return nil
    end
    offset = (tonumber(oh) * 3600 + tonumber(om) * 60) * (sign == "+" and 1 or -1)
  end
  y, mo, d = tonumber(y), tonumber(mo), tonumber(d)
  -- Days from 1970-01-01 to the civil date (Howard Hinnant's days_from_civil).
  y = mo <= 2 and y - 1 or y
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * (mo + (mo > 2 and -3 or 9)) + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  local days = era * 146097 + doe - 719468
  return days * 86400 + tonumber(h) * 3600 + tonumber(mi) * 60 + tonumber(s) + (tonumber("0" .. frac) or 0) - offset
end
M.isoSeconds = isoSeconds

local function scalar(value)
  if type(value) == "boolean" or type(value) == "number" then
    return value
  end
  return safeText(value)
end
-- Helpers cross with their friendly name, option list and current choice only.
local function projectHelper(state, domain)
  local projected = codec.object({ friendly_name = safeText(state.attributes.friendly_name) })
  local label = state.state == "unavailable" and "unavailable" or "unknown"
  if domain == "select" or domain == "input_select" then
    local options, offered = state.attributes.options, {}
    if codec.isArray(options) and #options <= 100 then
      local choices = codec.array({})
      for _, item in ipairs(options) do
        local name = safeText(item)
        if name then
          choices[#choices + 1] = name
          offered[name] = true
        end
      end
      projected.options = choices
    end
    if offered[state.state] then
      label = state.state
    end
  elseif state.state ~= "unavailable" and safeText(state.state) then
    -- A button's state is the time it was last pressed.
    label = state.state
  end
  return codec.object({ entity_id = state.entity_id, state = label, attributes = projected })
end
local helpers = { select = true, input_select = true, button = true, input_button = true }

-- An event entity crosses with its event types and the last event's type. Its
-- state is the last event's time, or "none" before the first event, which Home
-- Assistant reports as unknown.
local function projectEvent(state)
  local types = codec.array({})
  local reported = state.attributes.event_types
  if codec.isArray(reported) and #reported <= 100 then
    for _, item in ipairs(reported) do
      types[#types + 1] = safeText(item)
    end
  end
  local label = state.state == "unknown" and "none"
    or state.state == "unavailable" and "unavailable"
    or safeText(state.state)
    or "unknown"
  return codec.object({
    entity_id = state.entity_id,
    state = label,
    attributes = codec.object({
      friendly_name = safeText(state.attributes.friendly_name),
      event_type = safeText(state.attributes.event_type),
      event_types = types,
    }),
  })
end

-- `artwork(entityId, picture)` gives a media player's Now Playing picture
-- address; a stopped player passes no picture, so its file is deleted.
function M.project(state, domain, artwork)
  -- A Gesture Bridge event is a Light or Switch's buttons and crosses whole, as before.
  if domain == "event" and state.attributes.bridge_contract_version == nil then
    return projectEvent(state)
  end
  if helpers[domain] then
    return projectHelper(state, domain)
  end
  -- A media player's remote crosses with its power state and, on Android TV,
  -- the foreground app, which tells the platform apart.
  if domain == "remote" then
    local label = (state.state == "on" or state.state == "off" or state.state == "unavailable") and state.state
      or "unknown"
    return codec.object({
      entity_id = state.entity_id,
      state = label,
      attributes = codec.object({
        friendly_name = safeText(state.attributes.friendly_name),
        current_activity = safeText(state.attributes.current_activity),
        has_activities = codec.isArray(state.attributes.activity_list) or nil,
      }),
    })
  end
  local names = fields[domain]
  if not names then
    return state
  end
  local source = state.attributes
  local projected = codec.object({ friendly_name = safeText(source.friendly_name) })
  for _, field in ipairs(names) do
    local value = source[field]
    if field == "media_position_updated_at" then
      projected[field] = isoSeconds(value)
    elseif field == "code_format" then
      if domain == "lock" then
        projected[field] = type(value) == "string" and #value > 0 or nil
      else
        projected[field] = (value == "number" or value == "text") and value or nil
      end
    else
      projected[field] = scalar(value)
    end
  end
  -- The player's sources, sound modes and the players grouped with it.
  for _, list in ipairs(domain == "media_player" and mediaLists or {}) do
    if codec.isArray(source[list]) and #source[list] <= 100 then
      local choices = codec.array({})
      for _, item in ipairs(source[list]) do
        local name = safeText(item)
        if name then
          choices[#choices + 1] = name
        end
      end
      projected[list] = choices
    end
  end
  -- A fingerprint of what the player plays, not its address: the room keeps a
  -- station's logo only while the same item plays.
  if domain == "media_player" and M.playerActive[state.state] and type(source.media_content_id) == "string" then
    local seed = state.entity_id .. "\0" .. source.media_content_id
    projected.media_item = C4:Hash("SHA256", seed, { return_encoding = "HEX" }):lower():sub(1, 16)
  end
  if domain == "media_player" and artwork then
    projected.artwork = artwork(state.entity_id, M.playerActive[state.state] and source.entity_picture or nil)
  end
  local label = (nativeStates[domain][state.state] or state.state == "unavailable") and state.state or "unknown"
  return codec.object({ entity_id = state.entity_id, state = label, attributes = projected })
end
M.safeText = safeText
return M
