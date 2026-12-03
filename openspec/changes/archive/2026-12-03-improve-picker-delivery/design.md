# Design

## Context

Device Setup discards the browse list when the picker closes. On the next open, the Coordinator refreshes or verifies its shared catalog and reads the first page, and the browser follows every cursor. Coordinator revision reuse already saves HA work, but the page delivery still runs.

On synthetic fixtures on an older controller, bypassing repeated delivery after freshness confirmation removed 66 Bridge-backed pages at 1,400 choices. Director elapsed time in the prototype fell from 2,009 ms to 3 ms. A separate cold-path prototype narrowed exact native registry reads, reducing 101 HA requests to 73 and 7,082 ms to 5,651 ms. Those timings cover the Director path through delivery or confirmation. Browser retention and Composer rendering remain to be measured in the packaged build. The hardware also favored the bounded native template over the tested native WebSocket variants.

## Goals / Non-Goals

**Goals:** Retain one complete list for the active Device Setup view, verify its freshness before reuse, and narrow cold enrichment while preserving selection behavior.

**Non-goals:** Persisting picker data, changing the Bridge API, changing gesture preparation, or replacing bounded native templates.

## Decisions

- Keep the retained list in the existing Device Setup webview, with one bounded complete entry for its current context. The Coordinator remains the sole owner of the catalog and the authority for selection. Avoid a second catalog cache in each driver.
- Add an optional first-page reuse hint distinct from a pagination cursor. After the existing freshness check, return an explicit correlated unchanged response for the verified view. The view proof covers connection generation, Coordinator and consumer context, family and picker mode, and any effective names projection. Reuse through a names override requires proof of its freshness. Use the existing full-page path when that proof is unavailable. Peers without the optional path continue to receive complete pages.
- Keep filtering inside Coordinator supplementation. Use exact source and device identities and the existing eligibility proof. Omit native rows only when they add no choice, capability, alias, gesture association or migration evidence. Retain the existing full read for ambiguous wrappers or other cases lacking proof and keep the before/after proof around supplemental reads.
- Preserve the Bridge and native freshness windows and established timeout, denial and partial-transfer handling. Reuse and supplementation can land separately so the large warm benefit can ship independently of the cold-path parity work.

## Risks / Trade-offs

- A catalog revision alone can miss a changed names view or a reconnect. Scope the proof to the delivered view and invalidate it across context changes. An incomplete or superseded transfer cannot seed reuse.
- Exact endpoint equality is insufficient when native relationships differ. Compare published identities, families, aliases and hidden migration behavior before narrowing or leave those rows on the full path.
- The hardware result measures Director work. Qualify the packaged webview with repeated opens, rendering and search, and record peak memory as well as latency.

## Migration Plan

Land the optional delivery protocol and webview reuse first. Qualify the scoped supplement separately with a parity matrix and the hardware comparison. Roll back either change by restoring the previous package with its existing bounded catalog path.
