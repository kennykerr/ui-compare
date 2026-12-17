#![windows_subsystem = "windows"]

mod paint;

use compare_workload::{FONT, HEIGHT, Run, WIDTH, graphs::*};
use std::rc::Rc;
use windows_text::{TextFormat, WordWrapping};
use windows_ui::{canvas::canvas, *};

struct GraphApp {
    data: Rc<Histories>,
    format: Rc<TextFormat>,
    run: Run,
    timer: Option<Task>,
}

impl GraphApp {
    fn schedule(&mut self, cx: &Context<Self>) {
        self.timer = Some(cx.spawn(cx.timer(INTERVAL)));
    }
}

impl Component for GraphApp {
    type Message = ();

    fn start(&mut self, cx: &mut Context<Self>) {
        self.schedule(cx);
    }

    fn update(&mut self, (): (), cx: &mut Context<Self>) {
        self.timer = None;
        self.run.begin_update();
        Rc::make_mut(&mut self.data).update();
        if !self.run.end_update(|| self.data.checksum()).unwrap() {
            self.schedule(cx);
        }
    }

    fn view(&self, _: &mut ViewContext<Self>) -> Element {
        let data = self.data.clone();
        let format = self.format.clone();
        canvas(move |ctx| paint::draw(ctx, ctx.device(), ctx.width(), ctx.height(), &data, &format))
            .width(Length::Fill(1.0))
            .height(Length::Fill(1.0))
            .into()
    }
}

fn main() -> Result<()> {
    Application::new("Graphs | windows-ui")
        .size(WIDTH, HEIGHT)
        .run(GraphApp {
            data: Rc::new(Histories::default()),
            format: Rc::new(
                TextFormat::new(FONT, FONT_SIZE).with_word_wrapping(WordWrapping::NoWrap),
            ),
            run: Run::from_env("graphs-v1", UPDATES).unwrap(),
            timer: None,
        })
}
