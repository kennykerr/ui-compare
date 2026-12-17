# Graphs

Workload ID `graphs-v1`: one drawing surface with 128 synthetic CPU-like histories.

| Property | Contract |
|---|---|
| Window | 1600 x 900 client DIPs, white background |
| Arrangement | 16 columns x 8 rows, fitted to the client size, no scrolling |
| Histories | 60 observations per series, oldest at left, newest at right; full at startup |
| Data | Integer basis points, 0-10000; phased waves, jitter and short bursts |
| Missing data | Three absent observations per 97 ticks per series; no line or area bridges gaps |
| Labels | `CPU 000  38%`, or `CPU 000  --` when the latest value is absent |
| Text | Segoe UI, 12 DIPs, normal weight, `#202020` |
| Plot | 4 DIP cell margins, 20 DIP label header, linear 0-100% vertical range |
| Drawing | Opaque `#e0f3ff` area, `#d8e6ec` quarter grid lines at 1 DIP, `#0078b4` line at 1.5 DIPs |
| Isolated observation | A 1.5 DIP horizontal stroke, no area |
| Timing | 100 ms one-shot timer scheduled after each completed update |
| Measured mode | 150 updates, then stay open without scheduling more |
| Final model checksum | `a34b5db6a3a96c72` |

`shared/src/graphs.rs` defines the data, labels and contiguous observation runs, not geometry or
UI calls. All series advance together in one message per update. Completion is reported as for the
[grid](grid.md#completion).

## Implementations

| App | Drawing and hosting |
|---|---|
| windows-ui | One windows-canvas surface, drawn offscreen and composited by the window's renderer |
| Reactor | One demand-driven windows-canvas surface in a WinUI `SwapChainPanel` |
| GPUI | One canvas element, GPUI path tessellation and its text system |

Each app batches all plots into three paths (area, grid, trace) rebuilt on every draw, and draws
labels through the drawing API rather than 128 controls. Histories are shared immutable snapshots
with copy-on-write updates.

The windows-ui and Reactor `paint.rs` files are identical, so a difference between those two points
to hosting, scheduling or composition, not the graph code. Each copy counts as that app's code.
Canvas is an explicit dependency, not a Reactor chart feature.

An all-gap series has neither trace nor area. A viewport too small for the margins and header
draws only its background.
