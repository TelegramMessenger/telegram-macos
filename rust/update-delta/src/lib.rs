#![forbid(unsafe_code)]

mod ahead;
mod archive;
mod bzip2;
mod limits;
mod patch;
mod table;
mod walk;

pub use archive::{DeltaArchive, DeltaFailure, Encoding, Entry, Kind, Style, expand_bzip2_exact};
pub use bzip2::{Bzip2Decoder, Bzip2Error};
pub use limits::{DeltaLimits, is_safe_name, output_within_limits};
pub use patch::{BinaryPatch, PatchError};

pub fn is_valid_table(bytes: &[u8]) -> bool {
    table::Table::parse(bytes).is_some()
}
