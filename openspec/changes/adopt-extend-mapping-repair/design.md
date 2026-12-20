# Design

## Context

The Coordinator derives existing and staged choices from inventory in `commissioning.lua`. The existing resume decision in `commissioning-project.lua` finishes a previous addition. A missing source may have no catalog row to select. See proposal.md for the adoption boundary.

## Goals / Non-Goals

Repair operates on a known local identity and changes only its saved source. It never initiates migration, replaces a proxy or guesses from matching names. Each adapter supplies authoritative discovery and ownership evidence.

## Decisions

- **Shared review.** Implement the reusable picker state and confirmation rules in `share-extension-core` task 3.1. Both consumers supply missing assignments and eligible replacements separately from filtered search results. Keep ordinary add drafts intact across review, cancellation and refresh. Separate forms in each adapter would duplicate selection and stale-review logic.
- **Existing driver.** Resolve the local instance through the HA Coordinator inventory. Read its saved selection, family and compatible features. The C4 consumer performs its own mapping lookup under `bridge-control4-projects` task 3.2. Reusing add or resume could create a second instance or overwrite a partial setup.
- **Review before save.** From the missing device row, choose a compatible source and compare the old and new source alongside the unchanged local room and device. Immediately before saving, recheck identity, current source, eligibility and ownership. Require a new review if any of these changed. A name match alone cannot establish identity.
- **Verify the result.** Use the existing selection path and read back the saved value. Retire old subscriptions and require fresh state before enabling control. If the result is uncertain, reload the actual selection before offering retry. Automatic retries could repeat an already successful save.

## Risks / Trade-offs

- Filtered or stale discovery could suggest an unnecessary repair → require authoritative evidence of absence and show connectivity problems separately.
- Changing available gestures could break Programming → preserve semantic IDs and reject incompatible replacements during review.
- Independent template upgrades could drift → verify both consumers with the same behavioral fixtures and recorded pins. Leave Finite Labs copies unchanged.

## Migration Plan

Render the reviewed extension revision alongside the pinned base. Verify clean packages and an existing installation with saved Programming before rollout. No selection changes on upgrade. Restore the previous answers and generated files together for build rollback. Verify saved assignments after rollback and require explicit review for any source change.
