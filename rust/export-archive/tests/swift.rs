mod support;

use std::cell::{Cell, RefCell};
use std::collections::HashSet;
use std::fs;
use std::path::Path;
use support::{Folder, Random, TestHost, files, pattern, put};
use telegram_export_archive::{Error, SAFETY_MARGIN, Settings, required_space, write};

const NAMES: [&str; 15] = [
    "messages",
    "export_results",
    "photo",
    "Чат",
    "фото й",
    "日本",
    "😀 party",
    "a'b&c",
    "x.y",
    "файл%20",
    "ÿ",
    "-",
    "données",
    "A",
    "Z_z",
];
const ODD: [&str; 11] = [
    "quote\"d",
    "back\\slash",
    "tab\there",
    "line\nbreak",
    "\u{1}\u{1f}",
    "del\u{7f}",
    "star*?",
    "colon:",
    "<|>",
    "\u{2028}",
    "\u{8}\u{c}\r",
];
const FOLDERS: [&str; 5] = ["", "", "photos/", "чат 1/media/", "a/b/c/"];
const ENDINGS: [&str; 6] = ["", ".html", ".htm", ".HTML", ".js", ".jpg"];
const BASES: [&str; 6] = ["Telegram Export 2026-11-14 03.50", "Чат", "", ".hidden", "a/b", "Backup (1)"];
const CHUNKS: [usize; 9] = [5, 64, 255, 1000, 4096, 49_103, 49_104, 100_000, 4 << 20];
const START: u64 = 0xcbf2_9ce4_8422_2325;

fn hash(bytes: &[u8], start: u64) -> u64 {
    bytes.iter().fold(start, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3))
}

