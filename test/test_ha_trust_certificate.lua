-- A pasted CA certificate is validated, kept in driver storage and written for the connection.
local T = require("testlib")
local trust = require("ha.trust-certificate")
local persist = require("lib.persist")

local body = ("MIIBszCCAVmgAwIBAgIUQ0FfdGVzdF9jZXJ0aWZpY2F0ZV9ib2R5MAoGCCqGSM49BAMC"):rep(2)
body = body .. ("A"):rep((4 - #body % 4) % 4)
local lines = {}
for index = 1, #body, 64 do
  lines[#lines + 1] = body:sub(index, index + 63)
end
local pem = "-----BEGIN CERTIFICATE-----\n" .. table.concat(lines, "\n") .. "\n-----END CERTIFICATE-----\n"

T.section("Pasted text is rebuilt into standard PEM lines")
T.eq("a certificate pasted without line breaks is rebuilt", trust.normalize((pem:gsub("\n", " "))), pem)
T.eq("a correctly wrapped certificate is unchanged", trust.normalize(pem), pem)
T.eq("a chain of two certificates is kept in order", trust.normalize(pem .. pem), pem .. pem)
for label, text in pairs({
  ["a private key"] = "-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----",
  ["text outside the blocks"] = "note " .. pem,
  ["characters outside base64"] = "-----BEGIN CERTIFICATE-----\nAB$D\n-----END CERTIFICATE-----",
  ["a truncated block"] = "-----BEGIN CERTIFICATE-----\nABC\n-----END CERTIFICATE-----",
  ["plain text"] = "not a certificate",
}) do
  T.eq(label .. " is refused", trust.normalize(text), nil)
end

T.section("A client certificate and its private key are kept the same way")
local key = pem:gsub("CERTIFICATE", "PRIVATE KEY")
T.eq("a private key is accepted for the key field", trust.normalize(key, "key"), key)
T.eq(
  "an RSA private key is accepted",
  trust.normalize((key:gsub("PRIVATE KEY", "RSA PRIVATE KEY")), "key") ~= nil,
  true
)
T.eq("a certificate is refused for the key field", trust.normalize(pem, "key"), nil)
T.eq("a key is refused for the certificate field", trust.normalize(key, "cert"), nil)
T.eq("two keys are refused", trust.normalize(key .. key, "key"), nil)
local _, reason = trust.normalize((key:gsub("PRIVATE KEY", "ENCRYPTED PRIVATE KEY")), "key")
T.eq("an encrypted key is refused with its reason", reason, "encrypted")
T.truthy("the client certificate is saved", trust.save(pem, "cert"))
T.truthy("the private key is saved", trust.save(key, "key"))
T.eq("each is written to its own file", { trust.path("cert"), trust.path("key") }, {
  "./ha-client-cert.pem",
  "./ha-client-key.pem",
})
T.truthy("the written files are recognized as kept by the driver", trust.managed("./ha-client-key.pem"))
T.truthy("clearing the key removes it", trust.save("", "key"))
T.eq("a cleared key gives no file", trust.path("key"), nil)
C4:FileSetDir("C4Z")
T.falsy("the key file written for connections is deleted", C4:FileExists("ha-client-key.pem"))
trust.save("", "cert")

T.section("The certificate is kept in storage and written for the connection")
T.truthy("a valid certificate is saved", trust.save(pem))
T.eq("storage holds the normalized certificate", trust.stored(), pem)
T.eq("the connection receives the driver-folder file", trust.path(), "./ha-trusted-ca.pem")
C4:FileSetDir("C4Z")
T.eq("the file holds the certificate", FileRead("ha-trusted-ca.pem"), pem)
T.falsy("invalid text is refused", trust.save("not a certificate"))
T.eq("a refused paste keeps the saved certificate", trust.stored(), pem)
C4:FileDelete("ha-trusted-ca.pem")
T.eq("a missing file is written again from storage", trust.path(), "./ha-trusted-ca.pem")
T.truthy("clearing the property clears the certificate", trust.save(""))
T.eq("nothing is used once cleared", { trust.stored(), trust.path() }, { nil, nil })
persist:delete("HA.TrustedCertificate")

T.finish()
