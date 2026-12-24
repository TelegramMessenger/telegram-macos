use crate::{Batch, pictures::fit};
use std::{array, ops::Range};

const MAX_EDGE: usize = 4096;
const MAX_AREA: usize = 12_500_000;
const MAX_FRAMES: usize = 3_600;
const MAX_DRAWN: usize = 2 << 30;
const SHORTEST_DELAY: u64 = 11_000;
const DEFAULT_DELAY: u64 = 100_000;

const EXTENSION: u8 = 0x21;
const CONTROL: u8 = 0xf9;
const IMAGE: u8 = 0x2c;
const CLEARED: u8 = 2;
const RESTORED: u8 = 3;

const MAX_CODES: usize = 4096;
const MAX_CODE_BITS: usize = 12;
const STEP: usize = 16;

struct Frame {
    start: u64,
    left: usize,
    top: usize,
    width: usize,
    height: usize,
    is_interlaced: bool,
    disposal: u8,
    transparent: Option<u8>,
    colours: Range<usize>,
    code_bits: usize,
    blocks: Range<usize>,
}

struct Scan<'a> {
    file: &'a [u8],
    at: usize,
    shared: Range<usize>,
    time: u64,
}

impl Scan<'_> {
    fn bytes<const N: usize>(&mut self) -> Option<[u8; N]> {
        let bytes = self.file.get(self.at..)?.first_chunk()?;
        self.at += N;
        Some(*bytes)
    }

    fn colours(&mut self, flags: u8) -> Option<Range<usize>> {
        let start = self.at;
        self.at += if flags & 0x80 == 0 { 0 } else { 6 << (flags & 7) };
        (self.at <= self.file.len()).then_some(start..self.at)
    }

    fn blocks(&mut self) -> Range<usize> {
        let start = self.at;
        while let Some(&length) = self.file.get(self.at) {
            self.at += 1 + usize::from(length);
            if length == 0 {
                break;
            }
        }
        start..self.at.min(self.file.len())
    }

    fn frame(&mut self) -> Option<Frame> {
        let mut control = [0; 4];
        loop {
            let [kind] = self.bytes()?;
            if kind == EXTENSION {
                let [label] = self.bytes()?;
                let blocks = self.blocks();
                if label == CONTROL
                    && let Some(&[4, ref fields @ ..]) = self.file[blocks].first_chunk::<5>()
                {
                    control = *fields;
                }
                continue;
            }
            if kind != IMAGE {
                return None;
            }
            let place: [u8; 8] = self.bytes()?;
            let [left, top, width, height] = array::from_fn(|at| u16::from_le_bytes([place[2 * at], place[2 * at + 1]]).into());
            let [flags] = self.bytes()?;
            let own = self.colours(flags)?;
            let colours = if own.is_empty() { self.shared.clone() } else { own };
            let [code_bits] = self.bytes()?;
            if colours.is_empty() || width == 0 || width * height > MAX_AREA || !(1..MAX_CODE_BITS).contains(&code_bits.into()) {
                return None;
            }
            let [rules, low, high, index] = control;
            let (start, delay) = (self.time, u64::from(u16::from_le_bytes([low, high])) * 10_000);
            self.time += if delay < SHORTEST_DELAY { DEFAULT_DELAY } else { delay };
            return Some(Frame {
                start,
                left,
                top,
                width,
                height,
                is_interlaced: flags & 0x40 != 0,
                disposal: rules >> 2 & 7,
                transparent: (rules & 1 != 0).then_some(index),
                colours,
                code_bits: code_bits.into(),
                blocks: self.blocks(),
            });
        }
    }
}

impl Frame {
    fn lines<'a>(&self, canvas: &'a mut [u32], across: usize) -> impl Iterator<Item = &'a mut [u32]> {
        let (left, right) = (self.left.min(across), (self.left + self.width).min(across));
        canvas.chunks_exact_mut(across).skip(self.top).take(self.height).map(move |line| &mut line[left..right])
    }

    fn stored(&self, row: usize) -> Range<usize> {
        let line = match row % 8 {
            _ if !self.is_interlaced => row,
            0 => row / 8,
            4 => self.height.div_ceil(8) + row / 8,
            2 | 6 => self.height.div_ceil(4) + row / 4,
            _ => self.height.div_ceil(2) + row / 2,
        };
        line * self.width..(line + 1) * self.width
    }
}

