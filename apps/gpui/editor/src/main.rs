#![windows_subsystem = "windows"]

mod upstream;

use compare_workload::{FONT, HEIGHT, WIDTH, editor::load};
use gpui::{prelude::*, *};
use upstream::editor::{Editor, standard_actions};

actions!(
    text_input,
    [Backspace, Delete, Left, Right, Home, End, Enter]
);

struct EditorApp {
    editor: Entity<Editor>,
    _appearance: Subscription,
}

impl Render for EditorApp {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let dark = matches!(
            window.appearance(),
            WindowAppearance::Dark | WindowAppearance::VibrantDark
        );
        let background = if dark { 0x202020 } else { 0xf3f3f3 };
        let field = if dark { 0x292929 } else { 0xffffff };
        let foreground = if dark { 0xffffff } else { 0x1a1a1a };
        let editor = self.editor.clone();
        let focus = editor.read(cx).focus_handle.clone();
        div().size_full().p(px(16.0)).bg(rgb(background)).child(
            div()
                .id("editor")
                .size_full()
                .p(px(8.0))
                .bg(rgb(field))
                .overflow_hidden()
                .key_context("TextInput")
                .track_focus(&focus)
                .cursor(CursorStyle::IBeam)
                .font_family(FONT)
                .text_size(px(14.0))
                .line_height(px(20.0))
                .text_color(rgb(foreground))
                .map(standard_actions(editor.clone()))
                .on_action({
                    let editor = editor.clone();
                    move |_: &Enter, _, cx| {
                        editor.update(cx, |editor, cx| editor.insert_newline(cx))
                    }
                })
                .child(editor.cached(StyleRefinement::default().size_full())),
        )
    }
}

fn main() {
    let text = load().unwrap();
    gpui_platform::application()
        .with_quit_mode(QuitMode::LastWindowClosed)
        .run(move |cx: &mut App| {
            cx.bind_keys([
                KeyBinding::new("backspace", Backspace, Some("TextInput")),
                KeyBinding::new("delete", Delete, Some("TextInput")),
                KeyBinding::new("left", Left, Some("TextInput")),
                KeyBinding::new("right", Right, Some("TextInput")),
                KeyBinding::new("home", Home, Some("TextInput")),
                KeyBinding::new("end", End, Some("TextInput")),
                KeyBinding::new("enter", Enter, Some("TextInput")),
            ]);
            let bounds = Bounds::centered(None, size(px(WIDTH), px(HEIGHT)), cx);
            cx.open_window(
                WindowOptions {
                    window_bounds: Some(WindowBounds::Windowed(bounds)),
                    titlebar: Some(TitlebarOptions {
                        title: Some("Editor | GPUI".into()),
                        ..Default::default()
                    }),
                    ..Default::default()
                },
                move |window, cx| {
                    let editor = cx.new(|cx| Editor::new(text, window, cx));
                    let focus = editor.read(cx).focus_handle.clone();
                    window.focus(&focus, cx);
                    cx.new(|cx: &mut Context<EditorApp>| {
                        let appearance = cx.observe_window_appearance(window, |app, _, cx| {
                            app.editor.update(cx, |_, cx| cx.notify());
                            cx.notify();
                        });
                        EditorApp {
                            editor,
                            _appearance: appearance,
                        }
                    })
                },
            )
            .detach_and_log_err(cx);
            cx.activate(true);
        });
}
