-- Home Assistant TLS material pasted into Properties: the CA certificate, a
-- client certificate and its private key. Each is kept in encrypted driver
-- storage and written to the driver's folder before each connect, so it
-- survives driver updates without anyone copying files onto the controller.
require("drivers-common-public.global.lib")
local persist = require("lib.persist")

local M = {}
local MAX_TEXT, MAX_BLOCKS = 16384, 8

local kinds = {
  ca = { key = "HA.TrustedCertificate", file = "ha-trusted-ca.pem", labels = { CERTIFICATE = true } },
  cert = { key = "HA.ClientCertificate", file = "ha-client-cert.pem", labels = { CERTIFICATE = true } },
  -- DriverWorks has no passphrase option, so only unencrypted keys are usable.
  key = {
    key = "HA.ClientPrivateKey",
    file = "ha-client-key.pem",
    labels = { ["PRIVATE KEY"] = true, ["RSA PRIVATE KEY"] = true, ["EC PRIVATE KEY"] = true },
    single = true,
  },
}
M.kinds = kinds

local function kindOf(kind)
  return assert(kinds[kind or "ca"], "unknown TLS material")
end

-- Composer fields can drop line breaks, so accept the PEM blocks with any
-- spacing and rebuild standard lines. Returns nil and "invalid" or "encrypted".
function M.normalize(text, kind)
  local spec = kindOf(kind)
  if type(text) ~= "string" or text == "" then
    return nil, "empty"
  end
  if #text > MAX_TEXT then
    return nil, "invalid"
  end
  if text:find("ENCRYPTED PRIVATE KEY", 1, true) or text:find("Proc%-Type:%s*4,ENCRYPTED") then
    return nil, "encrypted"
  end
  local blocks = {}
  for label, body in text:gmatch("%-%-%-%-%-BEGIN ([%u ]+)%-%-%-%-%-(.-)%-%-%-%-%-END %1%-%-%-%-%-") do
    if not spec.labels[label] then
      return nil, "invalid"
    end
    local base64 = body:gsub("%s+", "")
    if base64 == "" or base64:find("[^%w%+/=]") or #base64 % 4 ~= 0 then
      return nil, "invalid"
    end
    local lines = {}
    for index = 1, #base64, 64 do
      lines[#lines + 1] = base64:sub(index, index + 63)
    end
    blocks[#blocks + 1] = ("-----BEGIN %s-----\n%s\n-----END %s-----\n"):format(label, table.concat(lines, "\n"), label)
  end
  local rest = text:gsub("%-%-%-%-%-BEGIN ([%u ]+)%-%-%-%-%-.-%-%-%-%-%-END %1%-%-%-%-%-", "")
  local limit = spec.single and 1 or MAX_BLOCKS
  if #blocks == 0 or #blocks > limit or rest:find("%S") then
    return nil, "invalid"
  end
  return table.concat(blocks)
end

function M.stored(kind)
  local value = persist:get(kindOf(kind).key, nil, true)
  return type(value) == "string" and value ~= "" and value or nil
end

-- Saves the property's text, or clears it for an empty property. Returns
-- false and the reason, keeping any saved value, when the text is not valid.
function M.save(text, kind)
  local spec = kindOf(kind)
  if text == nil or text == "" then
    persist:delete(spec.key)
    -- The copy written for connections goes too, so a cleared key is gone.
    pcall(function()
      if C4:FileSetDir("C4Z") ~= false and C4:FileExists(spec.file) then
        C4:FileDelete(spec.file)
      end
    end)
    return true
  end
  local pem, reason = M.normalize(text, kind)
  if not pem then
    return false, reason
  end
  if M.stored(kind) ~= pem then
    persist:set(spec.key, pem, true)
  end
  return true
end

-- Writes the saved material into the driver's folder and returns its path,
-- or nil when it is absent or cannot be written.
function M.path(kind)
  local spec = kindOf(kind)
  local pem = M.stored(kind)
  if not pem then
    return nil
  end
  local ok, written = pcall(function()
    if C4:FileSetDir("C4Z") == false then
      return false
    end
    if C4:FileExists(spec.file) and FileRead(spec.file) == pem then
      return true
    end
    FileWrite(spec.file, pem, true)
    return FileRead(spec.file) == pem
  end)
  if ok and written then
    return "./" .. spec.file
  end
  return nil, "unwritable"
end

-- True for a path to one of the files this module writes from storage.
function M.managed(path)
  for _, spec in pairs(kinds) do
    if path == "./" .. spec.file then
      return true
    end
  end
  return false
end

-- Reads a file the driver can reach and returns its normalized PEM, so a
-- file-based certificate or key can be kept like a pasted one.
function M.readFile(path, kind)
  if type(path) ~= "string" or path == "" then
    return nil
  end
  local name = path:gsub("^%./", "")
  local ok, text = pcall(function()
    if C4:FileSetDir("C4Z") == false or not C4:FileExists(name) then
      return nil
    end
    return FileRead(name)
  end)
  return ok and M.normalize(text, kind) or nil
end

-- A path inside the driver's folder whose file is gone. A driver update
-- replaces that folder, so a file an earlier driver kept there is lost.
function M.missingDriverFile(path)
  if type(path) ~= "string" or path == "" or path:match("^%.%./") or path:match("^/") then
    return nil
  end
  local name = path:gsub("^%./", "")
  local ok, exists = pcall(function()
    return C4:FileSetDir("C4Z") ~= false and C4:FileExists(name)
  end)
  if ok and not exists then
    return name
  end
end

return M
