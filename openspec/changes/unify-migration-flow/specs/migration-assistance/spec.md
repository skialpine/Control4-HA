## MODIFIED Requirements

### Requirement: Preserve legacy HA project references

The migration SHALL account for the legacy driver and its proxy, including incoming and owned programming, relay and keypad bindings, load group membership, and Advanced Lighting Scene membership. It SHALL verify that transferred references preserve their original behavior and settings, including scene levels, rates, tracking, and other configured scene options.

#### Scenario: One Light belongs to several scenes

- **WHEN** the installer reviews a Light with direct or group-based scene participation
- **THEN** the review shows the affected scenes and groups and distinguishes the references that can be moved or checked in Composer
- **AND** after transfer the migration verifies membership and saved settings for each affected scene or group before offering removal
- **AND** changes to unrelated members in an affected scene or group block approval
- **AND** before releasing a Light's original Home Assistant connection or approving removal, the migration checks the native membership of every scene in the current Director scene inventory, including scenes whose project snapshots show no relevant members

#### Scenario: Direct lighting scene assignments can be moved automatically

- **WHEN** the installer approves a migration involving direct scene loads with one saved action each
- **THEN** Quick Setup can stage the corresponding replacement members through the Advanced Lighting agent
- **AND** it verifies the complete saved settings and sibling membership in every affected scene before removing the original members
- **AND** it saves the migration at its scene-transfer step before issuing the first original-member removal
- **AND** a mismatch before removing original members keeps the migration in review with the affected scene identified
- **AND** when color tracking and the scene color action are disabled, Director may initialize unused color coordinates. For a single non-flashing replacement Off action, the disabled color fade may equal the level fade or use zero to represent that same level fade. All active settings and original and sibling scene members must still match.
- **AND** preview approval, staging, recovery, and removal use the same comparison for original, replacement, and sibling members. Unused tracking coordinates may differ only when tracking and every color action on that member are explicitly disabled.
- **AND** opt-in Coordinator logging records the failed check and the names of differing scene fields.

#### Scenario: An automatic scene transfer is interrupted after removal begins

- **WHEN** Quick Setup has saved the scene-transfer step and an original scene member may have been removed without completing cutover
- **THEN** Quick Setup requires restoring the project backup and withholds further migration and removal approval
- **AND** the recovery instruction remains visible after reopening Quick Setup

#### Scenario: Scenes moved but the replacement selection timed out

- **WHEN** the original gateway connection is verified and a saved migration check confirms all scene references have moved correctly
- **THEN** Quick Setup offers Continue migration after refreshing or reopening the page
- **AND** the original gateway stays bound until the replacement claims the verified selection offer for that migration

#### Scenario: An agent action targets the old device

- **WHEN** a Timer Agent or another device contains programming that targets the legacy driver or its proxy
- **THEN** the review identifies the source event and the required action change
- **AND** an unresolved action keeps the affected row pending

#### Scenario: The old driver owns an event or an action cannot be verified

- **WHEN** a programming reference has no verifiable transfer
- **THEN** Quick Setup identifies the limitation before staging or supports a verified transfer of that reference

#### Scenario: A native Light event starts or stops a timer

- **WHEN** a native Light V2 On or Off event has one enabled Timer Agent command with a static timer ID
- **THEN** Quick Setup lists that event and any incoming commands that target the light
- **AND** cutover verifies that the same timer command and argument are on the matching replacement event and that the original event has been cleared
- **AND** an unsupported script identifies its device and event before staging

#### Scenario: A legacy keypad link has no verified equivalent

- **WHEN** a used link applies a brightness, temperature, or hue action whose equivalent cannot be verified
- **THEN** the review shows the linked keypad and required behavior and leaves the original usable until the reference is resolved

### Requirement: Every legacy driver has an upgrade or migration path

Every pinned original BP driver and every driver in the separate legacy driver
suite SHALL have either a verified in-place update or a Switch-style migration
to a suite driver. Detection or a manual checklist alone SHALL NOT satisfy this
requirement. Each path SHALL record its supported predecessor revisions. A
migration SHALL begin only after an installer request.

#### Scenario: An original BP package can keep its installed interfaces

- **WHEN** the installer updates a verified predecessor in place
- **THEN** the instance retains its room, saved Home Assistant target, native
  connections and Programming
