use super::chains::{Chain, Chains, Edge};
use super::sorter::{Placed, Sorter, is_many};
use crate::number::{least, most};

pub const STEP: usize = 4;
const LONGEST: usize = 64 + STEP;
const DENSE_TRACKS: usize = 4096;
const TRACKS_PER_PIXEL: usize = 4;

#[derive(Clone, Copy, Debug)]
pub struct Track {
    pub chain: Chain,
    pub low: u32,
    pub high: u32,
    pub rest: u32,
    middle: f32,
    pub column: u32,
    pub from: u8,
    pub to: u8,
}

impl Placed for Track {
    #[inline(always)]
    fn x(&self) -> f64 {
        self.middle.into()
    }
}

impl Track {
    #[inline(always)]
    fn trace<const LINES: usize>(
        &mut self,
        edges: &[Edge],
        width: f64,
        start: u32,
        heights: &[f64; LONGEST],
        mut column: Option<&mut [f64]>,
    ) {
        let edges = &edges[self.chain.edge as usize..];
        let done = edges.iter().take_while(|edge| edge.last <= start).count();
        self.chain.edge += done as u32;
        let from = self.chain.first.saturating_sub(start) as usize;
        let to = ((self.chain.last - start) as usize).min(LINES);
        (self.from, self.to) = (from as u8, to as u8);
        let edge = &edges[done];
        if edge.slope == 0.0 && edge.last - start >= to as u32 {
            let x = edge.crossing(heights[from], width);
            if let Some(column) = column {
                column[from..to].fill(x);
            }
            (self.low, self.high, self.middle) = (x as u32, x as u32, (x + x) as f32);
            return;
        }
        let (mut line, mut low, mut high) = (from, width, 0.0);
        for edge in &edges[done..] {
            let (first, end) = (line, ((edge.last - start) as usize).min(to));
            let ends = if let Some(column) = column.as_deref_mut() {
                if edge.slope == 0.0 {
                    let x = edge.crossing(heights[first], width);
                    column[first..end].fill(x);
                    [x, x]
                } else {
                    let x0 = edge.crossing(heights[first], width);
                    let x1 = edge.crossing(heights[end - 1], width);
                    let inside = x0 > 0.0 && x0 < width && x1 > 0.0 && x1 < width;
                    if inside {
                        while line < end {
                            let h = &heights[line & 63..][..STEP];
                            let dst = &mut column[line..line + STEP];
                            for k in 0..STEP {
                                dst[k] = edge.crossing_unclamped(h[k]);
                            }
                            line += STEP;
                        }
                    } else {
                        while line < end {
                            let h = &heights[line & 63..][..STEP];
                            let dst = &mut column[line..line + STEP];
                            for k in 0..STEP {
                                dst[k] = edge.crossing(h[k], width);
                            }
                            line += STEP;
                        }
                    }
                    [x0, x1]
                }
            } else {
                [edge.crossing(heights[first], width), edge.crossing(heights[end - 1], width)]
            };
            low = least(low, least(ends[0], ends[1]));
            high = most(high, most(ends[0], ends[1]));
            line = end;
            if line == to {
                break;
            }
        }
        (self.low, self.high, self.middle) = (low as u32, high as u32, (low + high) as f32);
    }
}

#[derive(Clone, Debug)]
pub struct Tracks<const LINES: usize> {
    width: f64,
    row: usize,
    next: usize,
    pub tracks: Vec<Track>,
    sorter: Sorter<Track>,
    pub columns: Columns<LINES>,
}

impl<const LINES: usize> Tracks<LINES> {
    const TALL: usize = LINES.next_multiple_of(STEP) + STEP;
    const HEIGHTS: [f64; LONGEST] = {
        let (mut heights, mut line) = ([0.0; LONGEST], 0);
        while line < LONGEST {
            heights[line] = (line as f64 + 0.5) / LINES as f64;
            line += 1;
        }
        heights
    };

    pub fn new(width: usize) -> Self {
        Self {
            width: width as f64,
            row: 0,
            next: 0,
            tracks: Vec::new(),
            sorter: Sorter::new(),
            columns: Columns { values: Vec::new() },
        }
    }

    pub fn start(&mut self) {
        self.tracks.clear();
        (self.row, self.next) = (0, 0);
    }

