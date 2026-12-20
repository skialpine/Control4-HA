# Spec Delta

## ADDED Requirements

### Requirement: Reviewed repair of a missing source
Quick Setup SHALL identify a previously configured driver whose saved source is confirmed missing and offer compatible replacements. It SHALL leave the local driver in place, disable control of the missing source and require explicit review and confirmation before changing the assignment.

#### Scenario: A partial list omits a device
- **WHEN** a filter, incomplete discovery, lost connection or temporary unavailability hides a saved source
- **THEN** setup preserves the assignment and does not infer removal from that evidence

#### Scenario: Review and cancel a replacement
- **WHEN** an installer previews a compatible replacement and then cancels
- **THEN** the preview identifies the local name and room, previous source and proposed source
- **AND** no device is created, moved or reassigned and other pending edits remain intact

#### Scenario: Source ownership changes during review
- **WHEN** a proposed replacement becomes ineligible, disappears or is assigned elsewhere before confirmation
- **THEN** setup prevents the conflicting reassignment, preserves the saved mapping and unrelated edits, and explains how to review the current choices

#### Scenario: Confirm and reopen a repaired driver
- **WHEN** the installer confirms a valid replacement and reopens the existing device
- **THEN** the saved replacement is visible on the same local device with its room, name, bindings, Programming, settings and linked targets preserved
- **AND** control waits for fresh evidence from the new selection and ignores late feedback and gestures from the retired selection

#### Scenario: A save cannot be verified
- **WHEN** the installer confirms a replacement but the saved source cannot be read back
- **THEN** setup reports the unverified result, keeps control disabled and offers a fresh check before retrying without adding a driver
