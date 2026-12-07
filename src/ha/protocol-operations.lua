-- The requests a child driver sends its Coordinator over HA_SUITE_V1, and the
-- facts both ends must agree on, kept once for both.
local codec = require("ha.codec")
local contract = require("ha.contract")
local operations = require("ha.operations")
local Selection = require("ha.selection")
local mediaAppPackages = require("ha.media-app-packages")
local M = {}

local function service(operation)
  return function(entity, arguments)
    return operations.build(operation, entity, arguments)
  end
end

-- check(entity, arguments) is truthy for a request both ends accept; a service
-- call's check returns the Home Assistant call. A setup operation may name an
-- entity the child has not selected. coordinatorMs is how long the Coordinator
-- waits on Home Assistant before it answers timeout; the child waits marginMs
-- longer, so it hears that answer instead of timing out first. childMs is the
-- child's wait where the Coordinator's work has no single deadline.
local OPERATIONS = {
  catalog = {
    setup = true,
    childMs = 15000,
    check = function(_, arguments)
      return contract.catalogQuery(arguments)
    end,
  },
  resolve = {
    setup = true,
    coordinatorMs = 40000,
    marginMs = 5000,
    check = function(_, arguments)
      return Selection.query(arguments)
    end,
  },
  verify_target = { setup = true, coordinatorMs = 12000, marginMs = 3000, check = operations.verifyTarget },
  read_load = { coordinatorMs = 12000, marginMs = 3000, check = operations.readLoad },
  service = { coordinatorMs = 10000, marginMs = 5000, check = service("service") },
  indicator = { coordinatorMs = 10000, marginMs = 5000, check = service("indicator") },
  -- Preparation can await enrollment in HA Gesture Bridge.
  prepare = { coordinatorMs = 30000, marginMs = 5000, check = service("prepare") },
  -- A large Radio Browser folder took 11 s in the lab. The Coordinator also
  -- checks the read it names (data-reads); a child checks only its shape.
  data = {
    coordinatorMs = 30000,
    marginMs = 10000,
    check = function(_, arguments)
      return codec.isObject(arguments) and type(arguments.read) == "string"
    end,
  },
  install_apps = {
    childMs = 45000,
    check = function(_, arguments)
      return type(arguments) == "table" and mediaAppPackages.files(arguments.files) or nil
    end,
  },
}

-- Failure statuses a result may carry as they are; the child reports any other
-- failure as invalid_response.
local FAILURES = {}
for _, status in ipairs({
  "rejected",
  "timeout",
  "disconnected",
  "retired",
  "busy",
  "invalid_response",
  "invalid_state",
  "invalid_entity",
  "invalid_path",
  "permission_denied",
  "not_found",
  "unavailable",
  "invalid_catalog",
  "unsupported_catalog_version",
  "invalid_revision_confirmation",
  "incomplete_catalog",
  "invalid_filtered_catalog",
  "filtered_read_failed",
  "read_failed",
  "redirect_refused",
  "request_failed",
  "catalog_unverified",
  "revision_changed",
  "invalid_cursor",
  "invalid_family",
  "invalid_endpoint_metadata",
  "filtered_registry_failed",
  "unsupported_endpoint",
  "indicator_unavailable",
  "invalid_code",
  "unsupported_preparation_version",
  "too_large",
  "invalid_request",
  "unsupported",
}) do
  FAILURES[status] = true
end

function M.known(operation)
  return OPERATIONS[operation] ~= nil
end

function M.setup(operation)
  local spec = OPERATIONS[operation]
  return spec ~= nil and spec.setup == true
end

-- The checked request, or nil when either end would refuse it.
function M.check(operation, entity, arguments)
  local spec = OPERATIONS[operation]
  return spec and spec.check(entity, arguments) or nil
end

function M.coordinatorTimeout(operation)
  return OPERATIONS[operation].coordinatorMs
end

function M.childTimeout(operation)
  local spec = OPERATIONS[operation]
  return spec.childMs or spec.coordinatorMs + spec.marginMs
end

function M.failure(status)
  return FAILURES[status] == true
end

-- Every operation, for tests that hold both ends to these facts.
function M.names()
  local names = {}
  for name in pairs(OPERATIONS) do
    names[#names + 1] = name
  end
  table.sort(names)
  return names
end

return M
