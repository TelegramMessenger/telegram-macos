use crate::path::{Contours, Point};

pub fn uint(bytes: &[u8], at: usize, size: usize) -> Option<usize> {
    let part = bytes.get(at..at.checked_add(size)?)?;
    Some(part.iter().fold(0, |value, byte| value << 8 | usize::from(*byte)))
}

fn short(bytes: &[u8], at: usize) -> Option<f64> {
    uint(bytes, at, 2).map(|value| f64::from(value as u16 as i16))
}

fn first(count: usize, is_after: impl Fn(usize) -> bool) -> usize {
    let (mut low, mut high) = (0, count);
    while low < high {
        let middle = (low + high) / 2;
        if is_after(middle) { high = middle } else { low = middle + 1 }
    }
    low
}

#[derive(Clone, Copy, Debug)]
pub struct CharacterMap<'a> {
    file: &'a [u8],
    segments: usize,
    is_sorted: bool,
}

impl<'a> CharacterMap<'a> {
    pub fn new(file: &'a [u8]) -> Self {
        let segments = if uint(file, 0, 2) == Some(4) { uint(file, 6, 2).unwrap_or(0).div_ceil(2) } else { 0 };
        let end = |segment: usize| uint(file, 14 + segment * 2, 2);
        let is_sorted =
            segments < 2 || end(segments - 1).is_some() && (1..segments).all(|next| end(next - 1) <= end(next));
        Self { file, segments, is_sorted }
    }

    pub fn segments(&self) -> usize {
        self.segments
    }

    pub fn glyph(&self, code: usize) -> Option<usize> {
        let word = |at: usize| uint(self.file, at, 2);
        let glyph = match word(0)? {
            0 if code < 256 => uint(self.file, 6 + code, 1).unwrap_or(0),
            4 if code < 0x10000 => self.segment(code)?,
            6 => {
                let (first, count) = (word(6)?, word(8)?);
                if code < first || code >= first + count {
                    return None;
                }
                word(10 + (code - first) * 2).unwrap_or(0)
            }
            12 => self.group(code)?,
            _ => return None,
        };
        (glyph > 0).then_some(glyph)
    }

    fn segment(&self, code: usize) -> Option<usize> {
        let word = |at: usize| uint(self.file, at, 2);
        let size = word(6)?;
        let is_after = |segment: usize| word(14 + segment * 2).is_none_or(|end| end >= code);
        let segment = if self.is_sorted {
            first(self.segments, is_after)
        } else {
            (0..self.segments).find(|segment| is_after(*segment)).unwrap_or(self.segments)
        };
        if segment >= self.segments {
            return None;
        }
        word(14 + segment * 2)?;
        let at = 16 + size + segment * 2;
        let first = word(at).filter(|first| code >= *first)?;
        let (delta, offset) = (word(at + size)?, word(at + size * 2)?);
        let glyph = match offset {
            0 | 0xFFFF => code + delta,
            _ => match word(at + size * 2 + offset + (code - first) * 2) {
                None | Some(0) => 0,
                Some(glyph) => glyph + delta,
            },
        };
        Some(glyph & 0xFFFF)
    }

    fn group(&self, code: usize) -> Option<usize> {
        let long = |at: usize| uint(self.file, at, 4);
        let (mut low, mut high) = (0, long(12)?.min(self.file.len() / 12));
        while low < high {
            let middle = (low + high) / 2;
            let entry = 16 + middle * 12;
            let (first, last, start) = (long(entry)?, long(entry + 4)?, long(entry + 8)?);
            if code < first {
                high = middle;
            } else if code > last {
                low = middle + 1;
            } else {
                return Some(start + code - first);
            }
        }
        Some(0)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Outlines<'a> {
    pub locations: &'a [u8],
    pub has_long_locations: bool,
    pub glyphs: usize,
    pub units_per_em: f64,
    pub size: Option<usize>,
}

impl Outlines<'_> {
    pub const MOST_STEPS: i64 = 1 << 16;

