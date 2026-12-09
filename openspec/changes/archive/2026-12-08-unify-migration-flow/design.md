# Design

## Context

See proposal.md (Why) for the motivation.

**Current shape.** `switch-upgrade.lua` (3,106 lines) holds three things:

- the shared engine: the batch, listing, review, start, run, resume, ownership,
  naming and removal review;
- the whole BP Switch flow;
- the scene checkpointing used only by the legacy flow.

`legacy-migration.lua` (1,836 lines) holds the legacy flow. Its `M.attach`
copies about 25 methods onto the engine. Each record dispatches through
`flowOf(record)`, which looks the record up in one of two 20-hook tables by
`source.origin`.

**What the legacy flow already does that the BP flow re-implements:**

- **Connections.** `legacy-driver-profile.lua` declares each connection's role:
  - `bindings`: the protocol driver's ports;
  - `proxyBindings`: ports on its proxies;
  - `gateway`: the port that reaches Home Assistant;
  - `resolve`: `byClass` / `stays` handling.

  `additionalEdges` and `movableRole` turn these into the connections the
  migration moves. The gateway's own input is the only one excluded.
- **Programming.** `programmingBlock` / `additionalProgramming` find every
  action on the original and verify each one moved, by position.
- **Gateway.** `gatewayLink` / `gatewayAt` read the original's Home Assistant
  link. Rollback rebinds it through the same table.
- **Ownership.** `installation-scope.lua` already treats an original whose
  gateway is this Coordinator as the same installation.

**Verified facts the design relies on:**

- The suite Coordinator's port 1 is the `HA_DEVICE` provider (`drivers/coordinator/driver.xml`).
  A BP Switch's input 999 binds to it.
- The Switch accepts `light`, `switch` and `input_boolean` loads (`contract.loadDomain`).
  `catalog:exactLoadChoice(entity, "switch")` searches the switch family's index.
- The suite never shipped. No installation holds a migration batch saved by an
  earlier build.
- Prototype Switch 107 was never deployed (owner, 2026-12-08). BP Switch 106 is
  installed in the field.

## Goals / Non-Goals

**Goals:**

- One migration engine with no per-origin hook table. A predecessor differs only
  in its profile data, and in a `companion` branch for the media-player families.
- BP Switch 106 migrates with the same connection, gateway, programming, rollback
  and naming code as a legacy driver.
- About 2,400 fewer source lines across the 14 migration files (11,225 today,
  about 8,800 after). Most of the cut is in `switch-upgrade.lua` plus
  `legacy-migration.lua`, which go from 4,942 lines to about 2,700. Tests go from
  about 7,950 to about 5,700 lines.

**Non-Goals:**

- Changing how the 14 legacy families migrate. Their tests must pass unchanged
  apart from module paths and the reason-code assertions.
- The BP in-place updates (Light, Fan, Blinds and so on), the prototype Light,
  and how the legacy Coordinator recognizes prototype children.
- Changes to the page's look beyond removing the dropped steps.
- Moving `migration-lighting`, `migration-relays`, `migration-companion`,
  `migration-mini-apps` or `migration-selection`. They are shared already.

## Decisions

### 1. The BP Switch is a profile, not a flow

A `legacy-driver-profile.lua` entry for `HA.Switch.c4z`:

```lua
{
  family = "switch", model = "HA Switch", manufacturer = "BP", version = "106",
  proxies = {}, events = {},
  gateway = { input = 999, class = "HA_DEVICE", port = ids.coordinatorBinding,
              files = { "HA.Coordinator.c4z" }, self = true },
  bindings = {
    [999] = input,
    [1] = { class = "RELAY", name = "Relay", provider = true, new = ids.relay },
    [200] = { class = "BUTTON_LINK", name = "Top Button Link", provider = true, new = 300 },    -- On
    [201] = { class = "BUTTON_LINK", name = "Bottom Button Link", provider = true, new = 302 }, -- Off
    [202] = { class = "BUTTON_LINK", name = "Toggle Button Link", provider = true, new = 301 }, -- Toggle
  },
  selection = <reads the Entity ID property and variable; both must agree>,
}
```