fn unpack(packed: &[u8], code_bits: usize, area: usize, out: &mut Vec<u8>) -> usize {
    out.resize(out.len().max(area + MAX_CODES + STEP), 0);
    let clear = 1 << code_bits;
    let mut strings = [(0, 0); MAX_CODES];
    let (mut bits, mut next, mut last) = (code_bits + 1, clear + 2, None);
    let (mut at, mut bit) = (0, 0);
    while at < area && bit + bits <= packed.len() * 8 {
        let rest = &packed[bit / 8..];
        let word = rest.first_chunk().copied().unwrap_or_else(|| array::from_fn(|at| rest.get(at).copied().unwrap_or(0)));
        let code = (u64::from_le_bytes(word) >> (bit % 8)) as usize & ((1 << bits) - 1);
        bit += bits;
        if code == clear {
            (bits, next, last) = (code_bits + 1, clear + 2, None);
            continue;
        }
        if let Some((start, length)) = last
            && next < MAX_CODES
        {
            strings[next] = (start, length + 1);
            next += 1;
            bits += usize::from(next >> bits != 0 && bits < MAX_CODE_BITS);
        }
        let (start, length) = if code < clear {
            out[at] = code as u8;
            (at, 1)
        } else if code > clear + 1 && code < next {
            strings[code]
        } else {
            break;
        };
        if start < at {
            for done in (0..length).step_by(STEP) {
                out.copy_within(start + done..start + done + STEP, at + done);
            }
            if start + length > at {
                out[at + length - 1] = out[at];
            }
        }
        last = Some((at, length));
        at += length;
    }
    at.min(area)
}

pub struct Gif {
    pub size: (u32, u32),
    pub duration: u64,
    file: Vec<u8>,
    frames: Vec<Frame>,
    drawn: usize,
    width: usize,
    canvas: Vec<u32>,
    covered: Vec<u32>,
    packed: Vec<u8>,
    indices: Vec<u8>,
    columns: Vec<usize>,
    rows: Vec<usize>,
}

impl Gif {
    pub fn open(file: Vec<u8>, edge: u32) -> Option<Self> {
        let mut scan = Scan { file: &file, at: 0, shared: 0..0, time: 0 };
        let is_known = matches!(&scan.bytes()?, b"GIF87a" | b"GIF89a");
        let [w0, w1, h0, h1, flags, _, _] = scan.bytes()?;
        let [width, height] = [[w0, w1], [h0, h1]].map(|side| usize::from(u16::from_le_bytes(side)));
        if !is_known || !(1..=MAX_EDGE).contains(&width) || !(1..=MAX_EDGE).contains(&height) {
            return None;
        }
        scan.shared = scan.colours(flags)?;
        let (mut frames, mut left) = (Vec::new(), MAX_DRAWN);
        while frames.len() < MAX_FRAMES {
            let start = scan.time;
            let Some(frame) = scan.frame() else { break };
            let Some(rest) = left.checked_sub(frame.width * frame.height) else {
                scan.time = start;
                break;
            };
            left = rest;
            frames.push(frame);
        }
        let first = frames.first()?;
        let area = first.width * first.height;
        let size = fit(width as u32, height as u32, edge);
        let picks = |from: usize, to: u32| (0..to as usize).map(|at| at * from / to as usize).collect();
        let mut gif = Self {
            size,
            duration: scan.time,
            frames,
            drawn: 0,
            width,
            canvas: vec![0; width * height],
            covered: Vec::new(),
            packed: Vec::new(),
            indices: Vec::new(),
            columns: picks(width, size.0),
            rows: picks(height, size.1),
            file,
        };
        (gif.draw() == area).then_some(gif)
    }

    fn clear_last(&mut self) {
        let Some(last) = self.drawn.checked_sub(1).map(|index| &self.frames[index]) else { return };
        let mut covered = self.covered.iter();
        for line in last.lines(&mut self.canvas, self.width) {
            match last.disposal {
                CLEARED => line.fill(0),
                RESTORED => line.iter_mut().zip(&mut covered).for_each(|(pixel, before)| *pixel = *before),
                _ => return,
            }
        }
    }

