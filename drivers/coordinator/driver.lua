-- Independently authored suite entry point; AGPL-3.0.
DRIVER_GITHUB_REPO = "skialpine/Control4-HA"

local foundation = require("ha.foundation")
local Connection = require("ha.connection")
local PortDiscovery = require("ha.port-discovery")
local Hub = require("ha.hub")
local Legacy = require("ha.legacy-coordinator")
local deviceData = require("ha.device-data")
local log = require("lib.logging")
local persist = require("lib.persist")
local codec = require("ha.codec")
local metrics = require("ha.performance").shared
local Commissioning = require("ha.commissioning")
local trust = require("ha.trust-certificate")
local commissionPage = require("ha.commission-page")
local notifications = require("ha.notifications")
local driverFilenames = require("lib.driver-filenames")
local githubUpdater = require("lib.github-updater")
local updateSettings = require("lib.update-settings")
local carriedDrivers = require("ha.carried-drivers")
local connection
local hub
local legacy
commissionPage.install(function()
  return hub
end)
require("ha.switch-upgrade-page").install(function()
  return hub
end)
local ready = false
local observedAddress = false
local portSearch
local DISCOVERED_PORT = "HA.DiscoveredPort"
local APPLY_TIMER = "HA.Coordinator.Configure"
local CONNECTED_EVENT, DISCONNECTED_EVENT = 1, 2
local connectionStatus = {
  connecting = "Connecting to Home Assistant…",
  authenticating = "Signing in to Home Assistant…",
  connected = "Connected to Home Assistant. Open Quick Setup to add devices.",
  rejected = "Home Assistant rejected the access token. Replace it in Properties.",
  retrying = "Reconnecting to Home Assistant. If this continues, check the connection settings in Properties and the controller’s network connection.",
}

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

local function cancelPortSearch()
  local current = portSearch
  portSearch = nil
  if current and current.cancel then
    current.cancel()
  end
end

local function refreshDiscoveredPort()
  local saved = persist:get(DISCOVERED_PORT, nil, true)
  if type(saved) == "string" and saved ~= splitURL() then
    persist:delete(DISCOVERED_PORT)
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
    persist:delete(DISCOVERED_PORT)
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

local function publishConfiguredAddress()
  local address = programmingAddress()
  if address then
    foundation.publishAddress(address)
    observedAddress = true
  elseif
    observedAddress
    and (Properties["Home Assistant URL"] or "") == ""
    and (Properties["HA URL"] or "") == ""
    and (not legacySettings() or (Properties["HA Host"] or "") == "")
  then
    -- An address that was present on this load is no longer configured. At startup
    -- missing properties are not evidence that a saved variable was cleared.
    foundation.publishAddress("")
    observedAddress = false
  end
end

local legacyStatus = {
  connecting = "Connecting...",
  authenticating = "Waiting for Auth...",
  connected = "Connected",
  retrying = "Waiting to retry connection...",
  rejected = "Disconnected",
  disconnected = "Disconnected",
  unconfigured = "Disconnected",
}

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

local function setupStatus(message)
  connection:configure(nil, nil)
  UpdateProperty("Driver Status", message)
end