The ports follow the parity inventory (`documentation/parity/inventory.md`,
Switch rows 141-148) and the suite Switch's `driver.xml`. The profile test that
checks every role against the driver XML files covers the new entry.

`self = true` means the gateway must be this Coordinator, so a BP Switch bound to
another Coordinator is not listed. `migration-assessment.source` tries the
profile first, so `ids.legacyPrototypes["HA.Switch.c4z"]`, `origin.bp` and
`origin.prototype` stop deciding anything in migration. `forSource` and
`families` key on having a profile, not on `origin == legacy`.

*Alternative considered:* keep the BP flow and share more helpers. That keeps the
two-flow dispatch and the bugs that come from the flows differing. Rejected by
the owner.

### 2. One rule for the original's Home Assistant link

`additionalEdges` is the only place that excludes the gateway input, and it uses
`profile.gateway.input`. `expectedRelays`, `connectionPlan`, `manualWork` and
`connectionPeerIssue` go. This fixes the bug where the BP flow counted the 999
link as a connection to move.

### 3. Programming: verify or hold

The BP Turn On / Turn Off actions go through `programmingBlock` and
`additionalProgramming` like any legacy action. `powerCommands` already matches
"Turn On" and "Turn Off". Programming that cannot be verified holds the driver
at the list with its device and event; there is no "I checked it" path. That
removes these:

- `planPowerActions`, `havePowerActions`, `requiresProgrammingConfirmation`,
  `holdForProgramming`;
- the `manualProgramming` waiting and confirmed states;
- `stageProgrammingNames`.

### 4. Delete every prototype-107 path

These go:

- `applyButtons`, `resolveButtonDevice`, `transferButtonDevice`;
- `approveTarget` and `PHASE.target`;
- `moveManualRelays`, `recheckConnections` and `PHASE.manual`;
- `switchMigrationModeIssue` for the bridge and buttons modes;
- `switch-replacement.lua` (`HA_SWITCH_COPY_SETTINGS`, `HA_SWITCH_UPGRADE_STATUS`);
- the BP branch of `upgrade-shared.blankStage` and `upgrade-shared.status`;
- `catalog:legacySwitchChoice`, if nothing else calls it.

The profile identifies version 106 only, so a 107 is not a migration source.

### 5. Engine modules

- **`src/ha/migration.lua`** (about 1,250 lines, from `switch-upgrade.lua`) owns
  the batch:
  - save and restore, the view and the list;
  - review, start, run and resume;
  - `recordFailure`, `finishNames`, `reviewRemoval`;
  - adding the destination, waiting for it to be ready, and the ownership check.
- **`src/ha/migration-cutover.lua`** (about 1,200 lines, from
  `legacy-migration.lua`) owns the per-record steps:
  - preflight, dependencies, selection and release;
  - verifying cutover, scenes, and finishing the transfer;
  - rollback, restored, `checkReplacement`, naming, and the stage recheck.

  Its functions take the engine as their first argument, and the engine calls
  them directly.
- **`src/ha/migration-programming.lua`** (about 250 lines) holds pure functions:
  `programmingBlock`, `approvedActions`, `movedScripts`, `additionalProgramming`.

`M.attach`, `flowFor` / `flowOf`, both hook tables and the dispatchers go. Each
hook becomes engine code. The legacy launcher-only hooks (`roomPlayerChoice`,
`checkDrivers`, `addDrivers`, mini-app removal rows, `referenceDetails`) become
`if profile.companion` branches.

These become constants: `savedStage = true`, `hiddenLoads = true`,
`programActions = On/Off/Toggle` with aliases, and `trace = traceLegacy`.

*Alternative considered:* a single `migration.lua`. At about 2,700 lines it would
be the suite's largest file again. Splitting by batch, record and programming
keeps each module around 1,200 lines or less, with a one-way dependency.

### 6. Failures name their cause

