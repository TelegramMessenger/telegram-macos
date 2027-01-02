use std::ops::Range;
use std::sync::Mutex;
use std::thread;

pub const MOST_THREADS: usize = 4;
const JOBS_PER_THREAD: usize = 4;
const THREAD_PIXELS: usize = 1 << 19;
const NARROW_ROWS: usize = 257;
const EXACT_FLOAT_COUNT: usize = 1 << 15;

#[derive(Clone, Copy, PartialEq)]
pub struct Size {
    pub width: usize,
    pub height: usize,
}

#[derive(Clone, Copy)]
struct Axis {
    source: usize,
    target: usize,
}

impl Axis {
    fn start(&self, index: usize) -> usize {
        index * self.source / self.target
    }

    fn index(&self, place: usize) -> usize {
        ((place + 1) * self.target - 1) / self.source
    }

    fn inside(&self, places: &Range<usize>) -> Range<usize> {
        let first = (places.start * self.target).div_ceil(self.source);
        first..first.max(((places.end + 1) * self.target - 1) / self.source)
    }
}

enum Heights {
    Narrow(Vec<u16>),
    Wide(Vec<u32>),
}

struct Carry {
    row: usize,
    count: usize,
    sums: Vec<[u64; 4]>,
}

pub struct Part<'a> {
    columns: Axis,
    lines: Axis,
    rows: Range<usize>,
    band: Range<usize>,
    own: Range<usize>,
    pixels: &'a mut [u8],
    line: Vec<u8>,
    heights: Heights,
    height_rows: usize,
    seams: Vec<usize>,
    seam_sums: Vec<[u64; 4]>,
    band_own: Range<usize>,
    carries: Vec<Carry>,
}

pub struct Plan {
    pub source: Size,
    pub target: Size,
    pub cell_width: usize,
    pub cell_height: usize,
    pub threads: usize,
}

fn worker_count(pixels: usize, limit: usize) -> usize {
    let most = limit.min(pixels / THREAD_PIXELS);
    if most > 1 { thread::available_parallelism().map_or(1, usize::from).min(most) } else { 1 }
}

impl Plan {
    pub fn rows(source: Size, target: Size) -> Self {
        Self { source, target, cell_width: source.width, cell_height: 1, threads: MOST_THREADS }
    }

    fn axes(&self) -> (Axis, Axis) {
        (
            Axis { source: self.source.width, target: self.target.width },
            Axis { source: self.source.height, target: self.target.height },
        )
    }

    fn jobs(&self) -> (usize, Vec<Range<usize>>) {
        let height = self.source.height;
        let bands = height.div_ceil(self.cell_height);
        let threads = worker_count(self.source.width * height, self.threads.min(bands));
        let jobs = if threads > 1 { bands.min(threads * JOBS_PER_THREAD) } else { 1 };
        let start = |job: usize| height.min(job * bands / jobs * self.cell_height);
        (threads, (0..jobs).map(|job| start(job)..start(job + 1)).collect())
    }

    pub fn render<State>(
        &self,
        start: impl Fn() -> State + Sync,
        draw: impl Fn(&mut State, &mut Part) -> Option<()> + Sync,
    ) -> Option<Vec<u8>> {
        let (_, lines) = self.axes();
        let row_bytes = self.target.width * 4;
        let mut pixels = vec![0; row_bytes * self.target.height];
        let (threads, jobs) = self.jobs();
        let mut rest = pixels.as_mut_slice();
        let mut row = 0;
        let mut cuts = Vec::with_capacity(jobs.len());
        for rows in jobs {
            let own = lines.inside(&rows);
            let (_, tail) = rest.split_at_mut((own.start - row) * row_bytes);
            let (own_pixels, tail) = tail.split_at_mut(own.len() * row_bytes);
            (rest, row) = (tail, own.end);
            cuts.push((rows, own, own_pixels));
        }
        let cuts = Mutex::new(cuts.into_iter());
        let shared = Mutex::new(Shared::default());
        let work = || {
            let (mut state, mut part) = (start(), Part::new(self));
            loop {
                let Some(cut) = cuts.lock().ok()?.next() else {
                    return Some(());
                };
                (part.rows, part.own, part.pixels) = cut;
                draw(&mut state, &mut part)?;
                shared.lock().ok()?.merge(&mut part);
            }
        };
        thread::scope(|scope| {
            let others: Vec<_> =
                (1..threads).filter_map(|_| thread::Builder::new().spawn_scoped(scope, work).ok()).collect();
            let own = work();
            others.into_iter().try_for_each(|other| other.join().ok()?).and(own)
        })?;
        for (row, line) in shared.into_inner().ok()?.finished {
            pixels[row * row_bytes..(row + 1) * row_bytes].copy_from_slice(&line);
        }
        Some(pixels)
    }
}

