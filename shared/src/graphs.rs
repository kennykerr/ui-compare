use std::time::Duration;

pub const COLUMNS: usize = 16;
pub const ROWS: usize = 8;
pub const SERIES: usize = COLUMNS * ROWS;
pub const SAMPLES: usize = 60;
pub const UPDATES: usize = 150;
pub const INTERVAL: Duration = Duration::from_millis(100);
pub const FONT_SIZE: f32 = 12.0;
pub const MARGIN: f32 = 4.0;
pub const HEADER: f32 = 20.0;
pub const GRID_COLOR: u32 = 0xd8e6ec;
pub const FILL_COLOR: u32 = 0xe0f3ff;
pub const LINE_COLOR: u32 = 0x0078b4;
pub const TEXT_COLOR: u32 = 0x202020;

#[derive(Clone)]
pub struct Series {
    pub samples: [Option<u16>; SAMPLES],
}

impl Series {
    pub fn label(&self, index: usize) -> String {
        match self.samples[SAMPLES - 1] {
            Some(value) => format!("CPU {index:03}  {}%", (value + 50) / 100),
            None => format!("CPU {index:03}  --"),
        }
    }

    /// Consecutive observations with their original horizontal offsets; never bridges a gap.
    pub fn runs(&self) -> impl Iterator<Item = (usize, &[Option<u16>])> {
        self.samples
            .chunk_by(|a, b| a.is_some() == b.is_some())
            .scan(0, |offset, run| {
                let start = *offset;
                *offset += run.len();
                Some((start, run))
            })
            .filter(|(_, run)| run[0].is_some())
    }
}

#[derive(Clone)]
pub struct Histories {
    pub series: Vec<Series>,
    tick: u64,
}

impl Default for Histories {
    fn default() -> Self {
        Self {
            series: (0..SERIES)
                .map(|index| Series {
                    samples: std::array::from_fn(|tick| sample(index, tick as u64)),
                })
                .collect(),
            tick: SAMPLES as u64,
        }
    }
}

impl Histories {
    pub fn update(&mut self) {
        for (index, series) in self.series.iter_mut().enumerate() {
            series.samples.rotate_left(1);
            series.samples[SAMPLES - 1] = sample(index, self.tick);
        }
        self.tick += 1;
    }

    pub fn checksum(&self) -> String {
        let mut hash = 0xcbf2_9ce4_8422_2325u64;
        for series in &self.series {
            for value in series.samples {
                for byte in value.unwrap_or(u16::MAX).to_le_bytes() {
                    hash = (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3);
                }
            }
        }
        format!("{hash:016x}")
    }
}

fn sample(series: usize, tick: u64) -> Option<u16> {
    let series = series as u64;
    if (tick + series * 11) % 97 < 3 {
        return None;
    }
    let phase = (tick + series * 7) % 80;
    let wave = phase.min(80 - phase) as i32;
    let burst = if (tick + series * 3) % 113 < 8 {
        1500
    } else {
        0
    };
    let jitter = ((tick * 37 + series * 101) % 1001) as i32 - 500;
    Some((1000 + wave * 175 + burst + jitter).clamp(0, 10000) as u16)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sequence_and_scrolling_match_versioned_checkpoints() {
        let mut data = Histories::default();
        assert_eq!(data.checksum(), "db4376b9d09b00b8");
        let before = data.clone();
        data.update();
        assert_eq!(data.checksum(), "79e2767a0848e40a");
        for (old, new) in before.series.iter().zip(&data.series) {
            assert_eq!(old.samples[1..], new.samples[..SAMPLES - 1]);
        }
        for _ in 1..UPDATES {
            data.update();
        }
        assert_eq!(data.checksum(), "a34b5db6a3a96c72");
    }

    #[test]
    fn gaps_keep_offsets_and_isolated_observations() {
        let mut series = Series {
            samples: [None; SAMPLES],
        };
        assert_eq!(series.runs().count(), 0);
        series.samples[0] = Some(0);
        series.samples[2..4].copy_from_slice(&[Some(10000), Some(5000)]);
        series.samples[SAMPLES - 1] = Some(2500);
        let runs: Vec<_> = series.runs().collect();
        assert_eq!(
            runs,
            [
                (0, &series.samples[..1]),
                (2, &series.samples[2..4]),
                (SAMPLES - 1, &series.samples[SAMPLES - 1..])
            ]
        );
        series.samples.fill(Some(100));
        assert_eq!(
            series.runs().collect::<Vec<_>>(),
            [(0, &series.samples[..])]
        );
    }
}
