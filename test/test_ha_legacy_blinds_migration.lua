-- Legacy Blind assessment, connection destinations and settings carried to the suite Blinds driver.
local T = require("testlib")
local fixtures = require("ha_fixtures")
local assessment = require("ha.migration-assessment")
local legacyProfile = require("ha.legacy-driver-profile")
local identity = require("ha.legacy-identity")

local file = identity.file("blind")
local devices = {
  [90] = {
    roomId = 4,
    roomName = "Study",
    deviceName = "Study blind driver",
    driverFileName = file,
    proxies = { [91] = { driverFileName = "blind.c4i", deviceName = "Study blind" } },
  },
}
local metadata = { manufacturer = "Home Assistant", model = "Home Assistant Blind", version = "20261008" }
local properties = {
  ["Device Address Selection"] = "Manual",
  ["Entity ID"] = "cover.study",
  ["Control Method"] = "Tilt",
  ["Blind Type"] = "Non-Positional",
}
local bindings = {
  [5] = { "HOMEASSISTANT_DEVICES", false },
  [5001] = { "BLIND", true },
  [90] = { "BUTTON_LINK", true },
  [91] = { "RELAY", true },
  [92] = { "CONTACT_SENSOR", true },
  [93] = { "CONTACT_SENSOR", true },
}
fixtures.project({ [90] = { row = devices[90], metadata = metadata, properties = properties, bindings = bindings } })

T.section("A legacy Blind is assessed for staged replacement")
local blind = assessment.assess(91, { skipPrograms = true })
T.truthy("its declared connections and blind proxy are recognized", blind and blind.interfaces)
T.eq("it keeps its family, saved target and room", { blind.family, blind.entity, blind.room_id }, {
  "blinds",
  "cover.study",
  4,
})
T.eq("step-by-step, relay and both contacts land on the suite ports", {
  assessment.destination(90, blind).new,
  assessment.destination(91, blind).new,
  assessment.destination(92, blind).new,
  assessment.destination(93, blind).new,
}, { 203, 4, 2, 3 })

T.section("A connection on one of the original's proxies takes that proxy's role")
local blindProfile = legacyProfile.byFile(file)
blindProfile.proxyBindings = { ["blind.c4i"] = { [300] = { class = "BUTTON_LINK", new = 301 } } }
T.eq("a proxy's connection maps through the proxy's roles", assessment.destination(300, blind, 91).new, 301)
T.eq("the same port on the driver itself has no role", assessment.destination(300, blind), nil)
T.eq("a driver port named on its proxy is not taken as the driver's", assessment.destination(91, blind, 91), nil)
T.eq("a device that is not one of its proxies has no role", assessment.destination(300, blind, 77), nil)
blindProfile.proxyBindings = nil
T.eq("a proxy without listed roles keeps nothing", assessment.destination(300, blind, 91), nil)

T.section("Saved settings map to the suite Blinds properties")
T.eq("Tilt and Non-Positional carry over", blind.settings, {
  ["Control method"] = "Tilt",
  ["Position control"] = "Open and close",
})
T.eq("the review shows the original values", blind.settingsOriginal, {
  ["Control Method"] = "Tilt",
  ["Blind Type"] = "Non-Positional",
})
local profile = legacyProfile.forSource(blind)
local defaults, mapped = legacyProfile.familySettings({ ["Control Method"] = "Auto Detect" }, profile)
T.eq("default settings need no staging", { defaults, mapped }, { nil, true })
defaults, mapped =
  legacyProfile.familySettings({ ["Control Method"] = "Default", ["Blind Type"] = "Positional" }, profile)
T.eq("Default lift and Positional map to their suite names", defaults, {
  ["Control method"] = "Lift",
  ["Position control"] = "Positional",
})
properties["Blind Type"] = "Venetian"
local unknown = assessment.assess(91, { skipPrograms = true })
T.eq("an unrecognized saved setting is not guessed", { unknown.settings, unknown.settingsMapped }, { nil, false })
properties["Blind Type"] = "Non-Positional"

