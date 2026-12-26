-- HA Extend Connector: applies the connection settings, starts the
-- connection, Hub and older-driver gateway, and stops them again.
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
local settings = require("ha.coordinator-settings")
local updateSettings = require("lib.update-settings")
local updates = require("extend.updates").new(DRIVER_GITHUB_REPO, {
  file = require("ha.identities").packages.coordinator.file,
  updater = require("ha.rename-updater"),
})

-- The live state the commands share: `ready` once started, then the connection,
-- Hub and older-driver gateway, and any port search under way.
local S = { ready = false, APPLY_TIMER = "HA.Coordinator.Configure" }
commissionPage.install(function()
  return S.hub
end)
require("ha.switch-upgrade-page").install(function()
  return S.hub
end)
local observedAddress = false
local CONNECTED_EVENT, DISCONNECTED_EVENT = 1, 2
local connectionStatus = {
  connecting = "Connecting to Home Assistant…",
  authenticating = "Signing in to Home Assistant…",
  connected = "Connected to Home Assistant. Open Quick Setup to add devices.",
  rejected = "Home Assistant rejected the access token. Replace it in Properties.",
  retrying = "Reconnecting to Home Assistant. If this continues, check the connection settings in Properties and the controller’s network connection.",
}

function S.cancelPortSearch()
  local current = S.portSearch
  S.portSearch = nil
  if current and current.cancel then
    current.cancel()
  end
end

local function publishConfiguredAddress()
  local address = settings.programmingAddress()
  if address then
    foundation.publishAddress(address)
    observedAddress = true
  elseif
    observedAddress
    and (Properties["Home Assistant URL"] or "") == ""
    and (Properties["HA URL"] or "") == ""
    and (not settings.legacySettings() or (Properties["HA Host"] or "") == "")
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

local function setupStatus(message)
  S.connection:configure(nil, nil)
  UpdateProperty("Driver Status", message)
end

