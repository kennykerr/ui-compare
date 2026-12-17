use compare_workload::graphs::*;
use windows_canvas::*;
use windows_text::TextFormat;

pub fn draw(
    ctx: &DrawingSession<'_>,
    device: &GpuDevice,
    width: f32,
    height: f32,
    data: &Histories,
    format: &TextFormat,
) -> Result<()> {
    ctx.clear(ColorF::WHITE);
    let (cell_width, cell_height) = (width / COLUMNS as f32, height / ROWS as f32);
    if cell_width <= MARGIN * 2.0 || cell_height <= HEADER + MARGIN * 2.0 {
        return Ok(());
    }
    let grid_brush = ctx.create_solid_brush(color(GRID_COLOR))?;
    let fill_brush = ctx.create_solid_brush(color(FILL_COLOR))?;
    let line_brush = ctx.create_solid_brush(color(LINE_COLOR))?;
    let text_brush = ctx.create_solid_brush(color(TEXT_COLOR))?;
    let mut grid = PathBuilder::new(device)?;
    let mut fill = PathBuilder::new(device)?;
    let mut line = PathBuilder::new(device)?;
    for (index, series) in data.series.iter().enumerate() {
        let left = (index % COLUMNS) as f32 * cell_width + MARGIN;
        let label_top = (index / COLUMNS) as f32 * cell_height + MARGIN;
        let top = label_top + HEADER;
        let right = left + cell_width - MARGIN * 2.0;
        let bottom = label_top + cell_height - MARGIN * 2.0;
        ctx.draw_text(
            &series.label(index),
            format,
            &Rect::from_xywh(left, label_top, right - left, HEADER),
            &text_brush,
        );
        for column in 0..=4 {
            let x = left + (right - left) * column as f32 / 4.0;
            grid = grid
                .begin_hollow(Vector2::new(x, top))
                .line_to(Vector2::new(x, bottom))
                .end_open();
        }
        for row in 0..=4 {
            let y = top + (bottom - top) * row as f32 / 4.0;
            grid = grid
                .begin_hollow(Vector2::new(left, y))
                .line_to(Vector2::new(right, y))
                .end_open();
        }
        for (start, run) in series.runs() {
            let at = |offset: usize| {
                Vector2::new(
                    left + (right - left) * (start + offset) as f32 / (SAMPLES - 1) as f32,
                    bottom - (bottom - top) * f32::from(run[offset].unwrap()) / 10000.0,
                )
            };
            let first = at(0);
            if run.len() == 1 {
                line = line
                    .begin_hollow(Vector2::new(first.x - 0.75, first.y))
                    .line_to(Vector2::new(first.x + 0.75, first.y))
                    .end_open();
                continue;
            }
            let mut area = fill.begin(Vector2::new(first.x, bottom)).line_to(first);
            let mut stroke = line.begin_hollow(first);
            for offset in 1..run.len() {
                let point = at(offset);
                area = area.line_to(point);
                stroke = stroke.line_to(point);
            }
            fill = area
                .line_to(Vector2::new(at(run.len() - 1).x, bottom))
                .close();
            line = stroke.end_open();
        }
    }
    ctx.fill_path(&fill.build()?, &fill_brush);
    ctx.draw_path(&grid.build()?, &grid_brush, 1.0);
    ctx.draw_path(&line.build()?, &line_brush, 1.5);
    Ok(())
}

fn color(rgb: u32) -> ColorF {
    ColorF::new(
        ((rgb >> 16) & 255) as f32 / 255.0,
        ((rgb >> 8) & 255) as f32 / 255.0,
        (rgb & 255) as f32 / 255.0,
        1.0,
    )
}
