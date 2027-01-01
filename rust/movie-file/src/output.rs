use std::fs::{self, File, Metadata, OpenOptions};
use std::io::{Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};

#[derive(Debug)]
pub(crate) struct Output {
    file: File,
    path: PathBuf,
}

impl Output {
    pub(crate) fn create(path: &Path) -> Option<Self> {
        let mut options = OpenOptions::new();
        options.write(true).create(true).truncate(true);
        #[cfg(unix)]
        std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o644);
        Some(Self { file: options.open(path).ok()?, path: path.to_path_buf() })
    }

    pub(crate) fn write(&mut self, bytes: &[u8], position: u64) -> bool {
        self.file.seek(SeekFrom::Start(position)).is_ok() && self.file.write_all(bytes).is_ok()
    }

    pub(crate) fn save(&mut self, destination: Option<&Path>) -> bool {
        self.file.sync_all().is_ok()
            && destination.is_none_or(|destination| self.is_in_place() && fs::rename(&self.path, destination).is_ok())
    }

    pub(crate) fn discard(&self) {
        if self.is_in_place() {
            let _ = fs::remove_file(&self.path);
        }
    }

    fn is_in_place(&self) -> bool {
        let (file, named) = (self.file.metadata(), fs::symlink_metadata(&self.path));
        file.ok().zip(named.ok()).is_some_and(|(file, named)| identity(&file) == identity(&named))
    }
}

#[cfg(unix)]
fn identity(data: &Metadata) -> (u64, u64) {
    use std::os::unix::fs::MetadataExt;
    (data.dev(), data.ino())
}

#[cfg(windows)]
fn identity(data: &Metadata) -> (u64, u64) {
    use std::os::windows::fs::MetadataExt;
    (data.creation_time(), data.file_size())
}
