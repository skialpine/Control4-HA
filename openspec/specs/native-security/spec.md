# native-security Specification

## Purpose

Give Control4 users full control of a Home Assistant lock: every action the lock supports, clear feedback in every state, and the lock's users and history.

## Requirements

### Requirement: Lock control in every state
Lock SHALL keep showing the last settled locked or unlocked state while Home Assistant reports the lock locking, unlocking or opening, and SHALL name the movement in **Lock State** in Properties. A lock Home Assistant reports as unknown takes no commands, like every device in the suite, and **Command Outcome** says why.

#### Scenario: A lock is mid-movement
- **WHEN** Home Assistant reports the lock as locking after it was unlocked
- **THEN** Control4 still shows it unlocked, **Lock State** says it is locking, and Control4 shows locked once Home Assistant reports locked

### Requirement: Toggle follows what Control4 shows
Toggle SHALL act on the state Control4 shows: it unlocks a lock shown locked, and locks one shown unlocked or jammed.

#### Scenario: Toggle twice
- **WHEN** a user toggles a lock again while it is still moving
- **THEN** Lock repeats the first request

#### Scenario: Toggle on a jammed lock
- **WHEN** a user toggles a lock that Home Assistant reports jammed
- **THEN** Lock sends a lock request to Home Assistant

### Requirement: An update keeps the Lock's Programming
An in-place update from an earlier HA Lock SHALL keep the Programming that uses its **Lock jammed**, **Code used** and **Device became unavailable** events, its **Lock is jammed** condition and its **Battery Level** variable, under the IDs they had, and that Programming SHALL keep running. A new Lock SHALL offer the same items.

#### Scenario: Programming on an earlier event
- **WHEN** a project has actions on **Code used** and the Lock is updated
- **THEN** the actions run the next time someone uses their code

#### Scenario: Programming that tests the battery
- **WHEN** a project tests **Battery Level** and the Lock is updated
- **THEN** the test and the actions under it remain and use the current reading

### Requirement: Who changed the lock
Lock SHALL tell Control4 whether each locked or unlocked change came from a Control4 request or from anywhere else, such as a key, keypad, thumb turn, the Home Assistant app or an automation, so Control4's manually locked and manually unlocked events fire for changes Control4 did not ask for. The first state after the driver starts or reconnects SHALL NOT fire a lock movement event.

#### Scenario: Someone locks the door by hand
- **WHEN** the lock reports locked and Control4 has no pending lock request for it
- **THEN** Control4's manually locked event fires

#### Scenario: The driver starts
- **WHEN** Lock receives the lock's first state after starting
- **THEN** Control4 shows that state without firing a locked, unlocked or manual event

### Requirement: Lock history
Lock SHALL answer Control4's lock history request with the lock's recent locked, unlocked, open and jammed changes from Home Assistant, newest first, with their time and source.

#### Scenario: A homeowner opens the lock history
- **WHEN** Control4 asks for the lock's history
- **THEN** it shows the recent changes Home Assistant recorded for that lock

### Requirement: Confirmed lock and alarm state
Lock and Alarm Panel SHALL expose supported native controls, modes and Programming. Their feedback SHALL distinguish confirmed state from a pending or rejected action, loss of connectivity and any reported jam, transition or alarm trigger.

#### Scenario: Lock accepts a request and later reports a jam
- **WHEN** Home Assistant accepts a lock request and subsequently reports a jam
- **THEN** Control4 shows the jam without reporting a successful lock transition

#### Scenario: A panel advertises a subset of arm modes
- **WHEN** an alarm panel supports only home and away arming
- **THEN** Control4 offers the supported arm modes and the applicable disarm workflow

### Requirement: Security action credentials
Security actions SHALL use the selected endpoint and its supported credential policy. PINs and codes MUST be excluded from catalog results, user-facing errors, routine logs and exported diagnostics. Discovery and verification MUST NOT originate a physical security action.

#### Scenario: An alarm action needs a code
- **WHEN** the endpoint requires a code and a qualified credential flow has not supplied one
- **THEN** the action remains incomplete with actionable status and the system does not guess, queue or replay the code
