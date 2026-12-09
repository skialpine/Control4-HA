## MODIFIED Requirements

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

## ADDED Requirements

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