fn answer(seed: u64, root: &Path) -> String {
    let mut random = Random(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1);
    let work = root.join(seed.to_string());
    let (source, out) = (work.join("source"), work.join("out"));
    for folder in [&source, &out] {
        fs::create_dir_all(folder).expect("a folder");
    }
    let chunk_size = random.of(&CHUNKS);
    let is_odd = seed % 4 == 3;
    let mut made = Vec::new();
    for number in 0..random.of(&[0, 1, 2, 5, 17, 40]) {
        let name = if is_odd { random.of(&ODD) } else { random.of(&NAMES) };
        let (folder, ending) = (random.of(&FOLDERS), random.of(&ENDINGS));
        let is_first = random.next(3) == 0;
        let name = if is_first { format!("{number} {name}") } else { format!("{name}{number}") };
        let around = random.next(if number == 0 { 8 } else { 4 });
        let sizes =
            [0, 300, chunk_size.min(600), (2 * chunk_size).min(600), chunk_size, 2 * chunk_size, 49_103, 98_255];
        let size = (sizes[around] + random.next(3)).saturating_sub(1).min(150_000).min(chunk_size * 20);
        made.push((format!("{folder}{name}{ending}"), size));
    }
    for name in ["messages.html", "export_results.html"] {
        if random.next(4) == 0 {
            made.push((name.into(), random.next(300)));
        }
    }
    for (path, size) in &made {
        let factor = random.next(251) + 1;
        put(&source, path, &pattern(*size, factor));
    }
    fs::create_dir_all(source.join("empty")).expect("a folder");
    let base = random.of(&BASES);
    let mut settings = Settings::new(base, "");
    settings.chunk_size = chunk_size;
    settings.removes_source_files = random.next(2) == 0;
    settings.iterations = random.of(&[1, 2, 1000]);
    settings.space_check_interval = random.of(&[1, 1000, 20_000, 64 << 20]);
    let long = "long ".repeat(20);
    settings.password = random.of(&["Kp7=mXq2!r", "Пароль é 🌍", "x", &long]);
    let (mut destination, mut folder) = (out.clone(), source.clone());
    let (mut cancels_at, mut low_at, mut low, mut first) = (usize::MAX, usize::MAX, SAFETY_MARGIN, i64::MAX);
    let mut changed = None;
    match random.next(12) {
        0 => cancels_at = random.next(60) + 1,
        1 => {
            let required = required_space(made.iter().map(|(_, size)| *size as u64), chunk_size);
            first = required + random.next(3) as i64 - 1;
        }
        2 => (low_at, low) = (random.next(5) + 2, low + random.next(2) as i64 - 1),
        3 => {
            let is_usable = !(base.is_empty() || base.starts_with('.') || base.contains('/'));
            let name = if is_usable { base } else { "Telegram Export" };
            fs::create_dir(out.join(name)).expect("a folder");
            put(&out, &format!("{name} 2"), &[1]);
        }
        4 if !made.is_empty() => {
            let (path, size) = &made[random.next(made.len())];
            let sizes = [Some(size + 1), Some(size.saturating_sub(1)), Some(size + 70_000), None];
            changed = Some((source.join(path), random.of(&sizes)));
        }
        5 => match random.next(5) {
            0 => destination = work.join("missing"),
            1 => {
                destination = work.join("file");
                put(&work, "file", &[1]);
            }
            2 => folder = work.join("missing"),
            3 => {
                folder = work.join("file");
                put(&work, "file", &[1]);
            }
            _ => settings.password = "",
        },
        _ => {}
    }
    let (polls, spaces, count, reports) = (Cell::new(0), Cell::new(0), Cell::new(0), RefCell::new(Vec::new()));
    let relative = |path: &Path| {
        let path = path.strip_prefix(&work).expect("a path of the test").to_str().expect("text");
        if cfg!(windows) { path.replace('\\', "/") } else { path.into() }
    };
    let before: HashSet<_> = files(&out).into_iter().collect();
    let mut host = TestHost::new(seed);
    host.capacity = Box::new(|_| {
        spaces.set(spaces.get() + 1);
        Some(match spaces.get() {
            1 => first,
            number if number >= low_at => low,
            _ => i64::MAX,
        })
    });
    host.is_cancelled = Box::new(|| {
        polls.set(polls.get() + 1);
        polls.get() >= cancels_at
    });
    host.progress = Box::new(|fraction| {
        if let (0, Some((path, size))) = (count.get(), &changed) {
            match size {
                Some(size) => fs::write(path, vec![0; *size]).expect("a changed file"),
                None => fs::remove_file(path).expect("a removed file"),
            }
        }
        count.set(count.get() + 1);
        reports.borrow_mut().extend(fraction.to_bits().to_le_bytes());
    });
    let result = write(&folder, &destination, &settings, &mut host);
    let outcome = match &result {
        Ok(path) => format!("exported {} polls {}", relative(path), polls.get()),
        Err(Error::Cancelled) => "cancelled".into(),
        Err(Error::Io { operation, path, code }) => format!("{operation} {code} {}", relative(path)),
        Err(Error::SizeChanged(path)) => format!("size changed {}", relative(path)),
        Err(Error::InsufficientSpace { required, available }) => format!("insufficient {required} {available}"),
        Err(Error::LowDiskSpace { available }) => format!("low {available}"),
        Err(Error::NotAFolder(path)) => format!("not a folder {}", relative(path)),
        Err(Error::InvalidPassword) => "invalidPassword".into(),
        Err(error) => error.to_string(),
    };
    let is_odd = |letter| letter < ' ' || letter == '\u{7f}' || letter == '\u{2028}';
    let mut line = format!("{seed}, {}", outcome.replace(is_odd, "?"));
    if result != Err(Error::Cancelled) {
        let (spaces, count, left) = (spaces.get(), count.get(), files(&source).len());
        line += &format!(", space {spaces} progress {count} {:x} left {left}", hash(&reports.borrow(), START));
    }
    let written: Vec<_> = files(&out).into_iter().filter(|path| !before.contains(path)).collect();
    let sum = written
        .iter()
        .fold(START, |sum, path| hash(&fs::read(out.join(path)).expect("a written file"), hash(path.as_bytes(), sum)));
    fs::remove_dir_all(&work).expect("the folder to go away");
    line + &format!(", files {} {sum:x}", written.len())
}

#[test]
fn random_folders_give_the_answers_of_swift() {
    let path = std::env::var("SWIFT_ANSWERS").unwrap_or(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/swift.txt").into());
    let recorded = fs::read_to_string(path).expect("the answers of Swift");
    let lines: Vec<&str> = recorded.lines().collect();
    assert!(!lines.is_empty());
    let folder = Folder::new("swift");
    std::thread::scope(|scope| {
        for part in lines.chunks(lines.len().div_ceil(4)) {
            let root = folder.path();
            scope.spawn(move || {
                for line in part {
                    let seed: u64 = line.split(',').next().and_then(|seed| seed.parse().ok()).expect("a seed");
                    if cfg!(unix) || seed % 4 != 3 {
                        assert_eq!(answer(seed, root), *line);
                    }
                }
            });
        }
    });
}
