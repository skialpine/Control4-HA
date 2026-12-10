# migration-assistance Specification

## Purpose

Support same-instance upgrades and user-requested migrations with explicit evidence for each starting family.

## Requirements

### Requirement: Review eligible legacy HA Lights and Switches

Quick Setup SHALL offer an explicit migration review for qualified legacy HA Light and Switch sources. The review SHALL preserve the source room and show the project name, effective HA target, relevant settings, and discovered project references. Assessment SHALL be read-only and indicate any missing or ambiguous evidence.

#### Scenario: Source metadata is incomplete or unrecognized

- **WHEN** the driver type, interface, or saved selection cannot be verified
- **THEN** the review explains which check is outstanding and leaves the original in control

#### Scenario: The source was installed as a Light for an on/off load

- **WHEN** a legacy Light controls a verified HA switch entity
- **THEN** the review proposes a binary Light and preserves its lighting and scene role

#### Scenario: Home Assistant hides a working load

- **WHEN** an enabled load with a verified registry identity is hidden in Home Assistant
- **THEN** the installer can select it if it is the only usable representation of that load
- **AND** a legacy driver using a hidden switch is offered a compatible visible light when its non-inverted wrapper relationship is verified
- **AND** the review shows the proposed target and migration verifies both identities and the relationship before and after cutover
- **AND** disabled, unavailable, diagnostic, and Control4-exported hidden entities remain ineligible

#### Scenario: Another driver already controls the selected target

- **WHEN** an existing Control4 driver controls the same effective Home Assistant load
- **THEN** the review identifies the existing device and withholds automatic cutover until ownership is resolved
- **AND** ordinary Quick Setup identifies a known legacy owner before adding or configuring a second driver for the same load

#### Scenario: An installed device appears under a different discovery choice

- **WHEN** Quick Setup can verify that a choice has the same registry load as a saved physical selection, or that it is the only eligible load of a saved button source
- **THEN** the add list excludes the installed device and keeps independent loads available

#### Scenario: Two Home Assistant installations have the same entity ID

- **WHEN** a legacy source and the Coordinator report the same entity ID
- **THEN** migration verifies that the reviewed source and destination identify the same installation and load before transferring control
- **AND** an unverifiable or changed installation or load leaves the original in control

#### Scenario: The legacy driver and Coordinator use the same configured route

- **WHEN** the legacy driver and Coordinator use the same canonical scheme, host and port
- **THEN** Quick Setup uses that configured route as installation evidence
- **AND** Quick Setup rechecks the configured route before transferring control

#### Scenario: Different network endpoints reach the same Home Assistant installation

- **WHEN** the legacy driver and Coordinator use different configured routes, even if those routes share an address
- **THEN** fresh proof from both routes can establish a shared installation without sending Coordinator credentials to the legacy route
- **AND** Quick Setup rechecks the evidence before transferring control

#### Scenario: A verified separate installation uses the same entity ID

- **WHEN** ordinary Quick Setup finds a matching legacy entity ID on an independently verified separate installation
- **THEN** that legacy driver does not count as an owner of the selected load
- **AND** uncertain evidence leaves any potential ownership conflict in review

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

### Requirement: Loading the suite updates predecessors in place
Loading the suite SHALL update every predecessor that shares a suite file name in place, and no predecessor SHALL keep running beside a suite driver of the same file. A predecessor that only a migration can replace SHALL be migrated to keep working with the suite.

#### Scenario: Loading the suite updates original BP drivers in place
- **WHEN** the suite is installed or updated, or Quick Setup adds a device, while original BP drivers that share a suite file name are in the project
- **THEN** Director updates each of them in place with the suite package, keeping its room, connections, Programming, schedule and settings

#### Scenario: An original that needs a replacement must be migrated
- **WHEN** the project has a predecessor that only a migration can replace, such as a BP Switch or a legacy-suite driver
- **THEN** the installer is told that it must be migrated to keep working with the suite
- **AND** the migration starts from the installer's request

### Requirement: Original BP drivers update in place unless a function requires replacement
Each original BP driver SHALL update in place, keeping its file name, model, proxy type, connection IDs, property names and Programming IDs. A replacement SHALL be used only when a functional change cannot be made to the existing device, such as a different proxy type, and SHALL record that reason. Package independence SHALL NOT justify a replacement.

#### Scenario: A BP driver whose proxy is unchanged
- **WHEN** an installer imports the suite package for BP Fan, Blinds, Garage Door, Lock, Alarm Panel or Media Player
- **THEN** the existing device updates in place and keeps its ID, room, bindings, scenes and Programming without a migration

