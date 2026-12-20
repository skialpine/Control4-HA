-- Version 1 of the HA marketplace catalog envelope. The producer supplies
-- stable rows in identity order. Live observations belong on the event link.
local json = require("JSON")
local Catalog = { maxRows = 5000, maxPages = 256, pageBytes = 16384 }

local function count(value, maximum)
  return type(value) == "number" and value >= 0 and value <= maximum and value == math.floor(value)
end

function Catalog.sha256(value)
  return type(value) == "string" and #value == 64 and value:match("^[a-f0-9]+$") ~= nil
end

function Catalog.validPage(response, index)
  return type(response) == "table"
    and response.version == 1
    and Catalog.sha256(response.revision)
    and response.page == index
    and count(response.total, Catalog.maxRows)
    and count(response.pages, Catalog.maxPages)
    and type(response.unchanged) == "boolean"
end

function Catalog.confirm(page, known, total, pages)
  return page.page == 1
    and known ~= nil
    and page.revision == known
    and page.entities == nil
    and page.total == total
    and page.pages == pages
end

function Catalog.publish(rows, known, send)
  if #rows > Catalog.maxRows then
    return false
  end
  local encoded, parts, size = {}, {}, 0
  for i, row in ipairs(rows) do
    local value = json:encode(row)
    if #value + 256 > Catalog.pageBytes then
      return false
    end
    if i == 1 or size + #value + 1 > Catalog.pageBytes then
      parts[#parts + 1] = {}
      size = 256
    end
    local part = parts[#parts]
    part[#part + 1], encoded[i] = row, value
    size = size + #value + 1
  end
  if #parts > Catalog.maxPages then
    return false
  end
  local rev = C4:Hash("SHA256", "[" .. table.concat(encoded, ",") .. "]", { return_encoding = "HEX" }):lower()
  local unchanged = known == rev
  for i = 1, unchanged and 1 or math.max(1, #parts) do
    local page = { version = 1, page = i, pages = #parts, total = #rows, revision = rev, unchanged = unchanged }
    if not unchanged then
      page.entities = parts[i] or json:newArray()
    end
    send(json:encode(page))
  end
  return true
end

-- Publish only after all pages of one revision have arrived.
function Catalog.collect(previous, validate, ready)
  local nextPage, snapshot = 1, nil
  return function(payload)
    if #payload > Catalog.pageBytes then
      return false
    end
    local ok, page = pcall(json.decode, json, payload)
    if not ok or not Catalog.validPage(page, nextPage) then
      return false
    end
    if page.unchanged then
      if not previous or not Catalog.confirm(page, previous.revision, #previous.rows, previous.pages) then
        return false
      end
      ready(previous)
      return true
    end
    if not snapshot then
      snapshot = { rows = {}, byId = {}, revision = page.revision, pages = page.pages, total = page.total }
    end
    if
      page.revision ~= snapshot.revision
      or page.pages ~= snapshot.pages
      or page.total ~= snapshot.total
      or type(page.entities) ~= "table"
      or (page.total == 0 and page.pages ~= 0)
      or (page.total > 0 and (page.pages < 1 or #page.entities == 0))
    then
      return false
    end
    for _, row in ipairs(page.entities) do
      local id = validate(row)
      if not id or snapshot.byId[id] or #snapshot.rows >= page.total then
        return false
      end
      snapshot.rows[#snapshot.rows + 1], snapshot.byId[id] = row, row
    end
    nextPage = nextPage + 1
    if page.page >= page.pages then
      if #snapshot.rows ~= page.total then
        return false
      end
      ready(snapshot)
    end
    return true
  end
end

return Catalog
