require("c4_shim")
require("drivers-common-public.global.lib")
local codec = require("extend.codec")
-- Sparse numeric keys and empty objects keep their type through a save.
local saved = codec.encode({ rows = codec.object({}), list = codec.array({}) })
local read = codec.decode(saved)
assert(codec.isObject(read) and codec.isObject(read.rows) and codec.isArray(read.list))
assert(codec.decode('{"a":null}').a == codec.null)
-- Director can hand a saved object back as text or as a plain table.
assert(codec.storedObject('{"a":1}').a == 1 and codec.storedObject({ a = { b = 2 } }).a.b == 2)
assert(codec.isObject(codec.storedObject({})))
for _, bad in ipairs({ "[]", "{", "1", codec.array({}), { 1 }, 5, false }) do
  assert(codec.storedObject(bad) == nil)
end
