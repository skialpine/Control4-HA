-- The actions a Home Assistant media player reports it supports, as the bits of
-- its supported_features, for Media Player and its app launching.
local bit = require("bit")

local M = {}

M.bits = {
  media_pause = 1,
  media_seek = 2,
  volume_set = 4,
  volume_mute = 8,
  media_previous_track = 16,
  media_next_track = 32,
  turn_on = 128,
  turn_off = 256,
  play_media = 512,
  -- Home Assistant steps the volume of a player that reports either.
  volume_up = 1028,
  volume_down = 1028,
  select_source = 2048,
  media_stop = 4096,
  clear_playlist = 8192,
  media_play = 16384,
  shuffle_set = 32768,
  select_sound_mode = 65536,
  repeat_set = 262144,
  browse_media = 131072,
  join = 524288,
  unjoin = 524288,
  media_enqueue = 2097152,
  search_media = 4194304,
}

-- Whether the player's decoded state reports the action.
function M.has(state, action)
  return state ~= nil and bit.band(state.features or 0, M.bits[action]) ~= 0
end

return M
