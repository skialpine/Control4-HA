-- Exercise the installed driver and its own module bundle through Director's UI
-- request and device-message entry points. Only the remote Coordinator is simulated.
return function(family)
  local codec = require("ha.codec")
  local contract = require("ha.contract")
  local ids = require("ha.identities")
  local Peer = require("coordinator_peer")
  local domain = family == "light" and "light" or "switch"
  local device, coordinator = C4:GetDeviceID(), 42
  local input = family == "light" and ids.lightCoordinatorBinding or ids.coordinatorBinding
  local sent, failure, source = {}, nil, nil
  local revision = string.rep("a", 64)
  local peer
  local function receive(packet)
    sent[#sent + 1] = { op = packet.op, operation = packet.operation }
    local kind, data = "selected", codec.object({})
    if packet.op == "request" then
      assert(packet.operation == "catalog" and packet.arguments.family == family)
      assert(packet.arguments.names_sensor == nil, "default web browse unexpectedly read a secondary sensor")
      kind = "result"
      data = { request_id = packet.request_id, operation = "catalog", status = failure or "catalog" }
      if not failure then
        local cursor = packet.arguments.cursor or 1
        assert(cursor == 1 or (cursor == 2 and packet.arguments.revision == revision))
        local name = cursor == 1 and "Hallway" or "Kitchen"
        local view = source
          and contract.catalogView(coordinator, peer.boot, peer.epoch, {
            device = device,
            session = packet.session,
            selection = packet.selection,
          }, revision, family)
        if packet.arguments.known_view then
          assert(source and packet.arguments.known_view == view)
          data.catalog = {
            unchanged = true,
            view = view,
            family = family,
            revision = revision,
            total = 2,
            source = source,
          }
        else
          data.catalog = {
            entities = codec.array({
              {
                entity_id = domain .. "." .. name:lower(),
                domain = domain,
                name = name,
                attributes = codec.object({}),
              },
            }),
            family = family,
            revision = revision,
            total = 2,
            source = source or "native",
            view = cursor == 1 and view or nil,
            cursor = cursor,
            next_cursor = cursor == 1 and 2 or codec.null,
          }
        end
      end
    elseif packet.op ~= "select" then
      return
    end
    peer.emit(kind, data, packet)
  end
  peer = Peer.new({ device = device, coordinator = coordinator, input = input, receive = receive })
  local answer
  function C4:SendDataToUI(command, params)
    if command == "HA_SETUP_PAGE" then
      answer = codec.decode(params.json)
    end
  end
  OBC[input](input)
  local function browse(tag, cursor, known)
    answer = nil
    local before = #sent
    local params = codec.object({
      request = tag,
      cursor = cursor,
      revision = cursor and revision or nil,
      known_view = known,
      known_revision = known and revision or nil,
    })
    UIRequest("HA_SETUP_BROWSE", { DATA = C4:Base64Encode(codec.encode(params)) })
    assert(
      #sent == before + 1 and sent[#sent].op == "request" and sent[#sent].operation == "catalog",
      "Browsing must send only one catalog request"
    )
    assert(answer and answer.request == tag, "Packaged Device Setup did not return its correlated catalog response")
    return answer
  end
  local first = browse("page-one")
  assert(first.choices[1].name == "Hallway" and first.next_cursor == 2 and first.revision == revision)
  local second = browse("page-two", first.next_cursor)
  assert(second.choices[1].name == "Kitchen" and second.next_cursor == nil)
  for _, example in ipairs({
    { "permission_denied", "Home Assistant denied access" },
    { "disconnected", "Check the Home Assistant connection" },
  }) do
    failure = example[1]
    local response = browse(failure)
    assert(type(response.error) == "string" and response.error:find(example[2], 1, true))
    assert(response.choices == nil)
  end
  failure = nil
  assert(browse("retry").choices[1].name == "Hallway")

  -- A pre-reuse peer never issues a proof and receives no extension fields.
  assert(browse("legacy-peer", nil, string.rep("b", 64)).choices[1].name == "Hallway")
  for _, origin in ipairs({ "native", "companion" }) do
    source = origin
    first = browse(origin .. "-empty-view")
    assert(first.choices[1].name == "Hallway")
    assert(browse(origin .. "-next", first.next_cursor).choices[1].name == "Kitchen")
    local reopen = browse(origin .. "-confirmed", nil, assert(first.view))
    assert(reopen.unchanged and reopen.view == first.view and reopen.choices == nil and reopen.next_cursor == nil)
    assert(reopen.helper == (origin == "companion"))
  end
  local previous = first.view
  peer.epoch = 2
  OBC[input](input)
  local reconnected = browse("new-connection", nil, previous)
  assert(reconnected.choices[1].name == "Hallway" and reconnected.view ~= previous)

  local sendUIRequest = SendUIRequest
  SendUIRequest = function(id, command, params)
    assert(id == device and command == "HA_SELECTION_IDENTITY")
    local xml = UIRequest(command, params)
    assert(type(ParseXml(xml).selection) == "string", "The installed selection handler must return valid XML")
    return xml
  end
  local identity = require("ha.migration-selection").read(device)
  SendUIRequest = sendUIRequest
  assert(
    identity and identity.key == "" and not identity.buttons,
    "The migrated identity round trip must recognize an unconfigured installed driver"
  )
end