    pub fn outline<Bytes: AsRef<[u8]>>(
        &self,
        glyph: usize,
        room: &mut i64,
        contours: &mut Contours,
        read: impl FnMut(usize, usize) -> Option<Bytes>,
    ) -> bool {
        self.draw(glyph, room, contours, read, true)
    }

    pub fn outline_in_any_order<Bytes: AsRef<[u8]>>(
        &self,
        glyph: usize,
        room: &mut i64,
        contours: &mut Contours,
        read: impl FnMut(usize, usize) -> Option<Bytes>,
    ) -> bool {
        self.draw(glyph, room, contours, read, false)
    }

    fn draw<Bytes: AsRef<[u8]>>(
        &self,
        glyph: usize,
        room: &mut i64,
        contours: &mut Contours,
        read: impl FnMut(usize, usize) -> Option<Bytes>,
        is_ordered: bool,
    ) -> bool {
        let known = contours.points().len();
        let mut pen = Pen { outlines: self, is_ordered, room, contours, read, flags: Vec::new(), points: Vec::new() };
        let is_whole = pen.draw(glyph, 0);
        for point in &mut contours.points_mut()[known..] {
            *point = [point[0] / self.units_per_em, point[1] / self.units_per_em];
        }
        is_whole
    }

    fn place(&self, glyph: usize, is_ordered: bool) -> Option<(usize, usize)> {
        let (size, scale) = if self.has_long_locations { (4, 1) } else { (2, 2) };
        let place = |glyph: usize| uint(self.locations, glyph.checked_mul(size)?, size).map(|place| place * scale);
        let start = place(glyph)?;
        let end = place(glyph + 1).filter(|&end| is_ordered || end >= start).or(self.size)?;
        Some((start, end))
    }
}

struct Pen<'a, Read> {
    outlines: &'a Outlines<'a>,
    is_ordered: bool,
    room: &'a mut i64,
    contours: &'a mut Contours,
    read: Read,
    flags: Vec<u8>,
    points: Vec<Point>,
}

