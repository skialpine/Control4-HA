# Tasks

## 1. Split the migration flows

- [x] 1.1 In `switch-upgrade.lua`, dispatch once on the record's origin and split `finishRecordNames`, `checkReplacement`, `rollback`, `restoreControl`, `waitReady`, `destination` and `view` into one function per flow. Verify: the full suite passes with no assertion changes.
- [x] 1.2 Move the Legacy HA flow into its own module, with no other edits. Verify: the full suite passes; `switch-upgrade.lua` keeps only the shared and BP Switch code.
- [x] 1.3 Replace the two durable-readback polls with one shared helper and named retry constants. Verify: the scene-removal and cutover tests pass.
- [x] 1.4 Name the origin, phase and replacement-status values once, and use them everywhere. Verify: `rg '"Legacy HA"' src` finds only the constant.

## 2. Break up long functions

- [ ] 2.1 Split `migration-lighting.lua` `moveDirectScenes` into stage, removal and cleanup steps that share one context table. Verify: the scene migration tests pass, and each function is under about 80 lines.
- [ ] 2.2 Give `Hub:_operation` a table of handlers, one per operation, and use the same `request_id` check for `install_apps`. Verify: the Hub tests pass.
- [ ] 2.3 Lift the closures of `Catalog:refresh`, `Consumer:receive`, `choices.apply`, `release-check` `installActions` and `device-driver` `M.install` into functions with an explicit context. Verify: each test file passes, and no function is over about 80 lines.
- [ ] 2.4 Split Media Apps `M.add` into validate, install-switcher and add-app steps with one run table and one stale-player check. Verify: `test_ha_media_apps.lua` passes.
- [ ] 2.5 In `switch-upgrade-ui.js`, extract the per-row renderers and a state-to-heading table. Have Lua send the result-phase instruction wording, and have the page render only `entry.instruction`. Verify: the JS UI tests pass, and a rendered page shows the same text as before.

## 3. One definition per fact

- [ ] 3.1 Add `contract.boundProvider` and use it in `legacy-driver-profile.gatewayAt`, `switch-upgrade` `legacyLink`, `migration-relays.provider` and `legacy-endpoints`. Verify: the migration and Quick Setup detection tests pass.
- [ ] 3.2 Export the setup mode labels, the gesture contract versions, the revision and entity validators, and the catalog limits from their owning modules, and remove the copies. Verify: `rg` finds each literal once.
- [ ] 3.3 Have `tools/check_packages.py` and `tools/release_manifest.py` read the package identities from the Lua emitter, not their own tables. Verify: `make suite-verify` passes, and removing a family from the Lua side fails the check.

## 4. Test infrastructure

- [ ] 4.1 Add `ha_fixtures.adapter(module, entity, opts)` with `lastNote(command, since)`, and move the five adapter test files onto it. Verify: each file passes with the same assertion count.
- [ ] 4.2 Build `ha_fixtures.project` on the shim's device lookup, and move `test_ha_legacy_driver_profile.lua` onto it. Verify: the tests pass, including list-based `GetDevices` lookups.
- [ ] 4.3 Pick one way to stub the Upgrade wizard (module patching or `package.loaded` injection) and use it in both Upgrade test files. Verify: both pass.
