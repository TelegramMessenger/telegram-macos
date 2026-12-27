use super::Rule;
use super::chains::{Chains, Edge};
use super::row::{Row, Stretch};
use super::sorter::{Placed, Sorter, is_many};
use super::tracks::{Columns, STEP, Track, Tracks};
use super::wave::{Wave, cells, floors, parts};

const SHORT: usize = 8;
const GROUP: usize = 16;
const LEAVES: u32 = 0xFF;
const LEAVE: u32 = 1;
const ENTER: u32 = 1 << 8;
const TOUCH: u32 = 1 << 16;

#[derive(Clone, Copy, Debug, Default)]
struct Cell {
    part: f32,
    steps: u32,
}

impl Cell {
    #[inline(always)]
    fn enter(&mut self, part: f32) {
        self.part += part;
        self.steps += ENTER;
    }

    #[inline(always)]
    fn leave(&mut self, part: f32) {
        self.part += part;
        self.steps += LEAVE;
    }

    #[inline(always)]
    fn hold(&mut self, part: f64) {
        self.part += part as f32;
        self.steps |= if part > 0.0 { TOUCH } else { 0 };
    }
}

#[derive(Clone, Copy, Debug)]
struct Place {
    x: f64,
    index: u32,
    winding: i8,
    to: u8,
}

impl Placed for Place {
    #[inline(always)]
    fn x(&self) -> f64 {
        self.x
    }
}

#[derive(Clone, Debug)]
pub struct Sheet<const LINES: usize> {
    mask: i32,
    state: i32,
    states: Option<[i32; LINES]>,
    level: i32,
    at: usize,
    open: usize,
    left: usize,
    right: usize,
    waves: Vec<Wave<LINES>>,
    places: Vec<Place>,
    sorter: Sorter<Place>,
    cells: Vec<Cell>,
    covers: Vec<f32>,
    stretches: Vec<Stretch>,
}

impl<const LINES: usize> Sheet<LINES> {
    const SHARE: f32 = 1.0 / LINES as f32;

    pub fn new(width: usize) -> Self {
        Self {
            mask: 0,
            state: 0,
            states: None,
            level: 0,
            at: 0,
            open: 0,
            left: 0,
            right: 0,
            waves: vec![Wave::FLAT; GROUP],
            places: Vec::new(),
            sorter: Sorter::new(),
            cells: vec![Cell::default(); width + 1],
            covers: vec![0.0; width + 1],
            stretches: Vec::new(),
        }
    }

    pub fn set_rule(&mut self, rule: Rule) {
        self.mask = if rule == Rule::EvenOdd { 1 } else { -1 };
    }

