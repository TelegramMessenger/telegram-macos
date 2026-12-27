mod bits;
mod transform;

use crate::budget::{Budget, Hold};
use bits::{Codes, Reader};

pub struct Jpeg {
    pub width: usize,
    pub height: usize,
    pub components: usize,
    pub samples: Vec<u8>,
}

const ORDER: [usize; 64] = [
    0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21,
    28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54,
    47, 55, 62, 63,
];
type Block = [i16; 64];

#[derive(Clone, Copy)]
struct Grid {
    x: usize,
    y: usize,
}

impl Grid {
    fn count(self) -> usize {
        self.x * self.y
    }
}

struct Plane {
    id: u8,
    factor: Grid,
    quantizer: usize,
    blocks: Vec<Block>,
    prediction: i32,
}

struct Frame {
    image: Jpeg,
    max: Grid,
    units: Grid,
    planes: Vec<Plane>,
    progressive: bool,
    scanned: bool,
    block_count: usize,
    _hold: Hold,
}

struct Tables {
    dc: [Option<Codes>; 4],
    ac: [Option<Codes>; 4],
    scale: [[f32; 64]; 4],
    interval: usize,
}

fn word(bytes: &[u8]) -> usize {
    u16::from_be_bytes([bytes[0], bytes[1]]) as usize
}

impl Tables {
    fn codes(&mut self, mut bytes: &[u8], budget: &mut Budget<'_>) -> Option<()> {
        while bytes.len() >= 17 {
            let id = (bytes[0] & 15) as usize;
            let counts = &bytes[1..17];
            let count: usize = counts.iter().map(|&n| n as usize).sum();
            if id >= 4 || count > 256 || bytes.len() < 17 + count || !budget.spend(1 << 14) {
                return None;
            }
            let codes = Codes::new(counts, &bytes[17..17 + count])?;
            let target = if bytes[0] & 0xf0 == 0 { &mut self.dc } else { &mut self.ac };
            target[id] = Some(codes);
            bytes = &bytes[17 + count..];
        }
        Some(())
    }

    fn quantizers(&mut self, mut bytes: &[u8]) -> Option<()> {
        while let Some((&kind, rest)) = bytes.split_first() {
            let target = self.scale.get_mut((kind & 15) as usize)?;
            let size = if kind < 16 { 1 } else { 2 };
            let values = rest.get(..64 * size)?;
            for (item, index) in values.chunks_exact(size).zip(ORDER) {
                target[index] = if size == 1 { item[0] as f32 } else { word(item) as f32 };
            }
            bytes = &rest[values.len()..];
        }
        Some(())
    }
}

pub fn decode(bytes: &[u8], transform: Option<i64>, budget: &mut Budget<'_>) -> Option<Jpeg> {
    let mut frame = None;
    let mut adobe = None;
    let mut tables = Tables { dc: [const { None }; 4], ac: [const { None }; 4], scale: [[1.0; 64]; 4], interval: 0 };
    let mut at = 0;
    while bytes.len() - at >= 4 {
        if bytes[at] != 255 || matches!(bytes[at + 1], 0 | 255) {
            at += 1;
            continue;
        }
        let marker = bytes[at + 1];
        at += 2;
        match marker {
            0xd9 => break,
            0xd0..=0xd8 | 1 => continue,
            _ => {}
        }
        let length = word(&bytes[at..]);
        if length < 2 {
            return None;
        }
        let end = bytes.len().min(at + length);
        let body = &bytes[at + 2..end];
        at = end;
        match marker {
            0xc0..=0xc2 if frame.is_none() => frame = Some(Frame::new(body, marker == 0xc2, budget)?),
            0xc0..=0xc3 | 0xc5..=0xc7 | 0xc9..=0xcb | 0xcd..=0xcf => return None,
            0xc4 => tables.codes(body, budget)?,
            0xdb => tables.quantizers(body)?,
            0xdd if body.len() >= 2 => tables.interval = word(body),
            0xee if body.len() >= 12 && body.starts_with(b"Adobe") => adobe = Some(body[11] != 0),
            0xda => {
                let Some(next) = frame.as_mut()?.scan(bytes, body, at, &tables, budget) else { break };
                at = next;
            }
            _ => {}
        }
    }
    let mut frame = frame?;
    let count = frame.planes.len();
    if !frame.scanned
        || !budget.take(frame.image.width * frame.image.height * count)
        || !budget.charge(frame.block_count, 256)
    {
        return None;
    }
    if frame.image.samples.is_empty() {
        frame.draw(&tables);
    }
    let rgb = frame.planes.iter().map(|p| p.id).eq(*b"RGB");
    let mixed = adobe.unwrap_or(!rgb && transform.map_or(count == 3, |v| v != 0));
    if count >= 3 && mixed {
        frame.image.mix();
    }
    Some(frame.image)
}

