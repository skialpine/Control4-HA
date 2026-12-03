# Packaged picker verification

The build, package and formatting checks passed. The package rehearsal exercised the candidate and the previous suite in the Director shim. The candidate confirmed unchanged lists from both catalog sources and accepted full pages from an older peer. The legacy names-only fixture continued to supply its configured names. The rehearsal involved no production suite update or rollback.

The final review added coverage for a names override appearing on a later page and for missing native color-mode metadata. An isolated run against 1,400 synthetic loads confirmed that preserving the registry fallback still reduces exact registry requests from 31 to 17 while returning the same choices and families.

## Older controller

A standalone benchmark exercised the current Coordinator catalog and browse code against isolated synthetic Home Assistant fixtures. It formatted and decoded the Device Setup payload. The test did not render Composer or exercise the actual browser cache. Three passes per path and size were measured. The small fixture included two additional cases for 102 choices.

| Choices | Path | Cold median ms | Warm median ms | Reuse median ms | Cold HA requests | Warm → reuse pages | Warm → reuse UI bytes |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 102 | Native bounded template | 295 | 36 | 0 | 5 | 3 → 0 | 8,035 → 197 |
| 102 | Full Bridge supplement | 426 | 72 | 2 | 9 | 5 → 0 | 22,824 → 196 |
| 102 | Scoped Bridge supplement | 396 | 70 | 3 | 8 | 5 → 0 | 22,824 → 196 |
| 500 | Native bounded template | 1,443 | 201 | 1 | 17 | 14 → 0 | 39,702 → 197 |
| 500 | Full Bridge supplement | 2,183 | 380 | 3 | 37 | 24 → 0 | 113,664 → 196 |
| 500 | Scoped Bridge supplement | 1,939 | 399 | 2 | 32 | 24 → 0 | 113,664 → 196 |
| 1,400 | Native bounded template | 4,095 | 600 | 0 | 45 | 38 → 0 | 111,688 → 198 |
| 1,400 | Full Bridge supplement | 6,187 | 1,145 | 4 | 101 | 66 → 0 | 318,834 → 197 |
| 1,400 | Scoped Bridge supplement | 5,495 | 1,104 | 3 | 87 | 66 → 0 | 318,834 → 197 |

A result of zero milliseconds is below the controller clock resolution. Candidate and baseline choices, Bridge catalog fingerprints, and the hidden migration target matched. Lua heap observations were sampled at delivery boundaries and do not establish process peak memory.

## Newer controller

The same standalone benchmark and fixtures ran on a newer controller. The benchmark exercised the current Coordinator catalog, browse contract, and Device Setup payload formatting and decoding. It used three passes per path and size.

| Choices | Path | Cold median / max ms | Warm median ms | Reuse median ms | Cold HA requests | Warm → reuse pages | Warm → reuse UI bytes |
| ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 102 | Native bounded template | 931 / 4,667 | 32 | 1 | 5 | 3 → 0 | 8,035 → 197 |
| 102 | Full Bridge supplement | 399 / 421 | 62 | 3 | 9 | 5 → 0 | 22,824 → 196 |
| 102 | Scoped Bridge supplement | 329 / 349 | 59 | 4 | 8 | 5 → 0 | 22,824 → 196 |
| 500 | Native bounded template | 1,263 / 1,420 | 159 | 1 | 17 | 14 → 0 | 39,702 → 197 |
| 500 | Full Bridge supplement | 1,939 / 8,489 | 296 | 3 | 37 | 24 → 0 | 113,664 → 196 |
| 500 | Scoped Bridge supplement | 1,711 / 1,743 | 320 | 4 | 32 | 24 → 0 | 113,664 → 196 |
| 1,400 | Native bounded template | 3,709 / 7,985 | 446 | 1 | 45 | 38 → 0 | 111,688 → 198 |
| 1,400 | Full Bridge supplement | 7,834 / 9,788 | 902 | 3 | 101 | 66 → 0 | 318,834 → 197 |
| 1,400 | Scoped Bridge supplement | 4,715 / 5,276 | 907 | 4 | 87 | 66 → 0 | 318,834 → 197 |

## Memory and measurement limits

The table records the maximum Lua heap observed at the benchmark boundaries in the first measured cold pass. This is a sampled driver heap reading. Composer rendering, browser retention and total controller process peak memory were outside the standalone harness.

| Hardware | Choices | Native cold heap KiB | Full Bridge cold heap KiB | Scoped Bridge cold heap KiB |
| --- | ---: | ---: | ---: | ---: |
| Older controller | 102 | 2,882 | 3,531 | 3,376 |
| Older controller | 500 | 5,863 | 7,407 | 7,503 |
| Older controller | 1,400 | 12,564 | 16,959 | 16,884 |
| Newer controller | 102 | 3,363 | 3,750 | 3,361 |
| Newer controller | 500 | 7,241 | 8,780 | 8,504 |
| Newer controller | 1,400 | 15,565 | 19,101 | 19,472 |

## Compatibility matrix

From the package rehearsal above, in the Director shim. No production rollback was run.

| Case | Result |
| --- | --- |
| Candidate setup page with candidate Coordinator | Unchanged lists confirmed with no pages, from both the Bridge and native catalogs |
| Candidate Coordinator with an older setup page (no reuse hint) | Full pages delivered and accepted |
| Previous package after the candidate (rollback) | Previous suite ran its full-page delivery unchanged |
| Bridge absent | Native bounded discovery returned the same choices within its bounds |
| Legacy names-only sensor | Configured names still supplied |
| Changed revision, context or names, or an incomplete list | Fresh pages requested and validated |

Composer rendering, browser retention and total process peak memory were not measurable in the harness; task 3.1 asked for them where available.