T.section("A legacy Blind on a garage door moves to Garage Door")
properties["Entity ID"] = "cover.garage_door"
assessment.setFamilyCheck(function(entity, family)
  return family == "garage" and entity == "cover.garage_door"
end)
local door = assessment.assess(91, { skipPrograms = true })
T.eq("its garage door selects the Garage Door family", { door.family, door.entity }, {
  "garage",
  "cover.garage_door",
})
T.truthy("its connections and blind proxy are still recognized", door.interfaces)
T.eq("step-by-step, relay and both contacts land on the Garage Door ports", {
  assessment.destination(90, door).new,
  assessment.destination(91, door).new,
  assessment.destination(92, door).new,
  assessment.destination(93, door).new,
}, { 203, 1, 2, 3 })
T.eq("blind settings do not apply to a garage door", { door.settings, door.settingsMapped }, { nil, true })
local source = { id = 90, origin = blind.origin, file = file, family = "garage", proxies = { { id = 91 } } }
T.eq("the blind proxy's open, closed, opening and closing events move to the door events", {
  legacyProfile.replacementEvent(source, { device = 91, event = 1 }),
  legacyProfile.replacementEvent(source, { device = 91, event = 2 }),
  legacyProfile.replacementEvent(source, { device = 91, event = 8 }),
  legacyProfile.replacementEvent(source, { device = 91, event = 9 }),
}, { { event = 1000 }, { event = 1001 }, { event = 1002 }, { event = 1003 } })
T.eq(
  "a blind event with no door equivalent has no target",
  legacyProfile.replacementEvent(source, { device = 91, event = 6 }),
  nil
)
T.eq(
  "State Unavailable moves to Door became unavailable",
  legacyProfile.replacementEvent(source, { device = 90, event = 1 }),
  { event = 1004 }
)
T.eq("a legacy Blind can move to Blinds or Garage Door", legacyProfile.families(blind), { "blinds", "garage" })
assessment.setFamilyCheck(nil)
properties["Entity ID"] = "cover.study"
T.eq("without a garage door it stays a Blind", assessment.assess(91, { skipPrograms = true }).family, "blinds")

T.section("Quick Setup finds a legacy Blind's garage door before the Migration page opens")
do
  -- Like the Coordinator's catalog, it finds nothing until Home Assistant's
  -- device lists are verified.
  local catalog = { loaded = false }
  function catalog:hasVerifiedSnapshot()
    return self.loaded
  end
  function catalog:exactLoadChoice(entity, family)
    if not self:hasVerifiedSnapshot() then
      return nil
    end
    return family == "garage" and entity == "cover.garage_door" and {} or nil
  end
  local hub = {
    catalogFor = function()
      return catalog
    end,
  }
  -- The Coordinator installs its pages when it loads; nothing opens them here.
  require("ha.switch-upgrade-page").install(function()
    return hub
  end)
  properties["Entity ID"] = "cover.garage_door"
  T.eq(
    "until the device lists are loaded, a garage door still reports Blind",
    assessment.assess(91, { skipPrograms = true }).family,
    "blinds"
  )
  catalog.loaded = true
  T.eq("the garage door selects Garage Door", assessment.assess(91, { skipPrograms = true }).family, "garage")
  properties["Entity ID"] = "cover.study"
  T.eq("a window blind stays a Blind", assessment.assess(91, { skipPrograms = true }).family, "blinds")
  assessment.setFamilyCheck(nil)
end

T.section("Anything the profile does not declare blocks automatic migration")
bindings[94] = { "BUTTON_LINK", true }
T.falsy(
  "an undeclared connection leaves the original for review",
  assessment.assess(91, { skipPrograms = true }).interfaces
)
bindings[94] = nil

T.section("The suite Blinds driver stages and verifies reviewed settings")
Properties["Control method"], Properties["Position control"] = "Automatic", "Automatic"
function C4:UpdateProperty(name, value)
  Properties[name] = value
end
local adapter = require("ha.blinds-adapter").new()
local settings = { ["Control method"] = "Tilt", ["Position control"] = "Open and close" }
T.falsy("settings are not yet in place", adapter.verifyMigrationSettings("cover.study", settings))
local staged
adapter.stageMigrationSettings("cover.study", settings, function(applied)
  staged = applied
end)
T.truthy("staging reports success", staged)
T.eq("both properties now hold the reviewed values", {
  Properties["Control method"],
  Properties["Position control"],
}, { "Tilt", "Open and close" })
T.truthy("the readback verifies the same settings", adapter.verifyMigrationSettings("cover.study", settings))
local refused = {}
for label, case in pairs({
  ["another domain"] = { "light.study", settings },
  ["an undeclared property"] = { "cover.study", { ["Entity ID"] = "cover.other" } },
  ["an undeclared choice"] = { "cover.study", { ["Control method"] = "Sideways" } },
  ["an empty set"] = { "cover.study", {} },
}) do
  adapter.stageMigrationSettings(case[1], case[2], function(applied)
    refused[label] = applied
  end)
end
T.eq("invalid settings are refused without writing", refused, {
  ["another domain"] = false,
  ["an undeclared property"] = false,
  ["an undeclared choice"] = false,
  ["an empty set"] = false,
})
T.eq("refused settings leave the staged values", Properties["Control method"], "Tilt")
adapter:destroy()
Properties["Control method"], Properties["Position control"] = nil, nil

T.finish()
