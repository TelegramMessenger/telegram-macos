use crate::larger;
use std::cmp::Ordering;
use std::ops::Range;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct InvalidViewport;

#[derive(Clone, Copy, Debug)]
pub struct Row {
    pub key: i64,
    pub top: f64,
    pub bottom: f64,
}

pub struct Viewport {
    top: f64,
    height: f64,
    velocity: f64,
}

fn ordered(mut scores: Vec<(i64, f64)>) -> Vec<i64> {
    scores.sort_by(|a, b| a.1.partial_cmp(&b.1).unwrap_or(Ordering::Equal));
    scores.into_iter().map(|(key, _)| key).collect()
}

fn prefetch_keys(scores: Vec<(i64, f64)>) -> Vec<i64> {
    if scores.len() < 16 {
        return ordered(scores);
    }
    let split = scores.windows(2).take_while(|pair| pair[0].1 > pair[1].1).count();
    let (mut above, below) = scores.split_at(split);
    if split == 0 || !below.is_sorted_by(|a, b| a.1 <= b.1) {
        return ordered(scores);
    }
    let mut keys = Vec::with_capacity(scores.len());
    for &(key, distance) in below {
        while let Some((&(previous, d), rest)) = above.split_last() {
            if d > distance {
                break;
            }
            keys.push(previous);
            above = rest;
        }
        keys.push(key);
    }
    keys.extend(above.iter().rev().map(|row| row.0));
    keys
}

impl Viewport {
    pub fn new(top: f64, height: f64, velocity: f64) -> Result<Self, InvalidViewport> {
        if !top.is_finite() || !height.is_finite() || !velocity.is_finite() || height < 0.0 {
            return Err(InvalidViewport);
        }
        Ok(Self { top, height, velocity })
    }

    pub fn bottom(&self) -> f64 {
        self.top + self.height
    }

    pub fn visible(&self) -> Option<Range<f64>> {
        (self.height > 0.0).then_some(self.top..self.bottom())
    }

    pub fn build(&self) -> Option<Range<f64>> {
        (self.height > 0.0).then_some(self.top - self.height / 2.0..self.top + self.height * 1.5)
    }

    pub fn kept(&self, dormant: bool) -> Option<Range<f64>> {
        if self.height <= 0.0 {
            return None;
        }
        if dormant {
            Some(self.top - self.height..self.top + self.height * 2.0)
        } else {
            Some(self.band(self.top - self.height * 4.0, self.top + self.height * 5.0))
        }
    }

    fn band(&self, start: f64, end: f64) -> Range<f64> {
        let lead = self.velocity.abs() * 0.35;
        if self.velocity >= 0.0 { start..end + lead } else { start - lead..end }
    }

    fn distance(&self, row: Row) -> f64 {
        let down = self.velocity >= 0.0;
        if row.bottom <= self.top {
            (self.top - row.bottom) * if down { 4.0 } else { 1.0 }
        } else if row.top >= self.bottom() {
            (row.top - self.bottom()) * if down { 1.0 } else { 4.0 }
        } else {
            -1.0
        }
    }

    pub fn is_near(&self, row: Row) -> bool {
        row.top < self.top + self.height * 2.0 && row.bottom > self.top - self.height
    }

    pub fn prefetch_order(&self, rows: &[Row], wants: impl Fn(i64) -> bool) -> Vec<i64> {
        let band = self.band(self.top - self.height * 2.0, self.bottom() + self.height * 2.0);
        let start = rows.partition_point(|row| row.bottom <= band.start);
        let scores = rows[start..]
            .iter()
            .take_while(|row| row.top < band.end)
            .filter(|row| wants(row.key))
            .map(|&row| (row.key, self.distance(row)))
            .collect();
        prefetch_keys(scores)
    }

    pub fn fill_order(&self, lazy: &[Row], stubbed: &[Row], waits: impl Fn(i64) -> bool) -> Vec<i64> {
        let mut scores = Vec::with_capacity(stubbed.len());
        for row in lazy {
            if row.bottom > self.top - self.height && row.top < self.bottom() + self.height {
                let gap = if self.velocity >= 0.0 { row.top - self.bottom() } else { self.top - row.bottom };
                scores.push((row.key, larger(-1.0, gap)));
            }
        }
        for &row in stubbed {
            if row.bottom > self.top - self.height * 2.0
                && row.top < self.bottom() + self.height * 2.0
                && !waits(row.key)
            {
                scores.push((row.key, self.distance(row)));
            }
        }
        prefetch_keys(scores)
    }
}

pub struct RowReach {
    pub build: Option<Range<f64>>,
    pub visible: Option<Range<f64>>,
    pub kept: Option<Range<f64>>,
    pub head_height: f64,
    pub leads_down: bool,
    prepared: Option<(Range<f64>, f64)>,
}

impl Default for RowReach {
    fn default() -> Self {
        Self { build: None, visible: None, kept: None, head_height: 0.0, leads_down: true, prepared: None }
    }
}

impl RowReach {
    pub fn prepare(&mut self, range: Range<f64>, now: f64) {
        self.prepared = Some((range, now + 10.0));
    }

    pub fn evicts(&self, top: f64, height: f64, now: f64) -> bool {
        let Some(kept) = self.kept.as_ref().filter(|_| top >= self.head_height) else { return false };
        if let Some((range, until)) = &self.prepared
            && now < *until
            && top + height > range.start
            && top < range.end
        {
            return false;
        }
        top + height < kept.start || top > kept.end
    }

    pub fn is_visible(&self, top: f64, height: f64) -> bool {
        self.visible.as_ref().is_some_and(|range| top < range.end && top + height > range.start)
    }

    pub fn is_outside_build(&self, top: f64, height: f64) -> bool {
        self.build.as_ref().is_some_and(|range| top + height < range.start || top > range.end)
    }

    pub fn build_distance(&self, top: f64, height: f64) -> f64 {
        let Some(build) = &self.build else { return 0.0 };
        let below = top > build.end;
        let gap = if below { top - build.end } else { build.start - (top + height) };
        if below == self.leads_down { gap } else { gap * 4.0 }
    }
}
