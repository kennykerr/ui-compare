# Running the comparison

Requires Windows x64, Rust with the MSVC build tools and Windows SDK, and PowerShell 7.
`rust-toolchain.toml` pins Rust; each workspace under `apps` pins its library revision and has a
lockfile. The first build fetches dependencies. Reactor's build script deploys its Windows App
Runtime next to the executable, so no WinUI install is needed.

## Open an app

```powershell
.\compare.ps1 -Workload all -Build
.\apps\windows-ui\target\release\ui-grid.exe
.\apps\gpui\target\release\gpui-table.exe --rows 100000
.\apps\reactor\target\release\reactor-editor.exe fixtures\scaling\prose-5MB.txt
```

Executables are named `<ui|gpui|reactor>-<grid|graphs|table|editor>.exe`. Grid and graph apps
animate until closed. Tables take `--rows` (10,000 by default): click headers to sort and rows to
select. Editors take an optional UTF-8 file; see [editor inputs](editor.md).

## Measure

```powershell
.\compare.ps1 -Workload all                                     # list cases; launches nothing
.\compare.ps1 -Workload table -Rows 1000,10000,100000 -Run -Condition noisy
.\compare.ps1 -Workload editor -InputFile fixtures\scaling\prose-5MB.txt -Run -Condition noisy
.\scripts\build-cost.ps1 -Run -Condition noisy -Runs 1
```

`-Run` launches each app per case and round, measures it and closes it. The runner injects input
and captures the screen, so keep the desktop idle. `-Condition quiet` records that the machine was
quiet and fails a trial whose window loses the foreground; `noisy` (the default) marks the report
as a dry run that `publish.ps1` refuses. `-Runs 3` reports medians.
Generate editor inputs with
`cargo run --locked --manifest-path shared\Cargo.toml --bin fixtures -- fixtures\scaling 5 20`.

Each run writes `results\<timestamp>\report.md` with the full metrics, screenshots, source
snapshot and hashes. The report includes the newest build-cost batch whose sources match the run.
`.\scripts\publish.ps1` copies a complete quiet run into `report\` and rewrites `README.md`.

See [measurement](measurement.md) for what each number means and its limits.

## Checks without opening windows

```powershell
cargo test --locked --manifest-path shared\Cargo.toml
.\tests\metrics.ps1
.\tests\report.ps1
```

Each workspace is checked with `cargo fmt --all --check` and
`cargo clippy --locked --all-targets -- -D warnings`.
