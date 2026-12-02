-- A Home Assistant address. Device drivers need only this check, so it lives
-- apart from the connection, which only the Coordinator carries.
local M = {}

-- This helper's URL parser supports DNS names and IPv4, not IPv6 literals.
-- Accept an origin only: redirects, embedded credentials and proxy paths must
-- never silently move authentication to another destination.
function M.authority(url)
  local scheme, authority
  if type(url) == "string" then
    scheme, authority = url:match("^(https?)://([^/]+)/*$")
  end
  if not scheme or authority:find("[^%w%.:%-]") then
    return nil,
      "Check HA URL. Enter an address such as http://homeassistant.local:8123 without credentials or a page path."
  end
  local host, port = authority:match("^([%w%.%-]+):(%d+)$")
  if not host then
    host = authority:match("^[%w%.%-]+$")
  end
  if not host or (port and (tonumber(port) < 1 or tonumber(port) > 65535)) then
    return nil, "Check the host and port in HA URL. For IPv6, enter the host name."
  end
  return authority, scheme
end

return M
