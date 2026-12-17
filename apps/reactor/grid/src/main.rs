#![windows_subsystem = "windows"]

use compare_workload::*;
use windows_reactor::*;

struct GridApp {
    data: Prices,
    cells: Vec<View>,
    run: Run,
    timer: Option<ComponentTimer>,
}

fn cell(index: usize, price: Price) -> View {
    let rgb = price.rgb();
    TextBlock::new()
        .text(price.label(index))
        .font_family(FONT)
        .font_size(f64::from(FONT_SIZE))
        .font_weight(FontWeight::NORMAL)
        .foreground(Color::rgb((rgb >> 16) as u8, (rgb >> 8) as u8, rgb as u8))
        .padding(Thickness::new(2.0, 1.0, 2.0, 1.0))
        .grid_row((index / COLUMNS) as i32)
        .grid_column((index % COLUMNS) as i32)
        .into()
}

impl Component for GridApp {
    type Input = ();
    type Message = ();

    fn create(_: &(), cx: &ComponentContext<Self>) -> Self {
        let (data, run) = grid_from_env().unwrap();
        let cells = data
            .items
            .iter()
            .enumerate()
            .map(|(index, price)| cell(index, *price))
            .collect();
        Self {
            data,
            cells,
            run,
            timer: Some(cx.set_timeout(INTERVAL, ())),
        }
    }

    fn update(&mut self, (): (), cx: &ComponentContext<Self>) {
        self.timer = None;
        self.run.begin_update();
        for index in self.data.update() {
            self.cells[index] = cell(index, self.data.items[index]);
        }
        if !self.run.end_update(|| self.data.checksum()).unwrap() {
            self.timer = Some(cx.set_timeout(INTERVAL, ()));
        }
    }

    fn view(&self, _: &(), cx: &mut ViewContext<Self>) -> View {
        cx.window_title("Grid | WinUI");
        cx.window_visuals(WindowVisuals::new().client_size(f64::from(WIDTH), f64::from(HEIGHT)));
        Grid::new()
            .background(Color::rgb(255, 255, 255))
            .columns([GridLength::Pixel(f64::from(CELL_WIDTH)); COLUMNS])
            .rows([GridLength::Pixel(f64::from(CELL_HEIGHT)); ROWS])
            .children(self.cells.clone())
            .into()
    }
}

fn main() {
    App::run_component::<GridApp>(()).unwrap();
}
