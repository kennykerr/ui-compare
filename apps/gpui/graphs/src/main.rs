#![windows_subsystem = "windows"]

mod paint;

use compare_workload::{HEIGHT, Run, WIDTH, graphs::*};
use gpui::{
    App, AppContext, Bounds, Context, IntoElement, QuitMode, Render, Styled, TaskExt,
    TitlebarOptions, Window, WindowBounds, WindowOptions, canvas, px, size,
};
use std::rc::Rc;

struct GraphApp {
    data: Rc<Histories>,
    run: Run,
}

impl GraphApp {
    fn new(cx: &mut Context<Self>) -> Self {
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(INTERVAL).await;
                let Ok(done) = this.update(cx, |app, cx| {
                    app.run.begin_update();
                    Rc::make_mut(&mut app.data).update();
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
        Self {
            data: Rc::new(Histories::default()),
            run: Run::from_env("graphs-v1", UPDATES).unwrap(),
        }
    }
}

impl Render for GraphApp {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        let data = self.data.clone();
        canvas(
            |_, _, _| (),
            move |bounds, (), window, cx| paint::draw(bounds, &data, window, cx),
        )
        .size_full()
        .overflow_hidden()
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
                        title: Some("Graphs | GPUI".into()),
                        ..Default::default()
                    }),
                    ..Default::default()
                },
                |_, cx| cx.new(GraphApp::new),
            )
            .detach_and_log_err(cx);
            cx.activate(true);
        });
}
