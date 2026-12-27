#![forbid(unsafe_code)]

mod canonical;
mod clusters;
mod decompositions;
mod numbers;
mod properties;

pub use canonical::{canonical, composed, follows_a_part, is_same};
pub use clusters::{cluster_end, combining_class, extends_the_last, joins_the_last, joins_the_next};
pub use numbers::is_number;
