# device-setup Specification

## Purpose

Give every driver family the same Device Setup: the installer finds a Home Assistant device, sees which are already in the project, sets only what that device supports, places it in a verified room, and always sees its status and how to recover.

## Requirements

### Requirement: Consistent setup for additional families
Every released family SHALL appear in the Coordinator's Quick Setup Device type list and provide the shared Device Setup flow. Quick Setup SHALL load compatible HA choices on entry and type changes. Its preview SHALL identify the selected device, driver type, name, room and whether the operation creates, resumes or keeps an instance.

#### Scenario: Multiple functions are available on one device
- **WHEN** an installer switches between Fan and Generic Sensor in Quick Setup
- **THEN** choices match the selected driver type and the prior draft remains available on return
- **AND** browsing neither adds a driver nor changes an existing selection

### Requirement: Search and existing-driver visibility
Quick Setup SHALL support selection by name, HA area or exact entity ID. It SHALL hide confirmed configured instances by default and offer Show all devices to reveal them. An ambiguous existing match SHALL be reviewed before any change.

#### Scenario: An installed fan appears in the full list
- **WHEN** the installer chooses Show all devices and finds an already configured fan
- **THEN** Quick Setup identifies that instance and preserves its confirmed room, settings and selection without offering a duplicate add

### Requirement: Capability-dependent configuration
For every family, setup SHALL derive the exact HA endpoint, supported capabilities and safe settings from verified HA metadata and existing bindings. It SHALL preserve explicit overrides and ask only for required information that cannot be resolved reliably. Optional selections SHALL be requested only when the installer enables the feature.

#### Scenario: A thermostat has no proven mode helper
- **WHEN** the installer selects the thermostat and asks to add an optional mode mapping
- **THEN** the setup asks for the needed helper while leaving ordinary climate operation available

### Requirement: Verified Control4 room placement
Quick Setup SHALL suggest the unique Control4 room matching the HA area's name and allow an override. It SHALL ask for a room when there is no unique match. Confirmation SHALL create the selected driver in the approved room, bind it to the Coordinator, save its HA selection and verify the saved configuration. A retry SHALL resume or keep the verified instance without duplicating or moving it.

#### Scenario: An installer adds a driver with an unambiguous area
- **WHEN** the selected device's HA area matches one Control4 room and the installer confirms the preview
- **THEN** the correct family driver is created in the approved room, bound and configured
- **AND** reopening setup shows the saved selection and relevant settings

#### Scenario: Two Control4 rooms match the HA area
- **WHEN** Quick Setup cannot infer one destination
- **THEN** it asks the installer to choose the room before confirmation and retains that choice across filters and type changes

### Requirement: Consistent setup status and recovery
Every family's Device Setup, which Composer opens first, and the top of its Properties SHALL expose the selected endpoint, actual control target where applicable, readiness and next useful action. It SHALL use shared advanced diagnostics and distinguish unconfigured, unavailable, disconnected and denied states. A retry SHALL preserve the confirmed room, target and overrides.

#### Scenario: Home Assistant denies setup
- **WHEN** preparation or discovery fails due to permissions
- **THEN** Quick Setup or Device Setup identifies the permission issue and offers the appropriate retry while preserving the draft

### Requirement: Proven targets, inputs and indicators
Where a family supports linked targets, buttons or indicators, setup SHALL distinguish the endpoint being controlled from the input and feedback sources. It SHALL offer only supported modes and settings and retain existing choices on reopen. Browsing, restart and reconnect MUST NOT write indicator settings.

#### Scenario: A compatible keypad serves a cover
- **WHEN** the installer selects a verified keypad association for the cover
- **THEN** setup identifies which device moves and which supplies presses
- **AND** optional indicator controls appear only for supported settings

### Requirement: Consistent configuration surfaces
Every family SHALL offer searchable device selection, selected-device identity, relevant capabilities, understandable status and compact configuration. The picker SHALL filter its existing choices by name, room or exact entity ID. An ID outside the current list MUST NOT offer a selection action. Properties SHALL expose applicable settings directly, and Troubleshooting SHALL provide connection and preparation details and opt-in logging.