    fn colours(&self, frame: &Frame) -> [u32; 256] {
        let mut colours = [0; 256];
        for (colour, &[r, g, b]) in colours.iter_mut().zip(self.file[frame.colours.clone()].as_chunks().0) {
            *colour = u32::from_ne_bytes([r, g, b, 255]);
        }
        if let Some(index) = frame.transparent {
            colours[usize::from(index)] = 0;
        }
        colours
    }

    fn draw(&mut self) -> usize {
        self.clear_last();
        let frame = &self.frames[self.drawn];
        let colours = self.colours(frame);
        self.drawn += 1;
        if frame.disposal == RESTORED {
            self.covered.clear();
            frame.lines(&mut self.canvas, self.width).for_each(|line| self.covered.extend_from_slice(line));
        }
        self.packed.clear();
        let mut blocks = &self.file[frame.blocks.clone()];
        while let Some(length) = blocks.split_off_first() {
            let block = blocks.split_off(..blocks.len().min((*length).into())).unwrap_or_default();
            self.packed.extend_from_slice(block);
        }
        let count = unpack(&self.packed, frame.code_bits, frame.width * frame.height, &mut self.indices);
        for (row, line) in frame.lines(&mut self.canvas, self.width).enumerate() {
            let stored = frame.stored(row);
            for (pixel, &index) in line.iter_mut().zip(&self.indices[stored.start.min(count)..stored.end.min(count)]) {
                let colour = colours[usize::from(index)];
                *pixel = if colour == 0 { *pixel } else { colour };
            }
        }
        count
    }

    fn write(&self, out: &mut Vec<u8>) {
        if self.columns.len() * self.rows.len() == self.canvas.len() {
            return out.extend_from_slice(bytemuck::cast_slice(&self.canvas));
        }
        let start = out.len();
        out.resize(start + self.columns.len() * self.rows.len() * 4, 0);
        for (line, &row) in out[start..].as_chunks_mut().0.chunks_exact_mut(self.columns.len()).zip(&self.rows) {
            let source = &self.canvas[row * self.width..][..self.width];
            for (pixel, &column) in line.iter_mut().zip(&self.columns) {
                *pixel = source[column].to_ne_bytes();
            }
        }
    }

    pub fn write_frames(&mut self, from: u64, count: usize, bytes: usize) -> Vec<u8> {
        let first = self.frames.partition_point(|frame| frame.start < from);
        let last = (first + count).min(self.frames.len());
        let mut batch = Batch::new(last - first, bytes);
        for index in first..last {
            if index + 1 < self.drawn {
                self.canvas.fill(0);
                self.drawn = 0;
            }
            while self.drawn <= index {
                self.draw();
            }
            self.write(batch.push(self.frames[index].start));
        }
        batch.finish(last == self.frames.len())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{collections::HashMap, iter};

    type Pixel = [u8; 4];

    const RED: Pixel = [255, 0, 0, 255];
    const GREEN: Pixel = [0, 255, 0, 255];
    const BLUE: Pixel = [0, 0, 255, 255];
    const NONE: Pixel = [0; 4];

    fn noise(seed: u32) -> impl FnMut(usize) -> usize {
        let mut state = seed;
        move |limit| {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 8) as usize % limit
        }
    }

    fn pack(indices: &[u8], code_bits: usize) -> Vec<u8> {
        let clear = 1 << code_bits;
        let (mut strings, mut bits, mut next) = (HashMap::new(), code_bits + 1, clear + 2);
        let mut out = Vec::new();
        let mut put = |code: usize, bits: usize| out.extend((0..bits).map(|bit| code >> bit & 1 == 1));
        put(clear, bits);
        let mut last = usize::from(indices[0]);
        for &index in &indices[1..] {
            if let Some(&code) = strings.get(&(last, index)) {
                last = code;
                continue;
            }
            put(last, bits);
            if next < MAX_CODES {
                strings.insert((last, index), next);
            }
            last = index.into();
            next += 1;
            bits += usize::from((next - 1) >> bits != 0 && bits < MAX_CODE_BITS);
            if next == MAX_CODES + 700 {
                put(clear, bits);
                strings.clear();
                (bits, next) = (code_bits + 1, clear + 2);
            }
        }
        put(last, bits);
        bits += usize::from(next >> bits != 0 && bits < MAX_CODE_BITS);
        put(clear + 1, bits);
        out.chunks(8).map(|byte| byte.iter().rfold(0, |sum, &bit| sum << 1 | u8::from(bit))).collect()
    }

