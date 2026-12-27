use crate::bit_writer::Writer;
use crate::block::batch::{Batch, Triples};
use crate::block::{Block, Levels, Row};
use crate::coefficients::{Coefficients, Kind, Tokens};
use crate::planes::Planes;
use crate::prediction::{Edges, SmallEdges};
use crate::segments::{Quantizers, Segments};
use crate::tables::{BLOCK_MODE_COSTS, BLOCK_MODES};
use crate::threads::share;
use std::array;
use std::ops::Range;
use std::sync::mpsc::{Receiver, Sender, channel};

#[derive(Clone, Copy, Default)]
struct Cost {
    distortion: i64,
    texture: i64,
    header: i64,
    rate: i64,
}

impl Cost {
    #[inline]
    fn score(&self, weight: i64) -> i64 {
        (self.rate + self.header) * weight + 256 * (self.distortion + self.texture)
    }
}

#[derive(Default)]
struct Luma {
    score: i64,
    header: i64,
    averages: Levels,
    levels: [Levels; 16],
    blocks: [Block; 16],
    modes: [u8; 16],
}

#[derive(Default)]
struct Chroma {
    score: i64,
    mode: usize,
    levels: [Levels; 8],
    blocks: [Block; 8],
    errors: [[i32; 3]; 2],
}

const CHROMA_HEADERS: [i64; 4] = [302, 984, 439, 642];

#[derive(Clone, Copy)]
struct Border {
    luma: [Row; 4],
    chroma: [[Row; 2]; 2],
    used: [u8; 9],
    errors: [i32; 4],
    modes: [u8; 4],
}

impl Border {
    fn new(pixel: i32) -> Self {
        Self { luma: [[pixel; 4]; 4], chroma: [[[pixel; 4]; 2]; 2], used: [0; 9], errors: [0; 4], modes: [0; 4] }
    }

    fn corner(&self) -> [i32; 3] {
        [self.luma[3][3], self.chroma[0][1][3], self.chroma[1][1][3]]
    }
}

#[derive(Clone, Copy)]
struct Context {
    top: [u8; 9],
    left: [u8; 9],
}

impl Context {
    #[inline]
    fn get(&self, x: usize, y: usize) -> usize {
        (self.top[x] + self.left[y]) as usize
    }

    #[inline]
    fn advance(&mut self, x: usize, y: usize, levels: &Levels) {
        let used = u8::from(levels.used != 0);
        self.top[x] = used;
        self.left[y] = used;
    }
}

fn chroma_place(i: usize) -> (usize, usize) {
    let offset = 4 + i / 4 * 2;
    (offset + i % 2, offset + i / 2 % 2)
}

struct Modes {
    stride: usize,
    values: Vec<u8>,
}

impl Modes {
    fn new(columns: usize, rows: usize) -> Self {
        let stride = columns * 4 + 1;
        Self { stride, values: vec![0; stride * (rows * 4 + 1)] }
    }
    fn start(&self, column: usize, row: usize) -> usize {
        (row * 4 + 1) * self.stride + column * 4 + 1
    }

    fn store(&mut self, start: usize, modes: &[u8; 16]) {
        for (y, row) in modes.as_chunks::<4>().0.iter().enumerate() {
            let i = start + y * self.stride;
            self.values[i..i + 4].copy_from_slice(row);
        }
    }
}

struct Search<'a> {
    quant: &'a Quantizers,
    coefficients: &'a Coefficients,
    context: Context,
    luma: [Block; 16],
    textures: [i64; 16],
    edges: Edges<4>,
}

