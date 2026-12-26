use crate::number::least;
use crate::path::Contours;
use std::ops::Range;

const SHORT: usize = 8;
const BAND: usize = 2048;
const MAX_DIMENSION: usize = 1 << 25;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Rule {
    #[default]
    NonZero,
    EvenOdd,
}

#[derive(Clone, Copy, Debug)]
struct Edge {
    top: f64,
    x: f64,
    slope: f64,
    place: f64,
    first: u32,
    last: u32,
    winding: i32,
}

impl Edge {
    fn crossing(&self, y: f64) -> f64 {
        self.x + (y - self.top) * self.slope
    }
}

#[derive(Clone, Copy, Debug, Default)]
struct Crossing {
    x: f64,
    cell: u32,
    winding: i32,
}

#[derive(Clone, Copy, Debug, Default)]
struct List {
    start: usize,
    end: usize,
}

#[derive(Clone, Copy, Debug)]
struct Stretch {
    start: usize,
    end: usize,
    cover: Option<f32>,
}

#[derive(Clone, Copy, Debug, Default)]
struct Cell {
    part: f32,
    leaves: i16,
    enters: i16,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Part<'a> {
    Even { start: usize, end: usize, cover: f32 },
    Cells { start: usize, covers: &'a [f32] },
}

#[derive(Clone, Copy, Debug)]
pub struct Row<'a> {
    pub row: usize,
    pub start: usize,
    pub end: usize,
    stretches: &'a [Stretch],
    covers: &'a [f32],
}

impl<'a> Row<'a> {
    pub fn columns(&self) -> Range<usize> {
        self.start..self.end
    }

    pub fn parts(&self) -> impl Iterator<Item = Part<'a>> {
        let Self { start, end, stretches, covers, .. } = *self;
        stretches.iter().filter_map(move |stretch| {
            let (start, end) = (stretch.start.max(start), stretch.end.min(end));
            (start < end).then(|| match stretch.cover {
                Some(cover) => Part::Even { start, end, cover },
                None => Part::Cells { start, covers: &covers[start..end] },
            })
        })
    }
}

#[derive(Clone, Debug)]
pub struct Coverage<const LINES: usize> {
    width: usize,
    height: usize,
    rule: Rule,
    edges: Vec<Edge>,
    active: Vec<Edge>,
    counts: Vec<u32>,
    lists: Vec<List>,
    crossings: Vec<Crossing>,
    cells: Vec<Cell>,
    marks: Vec<u64>,
    covers: Vec<f32>,
    stretches: Vec<Stretch>,
    first: u32,
}

impl<const LINES: usize> Coverage<LINES> {
    pub fn new(width: usize, height: usize) -> Self {
        const { assert!(LINES.is_power_of_two() && LINES <= 64) };
        let (width, height) = if width > MAX_DIMENSION { (0, 0) } else { (width, height) };
        Self {
            width,
            height: height.min(MAX_DIMENSION),
            rule: Rule::NonZero,
            edges: Vec::new(),
            active: Vec::new(),
            counts: Vec::new(),
            lists: Vec::new(),
            crossings: Vec::new(),
            cells: vec![Cell::default(); width + 1],
            marks: vec![0; width / 64 + 1],
            covers: vec![0.0; width + 1],
            stretches: Vec::new(),
            first: 0,
        }
    }

    pub fn take(&mut self, contours: &Contours, rule: Rule) -> usize {
        let height = self.height as f64;
        let limit = height * LINES as f64;
        let line = |y: f64| {
            let place = least(y * LINES as f64 - 0.5, limit);
            let line = place as u32;
            line + u32::from(f64::from(line) < place)
        };
        let (mut rows, mut start, mut end) = (0, u32::MAX, 0);
        self.rule = rule;
        self.edges.clear();
        for polygon in contours.iter() {
            let Some(last) = polygon.last() else { continue };
            if !polygon.iter().all(|point| point[0].is_finite() && point[1].is_finite()) {
                continue;
            }
            let mut from = *last;
            for &to in polygon {
                let (high, low, winding) = if from[1] < to[1] { (from, to, 1) } else { (to, from, -1) };
                from = to;
                if high[1] == low[1] || low[1] <= 0.0 || high[1] >= height {
                    continue;
                }
                rows += (low[1].min(height) - high[1].max(0.0)) as usize + 1;
                let (first, last) = (line(high[1]), line(low[1]));
                if first < last {
                    let slope = (low[0] - high[0]) / (low[1] - high[1]);
                    (start, end) = (start.min(first), end.max(last));
                    self.edges.push(Edge { top: high[1], x: high[0], slope, place: 0.0, first, last, winding });
                }
            }
        }
        self.first = start.min(end) / LINES as u32 * LINES as u32;
        self.counts.clear();
        self.counts.resize((end - self.first) as usize + 1, 0);
        for edge in &self.edges {
            let mut add = |line: u32, change: u32| {
                let count = &mut self.counts[(line - self.first) as usize];
                *count = count.wrapping_add(change);
            };
            add(edge.first, 1);
            add(edge.last, u32::MAX);
        }
        let (mut count, mut sum) = (0u32, 0);
        for value in &mut self.counts {
            count = count.wrapping_add(*value);
            *value = count;
            sum += count as usize;
        }
        if sum > BAND {
            self.edges.sort_unstable_by_key(|edge| edge.first);
        }
        rows
    }

    pub fn rows(&mut self) -> Rows<'_, LINES> {
        self.active.clear();
        Rows { next: 0, line: 0, band: 0..0, coverage: self }
    }
}

#[derive(Debug)]
pub struct Rows<'a, const LINES: usize> {
    coverage: &'a mut Coverage<LINES>,
    next: usize,
    line: usize,
    band: Range<usize>,
}

