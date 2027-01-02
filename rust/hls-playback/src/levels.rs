/// A quality of the video.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Level {
    /// The smaller side of the picture.
    pub key: i64,
    pub height: i64,
    /// Bits a second.
    pub bandwidth: i64,
}

/// The quality that a video starts with: the one nearest to what the user picked, the lower of two equally near. Without
/// a pick it is the smallest of at least 600, else the smallest. The chat loads the same one ahead.
pub fn quality(keys: &[i64], picked: Option<i64>) -> Option<i64> {
    let keys = keys.iter().copied();
    match picked {
        Some(picked) => keys.min_by_key(|&key| (key.abs_diff(picked), key)),
        None => keys.clone().filter(|&key| key >= 600).min().or(keys.min()),
    }
}

/// The level of the first segment: the highest one whose opening is on disk, else the one that suits the network.
pub fn start_level(top: usize, suitable: usize, is_opening_on_disk: impl Fn(usize) -> bool) -> usize {
    (0..=top).rev().find(|&level| is_opening_on_disk(level)).unwrap_or(suitable.min(top))
}