#### Scenario: Configure a lock after a light
- **WHEN** an installer opens the lock's setup
- **THEN** device selection and diagnostics follow the same interaction model as Light while presenting lock-specific capabilities and settings

### Requirement: Automatic Coordinator connection during initial setup
An unconfigured suite consumer SHALL connect during initialization when there is exactly one eligible Coordinator with the matching suite output. It MUST preserve an existing manual or retained original connection, and MUST leave the choice to the installer if more than one compatible Coordinator is present. A later restart MUST honor an intentional disconnection.

#### Scenario: Add a Switch to a project with a single Coordinator
- **WHEN** the new Switch starts with an empty Coordinator input and exactly one compatible Coordinator is installed
- **THEN** the Switch connects automatically and Device Setup can open the Home Assistant list

#### Scenario: Add a Switch to a project with two Coordinators
- **WHEN** the new Switch starts with an empty Coordinator input and two compatible Coordinators are installed
- **THEN** it leaves the input unbound and directs the installer to Composer Connections

### Requirement: Readable button Programming events
Light and Switch SHALL offer single, double and triple taps for buttons that report them, together with supported hold and release events. Higher tap counts MUST NOT appear as Programming events. On existing installations, keep IDs for supported events and reserve retired IDs to prevent any existing reference from selecting a different gesture.

#### Scenario: Find a triple tap on a multi-button switch
- **WHEN** the selected device reports five tap counts on each of several buttons
- **THEN** Composer shows the first three counts together under each button name, with no fourth or fifth tap entry

### Requirement: Appropriate and deduplicated choices
Selectors SHALL include usable native and companion loads for the family. The lighting picker SHALL include lights and compatible switches and toggle helpers. It SHALL exclude diagnostic, configuration and C4-exported entities. It SHALL present one most-capable choice for equivalent representations and keep independent loads selectable.

#### Scenario: Multiple functions share one device
- **WHEN** a device exposes an independent light, fan and sensor
- **THEN** each appears in its applicable selector rather than being lost by whole-device deduplication

#### Scenario: Relay and gesture representations are equivalent
- **WHEN** the selected family can use a prepared gesture representation of the same endpoint
- **THEN** the picker shows one most-capable choice, and the exact IDs of equivalent representations still find that row

### Requirement: Browsing is read-only
Opening, searching and closing setup SHALL NOT create C4 instances or HA controls, attach unused source listeners or modify hardware settings. Preparation MUST happen only after a user commits a choice.

#### Scenario: User abandons selection
- **WHEN** a user browses devices and closes the picker without selecting one
- **THEN** no persistent device or gesture control has been created

### Requirement: Prepared selection and sensible defaults
Committed selections SHALL resolve their endpoint, optional gestures and supported LEDs automatically when the companion is installed. Initial operating mode MUST reflect selected capabilities and established C4 bindings. Explicit user overrides MUST survive restart, and a broken explicit load link MUST NOT silently fall back to another load.

#### Scenario: Select a paddle already bound to a C4 light
- **WHEN** its selection is committed with no explicit mode override
- **THEN** the driver defaults to connected-C4 control and identifies the target light

### Requirement: Named button behavior targets
Button behavior options SHALL name their known control targets. The text below the selector SHALL identify the effective app destination, or explain when app control is off or a target still needs to be chosen. It SHALL identify the source of available Programming button presses when known, and update when the mode changes.

#### Scenario: Return a button switch to Automatic
- **WHEN** the installer selects Automatic on a switch with a known Home Assistant load and supported button presses
- **THEN** the explanation below the selector names the load the app controls and the button source available in Control4 Programming

### Requirement: Shared responsive discovery
Drivers SHALL share one Coordinator-owned selector dataset, verify its revision and avoid duplicate consumer caches. Ordinary setup SHALL work through scoped discovery without the optional companion. Selecting a current listed load SHALL use the verified revision without a separate Home Assistant confirmation.

#### Scenario: Open a second driver's picker
- **WHEN** the shared catalog revision has not changed
- **THEN** the picker reuses that dataset rather than downloading it again

