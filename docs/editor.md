# Editor

Each app opens one document in its supplied multi-line editor. There are no file menus, saving or
syntax highlighting; closing discards edits.

All three accept one optional UTF-8 file path and use a 1600 x 900 DIP client with a 16 DIP outer
margin. Without a path they open the same small document. Files are read without newline
conversion. A missing file, invalid UTF-8 or an extra argument fails rather than opening an empty
document.

| App | Editing implementation | Buffer ownership |
|---|---|---|
| windows-ui | `text_area` in a `scroll_view`, focused at startup | The app keeps a `Rope` and `TextSession`; edits return a `Rope` |
| Reactor | WinUI's multi-line `TextBox` with wrapping | WinUI owns text and undo; the text is declared once, with no app-owned copy |
| GPUI | GPUI's shipped example editor, focused at startup | The example owns an `Entity<String>` |

This compares supplied editing implementations, not one controlled-value API. Making the WinUI app
copy and re-declare the document on every `TextChanged` would add work the native control does not
need. Reactor's projection still reads the complete native text on every `TextChanged`, with or
without a subscriber, and that cost stays in the comparison.

windows-ui lays out large documents progressively; its completion state is internal, so the
content-settled time is the first screen that stops changing, not full-document layout.

## GPUI example limits

The [vendored example](../apps/gpui/editor/src/upstream/README.md) is Apache-2.0 source from the
same GPUI revision as the other apps, not `gpui-component` or Zed. The adapter replaces its small
fixed-size chrome with a full-size viewport, adds file input and binds the supplied actions. It
follows the system light/dark theme and uses Segoe UI 14 with a 20 DIP line height; the other two
use their control defaults.

| Operation | windows-ui / WinUI | GPUI example |
|---|---|---|
| Typing, deleting, explicit newlines | Supplied | Supplied |
| Soft wrapping and document scrolling | Supplied | Not supplied; overflow is clipped |
| Range selection, pointer caret placement | Supplied | Not supplied |
| Undo/redo, clipboard | Supplied | Not supplied |
| Up/Down and per-line Home/End | Supplied | Not supplied; Home/End go to document start/end |
| IME | Supplied | Incomplete: marked text and range geometry are not maintained |
| Large documents | Native TextBox / rope with paragraph layout | Copies the `String` and shapes every logical line in prepaint |

Unsupported operations get no timing, and the benchmark does not fill these gaps.

## Measured

The runner opens each input, records when the content settles on screen, then sends 20 `x` key
presses at the initial caret (the document start) and times each until the first frame that shows
the change. Caret blinking is below the change threshold. Wrapping, selection, scrolling and
resizing are not timed.

## Inputs

```powershell
# Writes <kind>-<n>MB.txt for each kind; sizes default to 1 and 10. Refuses an existing directory.
cargo run --locked --manifest-path shared\Cargo.toml --bin fixtures -- fixtures\scaling 5 20
```

| Kind | Content |
|---|---|
| `prose` | Paragraphs of English text |
| `log` | Short log lines |
| `long-line` | One line with no breaks |
| `unicode` | Combining marks, emoji, Arabic, Greek and Japanese |

Sizes are 1, 5, 10 or 20 MB, exact to the byte (1 MB = 1,048,576 bytes). Files are UTF-8 without a
BOM, with LF line endings. A partial trailing code point is replaced with spaces to keep the size.
Definitions are in `shared/src/editor.rs`; `fixtures\` is ignored by git and excluded from source
snapshots. The runner records each input's size and SHA-256 and checks the hash before every
launch. Keep the generated names: the report charts each kind by the size in its name. Long lines
and the GPUI example can be slow at large sizes; start with 1 MB.
