#![windows_subsystem = "windows"]

use compare_workload::{HEIGHT, WIDTH, editor::load};
use windows_reactor::*;

struct EditorApp {
    editor: View,
}

impl Component for EditorApp {
    type Input = ();
    type Message = ();

    fn create(_: &(), _: &ComponentContext<Self>) -> Self {
        Self {
            // WinUI owns editing and undo; do not mirror the whole document on each keystroke.
            editor: TextBox::new()
                .text(load().unwrap())
                .accepts_return(true)
                .text_wrapping(TextWrapping::Wrap)
                .into(),
        }
    }

    fn view(&self, _: &(), cx: &mut ViewContext<Self>) -> View {
        cx.window_title("Editor | WinUI");
        cx.window_visuals(WindowVisuals::new().client_size(f64::from(WIDTH), f64::from(HEIGHT)));
        Border::new()
            .background(ThemeBrush::SolidBackground)
            .padding(16.0)
            .content(self.editor.clone())
            .into()
    }
}

fn main() {
    App::run_component::<EditorApp>(()).unwrap();
}
