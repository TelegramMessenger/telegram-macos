#![forbid(unsafe_code)]

mod canonical;
mod clusters;
mod decompositions;
mod numbers;
mod properties;
mod scripts;
mod word_data;
mod word_ranges;
pub use word_ranges::{TimedWord, cloud_words, search_tokens, word_ranges};

pub use canonical::{canonical, composed, follows_a_part, is_same};
pub use clusters::{cluster_end, combining_class, extends_the_last, joins_the_last, joins_the_next};
pub use numbers::is_number;
pub use scripts::shifted;