    fn film(width: u16, height: u16) -> Vec<u8> {
        let mut film = b"GIF89a".to_vec();
        film.extend([width, height].map(u16::to_le_bytes).as_flattened());
        film.extend([0x81, 0, 0, 0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255]);
        film
    }

    fn add(film: &mut Vec<u8>, rules: u8, place: [u16; 4], flags: u8, packed: &[u8]) {
        film.extend([EXTENSION, CONTROL, 4, rules, 5, 0, 0, 0, IMAGE]);
        film.extend(place.map(u16::to_le_bytes).as_flattened());
        film.extend([flags, 2]);
        for block in packed.chunks(255) {
            film.push(block.len() as u8);
            film.extend(block);
        }
        film.push(0);
    }

    fn play(film: &[u8], edge: u32) -> (Vec<u64>, Vec<Vec<Pixel>>) {
        let mut gif = Gif::open(film.to_vec(), edge).unwrap();
        let bytes = gif.size.0 as usize * gif.size.1 as usize * 4;
        let count = gif.frames.len();
        let reply = gif.write_frames(0, count, bytes);
        assert_eq!(gif.write_frames(0, count, bytes), reply, "the second loop differs");
        let (starts, pixels) = reply[24..].split_at(count * 8);
        let starts = starts.as_chunks().0.iter().map(|start| u64::from_le_bytes(*start)).collect();
        (starts, pixels.chunks_exact(bytes).map(|frame| frame.as_chunks().0.to_vec()).collect())
    }

    #[test]
    fn every_code_size_gives_the_packed_indices_back() {
        for code_bits in 2..=8 {
            let mut noise = noise(code_bits as u32);
            for run in [1, 3, 40, 9000] {
                let mut index = 0;
                let indices: Vec<u8> = (0..60_000)
                    .map(|_| {
                        index = if noise(run) == 0 { noise(1 << code_bits) as u8 } else { index };
                        index
                    })
                    .collect();
                let packed = pack(&indices, code_bits);
                let mut out = Vec::new();
                assert_eq!(unpack(&packed, code_bits, indices.len(), &mut out), indices.len());
                assert!(out.starts_with(&indices), "{code_bits} bits, runs of {run}");
                let half = unpack(&packed[..packed.len() / 2], code_bits, indices.len(), &mut out);
                assert!(half < indices.len() && out[..half] == indices[..half]);
            }
        }
    }

    #[test]
    fn frames_keep_clear_or_restore_what_is_below_them() {
        let (keep, clear, restore, see_through) = (1 << 2, 2 << 2, 3 << 2, 1);
        let mut data = film(2, 2);
        add(&mut data, see_through, [0, 0, 2, 2], 0, &pack(&[1, 1, 1, 0], 2));
        add(&mut data, restore, [1, 0, 1, 1], 0, &pack(&[2], 2));
        add(&mut data, clear | see_through, [0, 0, 1, 2], 0, &pack(&[0, 3], 2));
        add(&mut data, keep, [1, 1, 9, 9], 0, &pack(&[2; 81], 2));
        let (starts, frames) = play(&data, 2);
        assert_eq!(starts, [0, 50_000, 100_000, 150_000]);
        assert_eq!(frames, [[RED, RED, RED, NONE], [RED, GREEN, RED, NONE], [RED, RED, BLUE, NONE], [NONE, RED, NONE, GREEN]]);
    }

