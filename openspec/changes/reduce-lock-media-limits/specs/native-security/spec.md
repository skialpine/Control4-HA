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

### Requirement: Who changed the lock
Lock SHALL tell Control4 whether each locked or unlocked change came from a Control4 request or from anywhere else, such as a key, keypad, thumb turn, the Home Assistant app or an automation, so Control4's manually locked and manually unlocked events fire for changes Control4 did not ask for. The first state after the driver starts or reconnects SHALL NOT fire a lock movement event.

#### Scenario: Someone locks the door by hand
- **WHEN** the lock reports locked and Control4 has no pending lock request for it
- **THEN** Control4's manually locked event fires

#### Scenario: The driver starts
- **WHEN** Lock receives the lock's first state after starting
- **THEN** Control4 shows that state without firing a locked, unlocked or manual event

### Requirement: Lock users from Control4
When Lock Code Manager is installed in Home Assistant and manages the lock, Lock SHALL let Control4 list, add, change and remove the lock's users through Lock Code Manager's general actions only, with no knowledge of the lock's integration. No PIN SHALL reach Control4. Without Lock Code Manager, Lock SHALL keep lock control and history, and the Users list SHALL be empty. Codes SHALL follow the Security action credentials requirement.

#### Scenario: Lock Code Manager manages the lock
- **WHEN** an installer adds a user with a code in Control4 for a lock that Lock Code Manager manages
- **THEN** the user is added through Lock Code Manager and appears in Control4's user list read back from Home Assistant, without its code

#### Scenario: Lock Code Manager is not installed
- **WHEN** Lock Code Manager is not installed or does not manage the lock
- **THEN** the lock still locks, unlocks and shows its history, and Control4 lists no users

### Requirement: Lock history
Lock SHALL answer Control4's lock history request with the lock's recent locked, unlocked and jammed changes from Home Assistant, newest first, with their time and source.

#### Scenario: A homeowner opens the lock history
- **WHEN** Control4 asks for the lock's history
- **THEN** it shows the recent changes Home Assistant recorded for that lock