- **AND** the installer can resume operation after the new driver confirms
  feedback

#### Scenario: A legacy driver needs a replacement

- **WHEN** the installer requests migration of a qualified legacy driver
- **THEN** the preview identifies its destination, retained settings,
  connections and Programming requiring attention
- **AND** the original remains available until a confirmed cutover with recovery
  comparable to the Switch workflow
- **AND** the public migration instructions refer to the predecessor as a legacy
  driver

#### Scenario: A legacy task has no qualified equivalent yet

- **WHEN** an installer or homeowner relies on a feature whose replacement has
  not passed the same task
- **THEN** assessment identifies the unqualified feature and pauses that
  device's migration with the original still working
- **AND** the gap blocks qualification of that family's migration path until an
  equivalent passes the task

#### Scenario: A legacy media player only launches apps

- **WHEN** the installer migrates a legacy Apple TV or Android TV media player
  whose Virtual Switcher is the room's additional video endpoint with nothing on
  its outputs, beside another driver as the room's player
- **THEN** the preview lists each mini-app with its app name and launch type
- **AND** the migration adds a Media Player for the same entity with its Remote
  Entity ID and button map, and HA Media Apps in the Virtual Switcher's room
  role
- **AND** cutover connects each mini-app's replacement to the same-numbered HA
  Media Apps input and leaves the room's other player unchanged
- **AND** before the original is released, the migration confirms that each
  moved App input finds its app and the Media Player, without opening an app on
  the room's TV; the installer's test after the migration opens one

#### Scenario: A legacy media player is the room's player

- **WHEN** the installer migrates a legacy Apple TV or Android TV media player
  that is the room's player, with mini-apps connected to its numbered inputs
- **THEN** the preview lists each mini-app with its app name and launch type
- **AND** the migration adds a Media Player in the player's room role, carrying
  and reading back the Remote Entity ID and button map, and HA Media Apps with
  the player's display connections
- **AND** cutover moves the player's display and room connections to HA Media
  Apps and its room audio to the Media Player, and connects each mini-app's
  replacement to the same-numbered HA Media Apps input
- **AND** before the original is released, the migration confirms that each
  moved App input finds its app and the Media Player, without opening an app on
  the room's TV; the installer's test after the migration opens one

#### Scenario: A legacy player's mini-apps are replaced

- **WHEN** the installer migrates a legacy Apple TV or Android TV media player
  with Netflix and YouTube TV mini-apps on its numbered inputs, and the project
  has Control4's Netflix and YouTube TV Universal Minidrivers
- **THEN** the preview lists those Universal Minidrivers as the mini-apps'
  replacements, matched by app name
- **AND** each replacement takes the mini-app's name and room and is connected
  to the mini-app's input number on HA Media Apps
- **AND** after testing, the two mini-apps are listed for removal with the
  player

#### Scenario: The project has no Universal Minidriver for a mini-app's app

- **WHEN** no Universal Minidriver in the project matches a legacy mini-app's
  app
- **THEN** the review names the app and the room and asks the installer to add
  Control4's Universal Minidriver for it to the room in Composer
- **AND** the migration connects the copy the installer adds
- **AND** the review offers no app driver of the suite's own instead
- **AND** until a replacement is connected, neither the mini-app nor the legacy
  player is listed for removal

#### Scenario: An Apple TV player's Apple TV+ mini-app

- **WHEN** a legacy Apple TV player's Apple TV+ mini-app opens the Home
  Assistant source TV
- **THEN** the review names Control4's Apple TV Universal Minidriver as its
  replacement, and the migration uses `um_Apple_TV.c4z` once it is in the
  project
- **AND** on a legacy Android TV player, a mini-app that opens a source named TV
  is not matched to the Apple TV app

#### Scenario: Legacy Programming uses runtime-created events

- **WHEN** a legacy Event or Select driver has Programming on events it created
  for event types or options
- **THEN** migration matches each event by its event type or option name to the
  replacement's event, never by event ID
- **AND** an event without an exact match remains in manual review and keeps the
  original in control

#### Scenario: A legacy driver depends on its own gateway

- **WHEN** a driver from the separate legacy suite reaches Home Assistant
  through its own gateway
