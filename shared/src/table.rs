use std::{cmp::Ordering, io, rc::Rc};

pub const ROW_HEIGHT: f32 = 32.0;
pub const FONT_SIZE: f32 = 14.0;
pub const COLUMN_WIDTHS: [f32; 4] = [600.0, 200.0, 240.0, 160.0];
pub const PADDING: f32 = 12.0;

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Column {
    Name,
    Cpu,
    Memory,
    Id,
}

impl Column {
    pub const ALL: [Self; 4] = [Self::Name, Self::Cpu, Self::Memory, Self::Id];

    pub fn label(self) -> &'static str {
        match self {
            Self::Name => "Name",
            Self::Cpu => "CPU",
            Self::Memory => "Memory",
            Self::Id => "ID",
        }
    }

    fn compare(self, a: &Row, b: &Row) -> Ordering {
        match self {
            Self::Name => a.name.cmp(&b.name),
            Self::Cpu => a.cpu.cmp(&b.cpu),
            Self::Memory => a.memory.cmp(&b.memory),
            Self::Id => a.id.cmp(&b.id),
        }
    }
}

#[derive(Clone, Copy)]
pub enum Filter {
    All,
    Busy,
    Small,
}

impl Filter {
    pub fn label(self) -> &'static str {
        match self {
            Self::All => "All rows",
            Self::Busy => "CPU >= 50%",
            Self::Small => "Memory < 256 MB",
        }
    }

    fn contains(self, row: &Row) -> bool {
        match self {
            Self::All => true,
            Self::Busy => row.cpu >= 5000,
            Self::Small => row.memory < 256,
        }
    }
}

pub struct Row {
    pub id: usize,
    pub name: String,
    pub cpu: u32,
    pub memory: u32,
}

impl Row {
    pub fn cells(&self) -> [String; 4] {
        [
            self.name.clone(),
            format!("{}.{:02}%", self.cpu / 100, self.cpu % 100),
            format!("{} MB", self.memory),
            self.id.to_string(),
        ]
    }
}

pub struct Model {
    pub rows: Rc<Vec<Row>>,
    pub visible: Rc<Vec<usize>>,
    pub selected: Option<usize>,
    pub column: Column,
    pub descending: bool,
    pub filter: Filter,
    pub revision: u64,
}

impl Model {
    pub fn new(count: usize) -> Self {
        let rows = (0..count)
            .map(|index| Row {
                id: index + 1,
                name: format!("Worker {:04}", index % 4096),
                cpu: ((index as u32 + 1) * 73) % 10001,
                memory: 32 + ((index as u32 + 1) * 97) % 8192,
            })
            .collect();
        let mut model = Self {
            rows: Rc::new(rows),
            visible: Rc::default(),
            selected: None,
            column: Column::Name,
            descending: false,
            filter: Filter::All,
            revision: 0,
        };
        model.refresh();
        model
    }

    pub fn sort(&mut self, column: Column) {
        self.descending = self.column == column && !self.descending;
        self.column = column;
        self.refresh();
    }

    pub fn filter_next(&mut self) {
        self.filter = match self.filter {
            Filter::All => Filter::Busy,
            Filter::Busy => Filter::Small,
            Filter::Small => Filter::All,
        };
        self.refresh();
    }

    pub fn select(&mut self, id: usize) {
        assert!((1..=self.rows.len()).contains(&id));
        self.selected = Some(id);
    }

    pub fn selected_index(&self) -> Option<usize> {
        let selected = self.selected?;
        self.visible
            .iter()
            .position(|&index| self.rows[index].id == selected)
    }

    pub fn status(&self) -> String {
        let selection = self.selected.map_or_else(
            || "none".into(),
            |id| {
                format!(
                    "{id}{}",
                    if self.selected_index().is_none() {
                        " (hidden)"
                    } else {
                        ""
                    }
                )
            },
        );
        format!(
            "{} / {} rows | Selected: {selection}",
            self.visible.len(),
            self.rows.len()
        )
    }

