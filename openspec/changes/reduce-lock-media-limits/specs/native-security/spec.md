# Spec Delta

## Purpose

Give Control4 users full control of a Home Assistant lock: every action the lock supports, clear feedback in every state, and the lock's users and history.

## ADDED Requirements

### Requirement: Lock control in every state
Lock SHALL keep showing the last settled locked or unlocked state while Home Assistant reports the lock locking, unlocking or opening, and SHALL name the movement in the last action. Toggle SHALL act in every state Home Assistant reports:
- a lock that is locking is unlocked;
- a lock that is unlocking or opening is locked;
- a jammed lock gets a new lock request.

A lock Home Assistant reports as unknown takes no commands, like every device in the suite, and Last Command Result says why.

#### Scenario: A lock is mid-movement
- **WHEN** Home Assistant reports the lock as locking after it was unlocked
- **THEN** Control4 still shows it unlocked, the last action says it is locking, and Control4 shows locked once Home Assistant reports locked

#### Scenario: Toggle on a jammed lock
- **WHEN** a user toggles a lock that Home Assistant reports jammed
- **THEN** Lock sends a lock request to Home Assistant

### Requirement: Unlatching a lock
When Home Assistant reports that a lock can open, Lock SHALL offer an Open action in Programming that unlatches it through Home Assistant. Lock SHALL NOT offer Open for a lock that cannot open.

#### Scenario: A lock that cannot unlatch
- **WHEN** the selected lock does not report that it can open
- **THEN** the Open action is not offered, and a stored Open request sends nothing to Home Assistant and says why in Last Command Result

### Requirement: A code for one request
Set Lock State SHALL accept an optional code that is used for that request instead of the saved Lock Code. The driver SHALL never log the code or show it in a variable or property. Because Composer command parameters cannot be marked as passwords, the code is visible in the Programming step and saved with the project, and the guide SHALL say so.

#### Scenario: Programming supplies its own code
- **WHEN** Programming runs Set Lock State with a code
- **THEN** Home Assistant receives that code with the request, and no log, variable or property shows it

#### Scenario: Home Assistant rejects the code Programming gave
- **WHEN** Home Assistant rejects a code given with Set Lock State
- **THEN** Last Command Result points to that Programming step's code, not to Lock Code

### Requirement: Who changed the lock
Lock SHALL tell Control4 whether each locked or unlocked change came from a Control4 request or from anywhere else, such as a key, keypad, thumb turn, the Home Assistant app or an automation, so Control4's manually locked and manually unlocked events fire for changes Control4 did not ask for. The first state after the driver starts or reconnects SHALL NOT fire a lock movement event.

#### Scenario: Someone locks the door by hand
- **WHEN** the lock reports locked and Control4 has no pending lock request for it
- **THEN** Control4's manually locked event fires

#### Scenario: The driver starts
- **WHEN** Lock receives the lock's first state after starting
- **THEN** Control4 shows that state without firing a locked, unlocked or manual event

### Requirement: Lock users from Control4
For a lock whose Home Assistant integration offers user-code actions, Lock SHALL let Control4 list, add, change and remove the lock's user codes through those actions. Lock SHALL offer only the fields and schedules the integration supports. When the lock or the Home Assistant account cannot manage users, Lock SHALL offer no user management and SHALL say why in Device Setup. Codes SHALL follow the Security action credentials requirement.

#### Scenario: A Z-Wave lock with an admin Home Assistant account
- **WHEN** an installer adds a user code in Control4 for a Z-Wave lock
- **THEN** the code is set on the lock through Home Assistant and appears in Control4's user list read back from the lock

#### Scenario: An integration with no user actions
- **WHEN** the lock's integration has no user-code actions
- **THEN** Control4 shows no user management for the lock

### Requirement: Lock history
Lock SHALL answer Control4's lock history request with the lock's recent locked, unlocked and jammed changes from Home Assistant, newest first, with their time and source.

#### Scenario: A homeowner opens the lock history
- **WHEN** Control4 asks for the lock's history
- **THEN** it shows the recent changes Home Assistant recorded for that lock
