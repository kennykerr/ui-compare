#![windows_subsystem = "windows"]

use compare_workload::*;
use windows_ui::*;

struct GridApp {
    data: Prices,
    labels: Vec<String>,
    run: Run,
    timer: Option<Task>,
}

impl GridApp {
    fn schedule(&mut self, cx: &Context<Self>) {
        self.timer = Some(cx.spawn(cx.timer(INTERVAL)));
    }
}

impl Component for GridApp {
    type Message = ();

    fn start(&mut self, cx: &mut Context<Self>) {
        self.schedule(cx);
    }

    fn update(&mut self, (): (), cx: &mut Context<Self>) {
        self.timer = None;
        self.run.begin_update();
        for index in self.data.update() {
            self.labels[index] = self.data.items[index].label(index);
        }
        if !self.run.end_update(|| self.data.checksum()).unwrap() {
            self.schedule(cx);
        }
    }

    fn view(&self, _: &mut ViewContext<Self>) -> Element {
        let mut cells = grid()
            .columns([Length::Fixed(CELL_WIDTH); COLUMNS])
            .rows([Length::Fixed(CELL_HEIGHT); ROWS]);
        for (index, price) in self.data.items.iter().enumerate() {
            let rgb = price.rgb();
            cells = cells.cell(
                index / COLUMNS,
                index % COLUMNS,
                row().padding_xy(2.0, 1.0).child(
                    label(self.labels[index].clone())
                        .font(FONT)
                        .size(FONT_SIZE)
                        .color(Color::rgb((rgb >> 16) as u8, (rgb >> 8) as u8, rgb as u8)),
                ),
            );
        }
        column()
            .style(Style::new().fill(Color::rgb(255, 255, 255)))
            .child(cells)
            .into()
    }
}

fn main() -> Result<()> {
    let (data, run) = grid_from_env().unwrap();
    let labels = data
        .items
        .iter()
        .enumerate()
        .map(|(index, price)| price.label(index))
        .collect();
    Application::new("Grid | windows-ui")
        .size(WIDTH, HEIGHT)
        .run(GridApp {
            data,
            labels,
            run,
            timer: None,
        })
}
