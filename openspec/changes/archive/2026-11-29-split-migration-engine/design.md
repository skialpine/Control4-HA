# Design

## Context

See proposal.md for motivation. All of this code arrives with PR #1. The
existing test suite is the safety net: about 8,500 Lua assertions, plus the
JS, Python and package checks. It covers both migration flows end to end with
the C4 shim. Every step below must leave that suite passing with no change to
assertions, except where a test is moved or deduplicated.

## Goals / Non-Goals

**Goals:**

- Each migration flow can be read and changed without loading the other's
  invariants.
- No function in the touched modules is too long to review as a unit. As a
  guide, aim for under about 80 lines, and fewer than five positional
  parameters.
- Each shared fact has one definition.

**Non-Goals:**

- Behavior, wording or protocol changes.
- New features or new migration families.

## Decisions

- **Split `switch-upgrade.lua` in two steps.** First, dispatch once on
  `record.source.origin` inside the existing file, turning each two-flow
  function into two named functions. Then move the Legacy HA functions into a
  new module that shares the batch, persistence and readback helpers. The
  first step is mechanical and keeps the diff reviewable. The second changes
  only `require` lines and file boundaries. Alternative: a one-step rewrite
  into two modules, rejected as too large to review against the existing
  tests.
- **Lift closures into functions that take one explicit context table**, not
  shared upvalues. The long functions are long because about a dozen closures
  share mutable state. Making that state explicit is what makes each piece
  reviewable.
- **`Hub:_operation` dispatches through a table of operation handlers**, so
  each operation is reviewed on its own.
- **One definition per fact, exported from the module that owns it:**
  - mode labels from `setup-page.lua` (`setup.lua` would create require
    cycles: several modules that compare modes are ones it requires);
  - contract versions from `gesture-contract.lua`;
  - validators and catalog limits from `contract.lua`;
  - the bound-provider check from `contract.lua`.
  The Python package checks read the Lua package identities through the same
  emitter `tools/test_package_identity.py` already runs, instead of keeping
  their own copy.
- **One adapter test rig in `ha_fixtures`:**
  - it captures notes, events and requests, sends state, and binds through
    `fixtures.consumer`;
  - it provides `lastNote(command, since)`, so an assertion can't pass on a
    stale notification.

## Risks / Trade-offs

- [A refactor can change behavior a test doesn't cover] → move code without
  editing its logic. Run the full suite after each step, and keep each step a
  separate commit.
- [Moving functions loses blame history] → each move is its own commit with no
  other edits.
- [Conflicts with feature work] → land each group as a small PR, rather than one
  long-lived branch.
