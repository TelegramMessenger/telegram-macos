use crate::error::Error;
use crate::export::{Host, Settings, remove_partial_if_stale, write_noting};
use crate::files::{self, Kind, NOT_A_FOLDER, NOT_FOUND, Owner};
use crate::temporary::{Pattern, Random, Temporary};
use std::fs;
use std::io;
use std::path::{Component, Path, PathBuf};
use std::time::SystemTime;

const PLAIN_FOLDER_NAME: &str = "ChatExport";
const RECORD_NAME: &str = ".partial-path";
const NEW_RECORD_NAME: &str = ".partial-path.new";
const LONGEST_RECORD: u64 = 4096;

const STAGING: Pattern =
    Pattern { prefix: "staging-", suffix: "", is_private: true, includes_files: false, hides_lock_errors: true };

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Outcome {
    Exported(PathBuf),
    Cancelled,
    ExportFailed,
    StagingFailed(Error),
    Failed(Error),
}

pub fn run(
    staging_root: &Path,
    destination: &Path,
    folder_name: &str,
    settings: &Settings,
    host: &mut dyn Host,
    produce: impl FnOnce(&Path, &mut dyn Host) -> bool,
) -> Outcome {
    if settings.password.is_empty() {
        return Outcome::Failed(Error::InvalidPassword);
    }
    sweep_staging(staging_root, SystemTime::now(), &mut |bytes| host.fill_random(bytes));
    let staging = match create_staging(staging_root, &mut |bytes| host.fill_random(bytes)) {
        Ok(staging) => staging,
        Err(error) => return Outcome::StagingFailed(error),
    };
    let folder = usable_folder(&staging.path, folder_name);
    let is_produced = produce(&folder, host);
    if host.is_cancelled() {
        return Outcome::Cancelled;
    }
    if !is_produced {
        return Outcome::ExportFailed;
    }
    let result = write_noting(&folder, destination, settings, host, &mut |partial| record(partial, &staging.path));
    match (result, host.is_cancelled()) {
        (Ok(path), true) => {
            files::remove_folder(&path);
            Outcome::Cancelled
        }
        (Ok(path), false) => Outcome::Exported(path),
        (Err(Error::Cancelled), _) | (Err(_), true) => Outcome::Cancelled,
        (Err(error), false) if error.path().is_some_and(|path| path.starts_with(&staging.path)) => {
            Outcome::StagingFailed(error)
        }
        (Err(error), false) => Outcome::Failed(error),
    }
}

fn usable_folder(staging: &Path, name: &str) -> PathBuf {
    let mut parts = Path::new(name).components();
    if let (Some(Component::Normal(name)), None) = (parts.next(), parts.next()) {
        let folder = staging.join(name);
        if fs::create_dir(&folder).and_then(|()| fs::remove_dir(&folder)).is_ok() {
            return folder;
        }
    }
    staging.join(PLAIN_FOLDER_NAME)
}

pub fn create_staging(root: &Path, random: &mut Random) -> Result<Temporary, Error> {
    let failed = |error: io::Error| Error::io("mkdir", root, &error);
    match files::make_folder(root, true) {
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            files::make_private_folders(root).map_err(|_| Error::code("mkdir", root, NOT_FOUND))?;
        }
        Err(error) if error.kind() != io::ErrorKind::AlreadyExists => return Err(failed(error)),
        _ => {}
    }
    let info = files::info(root, "mkdir")?;
    let owner = Owner::of_new_files_in(root, &STAGING.new_name(random)?);
    if info.kind != Kind::Folder || !owner.owns(&info) {
        return Err(Error::code("mkdir", root, NOT_A_FOLDER));
    }
    files::restrict_to_owner(root).map_err(failed)?;
    STAGING.create(root, random)
}

pub fn is_staging_name(name: &str) -> bool {
    STAGING.matches(name)
}

pub fn sweep_staging(root: &Path, now: SystemTime, random: &mut Random) -> Vec<String> {
    STAGING.sweep(root, now, random, |staging, random| {
        if let Some(partial) = recorded(staging) {
            remove_partial_if_stale(&partial, now, random);
        }
    })
}

fn recorded(staging: &Path) -> Option<PathBuf> {
    let record = staging.join(RECORD_NAME);
    if fs::metadata(&record).ok()?.len() >= LONGEST_RECORD {
        return None;
    }
    let path = PathBuf::from(fs::read_to_string(record).ok()?);
    path.is_absolute().then_some(path)
}

fn record(partial: Option<&Path>, staging: &Path) {
    let record = staging.join(RECORD_NAME);
    let _ = match partial.map(Path::to_str) {
        Some(Some(path)) => {
            let new = staging.join(NEW_RECORD_NAME);
            fs::write(&new, path).and_then(|()| fs::rename(&new, &record))
        }
        _ => fs::remove_file(&record),
    };
}