impl<Bytes: AsRef<[u8]>, Read: FnMut(usize, usize) -> Option<Bytes>> Pen<'_, Read> {
    fn draw(&mut self, glyph: usize, depth: usize) -> bool {
        if depth >= 8 || glyph >= self.outlines.glyphs {
            return false;
        }
        let Some((start, end)) = self.outlines.place(glyph, self.is_ordered) else { return false };
        if end <= start {
            return true;
        }
        let Some(file) = (self.read)(start, end - start) else { return false };
        let file = file.as_ref();
        match uint(file, 0, 2) {
            None => false,
            Some(0) => *self.room > 0,
            Some(count) if count < 0x8000 => self.simple(file, count).is_some(),
            Some(_) => self.composite(file, depth).unwrap_or(false),
        }
    }

    fn composite(&mut self, file: &[u8], depth: usize) -> Option<bool> {
        let (mut at, mut flags, mut is_whole) = (10, 0x20, true);
        while flags & 0x20 != 0 {
            *self.room = self.room.saturating_sub(16);
            if *self.room <= 0 {
                return None;
            }
            flags = uint(file, at, 2)?;
            let part = uint(file, at + 2, 2)?;
            at += 4;
            let is_wide = flags & 1 != 0;
            let size = if is_wide { 2 } else { 1 };
            let distance = |value: usize| match (flags & 2 != 0, is_wide) {
                (false, _) => 0.0,
                (true, true) => f64::from(value as u16 as i16),
                (true, false) => f64::from(value as u8 as i8),
            };
            let (x, y) = (distance(uint(file, at, size)?), distance(uint(file, at + size, size)?));
            at += size * 2;
            let mut factors = [0.0; 4];
            let count = match flags {
                _ if flags & 8 != 0 => 1,
                _ if flags & 0x40 != 0 => 2,
                _ if flags & 0x80 != 0 => 4,
                _ => 0,
            };
            for factor in &mut factors[..count] {
                *factor = short(file, at)? / 16384.0;
                at += 2;
            }
            let [a, b, c, d] = match (count, factors) {
                (0, _) => [1.0, 0.0, 0.0, 1.0],
                (1, [scale, ..]) => [scale, 0.0, 0.0, scale],
                (2, [across, up, ..]) => [across, 0.0, 0.0, up],
                (_, factors) => factors,
            };
            let known = self.contours.points().len();
            is_whole &= self.draw(part, depth + 1);
            for point in &mut self.contours.points_mut()[known..] {
                *point = [a * point[0] + c * point[1] + x, b * point[0] + d * point[1] + y];
            }
        }
        Some(is_whole)
    }

    fn simple(&mut self, file: &[u8], count: usize) -> Option<()> {
        *self.room = self.room.saturating_sub(count as i64);
        if *self.room <= 0 {
            return None;
        }
        let ends = file.get(10..10 + count * 2)?.as_chunks().0.iter().map(|end| usize::from(u16::from_be_bytes(*end)));
        let last = ends.clone().next_back()?;
        let is_rising = ends.clone().zip(ends.clone().skip(1)).all(|(end, next)| end < next);
        if last as i64 >= *self.room || !is_rising {
            return None;
        }
        let mut at = 12 + count * 2 + uint(file, 10 + count * 2, 2)?;
        let count = last + 1;
        *self.room = self.room.saturating_sub(count as i64);
        self.flags.clear();
        while self.flags.len() < count {
            let flag = *file.get(at)?;
            let times = if flag & 8 == 0 { 0 } else { usize::from(*file.get(at + 1)?) };
            self.flags.resize((self.flags.len() + times + 1).min(count), flag);
            at += if flag & 8 == 0 { 1 } else { 2 };
        }
        self.points.clear();
        self.points.resize(count, [0.0; 2]);
        for axis in 0..2 {
            let mut value = 0.0;
            for (point, flag) in self.points.iter_mut().zip(&self.flags) {
                let (is_short, is_same) = (flag & (2 << axis) != 0, flag & (16 << axis) != 0);
                if is_short {
                    let step = f64::from(*file.get(at)?);
                    value += if is_same { step } else { -step };
                    at += 1;
                } else if !is_same {
                    value += short(file, at)?;
                    at += 2;
                }
                point[axis] = value;
            }
        }
        let mut first = 0;
        for end in ends {
            if end > first {
                contour(&self.points[first..=end], &self.flags[first..=end], self.contours);
            }
            first = end + 1;
        }
        Some(())
    }
}

fn contour(points: &[Point], flags: &[u8], contours: &mut Contours) {
    let is_on_curve = |flag: &u8| flag & 1 != 0;
    let first = flags.iter().position(is_on_curve);
    let half = |a: Point, b: Point| [(a[0] + b[0]) / 2.0, (a[1] + b[1]) / 2.0];
    let start = first.map_or_else(|| half(points[0], points[points.len() - 1]), |first| points[first]);
    let split = first.map_or(0, |first| first + 1);
    let (mut from, mut bend) = (start, None::<Point>);
    contours.push([start]);
    let mut add = |bend: Option<Point>, end: Point| {
        let (first, second) = match bend {
            Some(bend) => {
                let middle = [bend[0] * 2.0, bend[1] * 2.0];
                let third = |point: Point| [(point[0] + middle[0]) / 3.0, (point[1] + middle[1]) / 3.0];
                (third(from), third(end))
            }
            None => {
                let step = [(end[0] - from[0]) / 3.0, (end[1] - from[1]) / 3.0];
                ([from[0] + step[0], from[1] + step[1]], [end[0] - step[0], end[1] - step[1]])
            }
        };
        contours.extend_last([first, second, end]);
        from = end;
    };
    let places = points[split..].iter().chain(&points[..split]);
    for (point, flag) in places.zip(flags[split..].iter().chain(&flags[..split])) {
        if is_on_curve(flag) {
            add(bend.take(), *point);
        } else {
            if let Some(last) = bend {
                add(bend, half(last, *point));
            }
            bend = Some(*point);
        }
    }
    if bend.is_some() {
        add(bend, start);
    }
}
