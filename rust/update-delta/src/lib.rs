#![forbid(unsafe_code)]

mod ahead;
mod archive;
mod bzip2;
mod limits;
mod patch;
mod table;
mod walk;

pub use archive::{
    Data, DeltaArchive, DeltaFailure, DeltaTable, Encoding, Entry, Kind, Style, read_bzip2,
};
pub use bzip2::{Bzip2Decoder, Bzip2Error};
pub use limits::{DeltaLimits, is_safe_name, output_within_limits};
pub use patch::{BinaryPatch, PatchError};