impl Search<'_> {
    fn rate(&self, luma: &Luma, limit: i64, groups: &Triples<16>) -> i64 {
        let mut ctx = self.context;
        let mut rate = self.coefficients.rate(&luma.averages, Kind::Averages, ctx.get(8, 8), None);
        for (i, level) in luma.levels.iter().enumerate() {
            let (x, y) = (i % 4, i / 4);
            rate += self.coefficients.rate(level, Kind::Details, ctx.get(x, y), groups.lane(i));
            if rate >= limit {
                break;
            }
            ctx.advance(x, y, level);
        }
        rate
    }

    #[inline(never)]
    fn whole(&self) -> (Luma, i32) {
        let q = self.quant;
        let average = self.edges.average();
        let mut best = Luma::default();
        let mut trial = Luma::default();
        let mut best_cost = Cost::default();
        let mut flat = self.luma.iter().all(|&b| b == Block::solid(self.luma[0].0[0][0]));
        let source = Batch::from_blocks(&self.luma);
        for (mode, header) in [663, 919, 872, 919].into_iter().enumerate() {
            let predictions: [Block; 16] = array::from_fn(|i| self.edges.predict(mode, average, i));
            let predictions = Batch::from_blocks(&predictions);
            let mut residuals = source.residual(&predictions);
            let averages = Block(array::from_fn(|y| array::from_fn(|x| i32::from(residuals.0[0][0][4 * y + x]))));
            let (levels, restored) = q.averages.quantize(averages.averages());
            trial.averages = levels;
            residuals.0[0][0].fill(0);
            let groups = residuals.quantize(&q.luma, &mut trial.levels);
            flat &= trial.levels.iter().all(|l| l.used == 0);
            let limit = if mode == 0 { i64::MAX } else { (best.score + q.whole_rate - 1) / q.whole_rate - header };
            let rate = self.rate(&trial, limit, &groups);
            if rate >= limit {
                continue;
            }
            let dc = restored.restore_averages();
            residuals.0[0][0] = array::from_fn(|i| dc.0[i / 4][i % 4] as i16);
            let distortion = residuals.reconstruct(&predictions, &source);
            let mut cost =
                Cost { header, rate, distortion: i64::from(distortion.iter().sum::<i32>()), ..Cost::default() };
            if flat {
                cost.distortion *= 2
            }
            if mode != 0 && cost.score(q.whole_rate) >= best.score {
                continue;
            }
            trial.blocks = array::from_fn(|i| residuals.block(i));
            let texture: i64 = trial.blocks.iter().zip(&self.textures).map(|(b, t)| (b.texture() - t).abs() >> 5).sum();
            cost.texture = (q.texture_weight * texture + 128) >> 8;
            if flat {
                cost.texture *= 2
            }

            trial.score = cost.score(q.whole_rate);
            if mode == 0 || trial.score < best.score {
                trial.modes.fill(mode as u8);
                best_cost = cost;
                std::mem::swap(&mut best, &mut trial);
            }
        }
        best.score = best_cost.score(q.mode_rate);
        best.header = best_cost.header;
        let edge = if best.levels.iter().all(|l| l.used == 0)
            && best.averages.used != 0
            && best_cost.distortion > 20 * i64::from(q.luma.first)
        {
            let v = &best.averages.values;
            i32::from(v[1].abs().max(v[2].abs()).max(v[4].abs()))
        } else {
            0
        };
        (best, edge)
    }

    #[inline(never)]
    fn small(&self, outside: [[u8; 4]; 2], beyond: Row, limit: i64, max_header: i64) -> Option<Luma> {
        if max_header == 0 || limit <= 211 * self.quant.mode_rate {
            return None;
        }
        let q = self.quant;
        let [top, side] = outside;
        let mut ctx = self.context;
        let mut best = Luma { header: 211, score: 211 * q.mode_rate, ..Luma::default() };
        let mut levels = [Levels::default(); 10];
        let mut edges = SmallEdges::new(&self.edges, beyond);
        for index in 0..16 {
            let (x, y) = (index % 4, index / 4);
            let above = if y == 0 { top[x] } else { best.modes[index - 4] };
            let left = if x == 0 { side[y] } else { best.modes[index - 1] };
            let offset = (above as usize * 10 + left as usize) * 10;
            let source = self.luma[index];
            let texture = self.textures[index];
            let context = ctx.get(x, y);
            let mut chosen = Cost::default();
            let mut score = i64::MAX;
            let predictions = edges.predictions(index);
            let source = Batch::splat(source);
            let predictions = Batch::from_blocks(&predictions);
            let mut residuals = source.residual(&predictions);
            let groups = residuals.quantize(&q.luma, &mut levels);
            let distortion = residuals.reconstruct(&predictions, &source);
            for (mode, &levels) in levels.iter().enumerate() {
                let mut cost = Cost {
                    header: i64::from(BLOCK_MODE_COSTS[offset + mode]),
                    distortion: i64::from(distortion[mode]),
                    ..Cost::default()
                };
                if mode > 0 && levels.details() <= 3 {
                    cost.rate = 140
                }
                if cost.score(q.small_rate) >= score {
                    continue;
                }
                cost.rate += self.coefficients.rate(&levels, Kind::Luma, context, groups.lane(mode));
                if cost.score(q.small_rate) >= score {
                    continue;
                }
                let block = residuals.block(mode);
                cost.texture = (q.texture_weight * ((block.texture() - texture).abs() >> 5) + 128) >> 8;
                if cost.score(q.small_rate) < score {
                    chosen = cost;
                    score = cost.score(q.small_rate);
                    best.modes[index] = mode as u8;
                    best.levels[index] = levels;
                    best.blocks[index] = block;
                }
            }
            best.score += chosen.score(q.mode_rate);
            best.header += chosen.header;
            if best.score >= limit || best.header - 211 > max_header {
                return None;
            }
            ctx.advance(x, y, &best.levels[index]);
            edges.advance(index, best.blocks[index]);
        }
        Some(best)
    }

    #[inline(never)]
    fn chroma(&self, source: [Block; 8], edges: [Edges<2>; 2], diffuse: bool, top: &Border, left: &Border) -> Chroma {
        let q = self.quant;
        let averages = edges.each_ref().map(Edges::average);
        let mut best = Chroma::default();
        let mut trial = Chroma::default();
        let source = Batch::from_blocks(&source);
        for (mode, header) in CHROMA_HEADERS.into_iter().enumerate() {
            let mut cost = Cost { header, ..Cost::default() };
            let predicted: [Block; 8] = array::from_fn(|i| edges[i / 4].predict(mode, averages[i / 4], i % 4));
            let predicted = Batch::from_blocks(&predicted);
            let mut residuals = source.residual(&predicted);
            if diffuse {
                for plane in 0..2 {
                    let mut spread = |i: usize, a: i32, b: i32| {
                        let slot = &mut residuals.0[0][0][plane * 4 + i];
                        let mut value = i32::from(*slot) + ((7 * a + 8 * b) >> 3);
                        let error = q.chroma.diffuse(&mut value);
                        *slot = value as i16;
                        error
                    };
                    let corner = spread(0, top.errors[plane * 2], left.errors[plane * 2]);
                    let right = spread(1, top.errors[plane * 2 + 1], corner);
                    let bottom = spread(2, corner, left.errors[plane * 2 + 1]);
                    trial.errors[plane] = [right, bottom, spread(3, right, bottom)];
                }
            }
            let groups = residuals.quantize(&q.chroma, &mut trial.levels);
            let distortion = residuals.reconstruct(&predicted, &source);
            cost.distortion = i64::from(distortion.iter().sum::<i32>());
            if mode != 0 && cost.score(q.chroma_rate) >= best.score {
                continue;
            }
            let mut ctx = self.context;
            let mut details = 0;
            for (i, levels) in trial.levels.iter().enumerate() {
                let (x, y) = chroma_place(i);
                cost.rate += self.coefficients.rate(levels, Kind::Chroma, ctx.get(x, y), groups.lane(i));
                ctx.advance(x, y, levels);
                details += levels.details();
            }
            if mode > 0 && details <= 2 {
                cost.rate += 140 * 8
            }
            trial.score = cost.score(q.chroma_rate);
            if mode == 0 || trial.score < best.score {
                trial.blocks = array::from_fn(|i| residuals.block(i));
                trial.mode = mode;
                std::mem::swap(&mut best, &mut trial);
            }
        }
        best
    }
}