#[derive(Default)]
struct Shared {
    open: Vec<Carry>,
    finished: Vec<(usize, Vec<u8>)>,
}

impl Shared {
    fn merge(&mut self, part: &mut Part) {
        let (columns, lines) = (part.columns, part.lines);
        for mut carry in part.carries.drain(..) {
            let rows = lines.start(carry.row)..lines.start(carry.row + 1);
            carry.count = rows.end.min(part.rows.end) - rows.start.max(part.rows.start);
            if let Some(index) = self.open.iter().position(|open| open.row == carry.row) {
                let open = self.open.swap_remove(index);
                carry.count += open.count;
                for (sum, other) in carry.sums.iter_mut().zip(open.sums) {
                    add(sum, other);
                }
            }
            if carry.count < rows.len() {
                self.open.push(carry);
                continue;
            }
            let mut line = vec![0; columns.target * 4];
            carry.finish(columns, lines, &mut line);
            self.finished.push((carry.row, line));
        }
    }
}

impl Carry {
    fn finish(&self, columns: Axis, lines: Axis, output: &mut [u8]) {
        let rows = lines.start(self.row + 1) - lines.start(self.row);
        for (column, (sum, pixel)) in self.sums.iter().zip(output.as_chunks_mut().0).enumerate() {
            *pixel = mean(*sum, (columns.start(column + 1) - columns.start(column)) * rows);
        }
    }
}

fn add(sum: &mut [u64; 4], other: [u64; 4]) {
    for (value, other) in sum.iter_mut().zip(other) {
        *value += other;
    }
}

fn mean(sum: [u64; 4], count: usize) -> [u8; 4] {
    sum.map(|value| (value / count as u64) as u8)
}

