#![forbid(unsafe_code)]

mod aes;
mod base64;
mod chunks;
mod error;
mod export;
mod files;
mod index;
mod job;
mod password;
mod queue;
mod scan;
mod seal;
mod sha256;
mod temporary;
mod wipe;
mod writer;

pub use error::Error;
pub use export::{
    DATA_FOLDER_NAME, DEFAULT_CHUNK_SIZE, DEFAULT_ITERATIONS, Host, LARGEST_CHUNK_SIZE, NAME_PREFIX, SAFETY_MARGIN,
    SPACE_CHECK_INTERVAL, Settings, SyncFile, VIEWER_FILE_NAME, chunk_count, is_partial_name, remove_leftover_partials,
    remove_partial_if_stale, required_space, write, write_noting,
};
pub use files::{
    Lock, code as error_code, create as create_file, make_folder, open as open_file, regular_size, remove_folder,
    rename_to_a_new_name,
};
pub use index::page_html;
pub use job::{Outcome, create_staging, is_staging_name, run, sweep_staging};
pub use password::new_password;
pub use scan::{Item as ScannedItem, scan};
pub use seal::{
    EXPORT_ID, FILE_ID, NONCE, chunk_script, ctr_apply, derive_key_bytes, header, hexadecimal, hmac_sha256,
    password_check_bytes, seal_chunk,
};
pub use temporary::{Random, Temporary};
