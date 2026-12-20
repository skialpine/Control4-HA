require("c4_shim")
require("lib.utils")
local Catalog = require("extend.catalog")
local json = require("JSON")
local rows = {}
for i = 1, 300 do
  rows[i] = { "dimmer/" .. i, "Reading room", "Reading lamp " .. i, true, false }
end
local function transfer(known)
  local pages, size = {}, 0
  assert(Catalog.publish(rows, known, function(data)
    assert(#data <= Catalog.pageBytes)
    pages[#pages + 1], size = data, size + #data
  end))
  return pages, size
end
local snapshot
local function id(row)
  return row[1]
end
local function ready(value)
  snapshot = value
end
local receive = Catalog.collect(nil, id, ready)
local pages, bytes = transfer()
assert(#pages > 1 and not receive(pages[2]))
for i, data in ipairs(pages) do
  assert(not snapshot and receive(data))
end
assert(#snapshot.rows == 300)
local same, size = transfer(snapshot.revision)
assert(#same == 1 and not json:decode(same[1]).entities)
assert(Catalog.collect(snapshot, id, ready)(same[1]))
assert(not Catalog.collect(nil, id, ready)(same[1]))
-- An equal-length rename must invalidate the cached catalog.
rows[1][3] = "Reading desk 1"
assert(json:decode(transfer(snapshot.revision)[1]).entities)
print("Catalog bytes", bytes, size)
local bad = json:decode(pages[2])
bad.revision = string.rep("b", 64)
receive = Catalog.collect(nil, id, error)
assert(receive(pages[1]) and not receive(json:encode(bad)))