#### Scenario: A BP Fan speed variant
- **WHEN** an installer imports the suite package for a BP Fan 3-, 4-, 5-, 6- or 9-speed variant or the default Fan
- **THEN** the package with the same file name updates the device in place and keeps the variant's speed count, so saved speed Programming sets the same percentage

#### Scenario: A BP driver needs a new proxy for native control
- **WHEN** the suite driver needs a proxy the original never had, as for BP Switch
- **THEN** the original is replaced through the staged migration, and the record names the proxy change as the reason

### Requirement: One feature set per driver
Each suite driver SHALL offer a single feature set, the superset of its BP, legacy and suite predecessors, to every installation. No feature, setting, connection or Programming item SHALL depend on which predecessor a device was updated or migrated from. An updated or migrated device MAY start with its predecessor's saved setting values, which the installer can change like any other setting.

#### Scenario: A new installation and an updated original
- **WHEN** one Fan is added new and another is updated in place from a BP Fan
- **THEN** both offer the same settings, connections and Programming, and differ only in the values the updated fan carried over

#### Scenario: New, updated and migrated drivers look the same
- **WHEN** an installer opens Properties, Connections or Programming on a newly added driver and on the same family updated or migrated from a predecessor
- **THEN** both show the same properties, names, order, connections and Programming items

#### Scenario: A predecessor-only option
- **WHEN** a predecessor offered a setting the suite driver supports, such as client certificate files on the Coordinator
- **THEN** every installation of the suite driver offers it, not only one updated from that predecessor

### Requirement: Full parity with each predecessor
Each suite driver SHALL offer every connection, Programming event, command, condition and installer setting of each BP or legacy driver it replaces, or a verified equivalent. It SHALL add native Control4 capabilities beyond the predecessor where the platform and Home Assistant support them. A missing equivalent is a gap to implement, not a known limit.

#### Scenario: A predecessor connection has no suite equivalent
- **WHEN** the parity inventory finds a predecessor connection, event or command the suite driver does not offer
- **THEN** the family's migration path is not qualified until the suite driver offers a verified equivalent

### Requirement: Mixed projects remain operable
Introducing a family SHALL preserve verified operation of existing suite drivers and compatible original drivers. An incomplete or failed replacement SHALL preserve or restore the verified original route and report the recovery outcome.

#### Scenario: A project has an original Garage Door and a new Fan
- **WHEN** the new Fan is added to the existing Coordinator
- **THEN** the fan and garage door retain separate scoped commands and confirmed feedback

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
- **AND** the review identifies the backup or verified recovery path
- **AND** Quick Setup removes a retired driver only after the installer asks it to, as the requirement "Remove the verified old drivers on request" describes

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

### Requirement: Remove the verified old drivers on request

Quick Setup SHALL offer to remove the old drivers that its removal review found
ready. It SHALL remove a driver only after the installer confirms. It SHALL
recheck each driver just before removing it, and confirm afterwards that
Control4 no longer has it. It SHALL never remove a driver that did not just pass
that check. When Control4 refuses a removal, Quick Setup SHALL keep the driver,
say why, and leave the installer the Composer steps.

#### Scenario: The removal review finds old drivers ready

- **WHEN** Check removal marks at least one old driver ready to remove
- **THEN** Quick Setup offers Remove old drivers next to Check removal
- **AND** the old drivers that are not ready keep the check that holds them, and are not offered for removal

#### Scenario: The installer asks to remove the old drivers

- **WHEN** the installer chooses Remove old drivers
- **THEN** Quick Setup lists the drivers it will remove, by name and room, including a legacy player's retired mini-apps
- **AND** it says that the removal can't be undone in Composer and that only a project backup brings the drivers back
- **AND** nothing is removed until the installer confirms

#### Scenario: Each old driver is rechecked before it is removed

- **WHEN** the installer confirms the removal
- **THEN** Quick Setup removes the drivers one at a time
- **AND** just before each removal it checks that driver as Check removal does
- **AND** a driver that no longer passes, for example because programming now uses it again, is kept and its row names the check that failed
- **AND** the other drivers are still checked and removed

#### Scenario: A removal is confirmed

- **WHEN** Control4 accepts a removal
- **THEN** Quick Setup confirms that Control4 no longer has the driver before the driver's row reads removed
- **AND** when every old driver of the migration is removed, the migration finishes as it does when the installer removed them in Composer, and Done leaves it

#### Scenario: Control4 refuses a removal

- **WHEN** Control4 refuses a removal, or does not answer, or still has the driver afterwards
- **THEN** the driver's row says that Quick Setup could not remove it and tells the installer to delete it in Composer and then choose Check removal
- **AND** Quick Setup does not retry the removal by itself