local function apply()
  if ready and connection then
    if not pcall(carryOver) then
      log:warn("Could not carry the earlier connection settings over; check the connection in Properties")
    end
    updatePropertyVisibility()
    local ok = pcall(function()
      local function stop(message)
        cancelPortSearch()
        connection:configure(nil, nil)
        UpdateProperty("Driver Status", message)
      end
      for _, field in ipairs(tlsFields) do
        local saved, reason = trust.save(Properties[field.property], field.kind)
        if not saved then
          return stop(
            reason == "encrypted" and ("%s is encrypted. Paste the unencrypted %s."):format(field.property, field.label)
              or ("%s is not a PEM %s. Paste the full text including its BEGIN and END lines."):format(
                field.property,
                field.label
              )
          )
        end
      end
      if not legacySettings() and Properties["HA Protocol"] == "HTTPS" then
        for _, field in ipairs(tlsFields) do
          local missing = not trust.stored(field.kind) and trust.missingDriverFile(Properties[field.path])
          if missing then
            return stop(
              ("%s %s is not in the driver's folder. A driver update replaces that folder. Paste the %s into %s, or move the file outside the driver's folder."):format(
                field.path,
                missing,
                field.label,
                field.property
              )
            )
          end
        end
      end
      if not legacySettings() and splitSettings() then
        refreshDiscoveredPort()
      end
      publishConfiguredAddress()
      if conflictingSettings() then
        cancelPortSearch()
        connection:configure(nil, nil)
        UpdateProperty(
          "Driver Status",
          "Two Home Assistant connections are saved. Clear the address and token for the connection you no longer use."
        )
      elseif legacySettings() and (Properties["Long Lived Access Token"] or "") ~= "" and legacyTLS() == nil then
        cancelPortSearch()
        connection:configure(nil, nil)
        UpdateProperty("Driver Status", "In Properties, set Use SSL to Yes for HTTPS or No for HTTP.")
      elseif not legacySettings() and splitSettings() then
        local origin, scheme = hostOrigin()
        local port = tostring(Properties["HA Port"] or "")
        if origin and port == "" then
          local ca, client = tlsSettings(scheme)
          local _, clientProblem = Connection.clientTLS(scheme, client)
          local key = tlsKey(origin, ca, client)
          -- A search under way for these settings keeps running; a finished
          -- one runs again, so a fixed network or host can be found.
          if portSearch and portSearch.key == key and not portSearch.finished then
            return
          end
          cancelPortSearch()
          if clientProblem then
            connection:configure(nil, nil)
            return UpdateProperty("Driver Status", clientProblem)
          end
          local search = { key = key }
          portSearch = search
          setupStatus("Checking common ports for Home Assistant…")
          search.cancel = PortDiscovery.search(origin, scheme, ca, client, function(found, matches)
            if
              not ready
              or portSearch ~= search
              or hostOrigin() ~= origin
              or not splitSettings()
              or legacySettings()
              or (Properties["HA Port"] or "") ~= ""
              or tlsKey(origin, tlsSettings(scheme)) ~= key
            then
              return
            end
            search.finished = true
            if found then
              UpdateProperty("HA Port", tostring(found))
              if tostring(Properties["HA Port"]) == tostring(found) then
                persist:set(DISCOVERED_PORT, origin .. ":" .. found, true)
                apply()
              else
                UpdateProperty("Driver Status", "Enter HA Port in Properties.")
              end
            else
              UpdateProperty(
                "Driver Status",
                matches > 1 and "Enter HA Port. More than one port answered."
                  or "Enter HA Port or check HA Protocol. No common port answered."
              )
            end
          end)
        else
          cancelPortSearch()
          if not origin then
            setupStatus("Enter the Home Assistant hostname or IP address in HA Host.")
          elseif not splitURL() then
            setupStatus("Enter a port from 1 to 65535 in HA Port, or clear it to check common ports.")
          elseif (Properties["HA Token"] or "") == "" then
            setupStatus("Enter your Home Assistant access token in HA Token.")
          else
            connection:configure(connectionSettings())
          end
        end
      else
        cancelPortSearch()
        connection:configure(connectionSettings())
      end
    end)
    if not ok then
      -- Never let the generic property dispatcher print the property value on
      -- failure. The token exists only in Composer's protected property and the
      -- active connection; it is not copied into values or diagnostics.
      connection:destroy()
      UpdateProperty("Driver Status", "Connection setup failed. Reload Home Assistant Connection.")
    end
  end
end

local function configureSoon(property)
  if ready then
    -- Discovery writes without a property callback. A callback for this field
    -- is an explicit installer edit, even when the port number stays the same.
    if property == "HA Port" then
      persist:delete(DISCOVERED_PORT)
    end
    SetTimer(APPLY_TIMER, 250, apply)
  end
end

for _, name in ipairs({
  "HA URL",
  "HA Host",
  "HA Protocol",
  "HA Port",
  "HA Token",
  "CA Certificate Path",
  "CA Certificate",
  "Client Certificate",
  "Client Private Key",
  "Home Assistant URL",
  "Long Lived Access Token",
  "Use SSL",
  "Directory Start Path",
  "Certificate Path",
  "Private Key Path",
}) do
  OPC.suppressDebug[name] = true
  OPC[name:gsub("%W+", "_")] = function()
    -- Generic handler errors include the original value. Keep that boundary
    -- protected even when timer creation fails on Director.
    if not pcall(configureSoon, name) then
      UpdateProperty("Driver Status", "Connection setup could not start. Reload Home Assistant Connection.")
    end
  end
