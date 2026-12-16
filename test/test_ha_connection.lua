-- Protocol/lifetime tests use the actual template WebSocket and virtual time.
local T = require("testlib")
local F = require("c4_fixtures")
local clock = F.virtualClock()
local captured, realPrint = {}, print
print = function(...)
  local parts = {}
  for i = 1, select("#", ...) do
    parts[i] = tostring(select(i, ...))
  end
  captured[#captured + 1] = table.concat(parts, " ")
end
function C4:DebugLog(message)
  captured[#captured + 1] = tostring(message)
end
-- DriverWorks global for packing extended frame lengths, also used by the
-- upstream WebSocket tests. It is a native API, not part of the HA transport.
function tohex(s)
  return (s:gsub("%x%x", function(cc)
    return string.char(tonumber(cc, 16))
  end))
end
local Connection = require("ha.connection")
local log = require("lib.logging")
log:setLogMode("Print and Log")
-- Below Ultra: at Ultra the template logger prints whole frames, the token included.
log:setLogLevel("5 - Trace")
local token = "private-fixture-token-" .. string.rep("x", 160)
local function frame(text)
  assert(#text < 126)
  return string.char(0x81, #text) .. text
end
local function deliver(ws, text)
  ReceivedFromNetwork(ws.netBinding, ws.port, frame(text))
end
local function upgrade(ws, code, tail)
  OnConnectionStatusChanged(ws.netBinding, ws.port, "ONLINE")
  local accept = C4:Hash("SHA1", ws.key .. "258EAFA5-E914-47DA-95CA-C5AB0DC85B11", { return_encoding = "BASE64" })
  ReceivedFromNetwork(
    ws.netBinding,
    ws.port,
    "HTTP/1.1 "
      .. (code or "101 Switching Protocols")
      .. "\r\nUpgrade: websocket\r\nConnection: upgrade\r\nSec-WebSocket-Accept: "
      .. accept
      .. "\r\n\r\n"
      -- Over plain HTTP, Home Assistant's first message usually arrives in the same read.
      .. (tail or "")
  )
end
local function redirect(ws)
  OnConnectionStatusChanged(ws.netBinding, ws.port, "ONLINE")
  ReceivedFromNetwork(ws.netBinding, ws.port, "HTTP/1.1 302 Found\r\nLocation: https://elsewhere.test/\r\n\r\n")
end
local function sentText()
  local messages = {}
  for _, packet in ipairs(ShimSentFrames()) do
    local data = packet.data
    if data:byte(1) == 0x81 then
      local count, offset = bit.band(data:byte(2), 127), 3
      if count == 126 then
        count, offset = data:byte(3) * 256 + data:byte(4), 5
      end
      local mask, chars = { data:byte(offset, offset + 3) }, {}
      for i = 1, count do
        chars[i] = string.char(bit.bxor(data:byte(offset + 3 + i), mask[(i - 1) % 4 + 1]))
      end
      messages[#messages + 1] = JSON:decode(table.concat(chars))
    end
  end
  return messages
end
local function start(url, secret)
  local connection = Connection.new()
  connection:configure(url or "http://ha.test:8123", secret or token)
  clock.run(1)
  return connection, connection.socket
end
local function finish(connection)
  connection:destroy()
  clock.run(3000)
end

T.section("invalid configuration allocates no socket or authentication")
for _, url in ipairs({
  "https://user:secret@ha.test",
  "https://ha.test/?secret=bad",
  "https://ha.test/#frag",
  "https://ha.test/path",
  "https://ha.test:0",
  "https://ha.test:65536",
  "ws://ha.test",
  "https://ha.test\r\nHost: bad",
  "https://[::1]",
}) do
  local connection, ws = start(url)
  T.eq("invalid origin has no socket", ws, nil)
  T.eq("invalid origin is unconfigured", connection.state, "unconfigured")
  finish(connection)
end
T.eq("whitespace token rejected", Connection.validate("http://ha.test", "private\ntoken"), nil)
T.eq("empty token rejected", Connection.validate("http://ha.test", ""), nil)
T.eq(
  "a client certificate without its key names the missing key",
  select(2, Connection.validate("https://ha.test", "token", nil, { cert = "client.pem" })),
  "Add the client private key that goes with the client certificate."
)
T.eq(
  "a client key without its certificate names the missing certificate",
  select(2, Connection.validate("https://ha.test", "token", nil, { key = "client-key.pem" })),
  "Add the client certificate that goes with the client private key."
)
T.truthy(
  "an empty client pair is no client certificate",
  Connection.validate("http://ha.test", "token", nil, { cert = nil, key = nil })
)

T.section("authentication occurs only after valid upgrade and challenge")
do
  ShimResetSentFrames()
  local connection, ws = start("https://ha.test:8443")
  T.eq("TLS peer verification requested", ws.wssOptions.VERIFY_MODE, "peer")
  T.eq("no automatic network retries bypass the owner", ws.wssOptions.KEEP_CONNECTION, false)
  T.eq("no credentials before challenge", #sentText(), 0)
  upgrade(ws, nil, frame('{"type":"auth_required"}'))
  T.eq("auth frame emitted when the challenge arrives with the upgrade", #sentText(), 1)
  T.eq("correct protocol", sentText()[1].type, "auth")
  T.eq("protected token reaches only auth payload", sentText()[1].access_token, token)
  T.eq("not ready before auth_ok", connection.state, "authenticating")
  deliver(ws, '{"type":"auth_ok"}')
  T.eq("ready after auth_ok", connection.state, "connected")
  clock.run(15000)
  T.eq("healthy authentication deadline was cancelled", connection.state, "connected")
  T.eq("no healthy state polling", #sentText(), 1)
  finish(connection)
end

T.section("authenticated message retirement precedes decoding and can recover invalid JSON")
do
  local connection, ws = start()
  upgrade(ws, nil, frame('{"type":"auth_required"}'))
  deliver(ws, '{"type":"auth_ok"}')
  local codec = require("ha.codec")
  local decode, decoded = codec.decode, {}
  local handled, forwarded = {}, {}
  codec.decode = function(raw)
    decoded[#decoded + 1] = raw
    return decode(raw)
  end
  connection.discardMessage = function(raw, invalid)
    if raw == "discard" or invalid and raw == "invalid" then
      handled[#handled + 1] = raw
      return true
    end
  end
  connection.onMessage = function(message, bytes)
    forwarded = { message.type, bytes }
  end
  local regular = '{"type":"event"}'
  deliver(ws, "discard")
  deliver(ws, "invalid")
  deliver(ws, regular)
  codec.decode = decode
  T.eq("discarded traffic skips the parser", decoded, { "invalid", regular })
  T.eq("attributed JSON failures can be retired", handled, { "discard", "invalid" })
  T.eq("unrelated traffic is forwarded with its wire size", forwarded, { "event", #regular })
  T.eq("handled failures leave the connection available", connection.state, "connected")
  finish(connection)
end

T.section("received messages are traced at Trace by kind, never by content")
do
  local connection, ws = start()
  upgrade(ws, nil, frame('{"type":"auth_required"}'))
  deliver(ws, '{"type":"auth_ok"}')
  local before = #captured
  deliver(ws, '{"type":"event","p":"/api/x?token=0a1b2c3d4e&cache=1"}')
  local text = table.concat(captured, "\n", before + 1)
  T.contains("the message's kind is traced", text, "HA message received: event")
  T.excludes("its content is not", text, "0a1b2c3d4e")
  finish(connection)
end

T.section("rejected credentials stop retries and ignore private server errors")
do
  ShimResetSentFrames()
  local connection, ws = start()
  upgrade(ws, nil, frame('{"type":"auth_required"}'))
  deliver(ws, '{"type":"auth_invalid","message":"private-error-token"}')
  T.eq("explicit authentication failure", connection.state, "rejected")
  clock.run(120000)
  T.eq("no new socket after auth rejection", connection.socket, nil)
  T.eq("credentials sent only once", #sentText(), 1)
  connection:configure("http://ha.test:8123", "replacement-token")
  clock.run(1)
  T.check("explicit configuration retries", connection.socket ~= nil)
  finish(connection)
end

T.section("redirects neither authenticate nor change destination")
do
  ShimResetSentFrames()
  local connection, ws = start()
  redirect(ws)
  T.eq("redirect never sends auth", #sentText(), 0)
  clock.run(10000)
  T.eq("redirect eventually reports failed upgrade", connection.state, "retrying")
  T.eq("old connection retired", connection.socket, nil)
  clock.run(3999)
  T.eq("waits for close and retry delay", connection.socket, nil)
  clock.run(1)
  T.eq("retry retains configured origin", connection.socket.host, "ha.test")
  T.eq("binding reused after cleanup", connection.socket.netBinding, ws.netBinding)
  finish(connection)
end

T.section("configuration changes and destruction invalidate stale callbacks")
do
  ShimResetSentFrames()
  local messages = {}
  local connection, ws = start()
  connection.onMessage = function(message)
    messages[#messages + 1] = message
  end
  upgrade(ws, nil, frame('{"type":"auth_required"}'))
  deliver(ws, '{"type":"auth_ok"}')
  deliver(ws, '{"type":"event","event":{"private":"private-state-value"}}')
  T.eq("authenticated message delivered", #messages, 1)
  local oldReceive, oldStatus = RFN[ws.netBinding], OCS[ws.netBinding]
  connection:configure("http://replacement.test:8123", "new-token")
  oldReceive(ws.netBinding, ws.port, frame('{"type":"event"}'))
  oldStatus(ws.netBinding, ws.port, "ONLINE")
  T.eq("stale message ignored", #messages, 1)
  T.eq("replacement waits for cleanup", connection.socket, nil)
  clock.run(3001)
  T.eq("replacement has correct destination", connection.socket.host, "replacement.test")
  local replacement = connection.socket
  finish(connection)
  oldReceive(ws.netBinding, ws.port, frame('{"type":"auth_required"}'))
  replacement.ProcessMessage(replacement, '{"type":"auth_required"}')
  clock.run(120000)
  T.eq("destroyed transport cannot reopen", connection.socket, nil)
  T.eq("destroyed configure refuses", connection:configure("http://ha.test", token), false)
  T.eq("stale callbacks cannot send auth", #sentText(), 1)
end

T.section("authentication deadline and bounded reconnect backoff")
do
  local connection, ws = start()
  upgrade(ws)
  clock.run(10000)
  T.eq("missing challenge times out", connection.state, "retrying")
  T.eq("first retry delay", connection.delay, 1000)
  for i = 1, 8 do
    clock.run(3000 + connection.delay)
    local current = connection.socket
    T.check("retry obtains a fresh socket", current ~= nil and current ~= ws)
    current.Offline(current)
    T.eq("retry delay is capped", connection.delay, math.min(1000 * 2 ^ i, 30000))
  end
  finish(connection)
end

T.section("raw input parse errors cannot escape to the logging dispatcher")
do
  local connection, ws = start()
  ws.ParsePacket = function()
    error("private-parser-token private-state-value")
  end
  ReceivedFromNetwork(ws.netBinding, ws.port, "private-state-value")
  T.eq("parser failure becomes a safe reconnect status", connection.state, "retrying")
  finish(connection)
end

T.section("ambiguous subscription recovery retires the old socket before retry")
do
  local connection, ws = start()
  upgrade(ws, nil, frame('{"type":"auth_required"}'))
  deliver(ws, '{"type":"auth_ok"}')
  T.truthy("active connection accepts explicit recovery", connection:recover())
  T.eq("recover immediately invalidates old transport", connection.state, "retrying")
  T.eq("recover retires the socket", connection.socket, nil)
  clock.run(3999)
  T.eq("recovery waits for close and backoff", connection.socket, nil)
  clock.run(1)
  T.check("recovery opens a different socket", connection.socket ~= nil and connection.socket ~= ws)
  finish(connection)
  T.eq("destroyed connection refuses recovery", connection:recover(), false)
end

T.section("port discovery waits for both candidates and sends no authentication")
do
  local Discovery = require("ha.port-discovery")
  local WebSocket = require("drivers-common-public.module.websocket")
  local function search(scheme, client)
    local outcome
    local cancel = Discovery.search(scheme .. "://ha.test", scheme, "lab-ca.pem", client, function(port, matches)
      outcome = { port, matches }
    end)
    clock.run(1)
    local sockets = {}
    for _, socket in pairs(WebSocket.Sockets or {}) do
      sockets[socket.port] = socket
    end
    return sockets, function()
      return outcome
    end, cancel
  end

  local count = #sentText()
  local sockets, outcome, cancel = search("http")
  T.check("HTTP tries only ports 80 and 8123", sockets[80] and sockets[8123] and not sockets[443])
  upgrade(sockets[80], nil, frame('{"type":"auth_required"}'))
  T.eq("one match waits for the other candidate", outcome(), nil)
  clock.run(6500)
  T.eq("one Home Assistant match identifies the port", outcome(), { 80, 1 })
  T.eq("neither candidate sent an auth frame", #sentText(), count)
  local connection = start("http://ha.test:" .. outcome()[1])
  T.check(
    "the discovered port opens a new authenticated socket",
    connection.socket and connection.socket ~= sockets[80]
  )
  upgrade(connection.socket, nil, frame('{"type":"auth_required"}'))
  T.eq("the discovered port authenticates on the first attempt", #sentText(), count + 1)
  finish(connection)
  count = #sentText()
  cancel()
  clock.run(3000)

  sockets, outcome, cancel = search("https")
  T.check("HTTPS tries only ports 443 and 8123", sockets[443] and sockets[8123] and not sockets[80])
  upgrade(sockets[443], nil, frame('{"type":"auth_required"}'))
  upgrade(sockets[8123], nil, frame('{"type":"auth_required"}'))
  T.eq("discovery waits for template sockets to retire", outcome(), nil)
  clock.run(3000)
  T.eq("two matching ports leave resolution to the installer", outcome(), { [2] = 2 })
  T.eq("HTTPS probes also send no authentication", #sentText(), count)
  cancel()
  clock.run(3000)

  sockets, outcome, cancel = search("http")
  redirect(sockets[80])
  upgrade(sockets[8123], nil, frame('{"type":"other_application"}'))
  clock.run(6500)
  T.eq("redirects and unrelated applications are ignored", outcome(), { [2] = 0 })
  cancel()
  clock.run(3000)

  sockets, outcome, cancel = search("http")
  upgrade(sockets[8123], nil, frame('{"type":"auth_required"}'))
  cancel()
  local earlySocket
  connection, earlySocket = start("http://ha.test:8123")
  T.eq("manually selecting a port waits for the closing probe", earlySocket, nil)
  clock.run(3000)
  T.check("manual connection allocates a fresh socket", connection.socket and connection.socket ~= sockets[8123])
  upgrade(connection.socket, nil, frame('{"type":"auth_required"}'))
  T.eq("manual connection can authenticate immediately after retirement", #sentText(), count + 1)
  finish(connection)

  sockets, outcome, cancel = search("http")
  cancel()
  clock.run(10000)
  T.eq("cancelling before replies publishes no result", outcome(), nil)

  sockets, outcome, cancel = search("https", { cert = "client.pem", key = "client-key.pem" })
  T.eq("HTTPS probes present the CA and client certificate", {
    sockets[443].wssOptions.CACERTFILE,
    sockets[443].wssOptions.CERTIFICATE,
    sockets[443].wssOptions.PRIVATE_KEY,
  }, { "lab-ca.pem", "client.pem", "client-key.pem" })
  T.eq("every HTTPS probe presents the same TLS material", {
    sockets[8123].wssOptions.CACERTFILE,
    sockets[8123].wssOptions.CERTIFICATE,
    sockets[8123].wssOptions.PRIVATE_KEY,
  }, { "lab-ca.pem", "client.pem", "client-key.pem" })
  cancel()
  clock.run(3000)
end

T.section("Now Playing artwork is read only for a media player")
do
  local connection = Connection.new()
  local kinds = {}
  for _, entity in ipairs({ "light.lab", "media_player.lab/../states", "media_player.lab" }) do
    connection:readMediaImage(entity, 1024):next(nil, function(failure)
      kinds[#kinds + 1] = failure.kind
    end)
  end
  T.eq("other entities and paths are refused before any read", kinds, {
    "invalid_entity",
    "invalid_entity",
    "disconnected",
  })
  connection:destroy()
end

T.section("a message handler's error is logged and the connection stays up")
do
  local connection, ws = start()
  upgrade(ws, nil, frame('{"type":"auth_required"}'))
  deliver(ws, '{"type":"auth_ok"}')
  connection.onMessage = function()
    error("fixture handler failure")
  end
  local before = #captured
  deliver(ws, '{"type":"event"}')
  local text = table.concat(captured, "\n", before + 1)
  T.contains("the error is logged with the callback it came from", text, "WebSocket.ProcessMessage Lua error:")
  T.contains("and its text", text, "fixture handler failure")
  T.eq("the connection stays up", connection.state, "connected")
  finish(connection)
end

T.section("credentials and private messages are absent below Ultra")
local output = table.concat(captured, "\n")
T.excludes("token not logged", output, token)
T.excludes("server auth error not logged", output, "private-error-token")
T.excludes("private state not logged", output, "private-state-value")
T.excludes("parser error not logged", output, "private-parser-token")
T.eq("no swallowed timer failures", clock.errors, {})
clock.restore()
print = realPrint
T.finish()