#### Scenario: Commit a listed load
- **WHEN** the site confirms an eligible current choice
- **THEN** the normal subscription supplies live state, and a physical device receives only its required preparation

### Requirement: Honest setup and errors
An unconfigured driver SHALL say it is not configured rather than report an invalid entity. Missing integration, permission denial, unavailable endpoint, pending preparation and disconnected transport MUST have distinct explanations and recovery steps.

#### Scenario: Companion preparation is denied
- **WHEN** HA accepts the connection but rejects administrative preparation
- **THEN** setup identifies the permission problem without reporting HA as disconnected or claiming the device is ready

### Requirement: Optional selected-device commissioning
The Coordinator SHALL offer an explicit preview for adding selected devices, including proposed family, room, name and existing-match decisions. It MUST NOT automatically add every discovered entity, create duplicate instances on rerun or remove existing instances without explicit action.

#### Scenario: Complete setup for a newly added driver
- **WHEN** the installer confirms a Light or Switch addition
- **THEN** Quick Setup creates the driver, links it to the Coordinator and saves the selected Home Assistant device before reporting success

#### Scenario: Repeat an interrupted commissioning pass
- **WHEN** commissioning is restarted for previously selected devices
- **THEN** it identifies completed additions and resumes without creating duplicates

#### Scenario: Recreate a driver deleted after interrupted setup
- **WHEN** an earlier addition recorded a Control4 driver ID, the installer removed that driver, and Director confirms the driver and its Coordinator connection are gone
- **THEN** Quick Setup offers to create one new driver after a fresh review and confirmation
- **AND** Quick Setup refuses recreation if the driver reappears or still has a Coordinator connection

#### Scenario: The added driver configured its device before the acknowledgment was lost
- **WHEN** the installer reopens Quick Setup and the saved incomplete receipt still identifies the only matching driver
- **THEN** the default list offers to finish setup with the saved name, room and driver type
- **AND** review and confirmation complete the existing receipt without adding a driver or repeating device configuration

### Requirement: Shared Quick Setup workflow
Drivers SHALL keep connection settings in Properties. Because Composer opens a driver on its own setup tab, Device Setup SHALL show the selected device, its status and the next step first. Quick Setup SHALL list Home Assistant devices on entry or type changes and retain room assignments and selections across filters. Quick Setup SHALL hide confirmed existing Control4 drivers by default and provide **Show all devices** to reveal them. A conflicting or unconfirmed match SHALL remain subject to project verification at review. Adding drivers SHALL require a summary and separate confirmation.

#### Scenario: An installed driver is configured by its button-event entity
- **WHEN** a suite driver’s saved button event resolves to a unique physical choice in the verified Home Assistant catalog for that Coordinator
- **THEN** Quick Setup hides that choice by default and protects it from a duplicate add even when its preferred driver type differs
- **AND** review still verifies load ownership before offering to reuse or change the driver
- **AND** a button event shared by several loads alone does not hide those loads

#### Scenario: Open an installed driver in Composer
- **WHEN** qualifying its landing screen
- **THEN** record which tab actually opens and the route to native proxy settings on that Composer version

#### Scenario: Choose devices in a constrained Composer pane
- **WHEN** the installer selects devices across rooms and changes the type or search
- **THEN** pending assignments survive, the next action stays accessible with one page scrollbar, and returning from review or cancelling makes no project changes

#### Scenario: An unrelated device goes offline during Quick Setup
- **WHEN** the Coordinator refreshes the device list before review or confirmation and only live availability has changed
- **THEN** the draft remains valid and the fresh catalog still reports the latest availability

### Requirement: Built-in indicator configuration and native controls

Device Setup SHALL expose applicable indicator behavior, color and brightness for the selected physical Home Assistant device. It SHALL explain unavailable indicator metadata in the relevant device context. It MUST preserve native Light V2 authoring and distinguish Home Assistant indicator settings from linked Control4 keypad settings. Browsing SHALL leave configuration and hardware untouched.

#### Scenario: Change one indicator on a wall switch
- **WHEN** a prepared device reports several independent indicators and the user applies a supported color to one
- **THEN** only the selected channel receives that change, the page distinguishes command acceptance from reported state, and the other channels keep their settings