    pub fn row(&self, row: usize) -> Row<'_> {
        Row { row, start: self.left, end: self.right, stretches: &self.stretches, covers: &self.covers }
    }

    pub fn fill(&mut self, tracks: &mut Tracks<LINES>, chains: &Chains<LINES>, row: usize) -> bool {
        let dense = tracks.is_dense();
        let mut rest = tracks.tracks.as_mut_slice();
        let columns = &mut tracks.columns;
        self.at = rest.first().map_or(0, |track| track.rest as usize);
        (self.state, self.states, self.level) = (0, None, 0);
        (self.open, self.left, self.right) = (self.at, usize::MAX, 0);
        self.stretches.clear();
        let width = self.cells.len() - 1;
        while let Some(first) = rest.first().filter(|track| (track.rest as usize) < width) {
            let (low, mut high, mut count) = (first.rest as usize, first.high, 1);
            while let Some(track) = rest.get(count).filter(|track| track.rest <= high) {
                high = high.max(track.high);
                count += 1;
            }
            let (cluster, after) = rest.split_at_mut(count);
            rest = after;
            self.skip(low);
            if dense && count <= GROUP {
                let heights = Tracks::<LINES>::heights(row);
                let start = (row * LINES) as u32;
                columns.trace(cluster, &chains.edges, width as f64, start, &heights);
            }
            match cluster {
                [track] if self.states.is_none() => self.single(track, columns),
                [first, second]
                    if self.state == 0
                        && self.states.is_none()
                        && first.from == second.from
                        && first.to == second.to
                        && first.chain.winding != second.chain.winding =>
                {
                    if low == high as usize {
                        self.single_column_pair(first, second, columns, low);
                        continue;
                    }
                    self.pair(first, second, columns);
                }
                _ if cluster.len() <= GROUP => self.group(cluster, columns),
                _ if dense => self.crowd::<true>(cluster, columns, &chains.edges, row),
                _ => self.crowd::<false>(cluster, columns, &chains.edges, row),
            }
            self.sweep(low, high as usize + 1);
        }
        if !rest.is_empty() {
            self.skip(width);
            if self.state != 0 || self.states.is_some_and(|states| states.iter().any(|state| *state != 0)) {
                self.right = width;
            }
        }
        self.finish();
        self.right = self.right.min(width);
        self.left < self.right
    }

    fn skip(&mut self, start: usize) {
        if start - self.at > SHORT || self.level == 0 && start > self.at {
            self.finish();
            if self.level != 0 {
                let cover = Some(self.level as f32 * Self::SHARE);
                self.stretches.push(Stretch { start: self.at, end: start, cover });
            }
            self.open = start;
        } else {
            self.covers[self.at..start].fill(self.level as f32 * Self::SHARE);
        }
        self.at = start;
    }

    fn finish(&mut self) {
        if self.open < self.at {
            self.stretches.push(Stretch { start: self.open, end: self.at, cover: None });
        }
    }

    fn sweep(&mut self, start: usize, end: usize) {
        let (mut level, mut left, mut right) = (self.level, usize::MAX, self.right);
        let cells = self.cells[start..end].iter_mut().zip(&mut self.covers[start..end]);
        for (at, (cell, cover)) in (start..end).zip(cells) {
            level -= (cell.steps & LEAVES) as i32;
            *cover = (cell.part + level as f32) * Self::SHARE;
            level += (cell.steps >> 8 & LEAVES) as i32;
            if cell.steps != 0 {
                left = left.min(at);
                right = at + 1;
            }
            *cell = Cell::default();
        }
        self.left = self.left.min(left);
        (self.level, self.right, self.at) = (level, right, end);
    }

    fn single_column_pair(&mut self, first: &Track, second: &Track, columns: &Columns<LINES>, column: usize) {
        let lines = usize::from(first.from)..usize::from(first.to);
        let left = &columns.column(first)[lines.clone()];
        let right = &columns.column(second)[lines];
        let mut cell = Cell::default();
        for (&a, &b) in left.iter().zip(right) {
            cell.hold((a - b).abs());
        }
        self.covers[column] = cell.part * Self::SHARE;
        self.at = column + 1;
        if cell.steps != 0 {
            self.left = self.left.min(column);
            self.right = self.at;
        }
    }

    fn pair(&mut self, first: &Track, second: &Track, columns: &Columns<LINES>) {
        let lines = usize::from(first.from)..usize::from(first.to);
        let left = &columns.column(first)[lines.clone()];
        let right = &columns.column(second)[lines];
        for (&a, &b) in left.iter().zip(right) {
            let (from, to) = if a <= b { (a, b) } else { (b, a) };
            let (start, end) = (from as usize, to as usize);
            if start == end {
                self.cells[start].hold(to - from);
            } else {
                self.cells[start].enter((start as f64 + 1.0 - from) as f32);
                self.cells[end].leave((to - end as f64) as f32);
            }
        }
    }

    fn single(&mut self, track: &Track, columns: &Columns<LINES>) {
        let before = self.state;
        let after = (before + track.chain.winding) & self.mask;
        let lines = usize::from(track.from)..usize::from(track.to);
        if lines.len() == LINES {
            self.state = after;
        } else {
            let mut states = [before; LINES];
            states[lines.clone()].fill(after);
            self.states = Some(states);
        }
        let step = if before != 0 { LEAVE } else { 0 } + if after != 0 { ENTER } else { 0 };
        let column = columns.column(track);
        let is_steep = track.low == track.high;
        let mut steep = self.cells[track.low as usize].part;
        for line in lines.clone().step_by(STEP) {
            let Some(x) = column[line..].first_chunk::<STEP>() else { break };
            let count = (lines.end - line).min(STEP);
            let floors = if is_steep { [f64::from(track.low); STEP] } else { floors(x) };
            let (leaves, enters) = (parts(&floors, x), parts(x, &floors.map(|floor| floor + 1.0)));
            if is_steep {
                for lane in 0..count {
                    steep += if before != 0 { leaves[lane] } else { 0.0 };
                    steep += if after != 0 { enters[lane] } else { 0.0 };
                }
                continue;
            }
            let numbers = cells(&floors);
            for lane in 0..count {
                let cell = &mut self.cells[numbers[lane] as usize];
                cell.part += if before != 0 { leaves[lane] } else { 0.0 };
                cell.part += if after != 0 { enters[lane] } else { 0.0 };
                cell.steps += step;
            }
        }
        if is_steep {
            let cell = &mut self.cells[track.low as usize];
            cell.part = steep;
            cell.steps += step * lines.len() as u32;
        }
    }

    fn group(&mut self, cluster: &[Track], columns: &Columns<LINES>) {
        let mut starts = [0u16; LINES];
        let mut events = [false; LINES];
        let (mut start, mut end) = (LINES, 0);
        for (index, (track, wave)) in cluster.iter().zip(&mut self.waves).enumerate() {
            (wave.from, wave.to, wave.winding) = (track.from.into(), track.to.into(), track.chain.winding);
            starts[wave.from] |= 1 << index;
            events[wave.from] = true;
            if let Some(event) = events.get_mut(wave.to) {
                *event = true;
            }
            (start, end) = (start.min(wave.from), end.max(wave.to));
            if let Some(x) = columns.column(track).first_chunk() {
                if wave.to - wave.from <= LINES / 2 {
                    wave.fill_short(x);
                } else {
                    wave.fill(x);
                }
            }
        }
        let waves = &self.waves[..cluster.len()];
        let (mut alive, mut count) = ([&waves[0]; GROUP], 0);
        let mut states = self.states.unwrap_or([self.state; LINES]);
        for (line, state) in states.iter_mut().enumerate().take(end).skip(start) {
            if events[line] {
                let mut kept = 0;
                for index in 0..count {
                    alive[kept] = alive[index];
                    kept += usize::from(alive[index].to > line);
                }
                let mut starting = starts[line];
                while starting != 0 {
                    alive[kept] = &waves[starting.trailing_zeros() as usize];
                    kept += 1;
                    starting &= starting - 1;
                }
                count = kept;
            }
            for index in 1..count {
                let wave = alive[index];
                let mut at = index;
                while at > 0 && alive[at - 1].x[line] > wave.x[line] {
                    alive[at] = alive[at - 1];
                    at -= 1;
                }
                alive[at] = wave;
            }
            let Some((mut from, rest)) = alive[..count].split_first() else { continue };
            if *state != 0 {
                self.cells[from.cells[line] as usize].leave(from.leaves[line]);
            }
            for to in rest {
                *state = (*state + from.winding) & self.mask;
                if *state != 0 {
                    let (start, end) = (from.cells[line] as usize, to.cells[line] as usize);
                    if start == end {
                        self.cells[start].hold(to.x[line] - from.x[line]);
                    } else {
                        self.cells[start].enter(from.enters[line]);
                        self.cells[end].leave(to.leaves[line]);
                    }
                }
                from = to;
            }
            *state = (*state + from.winding) & self.mask;
            if *state != 0 {
                self.cells[from.cells[line] as usize].enter(from.enters[line]);
            }
        }
        self.settle(states);
    }

    fn crowd<const STREAM: bool>(&mut self, cluster: &[Track], columns: &Columns<LINES>, edges: &[Edge], row: usize) {
        let events = events::<LINES>(cluster);
        let mut states = self.states.unwrap_or([self.state; LINES]);
        let mut is_wild = false;
        self.places.clear();
        for (line, state) in states.iter_mut().enumerate() {
            let places = &mut self.places;
            let mut added = 0;
            if events[line] {
                places.retain(|place| usize::from(place.to) > line);
                let kept = places.len();
                for track in cluster.iter().filter(|track| usize::from(track.from) == line) {
                    let index = if STREAM { track.chain.edge } else { track.column };
                    places.push(Place { x: 0.0, index, winding: track.chain.winding as i8, to: track.to });
                }
                added = places.len() - kept;
            }
            let (mut last, mut is_mixed) = (0.0, false);
            let y = row as f64 + (line as f64 + 0.5) / LINES as f64;
            let sample = (row * LINES + line) as u32;
            let width = (self.cells.len() - 1) as f64;
            for place in &mut *places {
                place.x = if STREAM {
                    let mut edge = &edges[place.index as usize];
                    if edge.last <= sample {
                        place.index += 1;
                        edge = &edges[place.index as usize];
                    }
                    edge.crossing(y, width)
                } else {
                    columns.crossing(place.index, line)
                };
                is_mixed |= place.x < last;
                last = place.x;
            }
            if is_mixed {
                is_wild |= self.sorter.sort(places, is_wild || is_many(added));
            }
            *state = walk(places, &mut self.cells, *state, self.mask);
        }
        self.settle(states);
    }

    fn settle(&mut self, states: [i32; LINES]) {
        self.state = states[0];
        let is_even = states.iter().fold(true, |is_even, state| is_even & (*state == states[0]));
        self.states = (!is_even).then_some(states);
    }
}

