use crate::{NotAscii, ascii, larger, smaller};
use std::collections::HashMap;

const PILL_HEIGHT: f64 = 46.0;
const FOLLOW_ANCHOR: f64 = 0.4;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Run {
    pub first: i64,
    pub last: i64,
    pub top: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Placement {
    pub top: f64,
    pub ordinal: i64,
    pub follow: f64,
}

/// The table of one version of the feed. `run` in the answers is the index in the runs
/// that were given, so the caller keeps their keys.
#[derive(Clone, Debug)]
pub struct Runs<'a> {
    pub version: i64,
    runs: Vec<Run>,
    ordinals: HashMap<&'a str, i64>,
    post_count: i64,
    row_height: f64,
}

impl<'a> Runs<'a> {
    /// `Ok(None)` where Swift's initialiser answers nil.
    pub fn new(
        version: i64,
        runs: Vec<Run>,
        identities: &[Option<&'a str>],
        post_count: i64,
        row_height: f64,
    ) -> Result<Option<Self>, NotAscii> {
        if runs.is_empty() || post_count <= 0 {
            return Ok(None);
        }
        let mut ordinals = HashMap::with_capacity(identities.len());
        for (index, identity) in identities.iter().enumerate() {
            if let Some(identity) = identity {
                ordinals.entry(ascii(identity)?).or_insert(index as i64);
            }
        }
        Ok(Some(Self { version, runs, ordinals, post_count, row_height }))
    }

    fn run_of(&self, ordinal: i64) -> Option<usize> {
        let (mut low, mut high) = (0, self.runs.len());
        while low < high {
            let middle = (low + high) / 2;
            if self.runs[middle].first <= ordinal {
                low = middle + 1;
            } else {
                high = middle;
            }
        }
        let index = low.checked_sub(1)?;
        (ordinal <= self.runs[index].last).then_some(index)
    }

    pub fn run(&self, identity: &str) -> Result<Option<usize>, NotAscii> {
        Ok(self.ordinals.get(ascii(identity)?).and_then(|&ordinal| self.run_of(ordinal)))
    }

    pub fn placement(&self, identity: &str, fraction: f64) -> Result<Option<Placement>, NotAscii> {
        let Some(&ordinal) = self.ordinals.get(ascii(identity)?) else { return Ok(None) };
        let Some(index) = self.run_of(ordinal) else { return Ok(None) };
        let position = ordinal as f64 + smaller(1.0, larger(0.0, fraction));
        let first = self.runs[index].first as f64;
        let following = self.runs.get(index + 1);
        let next = following.map_or(self.post_count as f64, |run| run.first as f64);
        let t = if next > first { smaller(1.0, larger(0.0, (position - first) / (next - first))) } else { 0.0 };
        let top = self.runs[index].top;
        let next_top = following.map_or(top + self.row_height, |run| run.top);
        Ok(Some(Placement { top, ordinal, follow: top + t * (next_top - top) }))
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Edge {
    Above,
    Below,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Viewport {
    top: f64,
    bottom: f64,
    limit: f64,
}

impl Viewport {
    pub fn new(offset: f64, height: f64, top_inset: f64, bottom_inset: f64, content_height: f64) -> Option<Self> {
        let shown = height - top_inset - bottom_inset;
        (shown > 0.0).then(|| Self { top: offset, bottom: offset + shown, limit: larger(0.0, content_height - height) })
    }

    pub fn follow_offset(&self, placement: &Placement) -> f64 {
        let wanted = placement.follow + PILL_HEIGHT / 2.0 - (self.bottom - self.top) * FOLLOW_ANCHOR;
        smaller(larger(0.0, wanted), self.limit)
    }

    pub fn edge(&self, placement: &Placement) -> Option<Edge> {
        let middle = placement.top + PILL_HEIGHT / 2.0;
        if middle < self.top {
            Some(Edge::Above)
        } else if middle > self.bottom {
            Some(Edge::Below)
        } else {
            None
        }
    }
}
