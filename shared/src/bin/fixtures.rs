use compare_workload::editor::{TextKind, fixture};
use std::{
    io::{self, Write},
    path::PathBuf,
};

fn main() -> io::Result<()> {
    let mut args = std::env::args_os().skip(1);
    let directory = args.next().map(PathBuf::from).ok_or_else(|| {
        io::Error::new(
            io::ErrorKind::InvalidInput,
            "usage: fixtures OUTPUT_DIRECTORY [SIZE_MB ...]",
        )
    })?;
    let mut sizes = args
        .map(|arg| {
            arg.to_str()
                .and_then(|value| value.parse::<usize>().ok())
                .filter(|size| matches!(size, 1 | 5 | 10 | 20))
                .ok_or_else(|| {
                    io::Error::new(
                        io::ErrorKind::InvalidInput,
                        "sizes must be 1, 5, 10 or 20 MB",
                    )
                })
        })
        .collect::<io::Result<Vec<_>>>()?;
    if sizes.is_empty() {
        sizes = vec![1, 10];
    }
    sizes.sort_unstable();
    sizes.dedup();
    if let Some(parent) = directory
        .parent()
        .filter(|path| !path.as_os_str().is_empty())
    {
        std::fs::create_dir_all(parent)?;
    }
    // Refuse existing directories so a run never mixes old and new fixtures.
    std::fs::create_dir(&directory)?;
    for kind in TextKind::ALL {
        for mb in &sizes {
            let path = directory.join(format!("{}-{mb}MB.txt", kind.name()));
            let text = fixture(kind, mb * 1024 * 1024);
            let mut file = std::fs::File::create_new(&path)?;
            file.write_all(text.as_bytes())?;
            println!("{} ({} bytes)", path.display(), text.len());
        }
    }
    Ok(())
}
