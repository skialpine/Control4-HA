# Selected state recovery qualification

The benchmark used the standard Coordinator archive's unmodified Lua in a
standalone driver. Both arms in each pair used the same package, selected
entities, Home Assistant 2026.11.1, and logging settings. The benchmark
disabled grouped eligibility for the exact baseline. The filtered arm used
the default routing, including exact recovery for Sensor drivers that expose
the last-reported timestamp in Programming. The standalone driver registered
synthetic consumers and exercised the Coordinator's state publication boundary.

Each controller ran a warm-up pair followed by four measured pairs per row.
The exercise alternated the order of the exact and filtered arms. It used
mixed device families, realistic media attributes, and 512 unselected background
entities. The installed condition loaded the Gesture Bridge integration.
Logging and the driver's timing report were off in both arms. Time was
measured on the controller with `C4:GetTime()`. Heap is the maximum sampled
increase from the start of a trial using Lua's `collectgarbage('count')`
during message handling and state publication. Payload sizes are incoming
WebSocket JSON messages and exact HTTP response bodies. They exclude headers.

## Timing

Timing is in milliseconds. Each cell shows p50 / nearest-rank p95
for exact → filtered. With four samples per arm, p95 is the largest sample.
First-ready and all-ready begin at successful authentication. Full reconnect
starts when the driver begins configuring the connection.

| Controller | Bridge | IDs | Pairs | First ready | All ready | Full reconnect |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Older controller | Absent | 16 | 4 | 23 / 23 → 19 / 19 | 86 / 98 → 46 / 47 | 2,988.5 / 3,029 → 2,897 / 2,971 |
| Older controller | Absent | 64 | 4 | 44 / 80 → 58 / 67 | 353.5 / 382 → 200 / 986 | 3,235 / 3,576 → 3,373 / 3,805 |
| Older controller | Absent | 128 | 4 | 112 / 149 → 78.5 / 82 | 731 / 759 → 352 / 364 | 3,595 / 3,823 → 3,217 / 3,272 |
| Older controller | Installed | 16 | 4 | 21.5 / 23 → 21.5 / 37 | 93 / 101 → 58.5 / 746 | 2,930 / 3,012 → 2,939.5 / 3,575 |
| Older controller | Installed | 64 | 4 | 65.5 / 81 → 55 / 813 | 389 / 403 → 180 / 955 | 3,501 / 3,917 → 3,025 / 3,791 |
| Older controller | Installed | 128 | 4 | 81 / 91 → 77.5 / 79 | 703 / 734 → 359.5 / 379 | 3,579.5 / 3,898 → 3,199 / 3,252 |
| Newer controller | Absent | 16 | 4 | 24.5 / 28 → 18 / 20 | 201 / 6,776 → 80 / 82 | 5,023.5 / 9,609 → 2,933.5 / 2,955 |
| Newer controller | Absent | 64 | 4 | 53 / 59 → 41.5 / 51 | 790.5 / 811 → 336.5 / 364 | 3,656 / 5,761 → 5,518.5 / 9,536 |
| Newer controller | Absent | 128 | 4 | 121 / 183 → 54 / 65 | 1,670 / 1,854 → 654.5 / 699 | 4,477.5 / 8,543 → 3,896.5 / 7,867 |
| Newer controller | Installed | 16 | 4 | 20.5 / 23 → 18 / 21 | 203 / 263 → 82.5 / 100 | 3,845 / 5,065 → 2,921.5 / 4,497 |
| Newer controller | Installed | 64 | 4 | 54 / 62 → 40 / 50 | 821 / 875 → 313 / 317 | 5,613.5 / 9,705 → 3,060.5 / 3,199 |
| Newer controller | Installed | 128 | 4 | 116 / 149 → 64 / 96 | 1,666.5 / 1,885 → 641.5 / 705 | 4,456 / 4,584 → 3,473.5 / 8,551 |

## Request and payload volume

Counts are per trial through initial readiness. Byte totals show p50 / p95.
Peak payload and heap figures are maxima across each arm.

| Controller | Bridge | IDs | WebSocket + HTTP requests | Incoming bytes | Largest payload (bytes) | Peak sampled heap (KiB) |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Older controller | Absent | 16 | 32 (16 + 16) → 13 (7 + 6) | 11,908 / 11,908 → 9,495 / 9,497 | 5,762 → 6,982 | 461 → 363 |
| Older controller | Absent | 64 | 128 (64 + 64) → 46 (24 + 22) | 53,096 / 53,096 → 42,748 / 42,752 | 5,762 → 26,661 | 1,835 → 1,505 |
| Older controller | Absent | 128 | 256 (128 + 128) → 89 (46 + 43) | 106,222 / 106,222 → 85,158 / 85,161 | 5,762 → 26,585 | 2,282 → 2,297 |
| Older controller | Installed | 16 | 32 (16 + 16) → 13 (7 + 6) | 11,908 / 11,908 → 9,493.5 / 9,497 | 5,762 → 6,982 | 461 → 376 |
| Older controller | Installed | 64 | 128 (64 + 64) → 46 (24 + 22) | 53,096 / 53,096 → 42,751 / 42,752 | 5,762 → 26,661 | 1,827 → 1,283 |
| Older controller | Installed | 128 | 256 (128 + 128) → 89 (46 + 43) | 106,222 / 106,222 → 85,157 / 85,164 | 5,762 → 26,584 | 2,280 → 2,302 |
| Newer controller | Absent | 16 | 32 (16 + 16) → 13 (7 + 6) | 11,908 / 11,908 → 9,494.5 / 9,497 | 5,762 → 6,982 | 623 → 444 |
| Newer controller | Absent | 64 | 128 (64 + 64) → 46 (24 + 22) | 53,096 / 53,096 → 42,747 / 42,747 | 5,762 → 26,681 | 2,435 → 1,648 |
| Newer controller | Absent | 128 | 256 (128 + 128) → 89 (46 + 43) | 106,222 / 106,222 → 85,153 / 85,161 | 5,762 → 26,651 | 3,002 → 3,016 |
| Newer controller | Installed | 16 | 32 (16 + 16) → 13 (7 + 6) | 11,908 / 11,908 → 9,494.5 / 9,496 | 5,762 → 6,981 | 623 → 439 |
| Newer controller | Installed | 64 | 128 (64 + 64) → 46 (24 + 22) | 53,096 / 53,096 → 42,753 / 42,754 | 5,762 → 26,685 | 2,421 → 1,913 |
| Newer controller | Installed | 128 | 256 (128 + 128) → 89 (46 + 43) | 106,222 / 106,222 → 85,157.5 / 85,163 | 5,762 → 26,653 | 3,043 → 3,012 |

## Outcome

All 96 measured trials recovered their selected states and delivered
19,968 checked live changes in order. The filtered arm preserved exact
subscriptions for the selected Sensor and event-sensitive entities, and no
trial reported filtered fallback. At 128 selections, median state recovery
time after authentication fell 49–62% and requests fell from 256 to 89.
Some smaller cohorts had slower filtered p95 results. Full reconnect
also varied with connection and authentication time.

Earlier controller runs and the Home Assistant demo verified outage and
rebind recovery, saved selection retention after in-place rollback, command
feedback, gesture delivery and the absence of Programming replay on
reconnect. The final performance comparison above uses the shipped Sensor
routing.
