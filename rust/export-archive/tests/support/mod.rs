#![allow(dead_code)]

use std::fs;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};
use telegram_export_archive::{Error, Host, Settings};

pub struct Folder(PathBuf);

impl Folder {
    pub fn new(name: &str) -> Self {
        static COUNT: AtomicU32 = AtomicU32::new(0);
        let number = COUNT.fetch_add(1, Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!("export-archive-{name}-{}-{number}", std::process::id()));
        fs::create_dir_all(&path).expect("a folder for the test");
        Self(path)
    }

    pub fn path(&self) -> &Path {
        &self.0
    }

    pub fn folder(&self, name: &str) -> PathBuf {
        let path = self.0.join(name);
        fs::create_dir_all(&path).expect("a folder");
        path
    }
}

impl Drop for Folder {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

pub struct Random(pub u64);

impl Random {
    pub fn next(&mut self, limit: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 33) as usize % limit
    }

    pub fn of<Value: Copy>(&mut self, values: &[Value]) -> Value {
        values[self.next(values.len())]
    }

    pub fn fill(&mut self, bytes: &mut [u8]) {
        bytes.fill_with(|| self.next(256) as u8);
    }
}

type Capacity<'a> = Box<dyn FnMut(&Path) -> Option<i64> + 'a>;

pub struct TestHost<'a> {
    pub random: Random,
    pub capacity: Capacity<'a>,
    pub is_cancelled: Box<dyn FnMut() -> bool + 'a>,
    pub progress: Box<dyn FnMut(f64) + 'a>,
}

impl TestHost<'_> {
    pub fn new(seed: u64) -> Self {
        Self {
            random: Random(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1),
            capacity: Box::new(|_| None),
            is_cancelled: Box::new(|| false),
            progress: Box::new(|_| ()),
        }
    }
}

impl Host for TestHost<'_> {
    fn fill_random(&mut self, bytes: &mut [u8]) -> Result<(), Error> {
        self.random.fill(bytes);
        Ok(())
    }

    fn available_capacity(&mut self, folder: &Path) -> Option<i64> {
        (self.capacity)(folder)
    }

    fn is_cancelled(&mut self) -> bool {
        (self.is_cancelled)()
    }

    fn progress(&mut self, fraction: f64) {
        (self.progress)(fraction);
    }
}

pub fn pattern(count: usize, factor: usize) -> Vec<u8> {
    (0..count).map(|index| (index * factor + index / 251) as u8).collect()
}

pub fn make_tree(root: &Path) -> Vec<String> {
    put(root, "messages.html", &"<div class=\"message\">Привет, line — hello</div>\n".repeat(4_000).into_bytes());
    put(root, "empty.txt", &[]);
    put(root, "css/style.css", &pattern(5_000, 3));
    put(root, "photos/photo_1.jpg", &pattern(300_017, 7));
    put(root, "chats/0001_Привет 🌍/messages.html", &pattern(70_001, 11));
    put(root, "chats/0001_Привет 🌍/files/Cafe\u{301} 日本語.pdf", &pattern(1_234, 13));
    put(root, "chats/0001_Привет 🌍/files/one byte.bin", &[0x42]);
    fs::create_dir_all(root.join("video_files")).expect("a folder");
    files(root)
}

pub fn fast<'a>(name: &'a str, password: &'a str) -> Settings<'a> {
    Settings { chunk_size: 64 << 10, iterations: 10, removes_source_files: false, ..Settings::new(name, password) }
}

pub fn put(root: &Path, path: &str, bytes: &[u8]) {
    let place = root.join(path);
    fs::create_dir_all(place.parent().expect("a parent")).expect("a folder");
    fs::write(place, bytes).expect("a file");
}

pub fn names(folder: &Path) -> Vec<String> {
    let entries = fs::read_dir(folder).expect("a folder to list");
    let mut names: Vec<_> =
        entries.map(|entry| entry.expect("an entry").file_name().into_string().expect("text")).collect();
    names.sort_unstable();
    names
}

pub fn files(root: &Path) -> Vec<String> {
    let mut files = Vec::new();
    let mut folders = vec![String::new()];
    while let Some(folder) = folders.pop() {
        let Ok(entries) = fs::read_dir(root.join(&folder)) else { continue };
        for entry in entries.map(|entry| entry.expect("an entry")) {
            let path = format!("{folder}{}", entry.file_name().into_string().expect("text"));
            match entry.file_type().expect("a kind") {
                kind if kind.is_dir() => folders.push(format!("{path}/")),
                kind if kind.is_file() => files.push(path),
                _ => {}
            }
        }
    }
    files.sort_unstable();
    files
}
