# Proposal

## Why

The merge audit of PR #1 found maintainability debt too large to fix inside
that PR. The worst case is `src/ha/switch-upgrade.lua`: at 4,184 lines it holds
both the BP Switch upgrade and the Legacy HA migration, and 30
`origin == "Legacy HA"` branches choose between them function by function.
Several other functions are too long to review as a unit, and the adapter tests
copy one rig into five files. Each review round has kept finding defects in
these places, so the next change to any of them costs more than it should.

## What Changes

- Split the two migration flows in `switch-upgrade.lua`.
  - Dispatch once per record.
  - Give each flow its own naming, replacement check, rollback, restore-control
    and readiness functions.
  - Move the Legacy HA flow into its own module.
- Break up the functions that are too long to review as a unit:
  - `moveDirectScenes` (288 lines, 7 positional parameters)
  - `device-driver` `M.install` (480)
  - `Catalog:refresh` (390)
  - `Consumer:receive` (266)
  - `choices.apply` (258)
  - `Hub:_operation` (242)
  - `release-check` `installActions` (223)
  - Media Apps `M.add` (134)
  - `switch-upgrade-ui.js` `display` (272) and `renderStatus` (124)
- Give the migration result-phase instructions one writer, the Lua side, so the
  page renders only what Lua sends.
- Consolidate the shared facts the audit found listed in several places:
  - one `boundProvider` helper for the five copies of "is this input bound, and
    to whom?"
  - single definitions of the setup mode labels, gesture contract versions, the
    revision and entity validators, and the package identities
- Test infrastructure:
  - add one shared adapter test rig to `ha_fixtures`, replacing the five copies;
  - build `ha_fixtures.project` on the C4 shim's device lookup;
  - use one way to stub the Upgrade wizard.
- No user-visible behavior change.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

None. This is a refactor; behavior and requirements are unchanged, so the change
sets `skip_specs`.

## Impact

- `src/ha/switch-upgrade.lua` and a new Legacy HA migration module.
- `src/ha/migration-lighting.lua`, `device-driver.lua`, `catalog.lua`,
  `consumer.lua`, `choices.lua`, `hub.lua`, `release-check.lua`,
  `media-apps-setup.lua`, `switch-upgrade-ui.js`.
- `contract.lua`, `setup.lua`, `legacy-driver-profile.lua`, `migration-relays.lua`,
  `legacy-endpoints.lua`, `gesture-contract.lua`, and the package identity
  tables in `tools/`.
- `test/ha_fixtures.lua` and the adapter, migration and Upgrade tests.
- This change builds on PR #1 and starts after that PR merges.
