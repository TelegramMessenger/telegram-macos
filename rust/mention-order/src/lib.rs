#![forbid(unsafe_code)]

mod members;
mod suggestions;
mod prepared;
pub use prepared::map_prepared;

pub use members::{Labels, Member, Name, ordered};
pub use suggestions::{Candidate, Kind, Search, Source, commands, hashtags, mentions, searched_mentions};

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Refusal {
    NameNeedsNormalization,
    NonAsciiPrefix,
}
