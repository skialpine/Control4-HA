-- Home Assistant Connection's settings: which saved connection applies, the
-- address and TLS material it names, carrying an earlier driver's connection
-- into the current form, and which properties Composer shows.
local Connection = require("ha.connection")
local persist = require("lib.persist")
local trust = require("ha.trust-certificate")

local M = {}

M.DISCOVERED_PORT = "HA.DiscoveredPort"

-- Choose one complete credential namespace. Never pair a token from one
-- configuration with the address from another.
local function legacySettings()
  return (Properties["Home Assistant URL"] or "") ~= "" or (Properties["Long Lived Access Token"] or "") ~= ""
end

local function conflictingSettings()
  return legacySettings()
    and (
      (Properties["HA URL"] or "") ~= ""
      or (Properties["HA Host"] or "") ~= ""
      or (Properties["HA Token"] or "") ~= ""
    )
end

local function splitSettings()
  return (Properties["HA URL"] or "") == "" and (not legacySettings() or conflictingSettings())
end

local function hostOrigin()
  local host = Properties["HA Host"] or ""
  local protocol = Properties["HA Protocol"] or "HTTP"
  local scheme = ({ HTTP = "http", HTTPS = "https" })[protocol]
  if scheme and type(host) == "string" and host:match("^[%w%.%-]+$") then
    return scheme .. "://" .. host, scheme
  end
end

local function splitURL()
  local origin = hostOrigin()
  local port = tostring(Properties["HA Port"] or "")
  if origin and port:match("^%d+$") and tonumber(port) >= 1 and tonumber(port) <= 65535 then
    return origin .. ":" .. port
  end
end

local function refreshDiscoveredPort()
  local saved = persist:get(M.DISCOVERED_PORT, nil, true)
  if type(saved) == "string" and saved ~= splitURL() then
    persist:delete(M.DISCOVERED_PORT)
    if saved:match(":(%d+)$") == tostring(Properties["HA Port"] or "") then
      UpdateProperty("HA Port", "")
    end
  end
end

local function legacyTLS()
  local value = Properties["Use SSL"]
  if type(value) == "string" then
    -- Director 3.4.3 can expose the saved Yes/No list as True/False.
    local mode = value:lower()
    if mode == "yes" or mode == "true" then
      return true
    elseif mode == "no" or mode == "false" then
      return false
    end
  end
end

-- Each piece of TLS material can be pasted, which is kept in driver storage, or
-- named as a file path. A pasted value is used ahead of its path.
local tlsFields = {
  { property = "CA Certificate", kind = "ca", path = "CA Certificate Path", label = "CA certificate" },
  { property = "Client Certificate", kind = "cert", path = "Certificate Path", label = "client certificate" },
  { property = "Client Private Key", kind = "key", path = "Private Key Path", label = "client private key" },
}

local function trustPath(name)
  local file = Properties[name]
  return type(file) == "string" and file ~= "" and file or nil
end

-- Certificate files apply only to HTTPS, as in the original driver.
local function tlsSettings(scheme)
  if scheme ~= "https" then
    return nil, nil
  end
  local files = {}
  for _, field in ipairs(tlsFields) do
    files[field.kind] = trust.path(field.kind) or trustPath(field.path)
  end
  return files.ca, (files.cert or files.key) and { cert = files.cert, key = files.key } or nil
end

-- The content behind a TLS path. A pasted value is always written to the same
-- path, so a search compares content, not paths. Kept in memory only.
local function tlsContent(path, kind)
  if not path then
    return ""
  end
  if trust.managed(path) then
    return trust.stored(kind) or path
  end
  return trust.readFile(path, kind) or path
end

-- A port search is current only for the origin and TLS material it used.
local function tlsKey(origin, ca, client)
  return table.concat({
    origin,
    tlsContent(ca, "ca"),
    tlsContent(client and client.cert, "cert"),
    tlsContent(client and client.key, "key"),
  }, "\n")
end

local function connectionSettings()
  if not legacySettings() then
    local url = splitSettings() and splitURL() or Properties["HA URL"]
    local _, scheme = Connection.authority(url)
    local ca, client = tlsSettings(scheme)
    return url, Properties["HA Token"], ca, client
  end
  local host = Properties["Home Assistant URL"] or ""
  local tls = legacyTLS()
  local url = host ~= "" and ((tls and "https://" or "http://") .. host) or ""
  local token = Properties["Long Lived Access Token"]
  if tls == nil then
    return nil, nil
  end
  if not tls then
    return url, token
  end
  local prefix = Properties["Directory Start Path"] == "Driver" and "./" or "../../../../"
  -- A certificate kept from its file is used before the file's path.
  local function path(name, kind)
    local file = Properties[name]
    return trust.path(kind) or (file and file ~= "" and prefix .. file or nil)
  end
  return url,
    token,
    path("CA Certificate Path", "ca"),
    { cert = path("Certificate Path", "cert"), key = path("Private Key Path", "key") }
end

-- Every Coordinator shows one connection form. Carry an earlier driver's saved
-- connection into it once: a suite prerelease's single HA URL, or a BP
-- Coordinator's address, SSL choice, token and certificate paths. The original
-- fields are cleared only after the new value reads back.
local function moveProperty(from, to, value)
  UpdateProperty(to, value)
  if Properties[to] == value then
    UpdateProperty(from, "")
    return true
  end
end

