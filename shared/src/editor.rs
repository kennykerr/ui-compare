use std::{ffi::OsString, io, path::PathBuf};

pub const DEFAULT_TEXT: &str = "\
This is the same starting document in all three editor previews.\n\
Type here, add a line, and try the editing operations the implementation supplies.\n\n\
The full-size inputs are generated separately: prose, logs, one long line, and Unicode.\n\
The GPUI preview uses its shipped example, including its missing editing features.\n";

pub fn load() -> io::Result<String> {
    load_args(std::env::args_os().skip(1))
}

fn load_args(mut args: impl Iterator<Item = OsString>) -> io::Result<String> {
    let Some(path) = args.next() else {
        return Ok(DEFAULT_TEXT.into());
    };
    if args.next().is_some() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "usage: [UTF8_FILE]",
        ));
    }
    let path = PathBuf::from(path);
    std::fs::read_to_string(&path)
        .map_err(|error| io::Error::new(error.kind(), format!("{}: {error}", path.display())))
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum TextKind {
    Prose,
    Log,
    LongLine,
    Unicode,
}

impl TextKind {
    pub const ALL: [Self; 4] = [Self::Prose, Self::Log, Self::LongLine, Self::Unicode];

    pub fn name(self) -> &'static str {
        match self {
            Self::Prose => "prose",
            Self::Log => "log",
            Self::LongLine => "long-line",
            Self::Unicode => "unicode",
        }
    }

    fn block(self) -> &'static str {
        match self {
            Self::Prose => {
                "A small application keeps its document in memory while the reader \
                edits a sentence. Words wrap at the edge of the window, and the next paragraph \
                starts after a blank line. This synthetic text repeats to give each editor \
                exactly the same work.\n\n"
            }
            Self::Log => {
                "2026-01-01T12:00:00Z INFO worker=07 request=000042 bytes=4096 status=complete\n"
            }
            Self::LongLine => "abcdefghijklmnopqrstuvwxyz0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ",
            Self::Unicode => {
                "English: a short line. Ελληνικά: αβγ. 日本語: 文章。 العربية: نص. \
                Emoji: 😀 👩‍💻. Combining: e\u{301} a\u{308}.\n\n"
            }
        }
    }
}

/// Exact byte length, valid UTF-8. A partial trailing code point is replaced with ASCII spaces.
pub fn fixture(kind: TextKind, bytes: usize) -> String {
    let block = kind.block();
    let mut text = String::with_capacity(bytes);
    for _ in 0..bytes / block.len() {
        text.push_str(block);
    }
    let remaining = bytes - text.len();
    let mut end = remaining;
    while !block.is_char_boundary(end) {
        end -= 1;
    }
    text.push_str(&block[..end]);
    text.extend(std::iter::repeat_n(' ', remaining - end));
    text
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fixture_boundaries_preserve_utf8_and_requested_size() {
        for kind in TextKind::ALL {
            for bytes in 0..=kind.block().len() * 2 {
                let text = fixture(kind, bytes);
                assert_eq!(text.len(), bytes);
                if kind == TextKind::LongLine {
                    assert!(!text.contains(['\n', '\r', ' ']));
                }
                let mut expected = String::new();
                for ch in kind.block().chars().cycle() {
                    if expected.len() + ch.len_utf8() > bytes {
                        break;
                    }
                    expected.push(ch);
                    if expected.len() == bytes {
                        break;
                    }
                }
                expected.extend(std::iter::repeat_n(' ', bytes - expected.len()));
                assert_eq!(text, expected);
            }
        }
    }

    #[test]
    fn input_errors_do_not_become_empty_documents() {
        assert_eq!(load_args(std::iter::empty()).unwrap(), DEFAULT_TEXT);
        assert_eq!(
            load_args(["one", "two"].into_iter().map(OsString::from))
                .unwrap_err()
                .kind(),
            io::ErrorKind::InvalidInput
        );
        let path = std::env::temp_dir().join(format!(
            "ui-compare-invalid-{}-{}.txt",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        assert_eq!(
            load_args([path.clone().into_os_string()].into_iter())
                .unwrap_err()
                .kind(),
            io::ErrorKind::NotFound
        );
        std::fs::write(&path, [0xff, 0xfe, 0x00]).unwrap();
        let result = load_args([path.clone().into_os_string()].into_iter());
        std::fs::remove_file(path).unwrap();
        assert_eq!(result.unwrap_err().kind(), io::ErrorKind::InvalidData);
    }
}
