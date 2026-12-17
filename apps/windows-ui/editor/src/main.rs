#![windows_subsystem = "windows"]

use compare_workload::{HEIGHT, WIDTH, editor::load};
use windows_ui::*;

struct EditorApp {
    text: Rope,
    session: TextSession,
}

impl Component for EditorApp {
    type Message = Rope;

    fn start(&mut self, cx: &mut Context<Self>) {
        cx.focus("editor");
    }

    fn update(&mut self, text: Rope, _: &mut Context<Self>) {
        self.text = text;
    }

    fn view(&self, cx: &mut ViewContext<Self>) -> Element {
        column()
            .padding(16.0)
            .child(
                scroll_view(
                    text_area(self.text.clone())
                        .id("editor")
                        .session(&self.session)
                        .on_change(cx.callback(|text: Rope| text)),
                )
                .width(Length::Fill(1.0))
                .height(Length::Fill(1.0)),
            )
            .into()
    }
}

fn main() -> Result<()> {
    let text = load().unwrap().into();
    Application::new("Editor | windows-ui")
        .size(WIDTH, HEIGHT)
        .run(EditorApp {
            text,
            session: TextSession::new(),
        })
}
