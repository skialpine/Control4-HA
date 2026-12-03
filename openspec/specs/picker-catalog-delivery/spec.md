# picker-catalog-delivery Specification

## Purpose

Reduce repeated Device Setup delivery work while preserving catalog freshness and selection behavior on supported controllers.

## Requirements

### Requirement: Confirmed reuse of delivered choices

Device Setup SHALL reuse a complete list held by the active view after the Coordinator verifies the same catalog revision and view context. The confirmation SHALL omit choice pages.

#### Scenario: Reopen an unchanged list

- **GIVEN** the active view received and validated every page
- **WHEN** the view reopens and the Coordinator verifies the same revision, connection, family, and effective names view
- **THEN** the browser can search and select from the retained list without receiving it again

#### Scenario: A fresh list is required

- **WHEN** the previous list is incomplete, its revision or context changes, or the current view has no retained list
- **THEN** the picker requests and validates a fresh delivery

#### Scenario: Freshness cannot be verified

- **WHEN** the request fails or its reply belongs to a retired picker request
- **THEN** the picker does not offer a cached list as verified by that reply

### Requirement: Equivalent native supplementation

When the Bridge picker identifies an endpoint, the Coordinator SHALL skip redundant native enrichment only when equivalence is established. Native enrichment SHALL preserve the current selectable identities, aliases, and migration data.

#### Scenario: The Bridge covers an ordinary load

- **WHEN** the available evidence establishes that native enrichment adds no choice, metadata, or relationship for a covered load
- **THEN** the Coordinator can omit the redundant exact registry read for that load

#### Scenario: A native choice or relationship needs evidence

- **WHEN** a native-only endpoint, independent endpoint, hidden migration load, or wrapper relationship could change the list or a selection
- **THEN** the Coordinator obtains the required native evidence and retains the applicable choices and migration behavior

### Requirement: Bounded no-Bridge discovery

The Coordinator SHALL provide bounded native discovery for installations without the Bridge and SHALL preserve the existing failure behavior when a Bridge request fails.

#### Scenario: Discover devices without the Bridge

- **WHEN** the Bridge picker service is absent
- **THEN** the native path returns the eligible choices within the existing bounds

#### Scenario: The Bridge picker request fails

- **WHEN** the installed Bridge rejects the request or returns incomplete or invalid data
- **THEN** the picker reports that failure and does not broaden discovery through the native fallback
