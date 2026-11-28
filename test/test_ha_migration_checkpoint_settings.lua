-- A migration checkpoint saved before family settings keeps its reviewed Light settings.
local T = require("testlib")
local codec = require("ha.codec")
local persist = require("lib.persist")
local Upgrade = require("ha.switch-upgrade")

local reviewed = { kind = "Color and white temperature", format = "HS", range = true }
persist:set(
  "HA.SwitchUpgrade.v1",
  codec.encode(codec.object({
    token = "saved",
    records = codec.array({
      codec.object({
        phase = "prepared",
        source = codec.object({ id = 51, family = "light" }),
        lightSettings = codec.object(reviewed),
      }),
    }),
  })),
  true
)

T.section("A checkpoint from before family settings restores its reviewed settings")
local upgrade = Upgrade.new({}, function() end)
local record = upgrade.batch.records[1]
T.eq("the reviewed settings move to the current field", record.settings, reviewed)
T.eq("the old field is not kept", record.lightSettings, nil)

T.section("A current checkpoint is left as it is")
persist:set(
  "HA.SwitchUpgrade.v1",
  codec.encode(codec.object({
    token = "current",
    records = codec.array({
      codec.object({
        phase = "prepared",
        source = codec.object({ id = 52, family = "blinds" }),
        settings = codec.object({ ["Control method"] = "Tilt" }),
      }),
    }),
  })),
  true
)
upgrade = Upgrade.new({}, function() end)
T.eq("family settings are unchanged", upgrade.batch.records[1].settings, { ["Control method"] = "Tilt" })

persist:delete("HA.SwitchUpgrade.v1")
T.finish()
