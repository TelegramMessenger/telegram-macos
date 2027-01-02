#![forbid(unsafe_code)]

mod archive;
pub mod disk;
mod error;
mod fields;
mod index;
pub mod json;
mod manifest;
pub mod names;
mod signed;
pub mod sources;
pub mod store;

pub use archive::{ArchiveKind, archive_files, archive_names};
pub use error::Error;
pub use index::{Build, Index, SignedFile, Sources, Update};
pub use manifest::{File, Manifest, SourcesKind, SourcesManifest};
pub use signed::{Signature, signed_content};

pub const INDEX_FORMAT: &str = "telegram-loom-index-v1";
pub const UPDATE_FORMAT: &str = "telegram-loom-update-v1";
pub const SOURCES_FORMAT: &str = "telegram-loom-sources-v1";

pub const MAX_ARCHIVE: usize = 16 << 20;
pub const MAX_INDEX: usize = 1 << 20;
pub const MAX_MANIFEST: usize = 1 << 20;
pub const MAX_BUILDS: usize = 256;
pub const MAX_FILES: usize = 1024;
pub const MAX_FILE: usize = 2 << 20;
pub const MAX_UNPACKED: usize = 32 << 20;
pub const MAX_SOURCE_FILES: usize = 4096;
pub const MAX_SOURCE_PATH: usize = 240;
pub const MAX_SCREEN_ID: usize = 96;
pub const MAX_SKINS: usize = 32;
pub const MAX_SKIN: usize = 2 << 20;
pub const MAX_STRINGS: usize = 4096;
pub const MAX_STRING_KEY: usize = 256;
pub const MAX_STRING_VALUE: usize = 8192;
