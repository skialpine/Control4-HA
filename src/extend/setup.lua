-- Correlate a reply with the page and the driver lifetime that requested it.
local M = {}
local page = require("lib.ui.page")
local pageParams = require("lib.ui.page-params")
function M.commands(current)
  local function register(command, answer, handler)
    UIR.suppressDebug[command] = true
    UIR[command] = function(raw)
      local params = pageParams(raw)
      if type(params.request) ~= "string" or #params.request < 1 or #params.request > 96 then
        return
      end
      local owner = current()
      local function done(response)
        if owner ~= current() then
          return
        end
        response.request = params.request
        page.send(answer, response)
      end
      if not owner then
        done({ error = "Setup is unavailable. Check Driver Status in Properties, then try again." })
        return
      end
      handler(owner, params, done)
    end
  end
  return register
end
-- Adapters supply a fresh authoritative inventory and verify source ownership.
function M.reviewedRepair(request, revision, missing)
  if
    request.confirmed ~= true
    or not revision
    or request.revision ~= revision
    or type(request.id) ~= "string"
    or request.id == ""
    or request.id == request.old
  then
    return nil
  end
  for _, row in ipairs(missing) do
    if row.device == request.device and row.old == request.old and row.family == request.family then
      return row
    end
  end
end

return M
