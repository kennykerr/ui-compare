# Footprint and diagnostics

MB = 1,048,576 bytes. Values are measured-run medians; n/a means unavailable, not zero.
No-input CPU can include deferred startup, rendering and caret blink. It is not proven idle.

| Case | App | No-input CPU ms/s | GPU dedicated/shared MB | Threads/handles | Modules | EXE MB |
|---|---|---:|---:|---:|---:|---:|
| 1,250 cells | windows-ui | 0.0 | 33 / 2 | 49 / 450 | 61 | 1.12 |
| 1,250 cells | gpui | 0.0 | 63 / 6 | 54 / 542 | 74 | 8.62 |
| 1,250 cells | reactor | 3.1 | 44 / 4 | 49 / 1,022 | 102 | 2.96 |
| 128 graphs | windows-ui | 3.1 | 47 / 7 | 48 / 448 | 61 | 1.13 |
| 128 graphs | gpui | 12.5 | 63 / 10 | 54 / 542 | 74 | 8.36 |
| 128 graphs | reactor | 12.5 | 75 / 10 | 92 / 1,005 | 102 | 3.00 |
| Table (10,000 rows) | windows-ui | 3.1 | 33 / 2 | 47 / 439 | 61 | 1.10 |
| Table (10,000 rows) | gpui | 18.7 | 50 / 2 | 54 / 540 | 74 | 8.72 |
| Table (10,000 rows) | reactor | 9.4 | 115 / 4 | 50 / 891 | 107 | 2.94 |
| Editor: prose-5MB | windows-ui | 9.4 | 34 / 3 | 55 / 472 | 64 | 1.05 |
| Editor: prose-5MB | gpui | 152.7 | 63 / 3 | 54 / 566 | 77 | 8.65 |
| Editor: prose-5MB | reactor | 28.0 | 50 / 3 | 49 / 862 | 107 | 2.88 |
| Editor: prose-20MB | windows-ui | 9.3 | 34 / 3 | 55 / 472 | 64 | 1.05 |
| Editor: prose-20MB | gpui | 535.9 | 63 / 4 | 54 / 566 | 77 | 8.65 |
| Editor: prose-20MB | reactor | 987.4 | 15 / 3 | 48 / 795 | 106 | 2.88 |

Working set is resident process memory; private bytes are private committed memory.
GPU counters and DLL inventories are sampled separately, outside the CPU observation.
Do not add these categories together. Loaded module file sizes are not resident memory.

## App-local runtime

| App | Runtime MB, excluding sample EXEs |
|---|---:|
| windows-ui | 0.00 |
| gpui | 0.00 |
| reactor | 58.09 |

This is the deployed build output, not a minimized installer. OS-provided DLLs are excluded.
Required preinstalled components are not measured by this size; module paths remain in trial JSON.
