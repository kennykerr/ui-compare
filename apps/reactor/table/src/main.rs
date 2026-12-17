#![windows_subsystem = "windows"]

use compare_workload::{FONT, HEIGHT, WIDTH, table::*};
use windows_reactor::*;

struct TableApp {
    model: Model,
}

#[derive(Clone)]
enum Message {
    Sort(Column),
    Filter,
    Select(usize),
}

fn columns() -> [GridLength; 4] {
    COLUMN_WIDTHS.map(|width| GridLength::Pixel(f64::from(width)))
}

fn cells(item: &Row) -> Grid {
    Grid::new()
        .columns(columns())
        .margin(Thickness::new(f64::from(PADDING), 0.0, 0.0, 0.0))
        .children(
            item.cells()
                .into_iter()
                .enumerate()
                .map(|(index, text)| {
                    TextBlock::new()
                        .grid_column(index as i32)
                        .font_family(FONT)
                        .font_size(f64::from(FONT_SIZE))
                        .vertical_alignment(VerticalAlignment::Center)
                        .text_alignment(if index == 0 {
                            TextAlignment::Left
                        } else {
                            TextAlignment::Right
                        })
                        .margin(Thickness::new(0.0, 0.0, f64::from(PADDING), 0.0))
                        .text(text)
                        .into()
                })
                .collect::<Vec<View>>(),
        )
}

impl Component for TableApp {
    type Input = ();
    type Message = Message;

    fn create(_: &(), _: &ComponentContext<Self>) -> Self {
        Self {
            model: Model::new(row_count().unwrap()),
        }
    }

    fn update(&mut self, message: Message, _: &ComponentContext<Self>) {
        match message {
            Message::Sort(column) => self.model.sort(column),
            Message::Filter => self.model.filter_next(),
            Message::Select(id) => self.model.select(id),
        }
    }

    fn view(&self, _: &(), cx: &mut ViewContext<Self>) -> View {
        cx.window_title("Table | WinUI");
        cx.window_visuals(WindowVisuals::new().client_size(f64::from(WIDTH), f64::from(HEIGHT)));
        let rows = self.model.rows.clone();
        let order = self.model.visible.clone();
        let keys = order.clone();
        let selected = self.model.selected;
        let on_select = cx.callback(Message::Select);
        let source = VirtualSource::new(
            self.model.revision,
            order.len(),
            move |index| keys[index] + 1,
            move |index| {
                let item = &rows[order[index]];
                let id = item.id;
                let on_select = on_select.clone();
                Button::new()
                    .style(if selected == Some(id) {
                        ButtonStyle::Accent
                    } else {
                        ButtonStyle::Subtle
                    })
                    .height(f64::from(ROW_HEIGHT))
                    .min_height(0.0)
                    .padding(0.0)
                    .horizontal_alignment(HorizontalAlignment::Stretch)
                    .horizontal_content_alignment(HorizontalAlignment::Stretch)
                    .content(cells(item))
                    .on_click(move || on_select.call(id))
            },
        );
        let header = Grid::new()
            .grid_row(1)
            .height(33.0)
            .columns(columns())
            .margin(Thickness::new(f64::from(PADDING), 0.0, 0.0, 0.0))
            .children(
                Column::ALL
                    .into_iter()
                    .enumerate()
                    .map(|(index, column)| {
                        Button::new()
                            .grid_column(index as i32)
                            .style(ButtonStyle::Subtle)
                            .height(32.0)
                            .min_height(0.0)
                            .padding(Thickness::new(0.0, 0.0, f64::from(PADDING), 0.0))
                            .horizontal_alignment(HorizontalAlignment::Stretch)
                            .horizontal_content_alignment(if index == 0 {
                                HorizontalAlignment::Left
                            } else {
                                HorizontalAlignment::Right
                            })
                            .content(
                                TextBlock::new()
                                    .font_family(FONT)
                                    .font_size(12.0)
                                    .text(self.model.header(column)),
                            )
                            .on_click(cx.message(Message::Sort(column)))
                            .into()
                    })
                    .collect::<Vec<View>>(),
            );
        let content = Grid::new()
            .rows([GridLength::Auto, GridLength::Auto, GridLength::STAR])
            .children((
                StackPanel::new()
                    .margin(Thickness::new(0.0, 0.0, 0.0, 8.0))
                    .orientation(Orientation::Horizontal)
                    .spacing(16.0)
                    .children((
                        Button::new()
                            .content(format!("Filter: {}", self.model.filter.label()))
                            .on_click(cx.message(Message::Filter)),
                        TextBlock::new()
                            .font_family(FONT)
                            .font_size(f64::from(FONT_SIZE))
                            .vertical_alignment(VerticalAlignment::Center)
                            .text(self.model.status()),
                    )),
                header,
                ScrollViewer::new()
                    .grid_row(2)
                    .content(ItemsRepeater::new().virtual_source(source)),
            ));
        Border::new()
            .background(ThemeBrush::SolidBackground)
            .padding(16.0)
            .content(content)
            .into()
    }
}

fn main() {
    App::run_component::<TableApp>(()).unwrap();
}