impl Part<'_> {
    fn new(plan: &Plan) -> Self {
        let (columns, lines) = plan.axes();
        let is_direct = plan.source == plan.target;
        let count = if is_direct { 0 } else { plan.cell_width.min(plan.source.width) * 4 };
        let heights = if lines.source.div_ceil(lines.target) > NARROW_ROWS {
            Heights::Wide(vec![0; count])
        } else {
            Heights::Narrow(vec![0; count])
        };
        let mut seams: Vec<usize> = (plan.cell_width..plan.source.width)
            .step_by(plan.cell_width)
            .map(|place| (columns.index(place), place))
            .filter(|(column, place)| columns.start(*column) < *place)
            .map(|(column, _)| column)
            .collect();
        seams.dedup();
        Self {
            columns,
            lines,
            rows: 0..0,
            band: 0..0,
            own: 0..0,
            pixels: &mut [],
            line: vec![0; count],
            heights,
            height_rows: 0,
            seams,
            seam_sums: Vec::new(),
            band_own: 0..0,
            carries: Vec::new(),
        }
    }

    pub fn rows(&self) -> Range<usize> {
        self.rows.clone()
    }

    pub fn can_skip_clear_row(&self, y: usize) -> bool {
        if self.line.is_empty() {
            return true;
        }
        let row = self.lines.index(y);
        self.band_own.contains(&row) && self.lines.start(row + 1) == self.lines.start(row) + 1
    }

    pub fn start_band(&mut self, band: Range<usize>) {
        self.band_own = self.lines.inside(&band);
        self.band = band;
        self.seam_sums.clear();
        self.seam_sums.resize(self.seams.len() * self.band_own.len(), [0; 4]);
    }

    pub fn finish_band(&mut self) {
        for (index, sum) in self.seam_sums.iter().enumerate() {
            let (row, column) = (self.band_own.start + index / self.seams.len(), self.seams[index % self.seams.len()]);
            let count = (self.columns.start(column + 1) - self.columns.start(column))
                * (self.lines.start(row + 1) - self.lines.start(row));
            let place = ((row - self.own.start) * self.columns.target + column) * 4;
            self.pixels[place..place + 4].copy_from_slice(&mean(*sum, count));
        }
        let row_bytes = self.columns.target * 4;
        for carry in self
            .carries
            .extract_if(.., |carry| self.own.contains(&carry.row) && self.lines.start(carry.row + 1) <= self.band.end)
        {
            let start = (carry.row - self.own.start) * row_bytes;
            carry.finish(self.columns, self.lines, &mut self.pixels[start..start + row_bytes]);
        }
    }

    pub(crate) fn preview(&mut self, y: usize, channels: usize) -> Option<Preview<'_>> {
        let side = self.columns.source / self.columns.target;
        if !(2..=4).contains(&side)
            || self.columns.source != side * self.columns.target
            || self.lines.source != side * self.lines.target
            || !self.band_own.contains(&(y / side))
        {
            return None;
        }
        let Heights::Narrow(sums) = &mut self.heights else { return None };
        let sums = sums.get_mut(..self.columns.source * channels)?;
        let output = (y + 1).is_multiple_of(side).then(|| {
            let start = (y / side - self.own.start) * self.columns.target * 4;
            &mut self.pixels[start..][..self.columns.target * 4]
        });
        Some(Preview { sums, output, side })
    }

    pub fn paint(&mut self, places: Range<usize>, y: usize, draw: impl FnOnce(&mut [u8])) {
        let count = places.len() * 4;
        if self.line.is_empty() {
            let start = ((y - self.rows.start) * self.columns.target + places.start) * 4;
            return draw(&mut self.pixels[start..start + count]);
        }
        draw(&mut self.line[..count]);
        match &mut self.heights {
            Heights::Narrow(heights) => pile(&mut heights[..count], &self.line[..count]),
            Heights::Wide(heights) => pile(&mut heights[..count], &self.line[..count]),
        }
        self.height_rows += 1;
        let row = self.lines.index(y);
        let (start, end) = (self.lines.start(row), self.lines.start(row + 1));
        if self.height_rows < end.min(self.band.end) - start.max(self.band.start) {
            return;
        }
        self.height_rows = 0;
        let is_own = self.band_own.contains(&row);
        let mut target = Target {
            columns: self.columns,
            rows: end - start,
            sums: if is_own {
                let width = self.seams.len();
                let first = (row - self.band_own.start) * width;
                &mut self.seam_sums[first..first + width]
            } else {
                carry(&mut self.carries, row, self.columns.target)
            },
            seams: is_own.then_some(&self.seams),
            pixels: if is_own {
                let width = self.columns.target * 4;
                &mut self.pixels[(row - self.own.start) * width..][..width]
            } else {
                &mut []
            },
        };
        match &mut self.heights {
            Heights::Narrow(heights) => target.flush(places, &mut heights[..count]),
            Heights::Wide(heights) => target.flush(places, &mut heights[..count]),
        }
    }
}

pub(crate) struct Preview<'a> {
    pub(crate) sums: &'a mut [u16],
    output: Option<&'a mut [u8]>,
    side: usize,
}

impl Preview<'_> {
    pub(crate) fn add(&mut self, samples: impl Iterator<Item = u8>) {
        for (sum, byte) in self.sums.iter_mut().zip(samples) {
            *sum += u16::from(byte);
        }
    }

    pub(crate) fn finish<const C: usize>(self, color: impl Fn([u8; C]) -> [u8; 4]) {
        if let Some(output) = self.output {
            let sums = self.sums;
            let columns = sums.as_chunks::<C>().0;
            match self.side {
                2 => average::<2, C>(columns, output, color),
                3 => average::<3, C>(columns, output, color),
                _ => average::<4, C>(columns, output, color),
            }
            sums.fill(0);
        }
    }
}

fn average<const SIDE: usize, const C: usize>(
    columns: &[[u16; C]],
    output: &mut [u8],
    color: impl Fn([u8; C]) -> [u8; 4],
) {
    for (group, pixel) in columns.as_chunks::<SIDE>().0.iter().zip(output.as_chunks_mut::<4>().0) {
        let mut sum = [0u16; C];
        for column in group {
            for i in 0..C {
                sum[i] += column[i];
            }
        }
        *pixel = color(sum.map(|value| (value / (SIDE * SIDE) as u16) as u8));
    }
}

fn carry(carries: &mut Vec<Carry>, row: usize, width: usize) -> &mut [[u64; 4]] {
    let index = carries.iter().position(|carry| carry.row == row).unwrap_or_else(|| {
        carries.push(Carry { row, count: 0, sums: vec![[0; 4]; width] });
        carries.len() - 1
    });
    &mut carries[index].sums
}