impl Frame {
    fn new(body: &[u8], progressive: bool, budget: &mut Budget<'_>) -> Option<Self> {
        if body.len() < 6 || body[0] != 8 {
            return None;
        }
        let height = word(&body[1..]);
        let width = word(&body[3..]);
        let count = body[5] as usize;
        if width == 0
            || height == 0
            || width * height > (1 << 28).min(budget.data() / 4)
            || !matches!(count, 1 | 3 | 4)
            || body.len() < 6 + 3 * count
        {
            return None;
        }
        let mut planes = Vec::with_capacity(count);
        let mut max = Grid { x: 1, y: 1 };
        for item in body[6..6 + 3 * count].as_chunks::<3>().0 {
            let mut factor = Grid { x: (item[1] >> 4) as usize, y: (item[1] & 15) as usize };
            if !(1..=4).contains(&factor.x) || !(1..=4).contains(&factor.y) || item[2] >= 4 {
                return None;
            }
            if count == 1 {
                factor = max;
            }
            max.x = max.x.max(factor.x);
            max.y = max.y.max(factor.y);
            planes.push(Plane { id: item[0], factor, quantizer: item[2] as usize, blocks: Vec::new(), prediction: 0 });
        }
        let units = Grid { x: width.div_ceil(8 * max.x), y: height.div_ceil(8 * max.y) };
        let block_count = units.count() * planes.iter().map(|p| p.factor.count()).sum::<usize>();
        let hold = budget.hold(block_count.checked_mul(128)?)?;
        if !budget.charge(width, height) {
            return None;
        }
        let image = Jpeg { width, height, components: count, samples: Vec::new() };
        Some(Self { image, max, units, planes, progressive, scanned: false, block_count, _hold: hold })
    }

    fn draw(&mut self, tables: &Tables) {
        self.image.samples.resize(self.image.width * self.image.height * self.planes.len(), 128);
        for (channel, plane) in self.planes.iter_mut().enumerate() {
            let columns = self.units.x * plane.factor.x;
            for (index, block) in plane.blocks.iter().enumerate() {
                let pos = Grid { x: index % columns, y: index / columns };
                self.image.put(channel, self.max, plane.factor, pos, block, &tables.scale[plane.quantizer]);
            }
            plane.blocks = Vec::new();
        }
    }

    fn scan(
        &mut self,
        bytes: &[u8],
        header: &[u8],
        start: usize,
        tables: &Tables,
        budget: &mut Budget<'_>,
    ) -> Option<usize> {
        let count = *header.first()? as usize;
        if !(1..=4).contains(&count) || header.len() < 4 + 2 * count {
            return None;
        }
        let mut selectors = [(0, 0, 0); 4];
        for (i, pair) in header[1..1 + 2 * count].as_chunks::<2>().0.iter().enumerate() {
            let channel = self.planes.iter().position(|plane| plane.id == pair[0])?;
            if selectors[..i].iter().any(|&(other, _, _)| other == channel) {
                return None;
            }
            self.planes[channel].prediction = 0;
            selectors[i] = (channel, (pair[1] >> 4 & 3) as usize, (pair[1] & 3) as usize);
        }
        let selectors = &selectors[..count];
        let scan = Scan::new(self.progressive, &header[1 + count * 2..]);
        if scan.first > scan.last || (scan.first != 0 && count != 1) {
            return None;
        }
        let single = count == 1;
        let mut size = self.units;
        let row_blocks = if single {
            let factor = self.planes[selectors[0].0].factor;
            size.x = (self.image.width * factor.x).div_ceil(8 * self.max.x);
            size.y = (self.image.height * factor.y).div_ceil(8 * self.max.y);
            size.x
        } else {
            size.x * selectors.iter().map(|&(i, _, _)| self.planes[i].factor.count()).sum::<usize>()
        };
        let stream = !self.scanned
            && !self.progressive
            && count == self.planes.len()
            && budget.left() > self.image.width * self.image.height * count + self.block_count * (32 + 256)
            && last_scan(&bytes[start..]);
        if stream {
            self.image.samples.resize(self.image.width * self.image.height * count, 128);
        } else if !self.scanned {
            for plane in &mut self.planes {
                plane.blocks.resize(self.units.count() * plane.factor.count(), [0; 64]);
            }
        }
        self.scanned = true;
        let mut reader = Reader::new(bytes, start);
        let mut run = 0;
        let mut left = tables.interval;
        for row in 0..size.y {
            if !budget.charge(row_blocks, 32) {
                return None;
            }
            for column in 0..size.x {
                if tables.interval > 0 {
                    if left == 0 {
                        if !reader.restart() {
                            return Some(reader.at);
                        }
                        for plane in &mut self.planes {
                            plane.prediction = 0;
                        }
                        run = 0;
                        left = tables.interval;
                    }
                    left -= 1;
                }
                for &(channel, dc, ac) in selectors {
                    let plane = &mut self.planes[channel];
                    let span = if single { Grid { x: 1, y: 1 } } else { plane.factor };
                    for y in 0..span.y {
                        for x in 0..span.x {
                            let pos = Grid { x: column * span.x + x, y: row * span.y + y };
                            let mut temp = [0; 64];
                            let block = if stream {
                                &mut temp
                            } else {
                                plane.blocks.get_mut(pos.y * self.units.x * plane.factor.x + pos.x)?
                            };
                            let ok = scan.read(
                                &mut reader,
                                block,
                                &mut plane.prediction,
                                &mut run,
                                tables.dc[dc].as_ref(),
                                tables.ac[ac].as_ref(),
                            );
                            if stream {
                                self.image.put(
                                    channel,
                                    self.max,
                                    plane.factor,
                                    pos,
                                    block,
                                    &tables.scale[plane.quantizer],
                                );
                            }
                            ok?;
                        }
                    }
                }
            }
            if reader.finished() {
                break;
            }
        }
        Some(reader.at)
    }
}

