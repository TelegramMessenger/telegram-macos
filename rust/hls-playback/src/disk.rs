use std::ops::Range;

/// The bytes of one file that are on disk. Until the app says what is there, nothing counts as being there.
#[derive(Clone, Debug, Default)]
pub struct Disk {
    ranges: Option<Vec<Range<i64>>>,
}

pub fn count(ranges: &[Range<i64>]) -> i64 {
    ranges.iter().map(|range| range.end - range.start).sum()
}

impl Disk {
    pub fn is_known(&self) -> bool {
        self.ranges.is_some()
    }

    /// The ranges go by start and do not touch.
    pub fn set(&mut self, ranges: Vec<Range<i64>>) {
        self.ranges = Some(ranges);
    }

    /// The pieces of `range` that are not on disk.
    pub fn missing(&self, range: &Range<i64>) -> Vec<Range<i64>> {
        let known = self.ranges.as_deref().unwrap_or_default();
        let mut pieces = Vec::new();
        let mut start = range.start;
        for known in &known[known.partition_point(|known| known.end <= range.start)..] {
            if known.start >= range.end {
                break;
            }
            if known.start > start {
                pieces.push(start..known.start);
            }
            start = known.end;
        }
        if start < range.end {
            pieces.push(start..range.end);
        }
        pieces
    }

    pub fn missing_bytes(&self, range: &Range<i64>) -> i64 {
        count(&self.missing(range))
    }

    pub fn holds(&self, range: &Range<i64>) -> bool {
        self.missing(range).is_empty()
    }
}
