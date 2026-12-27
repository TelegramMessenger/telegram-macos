use crate::error::Error;
use crate::files::{self, EXISTS, Kind};
use crate::scan::scan;
use crate::seal::{EXPORT_ID, Keys, OVERHEAD, SALT};
use crate::temporary::{Pattern, Random, Temporary};
use crate::writer::Export;
use std::fs::File;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::SystemTime;

pub const VIEWER_FILE_NAME: &str = "Telegram Export.html";
pub const DATA_FOLDER_NAME: &str = "data";
pub const NAME_PREFIX: &str = "Telegram Export";
pub const DEFAULT_CHUNK_SIZE: usize = 4 << 20;
pub const LARGEST_CHUNK_SIZE: usize = 1 << 30;
pub const DEFAULT_ITERATIONS: u32 = 600_000;
pub const SAFETY_MARGIN: i64 = 256 << 20;
pub const SPACE_CHECK_INTERVAL: u64 = 64 << 20;

const VIEWER_BUDGET: i64 = 1 << 20;
const MOST_NAMES: usize = 10_000;

const PARTIAL: Pattern = Pattern {
    prefix: ".Telegram Export.",
    suffix: ".partial",
    is_private: false,
    includes_files: true,
    hides_lock_errors: false,
};

pub trait Host {
    fn fill_random(&mut self, bytes: &mut [u8]) -> Result<(), Error>;
    fn available_capacity(&mut self, folder: &Path) -> Option<i64>;
    fn is_cancelled(&mut self) -> bool;
    fn progress(&mut self, fraction: f64);
}

pub type SyncFile = Arc<dyn Fn(&File) -> io::Result<()> + Send + Sync>;

#[derive(Clone)]
pub struct Settings<'a> {
    pub base_name: &'a str,
    pub password: &'a str,
    pub removes_source_files: bool,
    pub chunk_size: usize,
    pub iterations: u32,
    pub space_check_interval: u64,
    pub sync: SyncFile,
}

impl<'a> Settings<'a> {
    pub fn new(base_name: &'a str, password: &'a str) -> Self {
        Self {
            base_name,
            password,
            removes_source_files: true,
            chunk_size: DEFAULT_CHUNK_SIZE,
            iterations: DEFAULT_ITERATIONS,
            space_check_interval: SPACE_CHECK_INTERVAL,
            sync: Arc::new(File::sync_all),
        }
    }
}

pub fn chunk_count(size: u64, chunk_size: usize) -> u64 {
    size.div_ceil(chunk_size as u64).max(1)
}

pub fn required_space(sizes: impl IntoIterator<Item = u64>, chunk_size: usize) -> i64 {
    let (mut total, mut chunks, mut names) = (0u128, 0u128, 0u128);
    for size in sizes {
        total += u128::from(size);
        chunks += u128::from(chunk_count(size, chunk_size));
        names += 256;
    }
    let encoded = (total + chunks * u128::from(OVERHEAD)).div_ceil(3) * 4 + chunks * 64;
    let needed = encoded + chunks * 4096 + names.div_ceil(3) * 4 + 4096;
    i64::try_from(needed).unwrap_or(i64::MAX).saturating_add(VIEWER_BUDGET + SAFETY_MARGIN)
}

pub fn is_partial_name(name: &str) -> bool {
    PARTIAL.matches(name)
}

pub fn remove_leftover_partials(folder: &Path, now: SystemTime, random: &mut Random) -> Vec<String> {
    PARTIAL.sweep(folder, now, random, |_, _| ())
}

pub fn remove_partial_if_stale(path: &Path, now: SystemTime, random: &mut Random) -> bool {
    PARTIAL.remove_if_stale(path, now, random, |_, _| ())
}

pub fn write(folder: &Path, destination: &Path, settings: &Settings, host: &mut dyn Host) -> Result<PathBuf, Error> {
    write_noting(folder, destination, settings, host, &mut |_| ())
}

pub fn write_noting(
    folder: &Path,
    destination: &Path,
    settings: &Settings,
    host: &mut dyn Host,
    note_partial: &mut dyn FnMut(Option<&Path>),
) -> Result<PathBuf, Error> {
    assert!((1..=LARGEST_CHUNK_SIZE).contains(&settings.chunk_size));
    if settings.password.is_empty() {
        return Err(Error::InvalidPassword);
    }
    let items = scan(folder)?;
    if files::target_info(destination, "open")?.kind != Kind::Folder {
        return Err(Error::NotAFolder(destination.into()));
    }
    remove_leftover_partials(destination, SystemTime::now(), &mut |bytes| host.fill_random(bytes));
    if let Some(available) = host.available_capacity(destination) {
        let required = required_space(items.iter().map(|item| item.size), settings.chunk_size);
        if available < required {
            return Err(Error::InsufficientSpace { required, available });
        }
    }
    host.progress(0.0);
    let (mut salt, mut export_id) = ([0; SALT], [0; EXPORT_ID]);
    host.fill_random(&mut salt)?;
    host.fill_random(&mut export_id)?;
    let keys = Keys::derive(settings.password, &salt, settings.iterations).ok_or(Error::InvalidPassword)?;
    if host.is_cancelled() {
        return Err(Error::Cancelled);
    }
    let mut partial = PARTIAL.create(destination, &mut |bytes| host.fill_random(bytes))?;
    note_partial(Some(&partial.path));
    let result = Export { source: folder, destination, root: &partial.path, settings, keys: &keys, salt, export_id }
        .write(items, host)
        .and_then(|()| publish(&mut partial, destination, settings.base_name, host));
    drop(partial);
    note_partial(None);
    result
}

fn publish(partial: &mut Temporary, destination: &Path, name: &str, host: &mut dyn Host) -> Result<PathBuf, Error> {
    if host.is_cancelled() {
        return Err(Error::Cancelled);
    }
    partial.remove_lock()?;
    let is_usable = !name.is_empty() && !name.starts_with('.') && files::is_valid_name(name);
    let published = rename_to_a_free_name(&partial.path, destination, if is_usable { name } else { NAME_PREFIX })?;
    partial.keep();
    host.progress(1.0);
    Ok(published)
}

fn rename_to_a_free_name(partial: &Path, destination: &Path, name: &str) -> Result<PathBuf, Error> {
    let mut attempt = 1;
    loop {
        let path = destination.join(if attempt == 1 { name.into() } else { format!("{name} {attempt}") });
        let Err(error) = files::rename_to_a_new_name(partial, &path) else { return Ok(path) };
        if !EXISTS.contains(&files::code(&error)) || attempt == MOST_NAMES {
            return Err(Error::io("rename", &path, &error));
        }
        attempt += 1;
    }
}
