require("c4_shim")
local certificate = require("extend.certificate")
-- Certificates are built here, so no key is stored. Signatures are dummies: the module checks none.
local function der(tag, ...)
  local body = table.concat({ ... })
  local size = #body
  if size < 128 then
    return string.char(tag, size) .. body
  end
  return string.char(tag, 0x82, math.floor(size / 256), size % 256) .. body
end
local function pem(label, body)
  return ("-----BEGIN %s-----\n%s\n-----END %s-----\n"):format(label, C4:Base64Encode(body), label)
end
local function name(text, kind)
  return der(0x30, der(0x31, der(0x30, der(0x06, "\85\4\3"), der(kind or 0x0C, text))))
end
local function extension(id, body, critical)
  return der(0x30, der(0x06, id), critical and der(0x01, "\255") or "", der(0x04, body))
end
local function rsa(modulus)
  return der(
    0x30,
    der(0x30, der(0x06, "rsa"), "\5\0"),
    der(0x03, "\0", der(0x30, der(0x02, modulus), der(0x02, "\1\0\1")))
  )
end
local function ec(point)
  return der(0x30, der(0x30, der(0x06, "ec")), der(0x03, "\0\4", point))
end
local function build(o)
  local list = {}
  if o.ca ~= nil then
    list[#list + 1] = extension("\85\29\19", der(0x30, o.ca and der(0x01, "\255") or ""), true)
  end
  if o.id then
    list[#list + 1] = extension("\85\29\14", der(0x04, o.id))
  end
  if o.issuerId then
    list[#list + 1] = extension("\85\29\35", der(0x30, der(0x80, o.issuerId)))
  end
  if o.purpose then
    list[#list + 1] = extension("\85\29\37", der(0x30, der(0x06, "\43\6\1\5\5\7\3" .. string.char(o.purpose))))
  end
  if o.address then
    list[#list + 1] = extension("\85\29\17", der(0x30, der(0x82, "host.example"), der(0x87, o.address)))
  end
  local tbs = der(
    0x30,
    der(0xA0, der(0x02, "\2")),
    der(0x02, "\1"),
    der(0x30, der(0x06, "sig")),
    name(o.issuer or "Authority"),
    der(0x30, der(0x17, o.from or "260101000000Z"), der(o.to and #o.to == 15 and 0x18 or 0x17, o.to or "270101000000Z")),
    name(o.subject or "Authority", o.kind),
    o.key or rsa(("k"):rep(256)),
    #list > 0 and der(0xA3, der(0x30, table.concat(list))) or ""
  )
  return pem("CERTIFICATE", der(0x30, tbs, der(0x30, der(0x06, "sig")), der(0x03, "\0signature")))
end
local june = 1780272000 -- 2026-06-01 00:00:00 UTC
local ca = build({ ca = true, id = "one", to = "20300301120000Z" })
local good = { subject = "Server", ca = false, issuerId = "one", purpose = 1, address = "\192\0\2\2" }
local function server(changes)
  local o = {}
  for key, value in pairs(good) do
    o[key] = value
  end
  for key, value in pairs(changes or {}) do
    o[key] = value
  end
  return build(o)
end
local function problem(cert, key, now, authority)
  return certificate.problem(
    { ca = authority or ca, cert = cert, key = key, role = "server", address = "192.0.2.2" },
    now or june
  )
end

local read = certificate.read(ca)
assert(read.from == 1767225600 and read.to == 1898596800 and read.ca == true)
assert(select(2, problem(server())) == 1798761600, "the first of the two to expire")
assert(select(2, certificate.problem({ ca = ca }, june)) == read.to)
-- Leap days, and both ends of the two-digit years.
assert(certificate.read(build({ from = "240229235959Z", to = "240301000000Z" })).from == 1709251199)
assert(certificate.read(build({ from = "240229235959Z", to = "240301000000Z" })).to == 1709251200)
assert(certificate.read(build({ from = "700101000000Z", to = "491231235959Z" })).from == 0)
assert(certificate.read(build({ from = "700101000000Z", to = "491231235959Z" })).to == 2524607999)

assert(problem(server(), nil, 1767225599) == "dates")
assert(problem(server(), nil, 1798761600) == "dates")
assert(problem(server({ from = "260701000000Z" })) == "dates")
assert(problem(server(), nil, nil, build({ ca = true, to = "260501000000Z" })) == "dates")
assert(problem(server({ issuer = "Another" }), nil, nil, build({ ca = true })) == "authority")
assert(problem(server(), nil, nil, build({ ca = true, subject = " AUTHORITY ", kind = 0x13 })) == nil, "same name")
assert(problem(server({ issuer = "Old spelling" })) == nil, "the key identifiers decide")
assert(problem(server({ issuerId = "two" })) == "authority", "same name, different key")
assert(problem(server(), nil, nil, server()) == "ca")
assert(certificate.problem({ ca = build({ ca = false }) }, june) == nil, "a certificate that signed itself")
assert(problem(server({ purpose = 2 })) == "purpose")
assert(problem(server(), nil, nil, build({ ca = true, id = "one", purpose = 2 })) == "purpose", "a limited authority")
assert(problem(server(), nil, nil, build({ ca = true, id = "one", purpose = 1 })) == nil)
assert(problem(server({ address = "\192\0\2\3" })) == "address")
assert(certificate.problem({ ca = ca, cert = server({ purpose = 2 }), role = "client" }, june) == nil)

local n = ("k"):rep(256)
local function pkcs1(modulus)
  return der(0x30, der(0x02, "\0"), der(0x02, modulus), der(0x02, "\1\0\1"))
end
local function sec1(point)
  return der(
    0x30,
    der(0x02, "\1"),
    der(0x04, "secret"),
    der(0xA0, der(0x06, "p256")),
    point and der(0xA1, der(0x03, "\0\4", point)) or ""
  )
end
local function pkcs8(inner)
  return der(0x30, der(0x02, "\0"), der(0x30, der(0x06, "alg")), der(0x04, inner))
end
local point = ("p"):rep(64)
local curve = server({ key = ec(point) })
for _, wrap in ipairs({
  function(x)
    return x
  end,
  pkcs8,
}) do
  assert(problem(server(), pem("PRIVATE KEY", wrap(pkcs1(n)))) == nil)
  assert(problem(server(), pem("PRIVATE KEY", wrap(pkcs1(("x"):rep(256))))) == "key")
  assert(problem(curve, pem("PRIVATE KEY", wrap(sec1(point)))) == nil)
  assert(problem(curve, pem("PRIVATE KEY", wrap(sec1(("q"):rep(64))))) == "key")
  assert(problem(curve, pem("PRIVATE KEY", wrap(pkcs1(n)))) == "key", "RSA key, elliptic curve certificate")
  assert(problem(server(), pem("PRIVATE KEY", wrap(sec1(point)))) == "key")
end
assert(certificate.matches(certificate.read(curve), pem("PRIVATE KEY", sec1())) == nil, "a key without its public half")
assert(certificate.matches(certificate.read(curve), pem("PRIVATE KEY", pkcs8(der(0x04, "seed")))) == nil, "Ed25519")
local function compressed(x, odd)
  return der(0x30, der(0x02, "\1"), der(0x04, "secret"), der(0xA1, der(0x03, "\0", odd and "\3" or "\2", x)))
end
assert(problem(curve, pem("PRIVATE KEY", compressed(("p"):rep(32), true))) == "key", "same first coordinate")
assert(problem(curve, pem("PRIVATE KEY", compressed(("p"):rep(32)))) == nil)
assert(problem(curve, pem("PRIVATE KEY", compressed(("q"):rep(32)))) == "key")

-- Every truncation is refused, never misread or looped over.
local whole = C4:Base64Decode((ca:gsub("%-%-%-%-%-[%u ]+%-%-%-%-%-", ""):gsub("%s", "")))
for size = 0, #whole - 1 do
  assert(not pcall(certificate.read, pem("CERTIFICATE", whole:sub(1, size))), size)
end
assert(not pcall(certificate.read, pem("CERTIFICATE", whole .. "\0")))
assert(not pcall(certificate.read, "not a certificate"))
for _, date in ipairs({
  "261301000000Z",
  "260229000000Z",
  "260431000000Z",
  "260100000000Z",
  "260101240000Z",
  "260101006000Z",
}) do
  assert(not pcall(certificate.read, build({ from = date })), date)
end
