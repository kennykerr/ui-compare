# Large table

Workload ID `table-<rows>`: a sortable, filterable, selectable table whose rows are built lazily.
The shared model owns the data and the sorted/filtered index vector.

| Property | Contract |
|---|---|
| Window | 1600 x 900 client DIPs, 16 DIP outer padding |
| Dataset | 1k, 10k (default) or 100k static synthetic rows, selected with `--rows` |
| Columns | Name, CPU, Memory, ID; slots 600, 200, 240 and 160 DIPs wide |
| Rows | 32 DIPs high; Segoe UI 14 DIPs; name left aligned, numbers right aligned |
| Header | Pinned above the rows; clicking a new column sorts ascending, clicking again reverses |
| Order | Ordinal name or numeric value; ties use ascending ID |
| Filter | One button cycles All, CPU >= 50%, memory under 256 MB |
| Selection | One row by ID, kept across sorting and while a filter hides it |
| Status | Shown/total count and selected ID, marked hidden when filtered out |
| Background | `#f3f3f3` light / `#202020` dark, following the system theme |

Rows have stable IDs, repeated names and integer CPU/memory values; repeated names expose a
selection kept by index instead of ID. `shared/src/table.rs` tests ordering, ties, filtering and
selection at all three sizes. Sorting and filtering build a new index vector; selecting does not.
Text is formatted only for rows that are built.

## Implementations

| App | Library supplies | Application supplies |
|---|---|---|
| windows-ui | Table columns and header, virtualized list, selection, keyboard navigation, scrollbars, UIA grid/table patterns | Ordering/filtering, selected ID, callbacks |
| Reactor | `ScrollViewer` and an `ItemsRepeater` with a `VirtualSource` | Header buttons, column geometry, row buttons, selected appearance |
| GPUI | `uniform_list`, wheel handling, scroll state | Header/filter buttons, column geometry, row click handlers, selected appearance, colors |

Reactor's source revision changes only when the index vector changes, and row callbacks capture IDs.
These are not equivalent data grids: GPUI has no drawn scrollbar, keyboard row navigation or
high-contrast palette, and Reactor's rows are buttons rather than a selection-pattern list. Control
colors, selection visuals and focus are not normalized. The report's accessibility table shows what
each exposes to UI Automation.

## Measured

The runner launches each size, records when the content settles on screen, then sends 10 wheel
notches down over the center of the rows and times each until the first frame that shows motion.
Sorting, filtering, selection, keyboard and scrollbar interaction are previewed by hand, not timed.
Scroll position after sorting or filtering follows each implementation.