    pub fn next_row(&mut self, chains: &Chains<LINES>) -> Option<usize> {
        if self.tracks.iter().all(|track| track.chain.last as usize <= self.row * LINES) {
            self.row = chains.chains.get(self.next)?.first as usize / LINES;
        }
        let row = self.row;
        self.row += 1;
        let start = (row * LINES) as u32;
        let end = start + LINES as u32;
        self.tracks.retain(|track| track.chain.last > start);
        let kept = self.tracks.len();
        while let Some(chain) = chains.chains.get(self.next).filter(|chain| chain.first < end) {
            self.tracks.push(Track { chain: *chain, low: 0, high: 0, rest: 0, middle: 0.0, column: 0, from: 0, to: 0 });
            self.next += 1;
        }
        let heights = Self::heights(row);
        if self.is_dense() {
            for track in &mut self.tracks {
                track.trace::<LINES>(&chains.edges, self.width, start, &heights, None);
            }
        } else {
            self.columns.trace(&mut self.tracks, &chains.edges, self.width, start, &heights);
        }
        let is_wild = is_many(self.tracks.len() - kept);
        self.sorter.sort(&mut self.tracks, is_wild);
        let mut rest = u32::MAX;
        for track in self.tracks.iter_mut().rev() {
            rest = rest.min(track.low);
            track.rest = rest;
        }
        Some(row)
    }

    pub fn repeated_rows(&mut self, chains: &Chains<LINES>) -> std::ops::Range<usize> {
        let start = self.row;
        let mut end = chains.chains.get(self.next).map_or(usize::MAX, |chain| chain.first as usize / LINES);
        for track in &self.tracks {
            let edge = &chains.edges[track.chain.edge as usize];
            if end <= start || track.from != 0 || edge.slope != 0.0 {
                return start..start;
            }
            end = end.min(edge.last as usize / LINES);
        }
        self.row = end.max(start);
        start..self.row
    }

    #[cfg(test)]
    pub fn kept(&self) -> usize {
        self.tracks.capacity() + self.columns.values.capacity()
    }

    pub fn is_dense(&self) -> bool {
        self.tracks.len() > DENSE_TRACKS && self.tracks.len() / TRACKS_PER_PIXEL >= self.width as usize
    }

    pub fn heights(row: usize) -> [f64; LONGEST] {
        let mut heights = Self::HEIGHTS;
        for height in &mut heights[..Self::TALL] {
            *height += row as f64;
        }
        heights
    }
}

#[derive(Clone, Debug)]
pub struct Columns<const LINES: usize> {
    values: Vec<f64>,
}

impl<const LINES: usize> Columns<LINES> {
    const TALL: usize = Tracks::<LINES>::TALL;

    #[inline]
    pub fn trace(&mut self, tracks: &mut [Track], edges: &[Edge], width: f64, start: u32, heights: &[f64; LONGEST]) {
        if self.values.len() < tracks.len() * Self::TALL {
            self.values.resize(tracks.len() * Self::TALL, 0.0);
        }
        let columns = self.values.chunks_exact_mut(Self::TALL);
        for (index, (track, column)) in tracks.iter_mut().zip(columns).enumerate() {
            track.column = index as u32;
            track.trace::<LINES>(edges, width, start, heights, Some(column));
        }
    }

    #[inline(always)]
    pub fn column(&self, track: &Track) -> &[f64] {
        &self.values[track.column as usize * Self::TALL..][..Self::TALL]
    }

    #[inline(always)]
    pub fn crossing(&self, column: u32, line: usize) -> f64 {
        self.values[column as usize * Self::TALL + line]
    }
}

#[cfg(test)]
mod tests {
    use super::{Chains, Tracks};
    use crate::path::Contours;

    #[test]
    fn an_empty_gap_is_skipped_in_one_step() {
        let mut contours = Contours::new();
        for y in [0.0, 16_383.0] {
            contours.push([[0.0, y], [1.0, y], [1.0, y + 1.0], [0.0, y + 1.0]]);
        }
        let mut chains = Chains::<16>::new(16_384);
        assert_eq!(chains.take(&contours), 8);
        let mut tracks = Tracks::new(1);
        assert_eq!(tracks.next_row(&chains), Some(0));
        assert_eq!(tracks.next_row(&chains), Some(16_383));
        assert_eq!(tracks.next_row(&chains), None);
    }
}