-- A saved address without a port used the scheme's default port.
local function portFor(port, secure)
  return port ~= "" and port or (secure and "443" or "80")
end

local function carryOver()
  local url = Properties["HA URL"] or ""
  local scheme, host, port = url:match("^(https?)://([%w%.%-]+):?(%d*)/*$")
  if scheme then
    UpdateProperty("HA Protocol", scheme == "https" and "HTTPS" or "HTTP")
    UpdateProperty("HA Port", portFor(port, scheme == "https"))
    persist:delete(M.DISCOVERED_PORT)
    moveProperty("HA URL", "HA Host", host)
  end
  local address = Properties["Home Assistant URL"] or ""
  local tls = legacyTLS()
  -- Each original field moves only into an empty shared field, so two saved
  -- connections are never merged.
  if address ~= "" and tls ~= nil and (Properties["HA Host"] or "") == "" and (Properties["HA URL"] or "") == "" then
    local legacyScheme, rest = address:match("^(https?)://(.*)$")
    local legacyHost, legacyPort = (rest or address):match("^([%w%.%-]+):?(%d*)/*$")
    if legacyHost then
      local secure = legacyScheme and legacyScheme == "https" or not legacyScheme and tls
      if secure then
        -- BP resolved its certificate files from the controller root or its own folder.
        local prefix = Properties["Directory Start Path"] == "Driver" and "./" or "../../../../"
        for _, name in ipairs({ "CA Certificate Path", "Certificate Path", "Private Key Path" }) do
          local file = trustPath(name)
          if file then
            UpdateProperty(name, prefix .. file)
          end
        end
      end
      UpdateProperty("HA Protocol", secure and "HTTPS" or "HTTP")
      UpdateProperty("HA Port", portFor(legacyPort, secure))
      moveProperty("Home Assistant URL", "HA Host", legacyHost)
    end
  end
  local token = Properties["Long Lived Access Token"] or ""
  if token ~= "" and (Properties["HA Token"] or "") == "" then
    moveProperty("Long Lived Access Token", "HA Token", token)
  end
  -- Keep readable certificate and key files the same way as pasted ones.
  for _, field in ipairs(tlsFields) do
    local file = trustPath(field.path)
    if file and Properties[field.property] == "" then
      local pem = trust.readFile(file, field.kind)
      if pem then
        local pasted = pem:gsub("\n", " ")
        UpdateProperty(field.property, pasted)
        if Properties[field.property] == pasted and trust.save(pasted, field.kind) then
          UpdateProperty(field.path, "")
        end
      end
    end
  end
end

local function programmingAddress()
  if conflictingSettings() then
    return nil
  end
  local host = Properties["Home Assistant URL"]
  -- BP publishes host[:port]. Address ownership is independent of the TLS
  -- control and token, which may arrive later during an in-place upgrade.
  local url = host and host ~= "" and ("http://" .. host) or (splitSettings() and splitURL() or Properties["HA URL"])
  local authority = Connection.authority(url)
  return authority
end

local function updatePropertyVisibility()
  local hasLegacySettings = legacySettings()
  local legacySecure = hasLegacySettings and legacyTLS() == true
  local _, scheme = Connection.authority(Properties["HA URL"])
  local split = splitSettings()
  if split then
    scheme = Properties["HA Protocol"] == "HTTPS" and "https" or "http"
  end
  SetPropertyVisible("Status", false)
  -- Director can retain retired properties after an in-place update.
  for _, name in ipairs({ "Switch driver migration", "Debug Print" }) do
    if Properties[name] ~= nil then
      SetPropertyVisible(name, false)
    end
  end
  SetPropertyVisible("HA Version", (Properties["HA Version"] or "") ~= "")
  SetPropertyVisible("HA URL", not split and (not hasLegacySettings or conflictingSettings()))
  SetPropertyVisible("HA Token", not hasLegacySettings or conflictingSettings())
  for _, name in ipairs({ "HA Host", "HA Protocol", "HA Port" }) do
    SetPropertyVisible(name, split)
  end
  for _, name in ipairs({ "Home Assistant URL", "Long Lived Access Token", "Use SSL" }) do
    SetPropertyVisible(name, hasLegacySettings)
  end
  SetPropertyVisible("Directory Start Path", legacySecure)
  -- Certificate files are offered on every HTTPS connection. A saved path stays
  -- visible for correction even after a change to the address.
  for _, name in ipairs({
    "CA Certificate",
    "CA Certificate Path",
    "Client Certificate",
    "Certificate Path",
    "Client Private Key",
    "Private Key Path",
  }) do
    if Properties[name] ~= nil then
      SetPropertyVisible(name, legacySecure or not hasLegacySettings and (scheme == "https" or trustPath(name) ~= nil))
    end
  end
  for _, name in ipairs({ "Driver Version", "Log Level", "Log Mode", "Latency Diagnostics" }) do
    SetPropertyVisible(name, true)
  end
end

M.tlsFields = tlsFields
M.legacySettings = legacySettings
M.conflictingSettings = conflictingSettings
M.splitSettings = splitSettings
M.hostOrigin = hostOrigin
M.splitURL = splitURL
M.refreshDiscoveredPort = refreshDiscoveredPort
M.legacyTLS = legacyTLS
M.tlsSettings = tlsSettings
M.tlsKey = tlsKey
M.connectionSettings = connectionSettings
M.carryOver = carryOver
M.programmingAddress = programmingAddress
M.updatePropertyVisibility = updatePropertyVisibility

return M