fn pile<Height: Copy + From<u8> + std::ops::AddAssign>(heights: &mut [Height], line: &[u8]) {
    for (height, value) in heights.iter_mut().zip(line) {
        *height += Height::from(*value);
    }
}

struct Target<'a> {
    columns: Axis,
    rows: usize,
    sums: &'a mut [[u64; 4]],
    seams: Option<&'a Vec<usize>>,
    pixels: &'a mut [u8],
}

impl Target<'_> {
    fn flush<Height: Copy + Default + Into<u64> + Into<u32>>(&mut self, places: Range<usize>, heights: &mut [Height]) {
        let mut rest = heights.as_chunks::<4>().0;
        let mut place = places.start;
        let mut column = self.columns.index(place);
        let whole = self.columns.inside(&places);
        let has_floats = self.columns.source.div_ceil(self.columns.target) * self.rows <= EXACT_FLOAT_COUNT;
        while place < places.end {
            if self.seams.is_some() && column == whole.start && has_floats && !whole.is_empty() {
                rest = self.fill(whole.clone(), rest);
                column = whole.end;
                place = self.columns.start(column);
                continue;
            }
            let end = self.columns.start(column + 1).min(places.end);
            let (pixels, tail) = rest.split_at(end - place);
            let mut sum = [0u64; 4];
            for pixel in pixels {
                add(&mut sum, pixel.map(Into::into));
            }
            match self.seams {
                None => add(&mut self.sums[column], sum),
                Some(seams) => match seams.binary_search(&column) {
                    Ok(seam) => add(&mut self.sums[seam], sum),
                    Err(_) => {
                        self.pixels[column * 4..column * 4 + 4].copy_from_slice(&mean(sum, (end - place) * self.rows))
                    }
                },
            }
            (rest, place, column) = (tail, end, column + 1);
        }
        heights.fill(Height::default());
    }

    fn fill<'b, Height: Copy + Into<u32>>(
        &mut self,
        columns: Range<usize>,
        mut rest: &'b [[Height; 4]],
    ) -> &'b [[Height; 4]] {
        let output = self.pixels[columns.start * 4..columns.end * 4].as_chunks_mut::<4>().0;
        let (source, target) = (self.columns.source, self.columns.target);
        let smallest = source / target;
        let step = source % target;
        let mut phase = columns.start * source % target;
        let counts = [smallest, smallest + 1].map(|width| (width * self.rows) as f32);
        for pixel in output {
            phase += step;
            let is_wide = phase >= target;
            if is_wide {
                phase -= target;
            }
            let (pixels, tail) = rest.split_at(smallest + usize::from(is_wide));
            let mut sum = [0u32; 4];
            for height in pixels {
                for (sum, height) in sum.iter_mut().zip(height) {
                    *sum += (*height).into();
                }
            }
            let count = counts[usize::from(is_wide)];
            *pixel = sum.map(|sum| (sum as f32 / count) as u8);
            rest = tail;
        }
        rest
    }
}

pub fn enlarged(pixels: Vec<u8>, from: Size, to: Size) -> Vec<u8> {
    if from == to {
        return pixels;
    }
    let columns: Vec<Step> = steps(from.width, to.width).collect();
    let row_bytes = from.width * 4;
    let line_len = to.width * 4;
    let mut lines = [(usize::MAX, vec![0u16; line_len]), (usize::MAX, vec![0u16; line_len])];
    let mut output = vec![0; line_len * to.height];
    for (step, target) in steps(from.height, to.height).zip(output.chunks_exact_mut(line_len)) {
        if lines[1].0 == step.first {
            lines.swap(0, 1);
        }
        if lines[0].0 != step.first {
            lines[0].0 = step.first;
            spread(&pixels[step.first * row_bytes..(step.first + 1) * row_bytes], &columns, &mut lines[0].1);
        }
        if step.weight == 0 || step.first == step.second {
            for (target, &top) in target.iter_mut().zip(&lines[0].1) {
                *target = ((u32::from(top) + 128) >> 8) as u8;
            }
            continue;
        }
        if lines[1].0 != step.second {
            lines[1].0 = step.second;
            spread(&pixels[step.second * row_bytes..(step.second + 1) * row_bytes], &columns, &mut lines[1].1);
        }
        let weight = step.weight as u32;
        let inverse = 256 - weight;
        for ((target, &top), &bottom) in target.iter_mut().zip(&lines[0].1).zip(&lines[1].1) {
            *target = ((u32::from(top) * inverse + u32::from(bottom) * weight + 32768) >> 16) as u8;
        }
    }
    output
}

