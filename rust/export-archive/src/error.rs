use crate::files;
use std::fmt;
use std::io;
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Error {
    Cancelled,
    RandomUnavailable(i32),
    Io { operation: &'static str, path: PathBuf, code: i32 },
    SizeChanged(PathBuf),
    InvalidName(PathBuf),
    InsufficientSpace { required: i64, available: i64 },
    LowDiskSpace { available: i64 },
    NotAFolder(PathBuf),
    InvalidPassword,
}

impl Error {
    pub(crate) fn io(operation: &'static str, path: &Path, error: &io::Error) -> Self {
        Self::code(operation, path, files::code(error))
    }

    pub(crate) fn code(operation: &'static str, path: &Path, code: i32) -> Self {
        Self::Io { operation, path: path.into(), code }
    }

    pub fn path(&self) -> Option<&Path> {
        match self {
            Self::Io { path, .. } | Self::SizeChanged(path) | Self::InvalidName(path) | Self::NotAFolder(path) => {
                Some(path)
            }
            _ => None,
        }
    }

    pub fn is_disk_full(&self) -> bool {
        matches!(self, Self::Io { code, .. } if files::DISK_FULL.contains(code))
    }

    pub fn is_permission_denied(&self) -> bool {
        matches!(self, Self::Io { code, .. } if files::DENIED.contains(code))
    }
}

impl fmt::Display for Error {
    fn fmt(&self, formatter: &mut fmt::Formatter) -> fmt::Result {
        write!(formatter, "{self:?}")
    }
}

impl std::error::Error for Error {}
