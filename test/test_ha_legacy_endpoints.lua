local T = require("testlib")
local legacy = require("ha.legacy-driver-profile")
local endpoints = require("ha.legacy-endpoints")

T.section("Only legacy drivers without a migration profile are listed")
T.truthy("the legacy Alarm has a migration profile", legacy.contains(require("ha.legacy-identity").file("alarm")))
for listed in endpoints.files():gmatch("[^,]+") do
  T.falsy(listed .. " has no migration profile", legacy.contains(listed))
end

T.section("Quick Setup's review list and the original wire accept the same released originals")
do
  local originals = require("ha.legacy-originals")
  local services = require("ha.legacy-services")
  local data = {}
  function C4:GetDeviceData(_, key)
    return data[key]
  end
  function C4:GetDeviceID()
    return 10
  end
  function GetDeviceProperties()
    return {}
  end
  function GetDeviceBindings()
    return {}
  end
  function C4:GetBoundProviderDevice()
    return 0
  end
  local listed = {}
  for file in endpoints.files():gmatch("[^,]+") do
    listed[file] = true
  end
  local disagreements, reviewed = {}, 0
  for model, row in pairs(originals.models) do
    local files = { originals.file(model) }
    for file in pairs(row.variants or {}) do
      files[#files + 1] = file
    end
    for _, file in ipairs(files) do
      for version = 100, 111 do
        data = { model = model, manufacturer = "BP", version = tostring(version) }
        local wire = services.family(file, model, "BP", version) == model
        local review = endpoints.inspect(5, file) ~= nil
        reviewed = reviewed + (review and 1 or 0)
        if (row.family ~= nil) ~= (listed[file] == true) or (row.family and review ~= wire) then
          disagreements[#disagreements + 1] = file .. "@" .. version
        end
      end
    end
  end
  T.eq("no listed original is accepted by one and refused by the other", { disagreements, reviewed }, { {}, 15 })
  T.eq(
    "the Fan's 9-speed original is released at 104",
    services.family("HA.Fan.9-speed.c4z", "HA Fan", "BP", 104),
    "HA Fan"
  )
  T.eq("its 3-speed original is not", services.family("HA.Fan.3-speed.c4z", "HA Fan", "BP", 104), nil)
end

T.finish()
