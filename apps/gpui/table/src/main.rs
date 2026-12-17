#![windows_subsystem = "windows"]

use compare_workload::{FONT, HEIGHT, WIDTH, table::*};
use gpui::{prelude::*, *};

struct TableApp {
    model: Model,
    scroll: UniformListScrollHandle,
}

impl Render for TableApp {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let dark = matches!(
            window.appearance(),
            WindowAppearance::Dark | WindowAppearance::VibrantDark
        );
        let background = if dark { 0x202020 } else { 0xf3f3f3 };
        let foreground = if dark { 0xffffff } else { 0x1a1a1a };
        let hover = if dark { 0x383838 } else { 0xf0f0f0 };
        let selection = if dark { 0x28475e } else { 0xbedcf5 };
        let filter = div()
            .id("filter")
            .px(px(12.0))
            .h(px(32.0))
            .flex()
            .items_center()
            .border_1()
            .border_color(rgb(0x808080))
            .rounded(px(4.0))
            .cursor_pointer()
            .hover(move |style| style.bg(rgb(hover)))
            .child(format!("Filter: {}", self.model.filter.label()))
            .on_click(cx.listener(|app, _, _, cx| {
                app.model.filter_next();
                cx.notify();
            }));
        let header = div()
            .flex()
            .flex_none()
            .h(px(33.0))
            .border_b_1()
            .border_color(rgb(0x808080))
            .pl(px(PADDING))
            .children(Column::ALL.into_iter().enumerate().map(|(index, column)| {
                let cell = div()
                    .id(("header", index))
                    .w(px(COLUMN_WIDTHS[index]))
                    .flex_none()
                    .pr(px(PADDING))
                    .h_full()
                    .text_size(px(12.0))
                    .line_height(px(32.0))
                    .cursor_pointer()
                    .hover(move |style| style.bg(rgb(hover)))
                    .child(self.model.header(column))
                    .on_click(cx.listener(move |app, _, _, cx| {
                        app.model.sort(column);
                        cx.notify();
                    }));
                if index == 0 { cell } else { cell.text_right() }
            }));
        let rows = uniform_list(
            "rows",
            self.model.visible.len(),
            cx.processor(move |app, range: std::ops::Range<usize>, _, cx| {
                range
                    .map(|index| {
                        let item = &app.model.rows[app.model.visible[index]];
                        let id = item.id;
                        let selected = app.model.selected == Some(id);
                        div()
                            .id(("row", id))
                            .flex()
                            .items_center()
                            .pl(px(PADDING))
                            .h(px(ROW_HEIGHT))
                            .w_full()
                            .bg(rgb(if selected { selection } else { background }))
                            .hover(move |style| {
                                style.bg(rgb(if selected { selection } else { hover }))
                            })
                            .children(item.cells().into_iter().enumerate().map(|(column, text)| {
                                let cell = div()
                                    .w(px(COLUMN_WIDTHS[column]))
                                    .flex_none()
                                    .pr(px(PADDING))
                                    .whitespace_nowrap()
                                    .child(text);
                                if column == 0 { cell } else { cell.text_right() }
                            }))
                            .on_click(cx.listener(move |app, _, _, cx| {
                                app.model.select(id);
                                cx.notify();
                            }))
                    })
                    .collect()
            }),
        )
        .size_full()
        .track_scroll(&self.scroll);
        div()
            .size_full()
            .p(px(16.0))
            .flex()
            .flex_col()
            .gap(px(8.0))
            .overflow_hidden()
            .bg(rgb(background))
            .text_color(rgb(foreground))
            .font_family(FONT)
            .text_size(px(FONT_SIZE))
            .child(
                div()
                    .flex()
                    .flex_none()
                    .items_center()
                    .gap(px(16.0))
                    .child(filter)
                    .child(self.model.status()),
            )
            .child(
                div()
                    .flex_1()
                    .min_h(px(0.0))
                    .flex()
                    .flex_col()
                    .overflow_hidden()
                    .child(header)
                    .child(div().flex_1().min_h(px(0.0)).overflow_hidden().child(rows)),
            )
    }
}

fn main() {
    let model = Model::new(row_count().unwrap());
    gpui_platform::application()
        .with_quit_mode(QuitMode::LastWindowClosed)
        .run(move |cx: &mut App| {
            let bounds = Bounds::centered(None, size(px(WIDTH), px(HEIGHT)), cx);
            cx.open_window(
                WindowOptions {
                    window_bounds: Some(WindowBounds::Windowed(bounds)),
                    titlebar: Some(TitlebarOptions {
                        title: Some("Table | GPUI".into()),
                        ..Default::default()
                    }),
                    ..Default::default()
                },
                |_, cx| {
                    cx.new(move |_| TableApp {
                        model,
                        scroll: UniformListScrollHandle::new(),
                    })
                },
            )
            .detach_and_log_err(cx);
            cx.activate(true);
        });
}