fn events<const LINES: usize>(cluster: &[Track]) -> [bool; LINES] {
    let mut events = [false; LINES];
    for line in cluster.iter().flat_map(|track| [track.from, track.to]) {
        if let Some(event) = events.get_mut(usize::from(line)) {
            *event = true;
        }
    }
    events
}

#[inline(always)]
fn walk(places: &[Place], cells: &mut [Cell], mut state: i32, mask: i32) -> i32 {
    let mut places = places.iter().map(|place| {
        let cell = place.x as i32;
        (cell as usize, place.x - f64::from(cell), i32::from(place.winding))
    });
    let Some((mut at, mut part, winding)) = places.next() else { return state };
    let mut cell = cells[at];
    if state != 0 {
        cell.leave(part as f32);
    }
    state = (state + winding) & mask;
    for (next, next_part, winding) in places {
        if next == at {
            if state != 0 {
                cell.hold(next_part - part);
            }
        } else {
            if state != 0 {
                cell.enter((1.0 - part) as f32);
            }
            cells[at] = cell;
            cell = cells[next];
            if state != 0 {
                cell.leave(next_part as f32);
            }
        }
        (part, at) = (next_part, next);
        state = (state + winding) & mask;
    }
    if state != 0 {
        cell.enter((1.0 - part) as f32);
    }
    cells[at] = cell;
    state
}