fn spread(row: &[u8], columns: &[Step], line: &mut [u16]) {
    let row = row.as_chunks::<4>().0;
    let out = line.as_chunks_mut::<4>().0;
    for (column, out) in columns.iter().zip(out) {
        let left = row[column.first];
        let right = row[column.second];
        let weight = column.weight as i32;
        *out = [
            (i32::from(left[0]) * 256 + (i32::from(right[0]) - i32::from(left[0])) * weight) as u16,
            (i32::from(left[1]) * 256 + (i32::from(right[1]) - i32::from(left[1])) * weight) as u16,
            (i32::from(left[2]) * 256 + (i32::from(right[2]) - i32::from(left[2])) * weight) as u16,
            (i32::from(left[3]) * 256 + (i32::from(right[3]) - i32::from(left[3])) * weight) as u16,
        ];
    }
}

struct Step {
    first: usize,
    second: usize,
    weight: usize,
}

fn steps(count: usize, length: usize) -> impl Iterator<Item = Step> {
    (0..length).map(move |index| {
        let place = ((2 * index + 1) * count * 256 / length).saturating_sub(256) / 2;
        let first = (count - 1).min(place / 256);
        Step { first, second: (count - 1).min(first + 1), weight: place % 256 }
    })
}

pub fn turned(mut pixels: Vec<u8>, size: Size, orientation: usize) -> Vec<u8> {
    let Size { width, height } = size;
    let cells = pixels.as_chunks_mut::<4>().0;
    match orientation {
        2 => cells.chunks_exact_mut(width).for_each(<[_]>::reverse),
        3 => cells.reverse(),
        4 => {
            let (top, bottom) = cells.split_at_mut(height / 2 * width);
            for (first, second) in top.chunks_exact_mut(width).zip(bottom.rchunks_exact_mut(width)) {
                first.swap_with_slice(second);
            }
        }
        5..=8 => {
            let mut output = vec![0; pixels.len()];
            transpose(pixels.as_chunks::<4>().0, size, orientation, output.as_chunks_mut::<4>().0);
            return output;
        }
        _ => {}
    }
    pixels
}

fn transpose(pixels: &[[u8; 4]], size: Size, orientation: usize, output: &mut [[u8; 4]]) {
    const SIDE: usize = 16;
    let Size { width, height } = size;
    let is_mirrored_x = matches!(orientation, 7 | 8);
    let is_mirrored_y = matches!(orientation, 6 | 7);
    let blocks = output.chunks_mut(height * SIDE);
    let threads = worker_count(pixels.len(), MOST_THREADS.min(blocks.len()));
    let blocks = Mutex::new(blocks.enumerate());
    let work = || loop {
        let Some((block, rows)) = blocks.lock().unwrap_or_else(|e| e.into_inner()).next() else { break };
        for first in (0..height).step_by(SIDE) {
            if rows.len() == height * SIDE && first + SIDE <= height {
                let x = if is_mirrored_x { width - (block + 1) * SIDE } else { block * SIDE };
                let tile: [_; SIDE] = std::array::from_fn(|i| {
                    let y = if is_mirrored_y { height - 1 - first - i } else { first + i };
                    &pixels[y * width + x..].as_chunks::<SIDE>().0[0]
                });
                for (i, row) in rows.chunks_exact_mut(height).enumerate() {
                    let x = if is_mirrored_x { SIDE - 1 - i } else { i };
                    row[first..first + SIDE].copy_from_slice(&tile.map(|line| line[x]));
                }
                continue;
            }
            for (index, row) in rows.chunks_exact_mut(height).enumerate() {
                let column = block * SIDE + index;
                let column = if is_mirrored_x { width - 1 - column } else { column };
                for (offset, pixel) in row[first..height.min(first + SIDE)].iter_mut().enumerate() {
                    let line = first + offset;
                    let line = if is_mirrored_y { height - 1 - line } else { line };
                    *pixel = pixels[line * width + column];
                }
            }
        }
    };
    if threads == 1 {
        return work();
    }
    thread::scope(|scope| {
        for _ in 1..threads {
            let _ = thread::Builder::new().spawn_scoped(scope, work);
        }
        work();
    });
}
