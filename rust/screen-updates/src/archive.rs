use crate::names::{SOURCES_PREFIX, is_allowed_source_name, is_allowed_update_name};
use crate::{Error, MAX_ARCHIVE, MAX_FILE, MAX_FILES, MAX_MANIFEST, MAX_SOURCE_FILES, MAX_SOURCE_PATH, MAX_UNPACKED};
use std::borrow::Cow;
use std::collections::BTreeMap;
use telegram_zip_archive::{Entry, Limits, directory, read};

const MAX_UPDATE_NAME: usize = 128;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ArchiveKind {
    Update,
    Sources,
}

impl ArchiveKind {
    pub fn allows(self, name: &str) -> bool {
        match self {
            Self::Update => is_allowed_update_name(name),
            Self::Sources => is_allowed_source_name(name),
        }
    }

    fn limits(self) -> Limits {
        let (files, name_bytes) = match self {
            Self::Update => (MAX_FILES, MAX_UPDATE_NAME),
            Self::Sources => (MAX_SOURCE_FILES, SOURCES_PREFIX.len() + MAX_SOURCE_PATH),
        };
        Limits { name_bytes, member_bytes: MAX_FILE.max(MAX_MANIFEST), ..Limits::new(MAX_ARCHIVE, files + 1) }
    }
}

fn entries(archive: &[u8], kind: ArchiveKind) -> Result<Vec<Entry<'_>>, Error> {
    Ok(directory(archive, &kind.limits(), |name| kind.allows(name))?)
}

pub fn archive_names(archive: &[u8], kind: ArchiveKind) -> Result<Vec<&str>, Error> {
    Ok(entries(archive, kind)?.into_iter().map(|entry| entry.name).collect())
}

pub fn archive_files<'a>(
    archive: &'a [u8],
    kind: ArchiveKind,
    wants: impl Fn(&str) -> bool,
    inflate: impl Fn(&[u8], usize) -> Option<Vec<u8>>,
) -> Result<BTreeMap<&'a str, Cow<'a, [u8]>>, Error> {
    let mut files = BTreeMap::new();
    let mut room = MAX_UNPACKED;
    for entry in entries(archive, kind)?.iter().filter(|entry| wants(entry.name)) {
        let content = read(entry, archive, &inflate)?;
        room = room.checked_sub(content.len()).ok_or(telegram_zip_archive::Error::SizeLimit)?;
        files.insert(entry.name, content);
    }
    Ok(files)
}
