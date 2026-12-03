# selected-state-recovery Specification

## Purpose

Restore current state for selected Home Assistant endpoints promptly when the Coordinator connects or reconnects. Keep readiness evidence and live state bound to the current connection and selection.

## Requirements

### Requirement: Filtered native recovery for ordinary state
The Coordinator SHALL use native WebSocket recovery filtered to eligible selected entity IDs and verified linked state targets. It SHALL use the same policy with or without the Gesture Bridge. Consumers that share an endpoint SHALL share its recovery subscription.

#### Scenario: A mixed installation reconnects
- **WHEN** the Coordinator reconnects with ordinary devices already selected
- **THEN** it requests only the eligible selected IDs in bounded groups
- **AND** each device receives fresh state, without an additional HTTP read for an endpoint already recovered

### Requirement: Readiness follows fresh evidence
The Coordinator SHALL keep transport, subscription, snapshot, and availability evidence distinct. It SHALL publish an initial snapshot for the current connection and selection before treating subsequent changes as live state.

#### Scenario: State changes while the connection is down
- **WHEN** an entity changes while disconnected and the Coordinator receives its new state after reconnect
- **THEN** the recovered value becomes the current state without firing historical Programming transitions
- **AND** the next valid live change is delivered once in order

#### Scenario: State attributes disappear
- **WHEN** a live state delta removes an attribute or Home Assistant removes the selected entity
- **THEN** the Coordinator removes that stale evidence and updates the consumer's state or availability accordingly

### Requirement: Exact fallback and lifetime isolation
The Coordinator SHALL retire prior subscriptions and callbacks on disconnect, release, or selection change. If filtered recovery is unsupported or cannot produce valid current state, recover only the affected selected entities through the existing exact state path when appropriate. Permission failures SHALL remain visible.

#### Scenario: A filtered snapshot is missing or malformed
- **WHEN** an authorized filtered subscription fails or omits valid state for a requested endpoint
- **THEN** stale or malformed state is never marked ready
- **AND** recovery remains bounded to the affected IDs and reports a failure if exact recovery also fails

#### Scenario: A previous subscription sends a late update
- **WHEN** a device is moved to a different selection while recovery is pending
- **THEN** late snapshots, deltas, acknowledgments, and errors cannot update the replacement selection
- **AND** only the current subscription can publish each entity's live state

### Requirement: Preserve event-sensitive delivery
The initial rollout SHALL preserve the existing exact subscriptions and recovery for gesture and other event entities, locks, alarm panels, garage doors, and endpoints with uncertain state-only eligibility. Bridge preparation, supported button gestures, and LED control SHALL keep their existing behavior.

#### Scenario: A wall switch has a linked Bridge gesture entity
- **WHEN** the Coordinator recovers the ordinary switch load and the linked gesture entity
- **THEN** the eligible load can use filtered recovery and the gesture entity uses its existing path
- **AND** reconnect does not emit a saved gesture as a new occurrence

#### Scenario: A Sensor driver exposes report timestamps
- **WHEN** the Coordinator recovers a sensor whose Programming variables use the last-reported timestamp
- **THEN** it uses exact recovery to preserve the timestamp supplied by Home Assistant