fn save(top: &mut Border, left: &mut Border, luma: &Luma, chroma: &Chroma) {
    for i in 0..4 {
        left.luma[i] = luma.blocks[4 * i + 3].right();
        top.luma[i] = luma.blocks[12 + i].0[3];
        left.modes[i] = luma.modes[4 * i + 3];
        top.modes[i] = luma.modes[12 + i];
    }
    for p in 0..2 {
        for i in 0..2 {
            left.chroma[p][i] = chroma.blocks[p * 4 + i * 2 + 1].right();
            top.chroma[p][i] = chroma.blocks[p * 4 + 2 + i].0[3];
        }
        let [right, bottom, last] = chroma.errors[p];
        let kept = (3 * last) >> 2;
        left.errors[2 * p..2 * p + 2].copy_from_slice(&[right, kept]);
        top.errors[2 * p..2 * p + 2].copy_from_slice(&[bottom, last - kept]);
    }
}

#[derive(Clone, Copy)]
struct Side {
    left: Border,
    corners: [i32; 3],
}

impl Side {
    fn new(row: usize) -> Self {
        Self { left: Border::new(129), corners: [if row == 0 { 127 } else { 129 }; 3] }
    }
}

struct Line<'a> {
    row: usize,
    columns: Range<usize>,
    side: Side,
    above: Receiver<Box<Border>>,
    below: Sender<Box<Border>>,
    found: &'a mut Option<Found>,
}

