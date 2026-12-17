#![windows_subsystem = "windows"]

use compare_workload::*;
use gpui::{
    App, AppContext, Bounds, Context, FontWeight, IntoElement, ParentElement, QuitMode, Render,
    SharedString, Styled, TaskExt, TitlebarOptions, Window, WindowBounds, WindowOptions, div, px,
    rgb, size,
};

struct GridApp {
    data: Prices,
    labels: Vec<SharedString>,
    run: Run,
}

impl GridApp {
    fn new(cx: &mut Context<Self>) -> Self {
        let (data, run) = grid_from_env().unwrap();
        let labels = data
            .items
            .iter()
            .enumerate()
            .map(|(index, price)| price.label(index).into())
            .collect();
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(INTERVAL).await;
                let Ok(done) = this.update(cx, |app, cx| {
                    app.run.begin_update();
                    for index in app.data.update() {
                        app.labels[index] = app.data.items[index].label(index).into();
                    }
                    cx.notify();
                    app.run.end_update(|| app.data.checksum()).unwrap()
                }) else {
                    // Closing the window drops the entity.
                    break;
                };
                if done {
                    break;
                }
            }
        })
        .detach();
        Self { data, labels, run }
    }
}

impl Render for GridApp {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        div()
            .size_full()
            .overflow_hidden()
            .bg(rgb(0xffffff))
            .font_family(FONT)
            .font_weight(FontWeight::NORMAL)
            .flex()
            .flex_col()
            .children((0..ROWS).map(|row| {
                div()
                    .flex()
                    .flex_none()
                    .children((0..COLUMNS).map(|column| {
                        let index = row * COLUMNS + column;
                        div()
                            .flex_none()
                            .w(px(CELL_WIDTH))
                            .h(px(CELL_HEIGHT))
                            .px(px(2.0))
                            .py(px(1.0))
                            .text_size(px(FONT_SIZE))
                            .text_color(rgb(self.data.items[index].rgb()))
                            .child(self.labels[index].clone())
                    }))
            }))
    }
}

fn main() {
    gpui_platform::application()
        .with_quit_mode(QuitMode::LastWindowClosed)
        .run(|cx: &mut App| {
            let bounds = Bounds::centered(None, size(px(WIDTH), px(HEIGHT)), cx);
            cx.open_window(
                WindowOptions {
                    window_bounds: Some(WindowBounds::Windowed(bounds)),
                    titlebar: Some(TitlebarOptions {
                        title: Some("Grid | GPUI".into()),
                        ..Default::default()
                    }),
                    ..Default::default()
                },
                |_, cx| cx.new(GridApp::new),
            )
            .detach_and_log_err(cx);
            cx.activate(true);
        });
}
