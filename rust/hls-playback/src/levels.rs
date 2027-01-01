// Ported with the Swift from hls.js v1.7.3 (src/controller/level-controller.ts),
// Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

const PRELOAD_QUALITY: i64 = 600;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Level {
    /// The shorter side of the picture, which names the quality everywhere in the app.
    pub key: i64,
    pub height: i64,
    /// Bits a second: the size of the file over the length of the video.
    pub bandwidth: i64,
}

/// The places of the levels from the smallest picture to the largest. Every level index in the crate is a place in
/// this order.
pub fn order(levels: &[Level]) -> Vec<usize> {
    let mut places: Vec<usize> = (0..levels.len()).collect();
    places.sort_by_key(|&place| (levels[place].height, levels[place].bandwidth));
    places
}

/// The quality that the chat loads ahead and that a video starts with.
pub fn preload_quality(keys: &[i64]) -> Option<i64> {
    keys.iter().copied().filter(|&key| key >= PRELOAD_QUALITY).min().or_else(|| keys.iter().copied().min())
}

/// The level that the user chose, else the highest one whose opening is on disk, else the one that suits the measured
/// network, else the one that the chat loads ahead.
pub fn start_level(
    top: usize,
    preload: usize,
    manual: Option<usize>,
    estimated: Option<usize>,
    is_opening_on_disk: impl Fn(usize) -> bool,
) -> usize {
    manual
        .or_else(|| (0..=top).rev().find(|&level| is_opening_on_disk(level)))
        .unwrap_or_else(|| estimated.unwrap_or(preload).min(top))
}
