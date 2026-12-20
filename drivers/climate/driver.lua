-- Independently authored suite entry point; AGPL-3.0.
require("ha.device-driver").install("climate", require("ha.climate-adapter").new)

function EC.Show_Only_in_This_Room()
  KeepOnlyInThisRoom()
end
