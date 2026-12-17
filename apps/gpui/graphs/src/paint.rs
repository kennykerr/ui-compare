use compare_workload::{FONT, graphs::*};
use gpui::*;

pub fn draw(bounds: Bounds<Pixels>, data: &Histories, window: &mut Window, cx: &mut App) {
    window.paint_quad(fill(bounds, rgb(0xffffff)));
    let cell_width = f32::from(bounds.size.width) / COLUMNS as f32;
    let cell_height = f32::from(bounds.size.height) / ROWS as f32;
    if cell_width <= MARGIN * 2.0 || cell_height <= HEADER + MARGIN * 2.0 {
        return;
    }
    let at = |x, y| bounds.origin + point(px(x), px(y));
    let mut grid = PathBuilder::stroke(px(1.0));
    let mut area = PathBuilder::fill();
    let mut line = PathBuilder::stroke(px(1.5));
    for (index, series) in data.series.iter().enumerate() {
        let left = (index % COLUMNS) as f32 * cell_width + MARGIN;
        let label_top = (index / COLUMNS) as f32 * cell_height + MARGIN;
        let top = label_top + HEADER;
        let right = left + cell_width - MARGIN * 2.0;
        let bottom = label_top + cell_height - MARGIN * 2.0;
        let text: SharedString = series.label(index).into();
        let label = window.text_system().shape_line(
            text.clone(),
            px(FONT_SIZE),
            &[TextRun {
                len: text.len(),
                font: font(FONT),
                color: rgb(TEXT_COLOR).into(),
                ..Default::default()
            }],
            None,
        );
        label
            .paint(
                at(left, label_top),
                label.ascent + label.descent,
                TextAlign::Left,
                None,
                window,
                cx,
            )
            .unwrap();
        for column in 0..=4 {
            let x = left + (right - left) * column as f32 / 4.0;
            grid.move_to(at(x, top));
            grid.line_to(at(x, bottom));
        }
        for row in 0..=4 {
            let y = top + (bottom - top) * row as f32 / 4.0;
            grid.move_to(at(left, y));
            grid.line_to(at(right, y));
        }
        for (start, run) in series.runs() {
            let sample = |offset: usize| {
                at(
                    left + (right - left) * (start + offset) as f32 / (SAMPLES - 1) as f32,
                    bottom - (bottom - top) * f32::from(run[offset].unwrap()) / 10000.0,
                )
            };
            let first = sample(0);
            if run.len() == 1 {
                line.move_to(first - point(px(0.75), px(0.0)));
                line.line_to(first + point(px(0.75), px(0.0)));
                continue;
            }
            area.move_to(point(first.x, at(0.0, bottom).y));
            area.line_to(first);
            line.move_to(first);
            for offset in 1..run.len() {
                let point = sample(offset);
                area.line_to(point);
                line.line_to(point);
            }
            area.line_to(point(sample(run.len() - 1).x, at(0.0, bottom).y));
            area.close();
        }
    }
    window.paint_path(area.build().unwrap(), rgb(FILL_COLOR));
    window.paint_path(grid.build().unwrap(), rgb(GRID_COLOR));
    window.paint_path(line.build().unwrap(), rgb(LINE_COLOR));
}