function S.apply()
  if S.ready and S.connection then
    if not pcall(settings.carryOver) then
      log:warn("Could not carry the earlier connection settings over; check the connection in Properties")
    end
    settings.updatePropertyVisibility()
    local ok = pcall(function()
      local function stop(message)
        S.cancelPortSearch()
        S.connection:configure(nil, nil)
        UpdateProperty("Driver Status", message)
      end
      local function connect()
        local url, token, ca, client, problem = settings.connectionSettings()
        if problem then
          return stop(problem)
        end
        S.connection:configure(url, token, ca, client)
      end
      for _, field in ipairs(settings.tlsFields) do
        local saved, reason = trust.save(Properties[field.property], field.kind)
        if reason == "cleanup" then
          return stop(
            ("Could not remove the %s file. In Actions, choose Connect to Home Assistant to retry."):format(field.label)
          )
        end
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
      if not settings.legacySettings() and Properties["HA Protocol"] == "HTTPS" then
        for _, field in ipairs(settings.tlsFields) do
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
      if not settings.legacySettings() and settings.splitSettings() then
        settings.refreshDiscoveredPort()
      end
      publishConfiguredAddress()
      if settings.conflictingSettings() then
        S.cancelPortSearch()
        S.connection:configure(nil, nil)
        UpdateProperty(
          "Driver Status",
          "Two Home Assistant connections are saved. Clear the address and token for the connection you no longer use."
        )
      elseif
        settings.legacySettings()
        and (Properties["Long Lived Access Token"] or "") ~= ""
        and settings.legacyTLS() == nil
      then
        S.cancelPortSearch()
        S.connection:configure(nil, nil)
        UpdateProperty("Driver Status", "In Properties, set Use SSL to Yes for HTTPS or No for HTTP.")
      elseif not settings.legacySettings() and settings.splitSettings() then
        local origin, scheme = settings.hostOrigin()
        local port = tostring(Properties["HA Port"] or "")
        if origin and port == "" then
          local ca, client, problem = settings.tlsSettings(scheme)
          if problem then
            return stop(problem)
          end
          local _, clientProblem = Connection.clientTLS(scheme, client)
          local key = settings.tlsKey(origin, ca, client)
          -- A search under way for these settings keeps running; a finished
          -- one runs again, so a fixed network or host can be found.
          if S.portSearch and S.portSearch.key == key and not S.portSearch.finished then
            return
          end
          S.cancelPortSearch()
          if clientProblem then
            S.connection:configure(nil, nil)
            return UpdateProperty("Driver Status", clientProblem)
          end
          local search = { key = key }
          S.portSearch = search
          setupStatus("Checking common ports for Home Assistant…")
          search.cancel = PortDiscovery.search(origin, scheme, ca, client, function(found, matches)
            if
              not S.ready
              or S.portSearch ~= search
              or settings.hostOrigin() ~= origin
              or not settings.splitSettings()
              or settings.legacySettings()
              or (Properties["HA Port"] or "") ~= ""
            then
              return
            end
            local currentCa, currentClient, failure = settings.tlsSettings(scheme)
            if failure then
              return stop(failure)
            end
            if settings.tlsKey(origin, currentCa, currentClient) ~= key then
              return
            end
            search.finished = true
            if found then
              UpdateProperty("HA Port", tostring(found))
              if tostring(Properties["HA Port"]) == tostring(found) then
                persist:set(settings.DISCOVERED_PORT, origin .. ":" .. found, true)
                S.apply()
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
          S.cancelPortSearch()
          if not origin then
            setupStatus("Enter the Home Assistant hostname or IP address in HA Host.")
          elseif not settings.splitURL() then
            setupStatus("Enter a port from 1 to 65535 in HA Port, or clear it to check common ports.")
          elseif (Properties["HA Token"] or "") == "" then
            setupStatus("Enter your Home Assistant access token in HA Token.")
          else
            connect()
          end
        end
      else
        S.cancelPortSearch()
        connect()
      end
    end)
    if not ok then
      -- Never let the generic property dispatcher print the property value on
      -- failure. The token exists only in Composer's protected property and the
      -- active connection; it is not copied into values or diagnostics.
      S.connection:destroy()
      UpdateProperty("Driver Status", "Connection setup failed. Reload HA Extend Connector.")
    end
  end
end

local function configureSoon(property)
  if S.ready then
    -- Discovery writes without a property callback. A callback for this field
    -- is an explicit installer edit, even when the port number stays the same.
    if property == "HA Port" then
      persist:delete(settings.DISCOVERED_PORT)
    end
    SetTimer(S.APPLY_TIMER, 250, S.apply)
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
      UpdateProperty("Driver Status", "Connection setup could not start. Reload HA Extend Connector.")
    end
  end
end

-- Stops the port search, the pending settings change, and the connection with
-- its Hub and older-driver gateway.
local function stop()
  S.ready = false
  S.cancelPortSearch()
  if S.legacy then
    S.legacy:destroy()
    S.legacy = nil
  end
  pcall(CancelTimer, S.APPLY_TIMER)
  if S.connection then
    if S.hub then
      S.hub:destroy()
    else
      S.connection:destroy()
    end
    S.hub = nil
    S.connection = nil
  end
end

function OnDriverInit()
  stop()
  local address = settings.programmingAddress()
  observedAddress = address ~= nil
  if not address and type(Variables["HA URL"]) == "string" then
    address = Connection.authority("http://" .. Variables["HA URL"])
  end
  foundation.init("coordinator", address)
end

local function lateInit()
  if foundation.lateInit() then
    stop()
    S.ready = true
    require("lib.embedded"):install()
    UpdateProperty("Last action", "")
    SetPropertyVisible("Last action", false)
    notifications.install()
    S.connection = Connection.new()
    S.hub = Hub.new(S.connection, function(device, message)
      SendSecretToDevice(device, "HA_SUITE_V1", { PAYLOAD = codec.encode(message) })
    end)
    S.legacy = Legacy.new(S.hub)
    S.hub.legacy = S.legacy
    local currentHub, updateHub = S.hub, S.connection.onState
    local reportedOnline, everOnline = false, false
    S.connection.onState = function(state, detail)
      local status = connectionStatus[state] or detail
      if state == "retrying" then
        status = "Reconnecting to Home Assistant. " .. detail:gsub("^HA ", "Home Assistant ")
      end
      if settings.legacySettings() then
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
        UpdateProperty("HA Version", S.connection.haVersion or "")
        SetPropertyVisible("HA Version", (S.connection.haVersion or "") ~= "")
      end
      updateHub(state, detail)
      if S.legacy then
        if state == "connected" then
          -- Director can publish bindings or consumer receivers after startup.
          -- Retry the boot announcement on HA connection only for missing consumers.
          currentHub:announce(true)
          pcall(S.legacy.refresh, S.legacy)
        else
          S.legacy:bindingChanged()
        end
        pcall(S.legacy.connectionStatus, S.legacy, 1)
      end
      -- Use the Hub's state after it handles the transport transition. The
      -- load can retire or lose the socket while handling that transition.
      if S.ready and S.hub == currentHub and currentHub.online ~= reportedOnline then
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
    S.hub.commissioning = Commissioning.new(
      S.hub.catalog,
      function(device, query, previous)
        return S.hub.transfer:start(device, query, previous)
      end,
      S.hub.installation,
      function(family)
        return S.hub:catalogFor(family)
      end
    )
    S.hub:announce()
    S.apply()
    updates.start()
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
  stop()
end

require("ha.coordinator-commands").install(S)

-- Every Coordinator keeps the same update settings.
function OPC.Automatic_Updates(value)
  if S.ready then
    updateSettings:share("Automatic Updates", value)
  end
end

function OPC.Update_Channel(value)
  if S.ready then
    updateSettings:share("Update Channel", value)
  end
end

function EC.SET_UPDATE_SETTING(params)
  updateSettings:take(params)
end
