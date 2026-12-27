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
    SPACE_CHECK_INTERVAL, Settings, VIEWER_FILE_NAME, chunk_count, remove_leftover_partials, required_space, write,
};
pub use job::{Outcome, create_staging, run, sweep_staging};
pub use password::new_password;
pub use temporary::{Random, Temporary};
