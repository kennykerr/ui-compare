# Measurement

`compare.ps1` builds the selected release apps, runs each trial and writes a report. Nothing
launches without `-Run`.

## Options

[Running the comparison](running.md) has the commands. `compare.ps1` parameters:
| Parameter | Default | Meaning |
|---|---|---|
| `-Workload` | `grid` | `grid`, `graphs`, `table`, `editor`, a list, or `all` |
| `-Apps` | all three | `windows-ui`, `reactor`, `gpui` |
| `-Runs` / `-Warmups` | 1 / 0 | Measured and discarded rounds per case; app order rotates each round |
| `-ObservationSeconds` | 5 | Length of the no-input CPU observation |
| `-TimeoutSeconds` | 180 | Limit for reaching the workload boundary |
| `-Rows` | 10000 | Table sizes: 1000, 10000, 100000 |
| `-InputFile` | small built-in text | Editor inputs, under `fixtures\` or outside the repository; see [editor](editor.md#inputs) |
| `-Condition` | `noisy` | A label; `quiet` also enforces foreground checks |
| `-NoProbe` | off | Skip the screen probe and its input phase |
| `-Build` | off | Build without running |

The build uses the existing targets with locked dependencies; its time is logged but is not a
build benchmark (see [build cost](#build-cost)). Existing copies of the selected apps must be
closed, and the desktop must be unlocked unless `-NoProbe` is given. A failed trial stops the batch
and keeps its diagnostics; it never becomes a result row. `.\scripts\report.ps1 -Directory`
regenerates a report from a run's retained JSON without launching anything.

## Trial

1. Start the screen probe, record the launch time and launch the app.
2. Wait until its main window is visible. Check the client size is 1600 x 900 DIPs and the monitor
   and DPI match earlier trials. With the probe or `-Condition quiet`, make one
   `SetForegroundWindow` request; a refusal fails the trial.
3. Wait for the workload boundary: the validated model report for grid and graphs
   ([completion](grid.md#completion)), window visibility for table and editor. Sample CPU and
   memory.
4. Take the first-five-second CPU sample if it has not been taken, then observe for
   `-ObservationSeconds` without input. Quiet trials require the window in the foreground at the
   start and end.
5. Read memory, threads and handles, then GPU memory and loaded modules.
6. Run the probe's input phase (table: 10 wheel notches; editor: 20 key presses) and stop it.
7. For table and editor, read the UI Automation control view (element count and control types,
   up to 20,000 elements).
8. Close the main window; the app must exit with code 0 within 10 seconds.

## Metrics

| Field | Meaning |
|---|---|
| `window_visible_ms` | Launch to the runner observing a visible window (10 ms polling) |
| `launch_to_boundary_ms` / `_cpu_ms` | Wall time and process CPU (user + kernel) from launch to the boundary |
| `first_tick_to_model_done_ms` | Grid and graphs: the app's first update to its last |
| `boundary_*_bytes`, `final_*_bytes` | Working set and private bytes at the boundary and after the observation |
| `lifetime_peak_working_set_bytes` | The OS process peak |
| `first_5s_cpu_ms` | Process CPU at the first sample at or after 5 s; null if that sample was later than 5.1 s |
| `observation_cpu_ms`, `_per_second` | Process CPU during the observation, and per second of its measured length |
| `gpu_dedicated_bytes` / `gpu_shared_bytes` | Sum of the PID's `GPUProcessMemory` counter instances after the observation |
| `final_threads`, `final_handles`, `loaded_modules` | OS counts after the observation; module paths and sizes stay in the trial JSON |
| `first_frame_ms`, `content_settled_ms` | Probe: launch to the first captured frame, and to the frame after which the content stops changing |
| `input_latency_median_ms` / `_worst_ms` | Probe: input to the first frame that shows a response; null unless every input got one |
| `uia_elements` | UI Automation control-view elements under the window |

Summaries give the median, minimum and maximum of measured (non-warmup) trials per case, app,
condition, boundary and measurement schema. Missing values have zero samples and null
aggregates, never zero. Memory in reports is MB of 1,048,576 bytes.

Limits:

- These are process metrics. Child processes, drivers and DWM are not included.
- The observation follows the boundary and includes lazy initialization, outstanding rendering and
  caret animation. It is not established idle cost. A zero CPU delta means the counter did not
  advance.
- Grid and graph CPU to the boundary includes the timer waits between updates, so elapsed time is
  fixed by the workload and CPU is the comparable value.
- GPU memory comes from a provider with its own refresh cadence: a recent sample, not a peak or GPU
  execution time. An unavailable counter is recorded as an error with null values.
- Visibility does not prove the window is unobscured, and foreground checks at two points do not
  prove it stayed in front.

## Screen probe

`probe\` (`compare-probe.exe`, driven by `scripts\probe.ps1`) watches the window's client area
through Desktop Duplication, the same way for every library. It writes `<trial>.probe.json` and a
`<trial>.png` screenshot of the settled content.

| Term | Definition |
|---|---|
| Frame time | DWM's present time for the composed desktop (`LastPresentTime`), on the same QPC clock as launch |
| Comparison | Luminance of 4 x 4 pixel blocks; a block changes when it differs by more than 24 of 255 |
| Content settled | The first captured frame after which every frame differs from the last captured one in at most 0.1% of blocks |
| Capture end | 2 s after content settles; the input phase captures again |
| Before each input | Wait until no frame changes 24 or more blocks for 300 ms (at most 3 s; misses are counted as `unsettled_before_input`) |
| Response | The first frame presented after `SendInput` returns with 24 or more changed blocks; a 5 s timeout leaves no sample |
| Wheel input | One notch down (-120) with the cursor at the client center, restored afterwards; times the first motion, not the end of a smooth scroll |
| Key input | `x` pressed and released, delivered to the focused control |

Limits: frame times are when DWM composed the desktop, not physical display. A change of fewer than
24 blocks (a caret toggle is about 8) is not seen. The window must be on an output Desktop
Duplication can capture, unobscured, and in the foreground; input stops with an error if it loses
the foreground. The probe is a separate process, but its capture and copying share the CPU and GPU
with the app during startup, so compare `-NoProbe` runs when startup CPU is close.

## Quiet machine

`-Condition quiet` is a label and a stricter foreground check, not a detector or OS tuning. Before
using it, stop other work, keep the window on one monitor, and do not move, cover or interact with
windows during collection. Keep power mode, refresh rate, DPI and theme the same across runs and
record anything relevant in `-Notes`. The manifest captures GPU, driver, display mode, power plan,
battery and theme, with an explicit error for any query that fails.

Do not compare noisy runs with quiet ones, or results from different workload versions. Medians
and ranges are descriptive; one trial checks the plumbing, not repeatability. Reports show the same
headline metrics whichever app wins. Noisy or incomplete runs get no scorecard summary, and
`publish.ps1` refuses them unless `-Force` is given.

## Results

Each run creates `results\<timestamp>\`:

| File | Contents |
|---|---|
| `report.md`, `scorecard.svg`, `scale-*.svg` | Report, scorecard and scaling charts |
| `footprint.md` | No-input CPU, GPU memory, OS counts, executable and runtime size |
| `code-size.csv` | App source lines and per-file hashes |
| `manifest.json` | Status, condition, cases, parameters, hardware and environment, build commands, binary hashes |
| `source\`, `source-files.json` | Source snapshot and hashes, without targets, results, fixtures and `.git` |
| `build-*.txt` | Build logs for the apps and probe |
| `*.started.json`, `*.result.json`, `*.failure.json` | Trial identity, observations, and failure diagnostics |
| `*.model.json` | Grid and graph completion reports |
| `*.probe.json`, `*.png` | Probe observations and screenshot |
| `*.stdout.txt`, `*.stderr.txt` | App output |
| `results.csv`, `summary.csv`, `summary.json` | All successful trials, and the per-metric summary |
| `report-info.json` | Report generation time and generator hashes |

JSON files are written to a temporary name and renamed. Keep the manifest and any failures with an
exported summary; an incomplete batch is not a comparison. Editor inputs are not copied; keep the
exact files (their hashes are in the manifest).

Source line counts exclude blank lines and lines starting with `//`. The vendored GPUI example is
counted separately; shared code counts once. Line counts depend on formatting and are not a
productivity score; library code, manifests and lockfiles are not counted.