    pub fn header(&self, column: Column) -> String {
        if self.column == column {
            format!(
                "{} {}",
                column.label(),
                if self.descending { "v" } else { "^" }
            )
        } else {
            column.label().into()
        }
    }

    fn refresh(&mut self) {
        let mut visible: Vec<_> = (0..self.rows.len())
            .filter(|&index| self.filter.contains(&self.rows[index]))
            .collect();
        visible.sort_unstable_by(|&a, &b| {
            let (a, b) = (&self.rows[a], &self.rows[b]);
            let order = self.column.compare(a, b);
            (if self.descending {
                order.reverse()
            } else {
                order
            })
            .then_with(|| a.id.cmp(&b.id))
        });
        self.visible = Rc::new(visible);
        self.revision += 1;
    }
}

pub fn row_count() -> io::Result<usize> {
    parse_count(std::env::args().skip(1))
}

fn parse_count(mut args: impl Iterator<Item = String>) -> io::Result<usize> {
    let Some(option) = args.next() else {
        return Ok(10_000);
    };
    if option == "--rows"
        && let Some(count) = args.next().and_then(|value| value.parse::<usize>().ok())
        && [1000, 10_000, 100_000].contains(&count)
        && args.next().is_none()
    {
        return Ok(count);
    }
    Err(io::Error::new(
        io::ErrorKind::InvalidInput,
        "usage: [--rows 1000|10000|100000]",
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sorting_uses_numeric_values_and_stable_id_ties() {
        let mut model = Model::new(10_000);
        assert_eq!(&model.visible[..3], &[0, 4096, 8192]);
        model.sort(Column::Name);
        let tied: Vec<_> = model
            .visible
            .iter()
            .copied()
            .filter(|&index| model.rows[index].name == "Worker 0000")
            .collect();
        assert_eq!(tied, [0, 4096, 8192]);
        for column in Column::ALL {
            model.sort(column);
            for _ in 0..2 {
                assert!(model.visible.windows(2).all(|pair| {
                    let a = &model.rows[pair[0]];
                    let b = &model.rows[pair[1]];
                    let order = column.compare(a, b);
                    if order == Ordering::Equal {
                        a.id < b.id
                    } else if model.descending {
                        order == Ordering::Greater
                    } else {
                        order == Ordering::Less
                    }
                }));
                model.sort(column);
            }
        }
    }

    #[test]
    fn filtering_and_sorting_preserve_selected_identity() {
        for count in [1000, 10_000, 100_000] {
            let mut model = Model::new(count);
            let order = model.visible.clone();
            let revision = model.revision;
            model.select(1);
            assert!(Rc::ptr_eq(&order, &model.visible));
            assert_eq!(revision, model.revision);
            model.filter_next();
            assert!(
                model
                    .visible
                    .iter()
                    .all(|&index| model.rows[index].cpu >= 5000)
            );
            assert_eq!(model.selected, Some(1));
            assert_eq!(model.selected_index(), None);
            model.sort(Column::Cpu);
            model.filter_next();
            assert!(
                model
                    .visible
                    .iter()
                    .all(|&index| model.rows[index].memory < 256)
            );
            assert_eq!(
                model.rows[model.visible[model.selected_index().unwrap()]].id,
                1
            );
            model.filter_next();
            assert_eq!(model.visible.len(), count);
            assert_eq!(model.selected, Some(1));
        }
    }

    #[test]
    fn row_count_rejects_unsupported_or_extra_arguments() {
        let parse = |args: &[&str]| parse_count(args.iter().map(|arg| arg.to_string()));
        assert_eq!(parse(&[]).unwrap(), 10_000);
        for count in ["1000", "10000", "100000"] {
            assert_eq!(
                parse(&["--rows", count]).unwrap(),
                count.parse::<usize>().unwrap()
            );
        }
        for args in [
            vec!["--rows"],
            vec!["--rows", "0"],
            vec!["--rows", "oops"],
            vec!["--rows", "1000", "extra"],
            vec!["--report", "file"],
        ] {
            assert!(parse(&args).is_err());
        }
    }
}
