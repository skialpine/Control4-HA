# Tasks

## 1. Reuse in Device Setup

- [x] 1.1 Add the optional first-page hint and unchanged response to the setup and Coordinator contracts. Test current and older peers and verify changed revision, context, names freshness, and reconnect require fresh pages.
- [x] 1.2 Retain one fully validated list in the active webview. Test search and selection on unchanged reopen, fallback after a changed list, rejected or late replies, missing cache, and incomplete transfers. Verify no page payloads on a confirmed reopen.
- [x] 1.3 Document the reuse behavior and extend the packaged webview test to cover reopening Device Setup with Bridge-backed and native catalogs.

## 2. Narrow the Bridge-backed supplement

- [x] 2.1 Skip exact native registry enrichment only for covered rows with sufficient evidence. Keep native discovery and error handling in the existing Coordinator path. Test missing proofs, installed-Bridge errors, and the successful unchanged check.
- [x] 2.2 Compare full and narrowed catalogs for native-only choices, aliases, wrapper variants, independent endpoints, gesture associations and hidden migration loads. Include configured names views. Document why each narrowed case is safe and keep the full path for ambiguous inputs.

## 3. Packaged performance qualification

- [x] 3.1 Compare the current, reuse-only, and narrowed packages on the same isolated HA fixtures, on older and newer controller hardware, with 100, 500 and 1,400 loads. Record time through delivered pages, confirmation and rendering time where available, request and page counts, bytes and peak memory. Verify exact parity on the qualifying fixtures.
- [x] 3.2 Exercise the unsupported-reuse and previous-package rollback paths, including Bridge absent and legacy names-only sensor reads. Record the successful compatibility matrix.