#### Scenario: The page has no controller session

- **WHEN** the page was opened without a session that can reach the controller's web API
- **THEN** Quick Setup does not offer Remove old drivers and shows the Composer steps as it does today

### Requirement: Read-only legacy assessment
The initial milestone SHALL include a supported legacy Light/Switch assessment identifying source versions/identities, rooms, names, recoverable selections, bindings and discoverable programming references. Assessment MUST NOT change the project and MUST label inaccessible or unrecognized data as unresolved.

#### Scenario: Assess an original Light driver
- **WHEN** the installer requests its migration assessment
- **THEN** the report identifies the source, its same-instance upgrade path and any unresolved references without deploying or rewiring anything

### Requirement: Semantic migration mappings
Mappings SHALL distinguish device/protocol/proxy identities, connection roles, event IDs, commands, parameters and variables. Programming owned by the legacy device and references from other devices/agents MUST be considered separately. Ambiguous or incompatible references MUST NOT be replaced by numeric or name heuristics.

#### Scenario: Another device's program targets the legacy light
- **WHEN** that reference is discovered
- **THEN** it is included in the migration report rather than assuming only programs attached to the legacy device need attention

### Requirement: Explicit migration action
The Coordinator SHALL offer **Migrate switch drivers** in Quick Setup for both pinned Switch versions. It SHALL list older switch drivers by project name and room, indicate eligibility with specific reasons, and show a review of selected changes. A project backup and a single explicit **Start migration** confirmation SHALL precede any mutation. Startup, discovery, binding changes and routine updates MUST NOT initiate migration.

#### Scenario: Quick Setup shows migration when it is useful
- **WHEN** the Coordinator has older switch drivers to review or an operation awaiting migration, naming or removal review
- **THEN** the expanded **Migrate switch drivers** section appears above the Home Assistant device list and shows the current drivers or saved progress
- **AND** the list explains that the new driver type requires migration and tells the installer to test replacements before returning to review the originals for removal
- **AND** when no such work remains, Quick Setup hides the section

#### Scenario: The initial migration check fails
- **WHEN** the Coordinator cannot report whether migration work exists
- **THEN** Quick Setup shows a retry for the migration check
- **AND** a successful retry shows the work or hides the section when there is none

#### Scenario: An installer opens a Light or Switch's Device Setup
- **WHEN** an installer opens Device Setup on a Light or Switch, configured or not
- **THEN** Device Setup offers no migration, and the Coordinator's Quick Setup is the only way to migrate an original Switch
- **AND** a replacement Switch answers Quick Setup's status and settings requests from its own configuration

#### Scenario: Migrate several older switch drivers
- **WHEN** the installer opens Migrate switch drivers and confirms a backed-up selection
- **THEN** the review identifies the selected HA device and the connected endpoints by name, room, role and verification status
- **AND** before creating a replacement, the wizard requires the installer to acknowledge that Composer may select the replacement and tells them how to return to the Coordinator’s Quick Setup
- **AND** one operation prepares the replacements, moves verified connections, shows progress per switch and verifies the results
- **AND** if a peer also needs migration, the review identifies it and keeps the original connection pending while the installer resolves that dependency

#### Scenario: A prototype switch uses button events
- **WHEN** the installer reviews a prototype Switch that uses button events
- **THEN** Quick Setup offers to create an unconfigured replacement in the original room after the installer reviews the change and confirms a backup
- **AND** Quick Setup leaves the original connected, connects the blank replacement to the Coordinator and copies the supported Button behavior and LED Behavior properties
- **AND** the initial review presents the exact Home Assistant load when the verified catalog uniquely associates the original’s button event with a physical choice, and Start migration approves that displayed load
- **AND** Quick Setup checks the physical and event identities, and transfers the prepared default load automatically when it agrees with the reviewed endpoint and registry identity
- **AND** Quick Setup asks a separate load question only when it can propose a load that the installer has not already approved
- **AND** the load confirmation shows the exact entity and its Home Assistant name and area when available, describes the verified button-event match and the checks before transferring control, and presents confirmation before the manual fallback in visual and keyboard order
- **AND** when the selection, ownership and connected peers are verified and any necessary programming review is complete, Quick Setup transfers the selection, waits for feedback and moves the verified relay and button links
- **AND** an inconclusive match leaves the original connected and names the remaining Composer step
- **AND** the wizard applies any remaining name changes after verified automatic cutover and asks the installer to test the replacement
- **AND** if cutover is completed manually, the wizard verifies the new selection, original disconnection and installer testing before removal review
- **AND** the old driver remains available for a separate removal review that requires installer testing
- **AND** the individual replacement action requires verified direct mode, and Quick Setup rechecks the selection and intended mode before transferring control and after a retry

