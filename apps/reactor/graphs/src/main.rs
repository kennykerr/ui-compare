#![windows_subsystem = "windows"]

mod paint;

use compare_workload::{FONT, HEIGHT, Run, WIDTH, graphs::*};
use std::rc::Rc;
use windows_reactor::*;
use windows_text::{TextFormat, WordWrapping};

struct GraphApp {
    data: Rc<Histories>,
    format: Rc<TextFormat>,
    run: Run,
    timer: Option<ComponentTimer>,
}

impl Component for GraphApp {
    type Input = ();
    type Message = ();

    fn create(_: &(), cx: &ComponentContext<Self>) -> Self {
        Self {
            data: Rc::new(Histories::default()),
            format: Rc::new(
                TextFormat::new(FONT, FONT_SIZE).with_word_wrapping(WordWrapping::NoWrap),
            ),
            run: Run::from_env("graphs-v1", UPDATES).unwrap(),
            timer: Some(cx.set_timeout(INTERVAL, ())),
        }
    }

    fn update(&mut self, (): (), cx: &ComponentContext<Self>) {
        self.timer = None;
        self.run.begin_update();
        Rc::make_mut(&mut self.data).update();
        if !self.run.end_update(|| self.data.checksum()).unwrap() {
            self.timer = Some(cx.set_timeout(INTERVAL, ()));
        }
    }

    fn view(&self, _: &(), cx: &mut ViewContext<Self>) -> View {
        cx.window_title("Graphs | WinUI");
        cx.window_visuals(WindowVisuals::new().client_size(f64::from(WIDTH), f64::from(HEIGHT)));
        let data = self.data.clone();
        let format = self.format.clone();
        windows_canvas::canvas(move |ctx| {
            paint::draw(ctx, ctx.device(), ctx.width, ctx.height, &data, &format)
        })
    }
}

fn main() {
    App::run_component::<GraphApp>(()).unwrap();
}
