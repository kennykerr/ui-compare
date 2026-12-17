# windows-ui vs GPUI and WinUI

The same four small apps written three ways on Windows: with
[windows-ui](https://github.com/microsoft/windows-rs/tree/ui-experiment/crates/libs/ui), with
[GPUI](https://github.com/zed-industries/zed/tree/main/crates/gpui), and with WinUI through
[windows-reactor](https://github.com/microsoft/windows-rs/tree/master/crates/libs/reactor).
Each library is pinned to a revision, and every number below comes from release builds measured
on the same machine. Nothing needs to be built to read the results.

{{report}}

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