`recordFailure` shows the message carried by a failed step (an `assert` string or
a step's `{ message = ... }`) when it is plain text and not an internal code,
followed by "The old driver remains in place." The generic text is used only
when there is no message. `cutoverStep` is always traced, through `traceLegacy`.

### 7. A removed original leaves the batch

A helper, `settled(record)`, is used by `availability`, `start` and the done
check. It drops a record when its original device no longer exists and the record
never moved control. That means:

- its phase is not cutover, scene_transfer, recovery or naming;
- it has no `relayStarted`;
- it has not released its gateway.

A record that moved control still needs recovery. This adds no new state.

### 8. Recovery reason codes

`record.recovery` holds a short code, such as `scene_transfer`, `selection` or
`backup`, set where the recovery message is set today. The message comes from
the code. Comparisons on message text (`upgrade-shared.lua:121-124`,
`legacy-migration.lua:1736-1743`, `recoveryRequired`) read the code. The field
replaces a comparison, so it adds no state.

### 9. Scene step: save, flush, remove

Before the first original-member removal, the batch is saved with
`phase = scene_transfer` and flushed. A restart that finds `scene_transfer` goes
to recovery, as it does today. These go:

- `readDurableObject`, `pollReadback`, `SCENE_REMOVAL_KEY`, `confirmCutover`;
- `lighting.checkpointProof`.

The flush is the guarantee the template's persistence gives. The polling
guarded against an early acknowledgement that only simulated storage ever
showed, and the controller passed every check on its first read. The owner
approved the reduction.

### 10. Recheck paths kept and dropped

**Kept:**

- the saved-stage recheck (`legacyStageIssue`): a Coordinator update can land
  while a migration waits on Composer edits;
- the same-revision "scenes moved but the selection timed out → Continue" path
  (`sceneMoveVerified`), which is a runtime case.

**Dropped:**

- `previousReleaseRecovery`;
- the release-revision recheck of a recovery (`canRecheckSaved`'s
  `revision > savedRevision` branch);
- the field repair at `switch-upgrade.lua:163-167`.

## Risks / Trade-offs

- **Unverifiable BP Programming now blocks.**
  - Risk: an installer whose BP Switch has, for example, a Turn On inside a
    conditional sees the driver held where the old flow offered a confirmation.
  - Mitigation: the hold names the device and event. Add a confirmation back only
    if a lab run or a user shows a need.
- **BP Entity ID domains.**
  - Risk: the BP flow sent any load domain to `directSwitch`, while the shared
    flow needs `exactLoadChoice(entity, "switch")`.
  - Mitigation: a test covers a BP Switch on a `light.*` entity. If the switch
    index omits it, the profile's choice uses the load family the entity
    resolves to.
- **Duplicate-entity detection.**
  - Risk: two BP Switches on one entity were caught by `listSwitches`; now
    `checkOwnership` over `project.claims` must catch them.
  - Mitigation: a ported test covers it.
- **Scene step reduction.**
  - Risk: it guards a destructive step.
  - Mitigation: a lab run with a two-scene Light, interrupted between the flush
    and the removal.
- **Large diff.**
  - Risk: the change touches the most complex code in the suite right before
    stable.
  - Mitigation: ordered commits with the suite green after each, and the legacy
    tests kept unchanged as the regression net.

## Migration Plan

- No saved-data migration: no installation holds a batch from an earlier build.
- Tests stay green after every commit, in the order in tasks.md.
- Lab rounds on the lab controller after the code lands:
  - **BP 106 round:**
    - relay, button link, link 999, and Turn On / Turn Off;
    - a forced failure and rollback;
    - a BP Switch on another Coordinator;
    - a `light.*` entity;
    - an original deleted mid-batch.
  - **Legacy round:**
    - a Light with two scenes;
    - a launcher Media Player;
    - Blinds→Garage, Event and Alarm Panel;
    - an update during a pending Programming review.
- Rollback: revert the merge. The code before this change can read no batch that
  this change writes differently, because the batch format does not change apart
  from the `recovery` code. Older code ignores that field.
