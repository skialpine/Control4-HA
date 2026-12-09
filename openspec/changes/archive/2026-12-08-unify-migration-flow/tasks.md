# Tasks

Run `make check` and `make test` after every task group, and audit before each
commit.

## 1. Fixes in the engine both flows share

- [x] 1.1 Delete compatibility code for earlier builds:
  - the field repair at `switch-upgrade.lua:163-167`;
  - `previousReleaseRecovery` and its test (`test_ha_additional_migration.lua`
    near line 1851);
  - the release-revision branch of `canRecheckSaved`.

  Keep the same-revision `sceneMoveVerified` Continue path and the saved-stage
  recheck.
- [x] 1.2 Make `recordFailure` show a failed step's own message, followed by
  "The old driver remains in place.", and trace `cutoverStep` for every record.
  Add tests that a BP failure and a legacy failure each show their cause.
- [x] 1.3 Add `settled(record)` and use it in `availability`, `start` and the done
  check. A record whose original is gone and that never moved control leaves the
  batch. Test both flows: a removed original before cutover no longer blocks a
  new start, and one after cutover still needs recovery.
- [x] 1.4 Add `record.recovery` reason codes where recovery messages are set.
  Replace the message comparisons in `upgrade-shared.lua`, `legacy-migration.lua`
  and `recoveryRequired`, and update the assertions that compared message text.

- [x] 1.5 Verify moved actions inside If blocks and loops. Record each action by
  its path through the blocks, not only its top-level position, so a Turn On
  inside an If block verifies like a top-level one for every family. Disabled
  actions and conditions on the original still hold the driver.

## 2. The BP Switch as a profile

- [x] 2.1 Add the `HA.Switch.c4z` version 106 profile to
  `legacy-driver-profile.lua`:
  - Relay 1→2;
  - button links 200→300, 201→302, 202→301;
  - gateway input 999 `HA_DEVICE` to Coordinator port 1, with `self = true`;
  - a selection reader for the Entity ID property and variable, which must agree.

  The driver-XML role check must pass for it.
- [x] 2.2 Make `migration-assessment.source`, `forSource` and `families` resolve
  the BP Switch through the profile and key on having a profile, not on origin.
  Remove the prototype-107 mode checks (`switchMigrationModeIssue`), and do the
  same in `upgrade-shared.lua`.
- [x] 2.3 Add profile and assessment tests for the BP Switch:
  - 106 is a source;
  - 107 is not;
  - an Entity ID property and variable that disagree hold it;
  - a BP Switch on another Coordinator is not listed.

## 3. One flow

- [x] 3.1 Route BP Switch records through the legacy flow, and port the BP 106
  scenarios from `test_ha_switch_upgrade.lua` to real-assessment scenarios in
  `test_ha_additional_migration.lua`:
  - relay and button-link moves;
  - 999 released, not moved;
  - Turn On / Turn Off verified;
  - rollback rebinding 999;
  - another-Coordinator exclusion;
  - a duplicate entity;
  - a `light.*` entity.
- [x] 3.2 Delete the BP flow:
  - `switchFlow` and its helpers in `switch-upgrade.lua` (connection planning,
    power actions and worklist, `stageProgrammingNames`, button-device transfer,
    `approveTarget`, `moveManualRelays`, `recheckConnections`, `listSwitches`);
  - `switch-replacement.lua`;
  - the BP branches of `upgrade-shared.lua` (`status`, `blankStage`,
    `stageNames`);
  - `catalog:legacySwitchChoice` if it has no other caller;
  - `test_ha_switch_upgrade.lua` and `test_ha_switch_replacement.lua`.
- [x] 3.3 Remove the `approve_target`, `move_relays` and `recheck_connections`
  page actions from `switch-upgrade-page.lua`. Remove the BP-only paths
  (`confirmLoad`, relay move, programming confirmation, copied settings) from
  `switch-upgrade-ui.js` and `switch-upgrade-ui.test.mjs`.
- [x] 3.4 Remove `PHASE.manual`, `PHASE.target` and `PHASE.restored`, and every
  remaining origin-based branch in migration code.

## 4. Simplify the engine

