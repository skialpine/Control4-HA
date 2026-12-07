# native-automation-entities Specification

## Purpose

Bring Home Assistant event and select entities into Control4 Programming as devices with their own events, commands and state.

## Requirements

### Requirement: Event entities raise Programming events
An Event driver SHALL create one Control4 Programming event for each event type the selected entity reports and fire it once per new Home Assistant event of that type. It SHALL expose the last event type and time as variables. Event types that disappear SHALL remain available to existing Programming and never fire.

#### Scenario: A doorbell reports a press
- **WHEN** the selected event entity reports a new event of type "pressed"
- **THEN** the driver fires its "pressed" event once and updates the last-event variables
- **AND** a reconnect that replays the same event does not fire it again

### Requirement: Select entities offer options to Programming
A Select driver SHALL create one Control4 Programming event per option the entity reports and fire it when that option becomes the confirmed selection. It SHALL offer a Set Option command limited to the entity's current options and expose the confirmed selection as a variable.

#### Scenario: Programming chooses an option that no longer exists
- **WHEN** a saved Set Option action names an option the entity no longer reports
- **THEN** the driver sends no action and reports the current options