## Build cost

```powershell
.\scripts\build-cost.ps1 -Run -Runs 3 -Condition quiet
```

| Step | Measures |
|---|---|
| check | Clean `cargo check` of all four samples |
| build | Clean debug build of the table sample, then the size of the debug target |
| edit | Insert `std::hint::black_box(n);` at the top of the table's `main` and rebuild (3 times) |

Each step uses a source snapshot and a new target per app and round, offline with locked
dependencies, so it measures compilation with warm download and OS caches, not downloads. The
manifest records each library's dependency closure from
`cargo tree -e normal,build --target x86_64-pc-windows-msvc`, excluding the library itself, with
proc-macro counts. `-Phase check` runs only the check step. The run report uses the latest `dev`
batch (the default) whose sources match the run.

## Not measured

| Area | Status |
|---|---|
| Table sort, filter, selection, keyboard and scrollbar | Previewed by hand, not timed |
| Editor selection, scrolling, resizing, large edits | Not timed; GPUI's example lacks most of them |
| Full-document layout | No shared signal; content settled is the first stable screen |
| Physical display, GPU execution, DWM cost | Not instrumented |
| Graph series count and saturation | Fixed at 128 series and 100 ms |

## Harness checks

The [checks](running.md#checks-without-opening-windows) open no windows. They cover model report
validation, summaries and warmup exclusion, per-PID GPU memory, late samples, atomic JSON, runtime
inventory and report output (units, escaping, missing data, dead links, noisy and incomplete
runs). The probe has no automated test.