- **THEN** migration proceeds only after that gateway's installation is verified
  to be the Home Assistant the Coordinator uses
- **AND** a different or unverified installation keeps the original in place and
  explains why

#### Scenario: A legacy use depends on an unmapped Programming action

- **WHEN** assessment cannot verify an equivalent action on the new driver
- **THEN** the list holds that driver and shows the device and event of the
  Programming to change, and the original driver stays in control
- **AND** the installer changes the Programming in Composer and refreshes the
  list; Quick Setup offers no confirmation that bypasses the check

#### Scenario: A BP Switch is migrated

- **WHEN** the installer migrates a BP Switch 106 connected to this Coordinator
- **THEN** it migrates through the same review, cutover, recovery and removal
  steps as a legacy-suite driver
- **AND** its Relay and its Top, Bottom and Toggle button links move to the
  matching connections of the suite Switch, and its Turn On and Turn Off
  Programming moves to the same commands
- **AND** its Home Assistant link to the Coordinator is released at cutover and
  restored if the migration rolls back
- **AND** a BP Switch connected to another Coordinator is not offered

## ADDED Requirements

### Requirement: Verify the replacement before cutover and report every outcome

The migration SHALL require a project backup and explicit approval of the reviewed plan. It SHALL preserve verified settings and require review of any setting that cannot be read or mapped. It SHALL verify target feedback and recheck references and ownership before cutover. A changed plan or failed verification SHALL keep the affected original usable or require backup recovery.

#### Scenario: An installation has a compatibility override

- **WHEN** a legacy Light uses a nondefault supported light type, color format, or temperature range
- **THEN** the review displays the original and proposed settings and verifies the replacement settings before cutover

#### Scenario: Supported transfer cannot preserve a reference

- **WHEN** a reference requires an installer change
- **THEN** Quick Setup shows the exact Composer location and expected result and rechecks the reference after the installer continues

#### Scenario: Progress is interrupted after staging

- **WHEN** the installer reopens Quick Setup
- **THEN** it finds the recorded replacement, rechecks affected state, and offers the next safe step without duplicating the device or changing an unreviewed reference
- **AND** automatic driver installation waits while a staged migration still has work to do

#### Scenario: An explicit suite update happens while a replacement is staged

- **WHEN** the original still owns the connection, the replacement is blank, and the saved plan and project identities can be verified
- **THEN** one explicit Continue revalidates the stage on the new release and resumes using the saved plan
- **AND** an interrupted transfer follows the recovery path, while an unverifiable stage before cutover remains available to check

#### Scenario: The replacement passes testing

- **WHEN** the replacement has verified feedback and references and the installer completes the listed functional checks
- **THEN** the replacement keeps the original name and room and the wizard offers a separate review of the clearly named retired driver
- **AND** the review identifies the backup or verified recovery path and leaves removal to the installer

#### Scenario: A mixed batch has completed drivers and outstanding connection checks

- **WHEN** Quick Setup offers confirmation for a completed driver in a mixed batch
- **THEN** it shows that driver's pending scene and programming tests before accepting confirmation

#### Scenario: A migration step fails

- **WHEN** a step before cutover fails, such as adding the replacement, reading its selection or moving a connection
- **THEN** Quick Setup shows the cause the step reported and says the original driver remains in place
- **AND** opt-in Coordinator logging records the failed step and its cause
- **AND** every predecessor, the BP Switch included, reports a failure the same way

#### Scenario: An original is removed before its migration moved control

- **WHEN** the installer removes an original driver in Composer while its saved migration has not yet moved connections, scenes or the Home Assistant link
- **THEN** Quick Setup drops that driver from the saved batch the next time it reads it
- **AND** the installer can start other migrations without recovering the removed driver's record
- **AND** a record that already moved control still requires recovery

## REMOVED Requirements

### Requirement: Verify replacement settings before cutover

**Reason**: Replaced by "Verify the replacement before cutover and report every
outcome". The new requirement keeps every scenario except the recheck of a stage
saved with a generic warning by an earlier suite build, which no installation
has because the suite never shipped. It adds that a failed step names its cause
and that an original removed before control moved does not block the batch.

**Migration**: None. No installation carries a migration saved by an earlier
build.