end

EC.suppressDebug.HA_SUITE_V1 = true
EC.HA_SUITE_V1 = function(params)
  if ready and hub then
    -- A decode error can quote the payload, which carries Home Assistant
    -- state; it is not logged. Any other error reaches the handler error log.
    local decoded, message = pcall(codec.decode, params.PAYLOAD)
    if decoded then
      hub:receive(message)
    else
      log:warn("Home Assistant Connection ignored a suite message it could not read")
    end
  end
end
RFP.suppressDebug[1] = RFP.suppressDebug[1] or {}
RFP.suppressDebug[1].HA_GET_STATE = true
RFP.HA_GET_STATE = function(binding, _, params)
  if ready and legacy then
    legacy:request(binding, params)
  end
end
RFP.suppressDebug[1].HA_RELEASE_STATES = true
RFP.HA_RELEASE_STATES = function(binding, _, params)
  if ready and legacy then
    legacy:release(binding, params)
  end
end
RFP.HA_GET_CONNECTION_STATUS = function(binding)
  if ready and legacy then
    legacy:connectionStatus(binding, true)
  end
end
RFP.suppressDebug[1].HA_CALL_SERVICE = true
RFP.HA_CALL_SERVICE = function(binding, _, params)
  if ready and legacy then
    legacy:service(binding, params)
  end
end

EC.PrintDiagnostics = function()
  if ready and hub then
    print("Home Assistant connection | " .. codec.encode(hub:diagnostics()))
  end
end