    #[test]
    fn an_interlaced_frame_looks_like_a_plain_one() {
        for height in 1..=20 {
            let mut noise = noise(height.into());
            let rows: Vec<Vec<u8>> = (0..height).map(|_| (0..7).map(|_| noise(4) as u8).collect()).collect();
            let passes = [(0, 8), (4, 8), (2, 4), (1, 2)];
            let order = passes.iter().flat_map(|&(first, step)| (first..rows.len()).step_by(step));
            let laced: Vec<u8> = order.flat_map(|row| rows[row].clone()).collect();
            let [plain, laced] = [(0, rows.concat()), (0x40, laced)].map(|(flags, indices)| {
                let mut data = film(7, height);
                add(&mut data, 0, [0, 0, 7, height], flags, &pack(&indices, 2));
                play(&data, 20)
            });
            assert_eq!(plain, laced, "{height} rows");
        }
    }

    #[test]
    fn a_damaged_frame_keeps_the_picture_below_and_the_film_goes_on() {
        let mut data = film(4, 1);
        let blue = pack(&[3; 4], 2);
        add(&mut data, 0, [0, 0, 4, 1], 0, &pack(&[1; 4], 2));
        add(&mut data, 0, [0, 0, 4, 1], 0, &blue[..1]);
        add(&mut data, 0, [0, 0, 4, 1], 0, &blue);
        assert_eq!(play(&data, 4).1, [[RED; 4], [BLUE, RED, RED, RED], [BLUE; 4]]);
        let mut broken = film(4, 1);
        add(&mut broken, 0, [0, 0, 4, 1], 0, &blue[..1]);
        assert!(Gif::open(broken, 4).is_none());
    }

    #[test]
    fn a_picture_one_pixel_wide_shrinks_only_in_height() {
        let mut data = film(1, 40);
        add(&mut data, 0, [0, 0, 1, 40], 0, &pack(&[1; 40], 2));
        assert_eq!(play(&data, 16).1, [[RED; 16]]);
    }

    #[test]
    fn only_the_wanted_frames_are_drawn_and_a_loop_starts_again() {
        let mut data = film(1, 1);
        for index in iter::repeat_n([1, 2, 3], MAX_FRAMES / 3 + 1).flatten() {
            add(&mut data, 0, [0, 0, 1, 1], 0, &pack(&[index], 2));
        }
        let mut gif = Gif::open(data, 1).unwrap();
        assert_eq!((gif.frames.len(), gif.drawn), (MAX_FRAMES, 1));
        assert_eq!(gif.duration, MAX_FRAMES as u64 * 50_000);
        let first = gif.write_frames(0, 3, 4);
        assert_eq!((first[8], &first[48..], gif.drawn), (0, [RED, GREEN, BLUE].as_flattened(), 3));
        let last = gif.write_frames(gif.duration - 50_000, 9, 4);
        assert_eq!((last[8], last[16], &last[32..], gif.drawn), (1, 1, &BLUE[..], MAX_FRAMES));
        assert_eq!(gif.write_frames(0, 3, 4), first);
    }

    #[test]
    fn a_film_with_too_many_pixels_ends_early() {
        let mut data = film(4000, 3000);
        add(&mut data, 0, [0, 0, 4000, 3000], 0, &pack(&vec![1; 12_000_000], 2));
        for _ in 0..200 {
            add(&mut data, 0, [0, 0, 4000, 3000], 0, &pack(&[2], 2));
        }
        let mut gif = Gif::open(data, 16).unwrap();
        assert_eq!((gif.frames.len(), gif.duration), (178, 178 * 50_000));
        assert_eq!(gif.write_frames(177 * 50_000, 9, 16 * 12 * 4)[8], 1);
    }

    #[test]
    fn refuses_what_is_no_film() {
        let mut data = film(1, 1);
        assert!(Gif::open(data.clone(), 64).is_none());
        add(&mut data, 0, [0, 0, 1, 1], 0, &pack(&[1], 2));
        assert!(Gif::open(data.clone(), 64).is_some());
        for (at, bytes) in [(4, [b'8', b'a']), (6, [0, 0]), (8, [0, 0]), (7, [0x11, 1])] {
            let mut other = data.clone();
            other[at..at + 2].copy_from_slice(&bytes);
            assert!(Gif::open(other, 64).is_none(), "{at}");
        }
        for length in 0..data.len() - 4 {
            assert!(Gif::open(data[..length].to_vec(), 64).is_none(), "{length}");
        }
    }
}
