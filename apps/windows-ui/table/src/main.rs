#![windows_subsystem = "windows"]

use compare_workload::{FONT, HEIGHT, WIDTH, table::*};
use windows_ui::*;

struct TableApp {
    model: Model,
    columns: TableColumns,
}

#[derive(Clone)]
enum Message {
    Sort(usize),
    Filter,
    Select(usize),
}

impl Component for TableApp {
    type Message = Message;

    fn update(&mut self, message: Message, _: &mut Context<Self>) {
        match message {
            Message::Sort(index) => self.model.sort(Column::ALL[index]),
            Message::Filter => self.model.filter_next(),
            Message::Select(index) => {
                self.model
                    .select(self.model.rows[self.model.visible[index]].id);
            }
        }
    }

    fn view(&self, cx: &mut ViewContext<Self>) -> Element {
        let rows = cx
            .list(
                self.model.visible.len(),
                ROW_HEIGHT,
                |app: &Self, index, _| {
                    let item = &app.model.rows[app.model.visible[index]];
                    app.columns
                        .row(
                            item.cells()
                                .map(|text| label(text).font(FONT).size(FONT_SIZE)),
                        )
                        .key(item.id)
                        .into()
                },
            )
            .selected(self.model.selected_index())
            .on_select(cx.callback(Message::Select));
        column()
            .padding(16.0)
            .spacing(8.0)
            .child(
                row()
                    .spacing(16.0)
                    .align(Align::Center)
                    .child(
                        button(format!("Filter: {}", self.model.filter.label()))
                            .on_click(cx.message(Message::Filter)),
                    )
                    .child(label(self.model.status()).font(FONT).size(FONT_SIZE)),
            )
            .child(
                table(&self.columns, rows)
                    .width(Length::Fill(1.0))
                    .height(Length::Fill(1.0))
                    .sorted(
                        self.model.column as usize,
                        if self.model.descending {
                            SortOrder::Descending
                        } else {
                            SortOrder::Ascending
                        },
                    )
                    .on_sort(cx.callback(Message::Sort)),
            )
            .into()
    }
}

fn main() -> Result<()> {
    let columns = TableColumns::new(Column::ALL.into_iter().enumerate().map(|(index, column)| {
        // TableColumn adds its own 12 DIP trailing gap to a fixed content width.
        table_column(
            column.label(),
            Length::Fixed(COLUMN_WIDTHS[index] - PADDING),
        )
        .align(if index == 0 { Align::Start } else { Align::End })
    }));
    Application::new("Table | windows-ui")
        .size(WIDTH, HEIGHT)
        .run(TableApp {
            model: Model::new(row_count().unwrap()),
            columns,
        })
}