impl<const LINES: usize> Rows<'_, LINES> {
    pub fn next_row(&mut self) -> Option<Row<'_>> {
        loop {
            let row = self.line / LINES;
            let end = (row + 1) * LINES;
            let (mut left, mut right) = (u32::MAX, 0);
            while self.line < end {
                if self.line == self.band.end && !self.fill() {
                    break;
                }
                let stop = end.min(self.band.end);
                let lists = self.line - self.band.start..stop - self.band.start;
                let sides = match self.coverage.rule {
                    Rule::EvenOdd => self.coverage.spans::<1>(lists),
                    Rule::NonZero => self.coverage.spans::<-1>(lists),
                };
                (left, right) = (left.min(sides.0), right.max(sides.1));
                self.line = stop;
            }
            if left < right {
                self.coverage.sweep(left as usize, right as usize);
                let Coverage { width, stretches, covers, first, .. } = &*self.coverage;
                let (row, start, end) = (*first as usize / LINES + row, left as usize, (right as usize).min(*width));
                return Some(Row { row, start, end, stretches, covers });
            }
            if self.line >= self.coverage.counts.len() {
                return None;
            }
        }
    }

    fn fill(&mut self) -> bool {
        let Coverage { width, edges, active, counts, lists, crossings, first, .. } = &mut *self.coverage;
        let start = self.band.end;
        let mut count = 0;
        lists.clear();
        for more in &counts[start..] {
            let end = count + *more as usize;
            if count > 0 && end > BAND {
                break;
            }
            lists.push(List { start: count, end: count });
            count = end;
        }
        if lists.is_empty() {
            return false;
        }
        self.band = start..start + lists.len();
        if crossings.len() < count {
            crossings.resize(count, Crossing::default());
        }
        let (from, to) = (*first + self.band.start as u32, *first + self.band.end as u32);
        active.retain(|edge| edge.last > from);
        let more = edges[self.next..].iter().take_while(|edge| edge.first < to).count();
        active.extend_from_slice(&edges[self.next..self.next + more]);
        self.next += more;
        let width = *width as f64;
        let height = |line: u32| (f64::from(line as i32) + 0.5) * (1.0 / LINES as f64);
        for edge in &mut *active {
            edge.place = place(edge.crossing(height(edge.first.max(from))), width);
        }
        active.sort_unstable_by(|first, second| first.place.total_cmp(&second.place));
        for edge in &*active {
            let start = edge.first.max(from);
            let lists = &mut lists[(start - from) as usize..(edge.last.min(to) - from) as usize];
            for (list, line) in lists.iter_mut().zip(start..) {
                let x = place(edge.crossing(height(line)), width);
                let mut at = list.end;
                list.end += 1;
                while at > list.start && crossings[at - 1].x > x {
                    crossings[at] = crossings[at - 1];
                    at -= 1;
                }
                crossings[at] = Crossing { x, cell: x as u32, winding: edge.winding };
            }
        }
        true
    }
}

impl<const LINES: usize> Coverage<LINES> {
    fn spans<const MASK: i32>(&mut self, lists: Range<usize>) -> (u32, u32) {
        let Self { lists: all, crossings, cells, marks, .. } = self;
        let (mut left, mut right) = (u32::MAX, 0);
        for list in &all[lists] {
            let mut crossings = crossings[list.start..list.end].iter();
            let Some(mut from) = crossings.next() else { continue };
            let mut state = from.winding & MASK;
            for crossing in crossings {
                let Crossing { x, cell, winding } = *crossing;
                if state != 0 && x > from.x {
                    left = left.min(from.cell);
                    right = right.max(cell + 1);
                    let start = &mut cells[from.cell as usize];
                    marks[from.cell as usize / 64] |= 1 << (from.cell % 64);
                    if from.cell == cell {
                        start.part += (x - from.x) as f32;
                    } else {
                        start.part += (f64::from(from.cell) + 1.0 - from.x) as f32;
                        start.enters += 1;
                        let end = &mut cells[cell as usize];
                        marks[cell as usize / 64] |= 1 << (cell % 64);
                        end.part += (x - f64::from(cell)) as f32;
                        end.leaves += 1;
                    }
                }
                state = (state + winding) & MASK;
                from = crossing;
            }
        }
        (left, right)
    }

    fn sweep(&mut self, left: usize, right: usize) {
        let Self { width, cells, marks, covers, stretches, .. } = self;
        let share = 1.0 / LINES as f32;
        let (mut level, mut at, mut open) = (0i32, left, left);
        stretches.clear();
        for (index, mark) in marks.iter_mut().enumerate().take(right / 64 + 1).skip(left / 64) {
            let mut mark = std::mem::take(mark);
            while mark != 0 {
                let start = index * 64 + mark.trailing_zeros() as usize;
                mark |= mark - 1;
                let end = index * 64 + mark.trailing_ones() as usize;
                mark &= mark.wrapping_add(1);
                if start - at > SHORT || level == 0 && start > at {
                    stretches.push(Stretch { start: open, end: at, cover: None });
                    if level != 0 {
                        stretches.push(Stretch { start: at, end: start, cover: Some(level as f32 * share) });
                    }
                    open = start;
                } else {
                    covers[at..start].fill(level as f32 * share);
                }
                for (cover, cell) in covers[start..end].iter_mut().zip(&mut cells[start..end]) {
                    level -= i32::from(cell.leaves);
                    *cover = (cell.part + level as f32) * share;
                    level += i32::from(cell.enters);
                    *cell = Cell::default();
                }
                at = end;
            }
        }
        stretches.push(Stretch { start: open, end: at.min(*width), cover: None });
    }
}

fn place(x: f64, width: f64) -> f64 {
    let x = if x < width { x } else { width };
    if x > 0.0 { x } else { 0.0 }
}