- [x] 4.1 Replace `M.attach`, `flowFor` / `flowOf` and the hook tables with
  direct calls:
  - turn `savedStage`, `hiddenLoads`, `programActions`, `commandAliases` and
    `trace` into constants;
  - turn the launcher-only hooks into `profile.companion` branches.
- [x] 4.2 Split the code into `src/ha/migration.lua` (batch),
  `src/ha/migration-cutover.lua` (per-record steps) and
  `src/ha/migration-programming.lua` (pure programming checks). Update the
  Coordinator's wiring and the module paths in the tests. Rename
  `test_ha_additional_migration.lua` to `test_ha_migration.lua`.
- [x] 4.3 Reduce the scene step:
  - save the batch at `scene_transfer`, flush, then remove members;
  - delete `readDurableObject`, `pollReadback`, `SCENE_REMOVAL_KEY`,
    `confirmCutover` and `lighting.checkpointProof`, with their storage tests;
  - keep the test that a restart at `scene_transfer` goes to recovery.
- [x] 4.4 Measure the result with `wc -l` against the design's targets (about
  2,700 lines for the three engine modules; about 8,800 lines for the 14
  migration files). Report any large shortfall.

  Measured: the three engine modules total 3,164 lines (about 460 over), and the
  14 migration files total 9,030 (about 230 over). Most of the gap is in
  `migration-cutover.lua`. The per-record steps stay methods the engine
  inherits through a metatable instead of functions called with the engine.

## 5. Docs

- [x] 5.1 CHANGELOG and README:
  - a BP Switch migrates like any other predecessor;
  - Programming Quick Setup cannot verify holds the driver until it is changed;
  - a failed step names its cause;
  - a removed original no longer blocks other migrations.
- [x] 5.2 Update `documentation/compatibility.md`,
  `documentation/template-reuse.md` and `documentation/first-demo-packages.md`
  for one flow, removing the prototype button-mode and scene-checkpoint
  descriptions.

## 6. Lab verification

- [x] 6.1 BP 106 round on the lab controller:
  - migrate a BP Switch with a relay, a keypad button link, link 999 and incoming
    Turn On / Turn Off;
  - check the moved connections, the names, the Programming review and the
    removal review;
  - force a failure and check that the message names the cause and that rollback
    restores 999;
  - check that a BP Switch on a second Coordinator is not listed;
  - try a `light.*` entity;
  - delete an original mid-batch, then start another migration.

  Result: every check passed. The relay and both button links moved, the
  Programming review listed both incoming actions, and naming and removal review
  worked. A `light.*` entity migrated and controls the light. The forced failure
  restored 999 but its message did not name the cause; the rollback message now
  leads with the failed step (for example, the new driver didn't report the
  device's state), retested on the lab controller. A migration whose original is
  deleted at Programming review leaves its unused new driver for the installer to
  remove.
- [x] 6.2 Legacy round on the lab controller:
  - a Light with two scenes, interrupted once between the flush and the removal;
  - a launcher Media Player;
  - Blinds→Garage, Event and Alarm Panel;
  - a Coordinator update during a pending Programming review.

  Result: every check passed after two fixes. The automatic scene move refused
  every scene on a color light: the comparison counted color values Director
  derives from X and Y, and the copy never set a step's color. It also counted
  the light's color-tracking coordinates, which Director keeps once per light
  and resets on a project load. With both fixed, the Light's two scenes moved
  and verified. Interrupted after the save and before the removal, the
  migration came back in recovery with every original scene member in place;
  after the project backup was restored it resumed and finished on its own. A
  launcher Media Player, Blinds→Garage, Event and Alarm Panel migrated in one
  batch: pause and play, arm and disarm, and an event press all reached Home
  Assistant, and the alarm's room selections moved. A Coordinator update during
  the Blind's pending Programming review kept the review; once the script was
  moved, the Blind finished. Coordinator updates during a pending lighting
  review also kept it.

## Workflow follow-up

- Open the pull request when the tasks are done or blocked on the owner. Merge
  only after the Codex review and the pull-request audit are clear on the final
  head.
- Archive the change after merge.