#### Scenario: One switch needs installer attention
- **WHEN** a switch has a reference the API cannot safely transfer
- **THEN** the preview shows references it found and confirms the project backup
- **AND** after staging the new driver, the wizard keeps the original in control and identifies the replacement, the Composer steps and how to continue
- **AND** it gives the replacement the original project name when it can verify both driver names, then shows which old-named driver still controls the switch and the specific Composer commands to move

#### Scenario: Reopen after interruption
- **WHEN** the installer opens Migrate switch drivers with an unfinished operation
- **THEN** the wizard offers the saved operation and reports which switches can resume or recover without repeating completed steps

#### Scenario: The suite is updated while waiting for load confirmation
- **WHEN** the installer explicitly rechecks a staged migration after all suite drivers have been updated together
- **THEN** Quick Setup shows the saved load for approval and can reuse the replacement if it is still blank and the original selection, programming and connections can be verified
- **AND** it repeats selection, ownership and connection verification before any transfer

#### Scenario: The installer verifies the replacement
- **WHEN** the replacement runs the same revision as the rest of the suite and required controls and references have been exercised
- **THEN** the migration records a verified cutover with one active owner and a restorable project backup

#### Scenario: Supported programming-write mechanism is unavailable
- **WHEN** the requested Switch migration reaches a programming reference it cannot transfer
- **THEN** it identifies the manual work and keeps the cutover pending until the installer completes it and verifies that the replacement receives the expected control and feedback

### Requirement: Preserve switch names and review old driver removal
After verifying the cutover, the wizard SHALL give the new driver the original project name and give the disconnected old driver a distinct name. The wizard SHALL preserve the room and verify the new name used by the replacement proxy. The wizard MUST offer a separate removal review after the installer confirms testing and checks programming.

#### Scenario: Review retired drivers after testing
- **WHEN** the installer confirms that the replacement drivers were tested and their programming reviewed
- **THEN** the wizard identifies the exact retired drivers whose replacements, names, connections and programming qualify them for removal in Composer
- **AND** the confirmation states which switches were tested, what constitutes a passing test, and that deletion is performed separately in Composer
- **AND** Quick Setup retains the previous testing confirmation for that replacement and checks its current selection, mode, feedback and transferred connections before offering removal

#### Scenario: Drivers share a name across rooms
- **WHEN** the installer selects drivers, moves programming, checks the result or reviews old drivers for removal
- **THEN** each named driver is paired with its Control4 room so the installer can find the correct driver in Composer

### Requirement: Reversible staged cutover
If automated cutover is offered, it SHALL require a restorable project backup, readiness verification, recorded old/new mappings and rollback steps. It MUST avoid duplicate active control, preserve unmapped originals, and MUST NOT delete originals or report completion while required references remain unresolved.

#### Scenario: A replacement cannot obtain HA readiness
- **WHEN** migration reaches its verification step
- **THEN** the existing working device remains authoritative and the failed replacement is not presented as a successful cutover

#### Scenario: Another Control4 driver could share control
- **WHEN** a bound driver may already control the replacement’s load or report its button events
- **THEN** Quick Setup compares the functions that would transfer, checks effective identities across Coordinators and pauses when another owner cannot be ruled out

#### Scenario: The connections change during transfer or restoration
- **WHEN** a replacement has connections outside the reviewed plan or a required original destination port cannot be verified
- **THEN** Quick Setup stops before enabling the unreviewed replacement or detaching the working connection from an unavailable restoration destination
- **AND** if any row requires restoring the project backup, every row in the batch is paused until recovery

### Requirement: Idempotent optional deployment
Repeated optional migration runs SHALL reuse their recorded staged replacements and MUST NOT duplicate drivers or reapply destructive programming changes. Reports MUST identify applied, failed and pending operations without logging credentials or raw private programs.

#### Scenario: Resume after interruption
- **WHEN** a selected replacement was already added before the interruption
- **THEN** the migration tool recognizes that replacement instead of adding another instance in the same room

### Requirement: Family-specific replacement decisions
BP Home Assistant Thermostat SHALL follow the user-requested migration workflow when the thermostat family enters implementation. The verified source is `HA.Thermostat.c4z` revision 108 (release v1.0.8), model `HA Thermostat`, with a `thermostatV2` proxy on binding 5001. Every remaining family SHALL have a documented and individually qualified upgrade path when implemented.

#### Scenario: A later family enters implementation
- **WHEN** its installed topology and public programming identities are inventoried
- **THEN** its first build includes a pre/post test of the proposed path and the installer guide identifies that exact family and source version