fn last_scan(bytes: &[u8]) -> bool {
    for pair in bytes.windows(2) {
        if pair[0] == 255 && !matches!(pair[1], 0 | 255 | 0xd0..=0xd7) {
            return pair[1] == 0xd9;
        }
    }
    true
}

struct Scan {
    first: usize,
    last: usize,
    refine: bool,
    shift: usize,
    progressive: bool,
}

impl Scan {
    fn new(progressive: bool, header: &[u8]) -> Self {
        if progressive {
            Self {
                first: header[0] as usize,
                last: header[1].min(63) as usize,
                refine: header[2] >> 4 != 0,
                shift: (header[2] & 15).min(13) as usize,
                progressive,
            }
        } else {
            Self { first: 0, last: 63, refine: false, shift: 0, progressive }
        }
    }

    fn read(
        &self,
        reader: &mut Reader<'_>,
        block: &mut Block,
        prediction: &mut i32,
        run: &mut usize,
        dc: Option<&Codes>,
        ac: Option<&Codes>,
    ) -> Option<()> {
        if self.first == 0 {
            if !self.refine {
                let size = reader.symbol(dc?).min(15);
                *prediction = prediction.wrapping_add(reader.signed(size));
                block[0] = (*prediction << self.shift) as i16;
            } else if reader.bits(1) != 0 {
                block[0] |= 1 << self.shift;
            }
        }
        if self.last == 0 {
            return Some(());
        }
        let codes = ac?;
        let mut place = self.first.max(1);
        if self.refine {
            self.refine_ac(reader, codes, block, place, run);
        } else if *run > 0 {
            *run -= 1;
        } else {
            while place <= self.last {
                let symbol = reader.symbol(codes);
                let size = symbol & 15;
                let skip = symbol >> 4;
                if size == 0 {
                    if skip == 15 {
                        place += 16;
                        continue;
                    }
                    if self.progressive && skip > 0 {
                        *run = (1 << skip) - 1 + reader.bits(skip);
                    }
                    break;
                }
                place += skip;
                if place > self.last {
                    break;
                }
                block[ORDER[place]] = (reader.signed(size) << self.shift) as i16;
                place += 1;
            }
        }
        Some(())
    }

    fn refine_ac(&self, reader: &mut Reader<'_>, codes: &Codes, block: &mut Block, mut place: usize, run: &mut usize) {
        let step = 1i16 << self.shift;
        let refine = |value: &mut i16, reader: &mut Reader<'_>| {
            if reader.bits(1) != 0 && *value & step == 0 {
                *value = value.wrapping_add(if *value > 0 { step } else { -step });
            }
        };
        if *run == 0 {
            while place <= self.last {
                let symbol = reader.symbol(codes);
                let mut skip = symbol >> 4;
                let value = if symbol & 15 == 0 {
                    if skip != 15 {
                        *run = (1 << skip) + reader.bits(skip);
                        break;
                    }
                    0
                } else if reader.bits(1) != 0 {
                    step
                } else {
                    -step
                };
                while place <= self.last {
                    let old = &mut block[ORDER[place]];
                    place += 1;
                    if *old != 0 {
                        refine(old, reader);
                    } else if skip == 0 {
                        *old = value;
                        break;
                    } else {
                        skip -= 1;
                    }
                }
            }
        }
        if *run > 0 {
            for &i in &ORDER[place..self.last + 1] {
                if block[i] != 0 {
                    refine(&mut block[i], reader);
                }
            }
            *run -= 1;
        }
    }
}
