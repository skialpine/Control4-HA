# Proposal

## Why

Quick Setup migrates predecessors through two flows that solve the same problem
differently. The BP Switch flow in `switch-upgrade.lua` came first, while we were
still learning how migration works. The legacy-suite flow in `legacy-migration.lua`
came later, is driven by profile data for 14 families, and handles every case the
BP flow handles, more simply. Together the two flows and their shared engine are
about 4,900 lines, joined by 20 hook functions copied onto one object. Lab runs
before the first stable release found bugs that exist only because the flows
differ:

- the BP flow counted the original's own Home Assistant link as a connection to move
- a failed BP step showed a generic message and logged nothing about its cause
- a record whose original was removed blocked every later migration

The owner decided that the BP Switch and the legacy Switch should migrate through
the same code, simplified as far as possible.

About 600 lines of the BP flow serve prototype Switch 107 in bridge or buttons
mode. That prototype was never deployed. The BP Switch 106 in the field is the
predecessor that matters.

## What Changes

- The BP Switch (`HA.Switch.c4z` version 106) becomes a predecessor profile next to
  the legacy-suite families and migrates through the same flow:
  - its Relay and three Button Links move to the same suite connections as today;
  - its Home Assistant link (Device Link 999 to the Coordinator) is the profile's
    gateway, so it is released and restored by the same rule as a legacy gateway.
- The separate BP Switch flow is deleted. This includes:
  - **BREAKING** (prototype only): every prototype Switch 107 path. That covers the
    bridge and buttons Operation Modes, button-device transfer, mid-run load
    confirmation, the manual relay step and connection recheck, the Button
    behavior and LED Behavior copy, and the replacement status request.
  - the early renaming of the replacement during programming review.
- Programming Quick Setup cannot verify holds that driver at the list and says
  where the Programming is. No predecessor offers an installer "I checked it"
  confirmation any more.
- Before scene members are removed, the migration saves the batch at the scene
  step and flushes it, then removes them. A restart at that point leads to
  recovery. The separate scene-removal intent record and its read-back polling are
  removed.
- One engine serves every predecessor and fixes these cases:
  - a failed step shows its real cause, keeps the original in place, and is logged
    when Coordinator logging is on;
  - a record whose original was removed before control moved leaves the batch and
    no longer blocks later migrations;
  - recovery decisions read a saved reason, not the text of a message.
- Compatibility code for earlier suite builds is deleted, because the suite never
  shipped. That covers the generic backup-warning recheck and repairs to fields
  saved by older records.
- The hook table and the method copying are replaced by one engine with three
  modules: the batch, per-record cutover, and pure programming checks. The target
  is about 2,400 fewer lines across migration code, and about 2,200 fewer test
  lines.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `migration-assistance`:
  - the BP Switch migrates through the shared predecessor flow, without prototype
    button modes;
  - Programming Quick Setup cannot verify holds the driver, with no installer
    confirmation;
  - the scene transfer is saved before removal begins;
  - a failed step names its cause;
  - a removed original does not block the batch;
  - the earlier-build backup-warning scenario is removed.

## Impact

- **Code:**
  - `src/ha/switch-upgrade.lua` and `src/ha/legacy-migration.lua` are replaced by
    `src/ha/migration.lua`, `src/ha/migration-cutover.lua` and
    `src/ha/migration-programming.lua`.
  - `src/ha/switch-replacement.lua` is deleted.
  - These change: `src/ha/legacy-driver-profile.lua` (new BP Switch profile),
    `src/ha/migration-assessment.lua` (the BP source goes through the profile;
    prototype mode checks go), `src/ha/upgrade-shared.lua`,
    `src/ha/switch-upgrade-page.lua`, `src/ha/switch-upgrade-ui.js` (three page
    actions and the BP-only UI paths go), and the Coordinator's wiring of the
    migration module.
- **Tests:**
  - `test/test_ha_switch_upgrade.lua` and `test/test_ha_switch_replacement.lua`
    are deleted.
  - Their BP 106 cases move to profile-driven scenarios that use the real
    assessment.
  - `test/test_ha_additional_migration.lua` becomes `test/test_ha_migration.lua`.
  - The UI tests drop the removed paths.
- **Page API:** `approve_target`, `move_relays` and `recheck_connections` are
  removed from `HA_SWITCH_UPGRADE`. The Switch's `HA_SWITCH_UPGRADE_STATUS` and
  `HA_SWITCH_COPY_SETTINGS` requests are removed.
- **Docs:** the CHANGELOG and README note the behavior changes.
  `documentation/compatibility.md`, `documentation/template-reuse.md` and
  `documentation/first-demo-packages.md` describe one flow.
- **Not changed:**
  - the Switch driver's runtime behavior, apart from the removed migration
    requests;
  - in-place updates of BP drivers;
  - the 14 legacy families' migration behavior (connections, scenes, programming,
    mini-apps, gateway checks).