struct Found {
    side: Side,
    header: i64,
    strongest_edges: [i32; 4],
    choices: Vec<(bool, usize)>,
    modes: Vec<[u8; 16]>,
    tokens: Tokens,
}

struct Encoder<'a> {
    planes: &'a Planes,
    columns: usize,
    segments: Segments,
    modes: Modes,
    choices: Vec<(bool, usize)>,
    coefficients: Coefficients,
}

pub fn encode(planes: &Planes, quality: f64) -> Option<Vec<u8>> {
    let columns = planes.width.div_ceil(16);
    let rows = planes.height.div_ceil(16);
    let mut encoder = Encoder {
        planes,
        columns,
        segments: Segments::analyze(planes),
        modes: Modes::new(columns, rows),
        choices: Vec::with_capacity(columns * rows),
        coefficients: Coefficients::new(),
    };
    let mut max_header = 256 * 16 * 16;
    loop {
        let estimate = encoder.pass(quality, max_header);
        if estimate <= ((1 << 19) - 2048) << 11 || max_header == 0 {
            break;
        }
        max_header >>= 1;
    }
    encoder.coefficients.adapt(true);
    let header = encoder.header();
    if header.len() >= 1 << 19 {
        return None;
    }
    let bits = (1 << 4) | (header.len() << 5);
    let mut picture = Vec::new();
    picture.extend_from_slice(&bits.to_le_bytes()[..3]);
    picture.extend_from_slice(&[0x9d, 1, 0x2a]);
    picture.extend_from_slice(&(planes.width as u16).to_le_bytes());
    picture.extend_from_slice(&(planes.height as u16).to_le_bytes());
    picture.extend_from_slice(&header);
    picture.extend_from_slice(&encoder.coefficients.tokens());
    Some(picture)
}

