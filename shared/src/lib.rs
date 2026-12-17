use std::io::{self, Write};
use std::path::PathBuf;
use std::time::{Duration, Instant};

pub mod editor;
pub mod graphs;
pub mod table;

pub const COLUMNS: usize = 25;
pub const ROWS: usize = 50;
pub const CELL_WIDTH: f32 = 64.0;
pub const CELL_HEIGHT: f32 = 18.0;
pub const FONT_SIZE: f32 = 8.0;
pub const FONT: &str = "Segoe UI";
pub const WIDTH: f32 = 1600.0;
pub const HEIGHT: f32 = 900.0;
pub const INTERVAL: Duration = Duration::from_millis(33);
pub const UPDATES: usize = 300;
pub const ATTEMPTS: usize = COLUMNS * ROWS / 10;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Price {
    pub cents: u32,
    pub rising: bool,
}

impl Price {
    pub fn label(self, index: usize) -> String {
        let row = index / COLUMNS;
        let column = index % COLUMNS;
        format!(
            "{}{}{} {}.{:02}",
            char::from(b'A' + (row % 26) as u8),
            char::from(b'A' + (column / 3 % 26) as u8),
            char::from(b'A' + (column % 26) as u8),
            self.cents / 100,
            self.cents % 100,
        )
    }

    pub fn rgb(self) -> u32 {
        if self.rising { 0x008000 } else { 0xff0000 }
    }
}

pub struct Prices {
    pub items: Vec<Price>,
    random: u64,
}

impl Default for Prices {
    fn default() -> Self {
        let mut data = Self {
            items: Vec::with_capacity(COLUMNS * ROWS),
            random: 0x2545_f491_4f6c_dd1d,
        };
        for _ in 0..COLUMNS * ROWS {
            let cents = 1000 + (data.next() % 99_001) as u32;
            data.items.push(Price {
                cents,
                rising: true,
            });
        }
        data
    }
}

impl Prices {
    /// Mutates 10% of the cell count with replacement, returning sorted unique indices.
    pub fn update(&mut self) -> Vec<usize> {
        let attempts = self.items.len() / 10;
        let mut changed = Vec::with_capacity(attempts);
        for _ in 0..attempts {
            let index = (self.next() % self.items.len() as u64) as usize;
            let delta = (self.next() % 401) as i32 - 200;
            let item = &mut self.items[index];
            item.cents = (i64::from(item.cents) + i64::from(delta)).max(1) as u32;
            item.rising = delta >= 0;
            changed.push(index);
        }
        changed.sort_unstable();
        changed.dedup();
        changed
    }

    pub fn checksum(&self) -> String {
        let mut hash = 0xcbf2_9ce4_8422_2325u64;
        for item in &self.items {
            for byte in item
                .cents
                .to_le_bytes()
                .into_iter()
                .chain([u8::from(item.rising)])
            {
                hash = (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3);
            }
        }
        format!("{hash:016x}")
    }

    fn next(&mut self) -> u64 {
        self.random ^= self.random << 13;
        self.random ^= self.random >> 7;
        self.random ^= self.random << 17;
        self.random
    }
}

pub fn grid_from_env() -> io::Result<(Prices, Run)> {
    grid_args(std::env::args_os().skip(1))
}

fn grid_args(args: impl Iterator<Item = std::ffi::OsString>) -> io::Result<(Prices, Run)> {
    Ok((Prices::default(), Run::from_args("grid-v2", UPDATES, args)?))
}

/// Benchmark bookkeeping only; no rendering, scheduling or application policy.
pub struct Run {
    workload: &'static str,
    updates: usize,
    report: Option<PathBuf>,
    started: Option<Instant>,
    completed: usize,
}

impl Run {
    /// No arguments previews continuously; `--report FILE` selects a bounded run.
    pub fn from_env(workload: &'static str, updates: usize) -> io::Result<Self> {
        Self::from_args(workload, updates, std::env::args_os().skip(1))
    }

