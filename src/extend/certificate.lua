-- Read a certificate and say what an installer got wrong. Drivers can't load OpenSSL before OS
-- 3.4.1. This doesn't check signatures: the TLS connection still decides whether to trust it.
local M = {}

local OID = {
  san = "\85\29\17",
  basic = "\85\29\19",
  subjectKey = "\85\29\14",
  authorityKey = "\85\29\35",
  extended = "\85\29\37",
  server = "\43\6\1\5\5\7\3\1",
  client = "\43\6\1\5\5\7\3\2",
}
local DAYS = { 0, 31, 59, 90, 120, 151, 181, 212, 243, 273, 304, 334 }

-- One DER element at `at`: its tag, first and last content byte, and the position after it.
local function element(der, at, stop)
  local tag, length = der:byte(at, at + 1)
  assert(tag and length and at + 1 <= stop, "truncated")
  local first = at + 2
  if length >= 128 then
    local count = length - 128
    assert(count >= 1 and count <= 3 and at + 1 + count <= stop, "length")
    length = 0
    for index = first, first + count - 1 do
      length = length * 256 + der:byte(index)
    end
    first = first + count
  end
  local last = first + length - 1
  assert(last <= stop, "truncated")
  return tag, first, last, last + 1
end

local function children(der, first, last)
  local list, at = {}, first
  while at <= last do
    local tag, from, to, after = element(der, at, last)
    list[#list + 1] = { tag = tag, first = from, last = to, start = at }
    at = after
  end
  return list
end

local function expect(node, tag)
  assert(node and node.tag == tag, "unexpected element")
  return node
end

-- A name as text. Issuers may store the same name as another string type, case or spacing.
local function nameText(der, node)
  local list = {}
  for _, set in ipairs(children(der, node.first, node.last)) do
    for _, pair in ipairs(children(der, set.first, set.last)) do
      local fields = children(der, pair.first, pair.last)
      local value = expect(fields[2], fields[2] and fields[2].tag)
      local words = der:sub(value.first, value.last):gsub("%z", ""):lower():gsub("%s+", " ")
      list[#list + 1] = der:sub(expect(fields[1], 0x06).first, fields[1].last) .. "=" .. words:match("^ ?(.-) ?$")
    end
  end
  return table.concat(list, "\n")
end

local function epoch(der, node)
  local text = der:sub(node.first, node.last)
  if node.tag == 0x17 then
    local year = tonumber(text:match("^(%d%d)%d%d%d%d%d%d%d%d%d%dZ$"))
    text = (assert(year, "date") < 50 and "20" or "19") .. text
  else
    assert(node.tag == 0x18, "date")
  end
  local y, m, d, h, min, s = text:match("^(%d%d%d%d)(%d%d)(%d%d)(%d%d)(%d%d)(%d%d)Z$")
  y, m, d = assert(tonumber(y), "date"), tonumber(m), tonumber(d)
  h, min, s = tonumber(h), tonumber(min), tonumber(s)
  local leap = m == 2 and y % 4 == 0 and (y % 100 ~= 0 or y % 400 == 0) and 1 or 0
  assert(DAYS[m] and d >= 1 and d <= (DAYS[m + 1] or 365) - DAYS[m] + leap, "date")
  assert(h < 24 and min < 60 and s < 60, "date")
  local prior = m > 2 and y or y - 1
  local leaps = math.floor(prior / 4) - math.floor(prior / 100) + math.floor(prior / 400) - 477
  return ((y - 1970) * 365 + leaps + DAYS[m] + d - 1) * 86400 + h * 3600 + min * 60 + s
end

local function decode(pem)
  local body = assert(pem:match("%-%-%-%-%-BEGIN [%u ]+%-%-%-%-%-(.-)%-%-%-%-%-END"), "PEM"):gsub("%s", "")
  return assert(C4:Base64Decode(body), "PEM")
end

-- Raises on anything malformed.
function M.read(pem)
  local der = decode(pem)
  local tag, first, last = element(der, 1, #der)
  assert(tag == 0x30 and last == #der, "certificate")
  local outer = children(der, first, last)
  local tbs = expect(outer[1], 0x30)
  local parts = children(der, tbs.first, tbs.last)
  local at = parts[1].tag == 0xA0 and 2 or 1
  expect(parts[at], 0x02)
  local dates = children(der, expect(parts[at + 3], 0x30).first, parts[at + 3].last)
  local raw = function(node)
    return der:sub(node.start, node.last)
  end
  local cert = {
    issuer = nameText(der, expect(parts[at + 2], 0x30)),
    subject = nameText(der, expect(parts[at + 4], 0x30)),
    from = epoch(der, dates[1]),
    to = epoch(der, dates[2]),
    spki = raw(expect(parts[at + 5], 0x30)),
    addresses = {},
  }
  for index = at + 6, #parts do
    if parts[index].tag == 0xA3 then
      local list = expect(children(der, parts[index].first, parts[index].last)[1], 0x30)
      for _, extension in ipairs(children(der, list.first, list.last)) do
        local fields = children(der, extension.first, extension.last)
        local id = der:sub(expect(fields[1], 0x06).first, fields[1].last)
        local value = expect(fields[#fields], 0x04)
        if id == OID.san then
          local inner = expect(children(der, value.first, value.last)[1], 0x30)
          for _, name in ipairs(children(der, inner.first, inner.last)) do
            if name.tag == 0x87 and name.last - name.first == 3 then
              cert.addresses[table.concat({ der:byte(name.first, name.last) }, ".")] = true
            end
          end
        elseif id == OID.subjectKey then
          local inner = expect(children(der, value.first, value.last)[1], 0x04)
          cert.id = der:sub(inner.first, inner.last)
        elseif id == OID.authorityKey then
          local inner = expect(children(der, value.first, value.last)[1], 0x30)
          local name = children(der, inner.first, inner.last)[1]
          cert.issuerId = name and name.tag == 0x80 and der:sub(name.first, name.last) or nil
        elseif id == OID.basic then
          local inner = expect(children(der, value.first, value.last)[1], 0x30)
          local flag = children(der, inner.first, inner.last)[1]
          cert.ca = flag ~= nil and flag.tag == 0x01 and der:byte(flag.first) ~= 0
        elseif id == OID.extended then
          local inner = expect(children(der, value.first, value.last)[1], 0x30)
          cert.purposes = {}
          for _, purpose in ipairs(children(der, inner.first, inner.last)) do
            local name = der:sub(purpose.first, purpose.last)
            cert.purposes[name == OID.server and "server" or name == OID.client and "client" or name] = true
          end
        end
      end
    end
  end
  return cert
end

-- Whether a private key belongs to the certificate, or nil when the key doesn't say.
function M.matches(cert, pem)
  local der, spki = decode(pem), cert.spki
  local function parts(text)
    local node = expect(children(text, 1, #text)[1], 0x30)
    return children(text, node.first, node.last)
  end
  local function bytes(text, node)
    return text:sub(node.first, node.last)
  end
  local key = parts(der)
  if key[2].tag == 0x30 then
    -- PKCS #8 wraps either form.
    der = bytes(der, expect(key[3], 0x04))
    if der:byte() ~= 0x30 then
      -- Ed25519 and Ed448 hold only the private half.
      return nil
    end
    key = parts(der)
  end
  local public = bytes(spki, expect(parts(spki)[2], 0x03)):sub(2)
  if key[2].tag == 0x02 then
    return public:byte() == 0x30 and bytes(der, key[2]) == bytes(public, expect(parts(public)[1], 0x02))
  end
  for index = 3, #key do
    if key[index].tag == 0xA1 then
      local own = bytes(der, expect(children(der, key[index].first, key[index].last)[1], 0x03)):sub(2)
      if #own == #public then
        return own == public
      end
      -- One is compressed: its first coordinate, and whether the second is odd.
      local short, long = own, public
      if #own > #public then
        short, long = public, own
      end
      return short:sub(2) == long:sub(2, #short) and short:byte() == 2 + long:byte(-1) % 2
    end
  end
end

-- What is wrong with these PEM texts: "dates", "ca", "authority", "purpose", "address" or "key".
-- Otherwise nil and the time the first of them expires. `role` is "server" or "client". Raises on bad PEM.
function M.problem(p, now)
  local authority = M.read(p.ca)
  local cert = p.cert and M.read(p.cert)
  local from, to = authority.from, authority.to
  if cert then
    from, to = math.max(from, cert.from), math.min(to, cert.to)
  end
  if from > now or to <= now then
    return "dates"
  end
  -- A certificate that signed itself can stand as its own authority.
  if authority.ca == false and authority.issuer ~= authority.subject then
    return "ca"
  end
  if cert then
    if cert.issuerId and authority.id then
      if cert.issuerId ~= authority.id then
        return "authority"
      end
    elseif cert.issuer ~= authority.subject then
      return "authority"
    end
    -- An authority can also be limited to one purpose.
    for _, one in ipairs({ cert, authority }) do
      if p.role and one.purposes and not one.purposes[p.role] then
        return "purpose"
      end
    end
    if p.address and not cert.addresses[p.address] then
      return "address"
    end
    if p.key and M.matches(cert, p.key) == false then
      return "key"
    end
  end
  return nil, to
end

return M
