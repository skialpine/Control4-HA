-- Exact standard-API operations shared by endpoint consumers and the Coordinator.
local M = {}
local function decimal(value)
  return type(value) == "number" and value == value and math.abs(value) < math.huge
end
local function bounded(low, high, integral)
  return function(value)
    return decimal(value) and value >= low and value <= high and (not integral or value % 1 == 0)
  end
end
local function label(value)
  return type(value) == "string" and #value > 0 and #value <= 255 and not value:find("%c")
end
-- A browsed item's ID, which can be a long media-source address.
local function contentId(value)
  return type(value) == "string" and #value > 0 and #value <= 4096 and not value:find("%c")
end
local function code(value)
  return label(value) and #value <= 64
end
local function boolean(value)
  return type(value) == "boolean"
end
local noParameters = {}
local credential = { code = code }
local percentage = bounded(0, 100, true)
local enabled = {
  fan = {
    turn_on = noParameters,
    turn_off = noParameters,
    toggle = noParameters,
    set_percentage = { percentage = percentage },
    oscillate = { oscillating = boolean },
    set_preset_mode = { preset_mode = label },
  },
  cover = {
    open_cover = noParameters,
    close_cover = noParameters,
    stop_cover = noParameters,
    toggle = noParameters,
    open_cover_tilt = noParameters,
    close_cover_tilt = noParameters,
    stop_cover_tilt = noParameters,
    set_cover_position = { position = percentage },
    set_cover_tilt_position = { tilt_position = percentage },
  },
  climate = {
    set_hvac_mode = { hvac_mode = label },
    set_fan_mode = { fan_mode = label },
    set_preset_mode = { preset_mode = label },
    set_swing_mode = { swing_mode = label },
    set_humidity = { humidity = bounded(0, 100) },
  },
  humidifier = {
    turn_on = noParameters,
    turn_off = noParameters,
    set_humidity = { humidity = percentage },
    set_mode = { mode = label },
  },
  lock = { lock = credential, unlock = credential },
  alarm_control_panel = {
    alarm_arm_home = credential,
    alarm_arm_away = credential,
    alarm_arm_night = credential,
    alarm_arm_vacation = credential,
    alarm_arm_custom_bypass = credential,
    alarm_disarm = credential,
  },
  media_player = {
    media_play = noParameters,
    media_pause = noParameters,
    media_stop = noParameters,
    media_next_track = noParameters,
    media_previous_track = noParameters,
    volume_up = noParameters,
    volume_down = noParameters,
    turn_on = noParameters,
    turn_off = noParameters,
    volume_set = { volume_level = bounded(0, 1) },
    media_seek = { seek_position = bounded(0, 864000) },
    volume_mute = { is_volume_muted = boolean },
    select_source = { source = label },
    select_sound_mode = { sound_mode = label },
    clear_playlist = noParameters,
    join = {
      group_members = function(value)
        if type(value) ~= "table" or #value < 1 or #value > 32 then
          return false
        end
        for _, member in ipairs(value) do
          if type(member) ~= "string" or not member:match("^media_player%.[%w_]+$") then
            return false
          end
        end
        return true
      end,
    },
    unjoin = noParameters,
    play_media = {
      media_content_type = label,
      media_content_id = contentId,
      enqueue = function(value)
        return value == "play" or value == "next" or value == "add" or value == "replace"
      end,
    },
    shuffle_set = { shuffle = boolean },
    repeat_set = {
      ["repeat"] = function(value)
        return value == "off" or value == "one" or value == "all"
      end,
    },
  },
}
local option = { option = label }
enabled.select = { select_option = option }
enabled.input_select = { select_option = option }
enabled.button = { press = noParameters }
-- A media player's remote: navigation keys, reconnecting an Apple TV and, on
-- Android TV, opening an app. A long press adds hold_secs.
enabled.remote = { send_command = { command = label, hold_secs = bounded(0, 5) }, turn_on = { activity = label } }
local optional = { hvac_mode = true, hold_secs = true, activity = true, enqueue = true }
enabled.input_button = { press = noParameters }
local hvacMode = function(value)
  return label(value) and #value <= 64
end
local temperature = { temperature = decimal, hvac_mode = hvacMode }
local temperatureRange = { target_temp_low = decimal, target_temp_high = decimal, hvac_mode = hvacMode }

function M.allowed(domain, action, parameters)
  local actions = enabled[domain]
  local checks = actions and actions[action]
  if domain == "climate" and action == "set_temperature" then
    checks = parameters.temperature ~= nil and temperature or temperatureRange
  end
  if not checks then
    return false
  end
  for field, value in pairs(parameters) do
    if not checks[field] or not checks[field](value) then
      return false
    end
  end
  if checks ~= credential then
    for field in pairs(checks) do
      if parameters[field] == nil and not optional[field] then
        return false
      end
    end
  end
  return checks ~= temperatureRange or parameters.target_temp_low <= parameters.target_temp_high
end

function M.registerTimings(operations)
  for domain, actions in pairs(enabled) do
    for action in pairs(actions) do
      operations["request." .. domain .. "." .. action] = true
    end
  end
  operations["request.climate.set_temperature"] = true
end

return M
