// Ported with the Swift from hls.js v1.7.3 (src/utils/buffer-helper.ts, src/controller/buffer-controller.ts),
// Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

use std::ops::Range;

/// A shorter gap counts as buffered: the player plays through it.
pub const MAX_HOLE: f64 = 0.2;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct Key {
    pub level: usize,
    pub index: usize,
}

/// A segment in the player, at the times that its own samples give.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Part {
    pub key: Key,
    pub start: f64,
    pub end: f64,
}

/// The parts that the player has, by start. Equal starts keep the order in which they came.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Buffer {
    parts: Vec<Part>,
}

impl Buffer {
    pub fn parts(&self) -> &[Part] {
        &self.parts
    }

    pub fn insert(&mut self, part: Part) {
        if !part.start.is_finite() || !part.end.is_finite() {
            return;
        }
        self.parts.retain(|known| known.key != part.key);
        let place = self.parts.partition_point(|known| known.start <= part.start);
        self.parts.insert(place, part);
    }

    pub fn contains(&self, key: Key) -> bool {
        self.parts.iter().any(|part| part.key == key)
    }

    /// What plays without a stop.
    pub fn runs(&self) -> impl Iterator<Item = Range<f64>> + '_ {
        let mut parts = self.parts.iter().filter(|part| part.end > part.start).peekable();
        std::iter::from_fn(move || {
            let first = parts.next()?;
            let mut end = first.end;
            while let Some(next) = parts.next_if(|next| next.start - end < MAX_HOLE) {
                end = end.max(next.end);
            }
            Some(first.start..end)
        })
    }

    pub fn run_at(&self, position: f64) -> Option<Range<f64>> {
        self.runs().find(|run| position + MAX_HOLE >= run.start && position < run.end)
    }

    pub fn end_from(&self, position: f64) -> Option<f64> {
        self.run_at(position).map(|run| run.end)
    }

    pub fn length_from(&self, position: f64) -> f64 {
        self.end_from(position).map_or(0.0, |end| (end - position).max(0.0))
    }

    /// The part on screen. Where two overlap it is the one that starts later.
    pub fn part_at(&self, position: f64) -> Option<&Part> {
        self.parts.iter().rfind(|part| part.start <= position && position < part.end)
    }

    pub(crate) fn remove(&mut self, is_removed: impl Fn(&Part) -> bool) -> Vec<Key> {
        self.parts.extract_if(.., |part| is_removed(part)).map(|part| part.key).collect()
    }

    pub fn remove_all(&mut self) -> Vec<Key> {
        self.remove(|_| true)
    }

    pub fn remove_ahead(&mut self, position: f64) -> Vec<Key> {
        self.remove(|part| part.end > position)
    }

    /// Removes what was played long ago. The border moves once in a segment and not with every step of the playhead.
    pub fn trim(&mut self, position: f64, segment_duration: f64, kept: f64) -> Vec<Key> {
        if segment_duration <= 0.0 || !segment_duration.is_finite() {
            return Vec::new();
        }
        let border = (position / segment_duration).floor() * segment_duration - kept.max(segment_duration);
        if border <= 0.0 { Vec::new() } else { self.remove(|part| part.end <= border) }
    }
}

/// What the bar under the video shows as loaded, in milliseconds, and the length of the video. The gaps that the player
/// plays through are not seen. Nothing when the length is not known.
pub fn bar(parts: &[Part], duration: Option<f64>) -> Option<(Vec<Range<i64>>, i64)> {
    let duration = duration.filter(|seconds| *seconds >= 0.0 && seconds * 1000.0 < i64::MAX as f64)?;
    let mut ranges: Vec<Range<i64>> = Vec::new();
    for part in parts {
        let (start, end) = ((part.start - MAX_HOLE).max(0.0), (part.end + MAX_HOLE).min(duration));
        let (start, end) = ((start * 1000.0) as i64, (end * 1000.0) as i64);
        match ranges.last_mut() {
            _ if start >= end => {}
            Some(last) if start <= last.end => last.end = last.end.max(end),
            _ => ranges.push(start..end),
        }
    }
    Some((ranges, (duration * 1000.0) as i64))
}