EC.PRINT_ENTITY_TABLE = function()
  if ready and hub then
    local list = hub:linkedEntityIds(legacy:linkedEntities())
    print("Linked Home Assistant IDs: " .. #list)
    for _, entity in ipairs(list) do
      print(entity)
    end
  end
end

EC.suppressDebug["Call Service"] = true
EC.suppressDebug.Call_Service = true
-- The Call Service failure Last action shows and the call that made it: a later
-- call's success clears it, an older call's success finishing late does not.
local serviceProblem, serviceCalls = nil, 0
EC.Call_Service = function(params)
  if ready and hub then
    local current = hub
    serviceCalls = serviceCalls + 1
    local call = serviceCalls
    local function report(ok, problem)
      if not ready or current ~= hub then
        return
      elseif not ok then
        serviceProblem = { text = problem, call = call }
        UpdateProperty("Last action", problem)
        SetPropertyVisible("Last action", true)
      elseif serviceProblem and serviceProblem.call < call and Properties["Last action"] == serviceProblem.text then
        -- Only the failure goes: another action's result stays.
        serviceProblem = nil
        UpdateProperty("Last action", "")
        SetPropertyVisible("Last action", false)
      end
    end
    if not pcall(current.programmedService, current, params, report) then
      report(false, "Check the saved Home Assistant action and its selected variables.")
    end
  end
end
-- The Actions tab's commands print why they did nothing before the driver starts.
local NOT_STARTED = "The Coordinator has not started. Check Driver Status, then try again."
EC.PrintServices = function()
  if not (ready and hub) then
    return print(NOT_STARTED)
  end
  hub:services(function(lines, problem)
    if not lines then
      print(problem)
      return
    end
    -- One print: Composer's Lua tab can reorder many separate quick prints.
    print("Home Assistant services: " .. #lines .. "\n" .. table.concat(lines, "\n"))
  end)
end
-- Runs a service from the Actions tab, as Call Service would, so the installer
-- can try it before writing Programming. Data can hold private values, so the
-- parameters are not logged.
EC.suppressDebug.RunService = true
EC.RunService = function(params)
  if not (ready and hub) then
    return print(NOT_STARTED)
  end
  local service = tostring(params.Service or "")
  local function report(ok, problem)
    print(ok and ("Home Assistant ran " .. service .. ".") or problem)
  end
  if not pcall(hub.programmedService, hub, params, report) then
    report(false, "Check Service, Entity ID and Data.")
  end
end
EC.WS_CONNECT = function()
  if ready then
    CancelTimer(APPLY_TIMER)
    cancelPortSearch()
    apply()
  end
end
EC.WS_DISCONNECT = function()
  if ready and connection then
    CancelTimer(APPLY_TIMER)
    cancelPortSearch()
    connection:disconnect()
  end
end
EC.RetrySelected = function()
  if ready and hub then
    local result
    if not hub.online then
      result = "Connect to Home Assistant, then retry linked devices."
    elseif not next(hub.entities) then
      result = "There are no linked devices to retry."
    else
      hub:retry()
      result = "Requested a connection check for linked devices. Open Device Setup on a device to see its status."
    end
    UpdateProperty("Last action", result)
    SetPropertyVisible("Last action", true)
  end
end
OBC[1] = function(_, _, bIsBound, otherDeviceId)
  local span = metrics:start("binding.reconcile")
  if legacy then
    legacy:bindingChanged()
  end
  if hub then
    hub:reconcileBindings(bIsBound == false and tonumber(otherDeviceId) or nil)
  end
  metrics:finish(span, "ok")
end

--- This driver's file name. GetDriverFileName is absent on some controller OS versions.
local function ownFilename()
  return C4.GetDriverFileName and C4:GetDriverFileName() or require("ha.identities").packages.coordinator.file
end

--- The project's Home Assistant Connections, lowest device ID first.
local function coordinatorIds()
  local ids = {}
  for id in pairs(C4:GetDevicesByC4iName(ownFilename()) or {}) do
    table.insert(ids, tointeger(id))
  end
  table.sort(ids)
  return ids
end

--- Installs the drivers this Coordinator carries, which brings the project's devices that run an older one up to date
--- and puts this release's copy of every other file in the driver store.
local function updateCarriedDrivers()
  if Select(coordinatorIds(), 1) ~= C4:GetDeviceID() then
    return
  end
  local carried = {}
  for _, filename in ipairs(driverFilenames) do
    if filename ~= ownFilename() then
      table.insert(carried, filename)
    end
  end
  carriedDrivers.install(carried):next(nil, function(err)
    log:warn("Couldn't install the drivers this Coordinator carries: %s", err)
  end)
end

function OPC.Automatic_Updates(propertyValue)
  log:trace("OPC.Automatic_Updates('%s')", propertyValue)
  if ready then
    updateSettings:share("Automatic Updates", propertyValue)
  end
end

function OPC.Update_Channel(propertyValue)
  log:trace("OPC.Update_Channel('%s')", propertyValue)
  if ready then
    updateSettings:share("Update Channel", propertyValue)
  end
end

--- An update setting changed on another item.
function EC.SET_UPDATE_SETTING(params)
  log:trace("EC.SET_UPDATE_SETTING(%s)", params)
  updateSettings:take(params)
end

-- Action: Update Drivers
function EC.Update_Drivers()
  log:trace("EC.Update_Drivers()")
  log:print("Updating drivers")
  UpdateDrivers(true)
end

--- Update the driver from the GitHub repository.
--- @param forceUpdate? boolean Force the update even if the driver is up to date (optional).
function UpdateDrivers(forceUpdate)
  log:trace("UpdateDrivers(%s)", forceUpdate)
  githubUpdater
    :updateAll(DRIVER_GITHUB_REPO, driverFilenames, Properties["Update Channel"] == "Prerelease", forceUpdate)
    :next(function(updatedDrivers)
      if not IsEmpty(updatedDrivers) then
        log:info("Updated driver(s): %s", table.concat(updatedDrivers, ","))
      else
        log:info("No driver updates available")
      end
    end, function(error)
      log:error("An error occurred updating drivers: %s", error)
    end)
end

function OnDriverInit()
  ready = false
  cancelPortSearch()
  if legacy then
    legacy:destroy()
    legacy = nil
  end
  pcall(CancelTimer, APPLY_TIMER)
  if connection then
    if hub then
      hub:destroy()
    else
      connection:destroy()
    end
    hub = nil
    connection = nil
  end
  local address = programmingAddress()
  observedAddress = address ~= nil
  if not address and type(Variables["HA URL"]) == "string" then
    address = Connection.authority("http://" .. Variables["HA URL"])
  end
  foundation.init("coordinator", address)
end

local function lateInit()
  if foundation.lateInit() then
    cancelPortSearch()
    if legacy then
      legacy:destroy()
    end
    if connection then
      if hub then
        hub:destroy()
      else
        connection:destroy()
      end
    end
    ready = true
    updateCarriedDrivers()
    UpdateProperty("Last action", "")
    SetPropertyVisible("Last action", false)
    notifications.install()
    connection = Connection.new()
    hub = Hub.new(connection, function(device, message)
      SendSecretToDevice(device, "HA_SUITE_V1", { PAYLOAD = codec.encode(message) })
    end)
    legacy = Legacy.new(hub)
    hub.legacy = legacy
    local currentHub, updateHub = hub, connection.onState
    local reportedOnline, everOnline = false, false
    connection.onState = function(state, detail)
      local status = connectionStatus[state] or detail
      if state == "retrying" then
        status = "Reconnecting to Home Assistant. " .. detail:gsub("^HA ", "Home Assistant ")
      end
      if legacySettings() then
        if status:find("Check HA URL.", 1, true) then
          status =
            "Enter the host and port in Home Assistant URL, for example homeassistant.local:8123. Choose HTTPS using Use SSL."
        else
          status = status:gsub("HA URL", "Home Assistant URL"):gsub("HA Token", "Long Lived Access Token")
        end
      end
      UpdateProperty("Driver Status", status)
      UpdateProperty("Status", legacyStatus[state] or "Disconnected")
      if state == "connected" then
        UpdateProperty("HA Version", connection.haVersion or "")
        SetPropertyVisible("HA Version", (connection.haVersion or "") ~= "")
      end
      updateHub(state, detail)
      if legacy then
        if state == "connected" then
          -- Director can publish bindings or consumer receivers after startup.
          -- Retry the boot announcement on HA connection only for missing consumers.
          currentHub:announce(true)
          pcall(legacy.refresh, legacy)
        else
          legacy:bindingChanged()
        end
        pcall(legacy.connectionStatus, legacy, 1)
      end
      -- Use the Hub's state after it handles the transport transition. The
      -- load can retire or lose the socket while handling that transition.
      if ready and hub == currentHub and currentHub.online ~= reportedOnline then
        reportedOnline = currentHub.online
        if not pcall(commissionPage.connectionChanged, reportedOnline) then
          log:warn("Could not notify Quick Setup about the Home Assistant connection")
        end
        local event = reportedOnline and CONNECTED_EVENT or DISCONNECTED_EVENT
        if not pcall(C4.FireEventByID, C4, event) then
          log:warn("Could not publish Home Assistant connection event %d", event)
        end
        -- The first connection after start is not a reconnection.
        if everOnline then
          notifications.connection(reportedOnline)
        end
        everOnline = everOnline or reportedOnline
      end
    end
    hub.commissioning = Commissioning.new(
      hub.catalog,
      function(device, query)
        return hub.transfer:start(device, query)
      end,
      hub.installation,
      function(family)
        return hub:catalogFor(family)
      end
    )
    hub:announce()
    apply()
    SetTimer("UpdateCheck", 30 * ONE_MINUTE, function()
      -- Only the lowest-numbered item checks, worked out each time in case that item was removed
      if Select(coordinatorIds(), 1) == C4:GetDeviceID() and toboolean(Properties["Automatic Updates"]) then
        log:info("Checking for driver update (leader instance)")
        UpdateDrivers()
      end
    end, true)
  end
end

-- Starting reads every suite driver's identity many times; one pass reads each
-- once. startup.ready times the whole start, for the opt-in timing report.
function OnDriverLateInit()
  local span = metrics:start("startup.ready")
  local ok, err = pcall(deviceData.pass, lateInit)
  metrics:finish(span, ok and "ok" or "failed")
  if not ok then
    error(err, 0)
  end
end

function OnDriverDestroyed()
  foundation.destroy()
  ready = false
  cancelPortSearch()
  if legacy then
    legacy:destroy()
    legacy = nil
  end
  pcall(CancelTimer, APPLY_TIMER)
  if connection then
    if hub then
      hub:destroy()
    else
      connection:destroy()
    end
    hub = nil
    connection = nil
  end
end
