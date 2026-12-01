-- Security and media state crosses the consumer wire with an explicit projection.
local codec = require("ha.codec")
local M = {}
local fields = {
  lock = { "lock_battery", "battery_level" },
  alarm_control_panel = { "supported_features", "code_format", "code_arm_required" },
  media_player = {
    "supported_features",
    "media_title",
    "media_artist",
    "media_album_name",
    "app_name",
    "media_duration",
    "media_position",
    "volume_level",
    "is_volume_muted",
    "shuffle",
    "repeat",
    "source",
  },
}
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
local function scalar(value)
  if type(value) == "boolean" or type(value) == "number" then
    return value
  end
  return safeText(value)
end
-- Home Assistant's own picture for this player, on the Coordinator's HA
-- address. Its token opens only this player's picture. A picture anywhere else
-- is left out, so Navigator never loads an outside address.
local function artwork(entityId, picture, origin)
  if type(origin) ~= "string" or type(picture) ~= "string" or #picture > 512 then
    return nil
  end
  local path = "/api/media_player_proxy/" .. entityId .. "?"
  local query = picture:sub(1, #path) == path and picture:sub(#path + 1) or ""
  if query:match("^token=%x+$") or query:match("^token=%x+&cache=%x+$") then
    return origin .. picture
  end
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

-- `origin` is the Coordinator's HA address, for a media player's artwork.
function M.project(state, domain, origin)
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
    if field == "code_format" then
      if domain == "lock" then
        projected[field] = type(value) == "string" and #value > 0 or nil
      else
        projected[field] = (value == "number" or value == "text") and value or nil
      end
    else
      projected[field] = scalar(value)
    end
  end
  if domain == "media_player" and codec.isArray(source.source_list) and #source.source_list <= 100 then
    local choices = codec.array({})
    for _, item in ipairs(source.source_list) do
      local name = safeText(item)
      if name then
        choices[#choices + 1] = name
      end
    end
    projected.source_list = choices
  end
  if domain == "media_player" then
    projected.artwork = artwork(state.entity_id, source.entity_picture, origin)
  end
  local label = (nativeStates[domain][state.state] or state.state == "unavailable") and state.state or "unknown"
  return codec.object({ entity_id = state.entity_id, state = label, attributes = projected })
end
M.safeText = safeText
return M
