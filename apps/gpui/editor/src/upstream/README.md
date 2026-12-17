# GPUI example editor

`editor.rs` is an unmodified copy of
[`crates/gpui/examples/view_example/example_editor.rs`](https://github.com/zed-industries/gpui/blob/29358526635178823e10facbc4c0d1f713deeb0f/crates/gpui/examples/view_example/example_editor.rs)
from the same GPUI revision used by all comparison apps:
`29358526635178823e10facbc4c0d1f713deeb0f`.

Copyright 2022-2025 Zed Industries, Inc. Apache-2.0; the upstream copyright notice and full license
are preserved in `LICENSE-APACHE`. Formatting skips this module to retain the upstream bytes.

The app's `main.rs` supplies file loading, the window, focus, bindings and a full-size clipped
container instead of the example's fixed 400-DIP TextArea chrome. It does not add editing features.
Count the app adapter and this shipped example separately; the example is not an exported GPUI
editor control, and its source is required to build this app.