    fn from_args(
        workload: &'static str,
        updates: usize,
        mut args: impl Iterator<Item = std::ffi::OsString>,
    ) -> io::Result<Self> {
        let report = match args.next() {
            None => None,
            Some(arg) if arg == "--report" => {
                let path = args.next().ok_or_else(|| {
                    io::Error::new(io::ErrorKind::InvalidInput, "--report needs a path")
                })?;
                let path = PathBuf::from(path);
                if path.exists() || path.with_extension("pending").exists() {
                    return Err(io::Error::new(
                        io::ErrorKind::AlreadyExists,
                        "report path must be new",
                    ));
                }
                Some(path)
            }
            Some(_) => {
                return Err(io::Error::new(
                    io::ErrorKind::InvalidInput,
                    "usage: [--report FILE]",
                ));
            }
        };
        if args.next().is_some() {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "unexpected argument",
            ));
        }
        Ok(Self {
            workload,
            updates,
            report,
            started: None,
            completed: 0,
        })
    }

    pub fn begin_update(&mut self) {
        self.started.get_or_insert_with(Instant::now);
    }

    /// Reports model completion, not drawing or presentation. The app remains open.
    pub fn end_update(&mut self, checksum: impl FnOnce() -> String) -> io::Result<bool> {
        self.completed += 1;
        let Some(path) = self
            .report
            .as_ref()
            .filter(|_| self.completed == self.updates)
        else {
            return Ok(false);
        };
        let report = serde_json::json!({
            "workload": self.workload,
            "pid": std::process::id(),
            "updates": self.completed,
            "checksum": checksum(),
            "first_tick_to_model_done_ms": self.started.unwrap().elapsed().as_secs_f64() * 1000.0,
        });
        let pending = path.with_extension("pending");
        let mut file = std::fs::File::create_new(&pending)?;
        serde_json::to_writer_pretty(&mut file, &report)?;
        file.write_all(b"\n")?;
        drop(file);
        std::fs::rename(pending, path)?;
        Ok(true)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn grid_stays_inside_the_viewport_and_rejects_scaling() {
        let (data, run) = grid_args(std::iter::empty()).unwrap();
        assert_eq!(run.workload, "grid-v2");
        for index in 0..data.items.len() {
            let right = (index % COLUMNS + 1) as f32 * CELL_WIDTH;
            let bottom = (index / COLUMNS + 1) as f32 * CELL_HEIGHT;
            assert!(right <= WIDTH && bottom <= HEIGHT);
        }
        for args in [
            vec!["--cells"],
            vec!["--cells", "1250"],
            vec!["--cells", "4900"],
            vec!["--cells", "5000", "--cells", "20000"],
        ] {
            assert!(grid_args(args.into_iter().map(Into::into)).is_err());
        }
    }

    #[test]
    fn versioned_sequence_has_stable_checkpoints() {
        let mut data = Prices::default();
        assert_eq!(data.checksum(), "eb6fe44ba4866c5f");
        data.update();
        assert_eq!(data.checksum(), "a9d8fea2ea8fcc52");
        for _ in 1..UPDATES {
            data.update();
        }
        assert_eq!(data.checksum(), "33ce52f55e5cde5f");
    }

    #[test]
    fn changed_indices_cover_every_mutation() {
        let mut data = Prices::default();
        let before = data.items.clone();
        let changed = data.update();
        assert!(changed.len() < ATTEMPTS);
        assert!(changed.windows(2).all(|pair| pair[0] < pair[1]));
        for (index, item) in data.items.iter().enumerate() {
            if changed.binary_search(&index).is_err() {
                assert_eq!(*item, before[index]);
            }
            assert!(item.cents > 0);
        }
    }

    #[test]
    fn report_is_published_only_after_the_complete_sequence() {
        for (workload, updates) in [("grid-v2", UPDATES), ("graphs-v1", graphs::UPDATES)] {
            let nonce = std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos();
            let path = std::env::temp_dir()
                .join(format!("ui-compare-{}-{nonce}.json", std::process::id()));
            let mut run = Run {
                workload,
                updates,
                report: Some(path.clone()),
                started: None,
                completed: 0,
            };
            for index in 1..=updates {
                run.begin_update();
                let done = run
                    .end_update(|| {
                        assert_eq!(index, updates);
                        "0123456789abcdef".into()
                    })
                    .unwrap();
                assert_eq!(done, index == updates);
                assert_eq!(path.exists(), index == updates);
            }
            let report: serde_json::Value =
                serde_json::from_slice(&std::fs::read(&path).unwrap()).unwrap();
            assert_eq!(report["workload"], workload);
            assert_eq!(report["updates"], updates);
            assert_eq!(report["checksum"], "0123456789abcdef");
            assert!(!path.with_extension("pending").exists());
            std::fs::remove_file(path).unwrap();
        }
    }
}
