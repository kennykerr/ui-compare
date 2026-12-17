# Changing text grid

Workload ID `grid-v2`: a fully visible grid of prices whose text and color change on a timer.

| Property | Contract |
|---|---|
| Model | 25 columns x 50 rows, 1,250 prices in integer cents |
| Window | 1600 x 900 client DIPs, filled by the grid; no scrolling, no offscreen cells |
| Cells | 64 x 18 DIPs, padding 2 horizontal / 1 vertical |
| Text | Segoe UI, 8 DIPs, normal weight; each backend's own shaping and rasterization |
| Colors | White background; green `#008000` or red `#ff0000` text |
| Changes | 125 seeded mutations with replacement per update; unique changed indices returned |
| Timing | A 33 ms one-shot timer scheduled after each completed update, not fixed-rate arrivals |
| Measured mode | 300 updates, then stop changing the model and stay open |
| Final model checksum | `33ce52f55e5cde5f` |

The sequence is defined in `shared/src/lib.rs`, with golden checkpoints in its tests. Changing it
requires a new workload ID and checksum. Without `--report`, the apps update continuously.

## Implementations

| App | State and view |
|---|---|
| windows-ui | Keeps label `String`s, clones them into declarations for its retained `grid()` |
| Reactor | Keeps cell declarations, rebuilds changed cells, submits a WinUI `Grid` |
| GPUI | Keeps `SharedString` handles, notifies its entity, builds fixed-size nested rows |

Each app updates only the changed cached entries through public APIs. Caching is application
code, not a framework patch.

## Completion

The app records each update through the shared recorder. After the last update it writes a JSON
report (workload, PID, update count, checksum, first-tick-to-done time) and stops scheduling
updates. The runner rejects a report that differs in any of these. The report proves model
completion; the screen probe's content-settled time covers the final frame reaching the screen.
A matching checksum proves model parity, not pixel equivalence.
