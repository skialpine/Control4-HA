local T = require("testlib")
local states = require("ha.migration-states")

T.section("Migration states are named once and a misspelled name fails loudly")
T.eq("a phase reads back as its saved string", states.phase.scene_transfer, "scene_transfer")
T.eq("the Legacy HA origin keeps its saved string", states.origin.legacy, "Legacy HA")
T.eq("a replacement status keeps the string sent between drivers", states.replacement.matching, "matching")
T.raises("a replacement reports only its own selection, never a saved reservation", function()
  return states.replacement.reserved
end, "reserved")
for kind, name in pairs({ phase = "cutovr", origin = "legacyHA", replacement = "redy" }) do
  T.raises("reading the unknown " .. kind .. " " .. name .. " raises an error naming it", function()
    return states[kind][name]
  end, name)
end

T.finish()
