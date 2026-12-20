require("c4_shim")
local credentials = require("extend.credentials")
local fields = {
  ca = { key = "Example.Authority", file = "example-ca.pem" },
  cert = { key = "Example.Certificate", file = "example-cert.pem" },
  key = { key = "Example.PrivateKey", file = "example-key.pem", private = true },
}
local trust = credentials(fields)
local pem = "-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----\n"
local key = pem:gsub("CERTIFICATE", "PRIVATE KEY")
assert(trust.save(pem:gsub("\n", " ") .. pem))
assert(trust.stored() == pem .. pem)
assert(not trust.save(key, "cert"))
assert(trust.save(pem, "cert"))
assert(trust.save(key, "key"))
assert(not trust.save(key .. key, "key"))
assert(not trust.save(pem, "key"))
local ok, reason = trust.save(key:gsub("PRIVATE KEY", "ENCRYPTED PRIVATE KEY"), "key")
assert(not ok and reason == "encrypted" and trust.stored("key") == key)
assert(trust.path("key") == "./example-key.pem")
assert(trust.managed("./example-key.pem"))
assert(trust.readFile("./example-key.pem", "key") == key)
C4:FileSetDir("C4Z")
C4:FileDelete("example-key.pem")
assert(trust.missingDriverFile("./example-key.pem") == "example-key.pem")
ShimPersistLand()
local restored = credentials(fields)
assert(restored.path("key") == "./example-key.pem")
assert(restored.readFile("./example-key.pem", "key") == key)
-- A working copy can survive a failed deletion. Report it and allow a retry.
local delete = C4.FileDelete
function C4:FileDelete() end
local cleared, failure = restored.save("", "key")
C4.FileDelete = delete
assert(not cleared and failure == "cleanup" and not restored.stored("key"))
assert(restored.save("", "key") and not restored.path("key"))
assert(not C4:FileExists("example-key.pem"))
assert(restored.stored("cert") == pem and restored.stored() == pem .. pem)