impl Encoder<'_> {
    fn pass(&mut self, quality: f64, max_header: i64) -> i64 {
        let mut header = self.segments.prepare(quality);
        let quant = self.segments.parts.map(|p| p.quantizers(self.segments.chroma_ac));
        self.coefficients.reset();
        self.choices.clear();
        let mut above = vec![Box::new(Border::new(127)); self.columns];
        let mut side = Side::new(0);
        let threads = self.planes.threads().min(self.columns / 4);
        let count = self.segments.map.len();
        let interval = (count >> 3).max(96) + 1;
        let mut start = 0;
        while start < count {
            if start > 0 {
                self.coefficients.adapt(false)
            }
            let end = ((start + 2).next_multiple_of(interval) - 1).min(count);
            let rows = start / self.columns..end.div_ceil(self.columns);
            let mut found: Vec<Option<Found>> = rows.clone().map(|_| None).collect();
            let (sender, mut receiver) = channel();
            above.drain(..).for_each(|border| _ = sender.send(border));
            drop(sender);
            let lines = rows.clone().zip(&mut found).map(|(row, found)| {
                let first = row * self.columns;
                let columns = start.max(first) - first..end.min(first + self.columns) - first;
                let side = if columns.start > 0 { side } else { Side::new(row) };
                let (below, next) = channel();
                Line { row, columns, side, above: std::mem::replace(&mut receiver, next), below, found }
            });
            let lines: Vec<Line> = lines.collect();
            let threads = threads.min((end - start).div_ceil(self.columns));
            share(threads, lines.into_iter(), |mut line| {
                *line.found = self.line(&quant, quality, max_header, &mut line)
            });
            above.extend(receiver);
            for (row, found) in rows.zip(found) {
                let Some(found) = found else { continue };
                let column = self.choices.len() - row * self.columns;
                for (column, modes) in (column..).zip(&found.modes) {
                    self.modes.store(self.modes.start(column, row), modes);
                }
                for (segment, edge) in self.segments.parts.iter_mut().zip(found.strongest_edges) {
                    segment.strongest_edge = segment.strongest_edge.max(edge);
                }
                header += found.header;
                self.choices.extend(found.choices);
                self.coefficients.append(&found.tokens);
                side = found.side;
            }
            start = end;
        }
        for (segment, q) in self.segments.parts.iter_mut().zip(quant) {
            let edge = (segment.strongest_edge * q.averages.others) >> 3;
            segment.filter = segment.filter.max(edge.min(63));
        }
        header
    }

    fn line(&self, quant: &[Quantizers; 4], quality: f64, max_header: i64, line: &mut Line) -> Option<Found> {
        let (row, count) = (line.row, line.columns.len());
        let Side { mut left, mut corners } = line.side;
        let (mut header, mut strongest_edges) = (0, [0; 4]);
        let (mut choices, mut modes) = (Vec::with_capacity(count), Vec::with_capacity(count));
        let mut tokens = Tokens::new();
        let mut next = line.above.recv().ok();
        for column in 0..self.columns {
            let mut top = next?;
            next = if column + 1 < self.columns { Some(line.above.recv().ok()?) } else { None };
            if !line.columns.contains(&column) {
                line.below.send(top).ok()?;
                continue;
            }
            let part = self.segments.map[row * self.columns + column] as usize;
            let (y, uv) = self.planes.tiles(column, row);
            let luma: [Block; 16] = array::from_fn(|i| y.block(i % 4, i / 4));
            let chroma = array::from_fn(|i| uv[i / 4].block(i % 2, i / 2 % 2));
            let mut context = Context { top: top.used, left: left.used };
            let search = Search {
                quant: &quant[part],
                coefficients: &self.coefficients,
                context,
                luma,
                textures: luma.map(Block::texture),
                edges: Edges {
                    top: top.luma,
                    left: left.luma,
                    corner: corners[0],
                    has_top: row > 0,
                    has_left: column > 0,
                },
            };
            let (whole, edge) = search.whole();
            strongest_edges[part] = edge.max(strongest_edges[part]);
            let beyond = next.as_ref().map_or([top.luma[3][3]; 4], |t| t.luma[0]);
            let small = search.small([top.modes, left.modes], beyond, whole.score, max_header);
            let is_whole = small.is_none();
            let luma = small.unwrap_or(whole);
            modes.push(luma.modes);
            let edges = array::from_fn(|p| Edges {
                top: top.chroma[p],
                left: left.chroma[p],
                corner: corners[p + 1],
                has_top: row > 0,
                has_left: column > 0,
            });
            let chroma = search.chroma(chroma, edges, quality <= 0.98, &top, &left);
            choices.push((is_whole, chroma.mode));
            header += luma.header + CHROMA_HEADERS[chroma.mode];
            corners = top.corner();
            let mut record = |levels: &Levels, kind, x, y| {
                tokens.record(levels, kind, context.get(x, y));
                context.advance(x, y, levels);
            };
            if is_whole {
                record(&luma.averages, Kind::Averages, 8, 8)
            }
            for (i, level) in luma.levels.iter().enumerate() {
                record(level, if is_whole { Kind::Details } else { Kind::Luma }, i % 4, i / 4);
            }
            for (i, level) in chroma.levels.iter().enumerate() {
                let (x, y) = chroma_place(i);
                record(level, Kind::Chroma, x, y);
            }
            top.used = context.top;
            left.used = context.left;
            save(&mut top, &mut left, &luma, &chroma);
            line.below.send(top).ok()?;
        }
        Some(Found { side: Side { left, corners }, header, strongest_edges, choices, modes, tokens })
    }

    fn header(&self) -> Vec<u8> {
        let mut writer = Writer::new();
        let segments = &self.segments;
        writer.bits(0, 2);
        if writer.flag(segments.used > 1) {
            writer.flag(segments.mapped());
            writer.bits(3, 2);
            for part in &segments.parts {
                writer.signed(part.step, 7)
            }
            for part in &segments.parts {
                writer.signed(part.filter, 6)
            }
            if segments.mapped() {
                for p in segments.probabilities {
                    if writer.flag(p != 255) {
                        writer.bits(p.into(), 8)
                    }
                }
            }
        }
        writer.flag(false);
        writer.bits(segments.parts.iter().map(|s| s.filter).max().unwrap_or(0) as usize, 6);
        writer.bits(0, 6);
        writer.bits(segments.parts[0].step as usize, 7);
        writer.bits(0, 3);
        writer.signed(-2, 4);
        writer.signed(segments.chroma_ac, 4);
        writer.flag(false);
        self.coefficients.header(&mut writer);
        writer.flag(false);
        for (index, &(whole, chroma)) in self.choices.iter().enumerate() {
            if segments.mapped() {
                let id = segments.map[index] as usize;
                writer.put(id > 1, segments.probabilities[0]);
                writer.put(id & 1 == 1, segments.probabilities[1 + id / 2]);
            }
            let modes = &self.modes.values;
            let start = self.modes.start(index % self.columns, index / self.columns);
            if writer.put(whole, 145) {
                let mode = modes[start];
                if writer.put(mode & 1 == 1, 156) {
                    writer.put(mode == 1, 128);
                } else {
                    writer.put(mode == 2, 163);
                }
            } else {
                for i in 0..16 {
                    let place = start + i / 4 * self.modes.stride + i % 4;
                    let above = modes[place - self.modes.stride] as usize;
                    let left = modes[place - 1] as usize;
                    small_mode(&mut writer, modes[place], (above * 10 + left) * 9);
                }
            }
            if writer.put(chroma != 0, 142) && writer.put(chroma != 2, 114) {
                writer.put(chroma != 3, 183);
            }
        }
        writer.finish()
    }
}

fn small_mode(writer: &mut Writer, mode: u8, offset: usize) {
    let mut put = |bit, i: usize| writer.put(bit, BLOCK_MODES[offset + i]);
    if !put(mode != 0, 0) || !put(mode != 1, 1) || !put(mode != 2, 2) {
        return;
    }
    if put(mode >= 6, 3) {
        if put(mode != 6, 6) && put(mode != 7, 7) {
            put(mode != 8, 8);
        }
    } else if put(mode != 3, 4) {
        put(mode != 4, 5);
    }
}
