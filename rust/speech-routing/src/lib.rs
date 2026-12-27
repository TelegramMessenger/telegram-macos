#![forbid(unsafe_code)]

mod codes;
mod policy;
mod routing;
mod silence;
mod verdict;

pub use codes::{labels, language_code, ordered, resolve};
pub use policy::{allows_download, should_refresh};
pub use routing::{Route, Routing};
pub use silence::speech_only;
pub use verdict::{CaptionSelection, Verdict};
