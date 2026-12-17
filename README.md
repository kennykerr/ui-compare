# windows-ui vs GPUI and WinUI

The same four small apps written three ways on Windows: with
[windows-ui](https://github.com/microsoft/windows-rs/tree/ui-experiment/crates/libs/ui), with
[GPUI](https://github.com/zed-industries/zed/tree/main/crates/gpui), and with WinUI through
[windows-reactor](https://github.com/microsoft/windows-rs/tree/master/crates/libs/reactor).
Each library is pinned to a revision, and every number below comes from release builds measured
on the same machine. Nothing needs to be built to read the results.

Quiet machine, median of 3 runs per app. Intel Core i9-12900K, NVIDIA T1000 8GB, 144 DPI. Dec 17 2026.

| Grid | Graphs | Table | Editor |
|:---:|:---:|:---:|:---:|
| <a href="report/grid-v2-2-windows-ui.png"><img src="report/grid-v2-2-windows-ui.png" width="200"></a> | <a href="report/graphs-2-windows-ui.png"><img src="report/graphs-2-windows-ui.png" width="200"></a> | <a href="report/table-10000-2-windows-ui.png"><img src="report/table-10000-2-windows-ui.png" width="200"></a> | <a href="report/editor-1-prose-20MB-2-windows-ui.png"><img src="report/editor-1-prose-20MB-2-windows-ui.png" width="200"></a> |

![windows-ui compared with GPUI and WinUI](report/scorecard.svg)

| | **windows-ui** | GPUI | WinUI |
|---|---:|---:|---:|
| Crates the library depends on | **9 crates** | 249 crates (28x) | 10 crates |
| First build, table app | **5.2 s** | 50.4 s (9.7x) | 12.7 s (2.4x) |
| Rebuild after a one-line edit | **0.9 s** | 2.9 s (3.2x) | 1.3 s (1.5x) |
| App size, with the files it ships | **1.1 MB** | 8.7 MB (8.0x) | 61.0 MB (56x) |
| Time to open a 20 MB document | **236 ms** | 798 ms (3.4x) | 1,958 ms (8.3x) |
| Typing delay, 20 MB document | **19 ms** | 468 ms (25x) | 89 ms (4.7x) |
| CPU time while opening a 20 MB document | 6.5 s (2.1x) | **3.1 s** | 5.2 s |
| Scrolling delay, 10,000-row table | **18 ms** | 20 ms | 34 ms (1.9x) |
| Memory, 10,000-row table | **56 MB** | 78 MB (1.4x) | 87 MB (1.6x) |
| GPU memory, 10,000-row table | **33 MB** | 50 MB (1.5x) | 115 MB (3.5x) |
| Idle CPU with a 20 MB document open | **0.9%** | 53.6% (57x) | 98.7% (106x) |
| CPU time, 300 updates of a 1,250-cell grid | **1.94 s** | 2.03 s | 3.94 s (2.0x) |
| CPU time, 150 updates of 128 graphs | **0.97 s** | 1.22 s (1.3x) | 1.09 s |

windows-ui is fastest or smallest on 12 of 13 measures. Multiples compare each library with windows-ui, and windows-ui with the best where it is not best.
Delays are the time from a key press or wheel turn until the change is on screen. Idle CPU is
the share of one core used while nobody touches the app.

## Code per app

Rust lines in each app, excluding blank and comment-only lines. Library code is not counted.

| Workload | windows-ui | GPUI | WinUI |
|---|---:|---:|---:|
| Grid | 69 | 92 | 67 |
| Graphs | 141 | 148 | 139 |
| Table | 88 | 155 | 155 |
| Editor | 40 | 95 + 465 copied | 34 |

Workload data, models and timing are shared (856 lines) and not counted for any app.
GPUI has no text editor control, so its editor app builds on a copy of the example editor from
the same GPUI revision. windows-ui and WinUI use their own text controls.
[Per-file counts](report/code-size.csv).

## Text grid: 300 updates, 10% of cells each

| Case | App | CPU s | Private MB | GPU MB |
|---|---|---:|---:|---:|
| 1,250 cells | **windows-ui** | 1.94 | 80 | 33 |
| 1,250 cells | GPUI | 2.03 | 101 | 63 |
| 1,250 cells | WinUI | 3.94 | 116 | 44 |

## Graphs: 150 updates

| Case | App | CPU s | Private MB | GPU MB |
|---|---|---:|---:|---:|
| 128 graphs | **windows-ui** | 0.97 | 75 | 47 |
| 128 graphs | GPUI | 1.22 | 91 | 63 |
| 128 graphs | WinUI | 1.09 | 99 | 75 |

## Table: launch, then 10 wheel notches

| Case | App | Content ms | Wheel ms | Startup CPU ms | Private MB | GPU MB |
|---|---|---:|---:|---:|---:|---:|
| Table (10,000 rows) | **windows-ui** | 215 | 18 | 234 | 56 | 33 |
| Table (10,000 rows) | GPUI | 278 | 20 | 359 | 78 | 50 |
| Table (10,000 rows) | WinUI | 314 | 34 | 438 | 87 | 115 |

## Editor: open a document, then type 20 characters at its start

| Case | App | Content ms | Key ms | Startup CPU ms | No-input CPU ms/s | Private MB |
|---|---|---:|---:|---:|---:|---:|
| Editor: prose-5MB | **windows-ui** | 234 | 19 | 1,500 | 9.4 | 94 |
| Editor: prose-5MB | GPUI | 412 | 84 | 1,094 | 152.7 | 101 |
| Editor: prose-5MB | WinUI | 601 | 51 | 3,906 | 28.0 | 111 |
| Editor: prose-20MB | **windows-ui** | 236 | 19 | 6,469 | 9.3 | 188 |
| Editor: prose-20MB | GPUI | 798 | 468 | 3,094 | 535.9 | 131 |
| Editor: prose-20MB | WinUI | 1,958 | 89 | 5,188 | 987.4 | 208 |

![prose document scaling by MB](report/scale-editor-prose.svg)

GPUI's editor is its shipped example, without wrapping, selection or undo. The others wrap.

## Build and dependencies

| App | Crates | Proc macros | Clean check | First debug build | Edit and rebuild | Debug target |
|---|---:|---:|---:|---:|---:|---:|
| **windows-ui** | 9 | 0 | 3.0 s | 5.2 s | 0.9 s | 174 MB |
| GPUI | 249 | 21 | 36.3 s | 50.4 s | 2.9 s | 2,520 MB |
| WinUI | 10 | 0 | 6.1 s | 12.7 s | 1.3 s | 440 MB |

Crates: the library's normal and build dependencies on Windows x64, not counting the library itself. Clean check covers all four samples; the build and edit columns use the table sample (debug).

## Accessibility

UI Automation elements a screen reader can reach, with the most common roles.

| Case | **windows-ui** | GPUI | WinUI |
|---|---|---|---|
| Table (10,000 rows) | 234: 125 DataItem, 101 Text, 4 HeaderItem | 1: window only | 410: 318 Text, 87 Button, 3 Pane |
| Editor: prose-20MB | 3: 1 Pane, 1 Edit | 1: window only | 4: 2 Pane, 1 Edit |

## How measured

- Content: launch to the last visible change, from Desktop Duplication frames (DWM present times).
- Input: SendInput to the first presented frame that shows the change. Wheel ms is to first motion.
- No-input CPU: 5 s without input, starting 5 s after launch (or after the workload). Memory follows it.
- App size: release EXE plus app-local runtime files; OS DLLs excluded. MB = 1,048,576 bytes.
- Builds: fresh targets, locked offline dependencies, warm download cache. Rebuild inserts one statement in main.
- Accessibility: the UIA control view under the window, read after the trial is measured.
- Grid and graph CPU include timer waits between updates; their elapsed time is fixed by the workload.

[Footprint and code size](report/footprint.md) | [Configuration](report/manifest.json) | [All metrics](report/summary.csv) | [Raw trials](report/results.csv)

## The apps

| Workload | What it does | windows-ui | GPUI | WinUI |
|---|---|---|---|---|
| [Grid](docs/grid.md) | 1,250 colored labels, about 10% change every 33 ms | [main.rs](apps/windows-ui/grid/src/main.rs) | [main.rs](apps/gpui/grid/src/main.rs) | [main.rs](apps/reactor/grid/src/main.rs) |
| [Graphs](docs/graphs.md) | 128 line graphs of 60 samples, updated every 100 ms | [main.rs](apps/windows-ui/graphs/src/main.rs) | [main.rs](apps/gpui/graphs/src/main.rs) | [main.rs](apps/reactor/graphs/src/main.rs) |
| [Table](docs/table.md) | 10,000 sortable rows, scrolled by wheel | [main.rs](apps/windows-ui/table/src/main.rs) | [main.rs](apps/gpui/table/src/main.rs) | [main.rs](apps/reactor/table/src/main.rs) |
| [Editor](docs/editor.md) | Open a large document and type | [main.rs](apps/windows-ui/editor/src/main.rs) | [main.rs](apps/gpui/editor/src/main.rs) | [main.rs](apps/reactor/editor/src/main.rs) |

Workload data and timing rules live in [shared](shared/src/lib.rs), so each app holds only its UI
code. Each app uses its library's stock controls where it has them; only windows-ui has a table
control.

## Reproduce

Windows x64 with Rust (pinned by `rust-toolchain.toml`), the MSVC build tools and PowerShell 7.
Close other work and leave the desktop idle: the runner injects input and captures the screen.

```powershell
cargo run --locked --manifest-path shared\Cargo.toml --bin fixtures -- fixtures\scaling 5 20
.\scripts\build-cost.ps1 -Run -Condition quiet -Runs 3
.\compare.ps1 -Build -Run -Workload all -InputFile fixtures\scaling\prose-5MB.txt,fixtures\scaling\prose-20MB.txt -Condition quiet -Runs 3
.\scripts\publish.ps1
```

Each run writes everything it measured to `results\<timestamp>`; `publish.ps1` copies the report
into `report\` and rewrites this file. See [running the comparison](docs/running.md) and
[measurement](docs/measurement.md) for options, definitions and limits.

Licensed under [MIT](license-mit) or [Apache-2.0](license-apache-2.0). The vendored GPUI editor
example keeps [its own license](apps/gpui/editor/src/upstream/LICENSE-APACHE).
