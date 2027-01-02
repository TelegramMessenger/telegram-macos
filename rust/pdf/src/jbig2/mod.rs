mod arithmetic;
mod bitmap;
mod huffman;
mod symbols;

use crate::budget::{Budget, Hold, PAGE_WORK};
use arithmetic::Coder;
use bitmap::{Bitmap, Size};
use huffman::Table;
use std::collections::HashMap;
use std::rc::Rc;

#[derive(Debug)]
struct Invalid;

type Result<T> = std::result::Result<T, Invalid>;
type Point = (i64, i64);
type Places = [Point; 4];

fn check(condition: bool) -> Result<()> {
    condition.then_some(()).ok_or(Invalid)
}

fn spend(budget: &mut Budget<'_>, width: usize, height: usize, share: usize) -> Result<()> {
    let mut cost = width;
    for factor in [height, share, 8] {
        cost = cost.checked_mul(factor).filter(|&n| n <= PAGE_WORK).ok_or(Invalid)?;
    }
    check(budget.spend(cost))
}

struct Contexts {
    states: Vec<u8>,
    _hold: Hold,
}

impl Contexts {
    fn new(count: usize, budget: &mut Budget<'_>) -> Result<Self> {
        spend(budget, count / 32, 1, 1)?;
        let hold = budget.hold(count).ok_or(Invalid)?;
        Ok(Self { states: vec![0; count], _hold: hold })
    }
}

struct Input<'a> {
    rest: &'a [u8],
    bit: usize,
}

impl<'a> Input<'a> {
    fn new(rest: &'a [u8]) -> Self {
        Self { rest, bit: 0 }
    }

    fn take(&mut self, count: usize) -> Result<&'a [u8]> {
        let (bytes, rest) = self.rest.split_at_checked(count).ok_or(Invalid)?;
        self.rest = rest;
        Ok(bytes)
    }

    fn unsigned(&mut self, count: usize) -> Result<usize> {
        Ok(self.take(count)?.iter().fold(0, |v, &b| (v << 8) | usize::from(b)))
    }

    fn signed(&mut self) -> Result<i64> {
        Ok(i64::from(self.unsigned(4)? as i32))
    }

    fn places(&mut self, count: usize) -> Result<Places> {
        let mut places = [(0, 0); 4];
        for place in places.iter_mut().take(count) {
            *place = (i64::from(self.unsigned(1)? as i8), i64::from(self.unsigned(1)? as i8));
        }
        Ok(places)
    }

    fn bits(&mut self, mut count: usize) -> Result<usize> {
        let mut value = 0;
        while count > 0 {
            let byte = usize::from(*self.rest.first().ok_or(Invalid)?);
            let n = count.min(8 - self.bit);
            self.bit += n;
            value = value << n | (byte >> (8 - self.bit)) & ((1 << n) - 1);
            if self.bit == 8 {
                self.align();
            }
            count -= n;
        }
        Ok(value)
    }

    #[inline]
    fn peek(&self, count: usize) -> (usize, usize) {
        if self.rest.len() >= 2 {
            let word = (usize::from(self.rest[0]) << 8) | usize::from(self.rest[1]);
            return ((word >> (16 - self.bit - count)) & ((1 << count) - 1), count);
        }
        if let Some(&byte) = self.rest.first() {
            let available = (8 - self.bit).min(count);
            let shifted = (usize::from(byte) >> (8 - self.bit - available)) & ((1 << available) - 1);
            return (shifted << (count - available), available);
        }
        (0, 0)
    }

    #[inline]
    fn skip(&mut self, count: usize) {
        let total = self.bit + count;
        self.rest = &self.rest[total / 8..];
        self.bit = total & 7;
    }

    fn align(&mut self) {
        if self.bit > 0 {
            self.rest = &self.rest[1..];
            self.bit = 0;
        }
    }

    fn body(&mut self) -> Result<Self> {
        let mut length = self.unsigned(4)?;
        if length == u32::MAX as usize {
            let mark = if self.rest.get(17).is_some_and(|b| b & 1 != 0) { [0, 0] } else { [0xff, 0xac] };
            if let Some(index) = self.rest.windows(6).skip(18).position(|bytes| bytes.starts_with(&mark)) {
                length = 18 + index + 6;
            }
        }
        Ok(Self::new(self.take(length.min(self.rest.len()))?))
    }
}

enum Segment {
    Symbols { images: Vec<Rc<Bitmap>>, kept: Option<(Contexts, Contexts)> },
    Patterns(Vec<Bitmap>),
    Region(Bitmap),
    Table(Table),
}

struct Decoder<'a, 'b> {
    budget: &'a mut Budget<'b>,
}

pub fn decode(bytes: &[u8], shared: &[u8], width: usize, height: usize, budget: &mut Budget<'_>) -> Option<Vec<u8>> {
    if !budget.charge(width, height.checked_mul(2)?) {
        return None;
    }
    let frame = Size::new(width, height);
    let mut page = Bitmap::new(frame, budget, false).ok()?;
    let mut decoder = Decoder { budget };
    let mut segments = HashMap::new();
    for data in [shared, bytes] {
        if decoder.read(data, &mut page, &mut segments).is_err() {
            if page.is_blank() {
                return None;
            }
            break;
        }
    }
    if !decoder.budget.take(frame.bytes()) {
        return None;
    }
    Some(page.into_image(frame))
}

impl Decoder<'_, '_> {
    fn read(&mut self, bytes: &[u8], page: &mut Bitmap, segments: &mut HashMap<usize, Segment>) -> Result<()> {
        let mut input = Input::new(bytes);
        while input.rest.len() >= 11 {
            let number = input.unsigned(4)?;
            let flags = input.unsigned(1)?;
            let kind = flags & 63;
            let prefix = input.unsigned(1)?;
            let (count, marks) = if prefix >> 5 == 7 {
                let count = (prefix & 31) << 24 | input.unsigned(3)?;
                check(count < 1 << 16)?;
                (count, (count + 8) / 8)
            } else {
                (prefix >> 5, 0)
            };
            let size = if number <= 256 {
                1
            } else if number <= 65536 {
                2
            } else {
                4
            };
            spend(self.budget, count + 16, 1, 1)?;
            input.take(marks)?;
            let mut others = Vec::new();
            for _ in 0..count {
                if let Some(segment) = segments.get(&input.unsigned(size)?) {
                    others.push(segment);
                }
            }
            input.take(if flags & 64 != 0 { 4 } else { 1 })?;
            let mut body = input.body()?;
            let segment = match kind {
                0 => Some(self.symbols(body, &others)?),
                16 => Some(Segment::Patterns(self.patterns(&mut body)?)),
                53 => Some(Segment::Table(Table::read(&mut body, self.budget)?)),
                4 | 6 | 7 | 20 | 22 | 23 | 36 | 38 | 39 | 40 | 42 | 43 => {
                    let size = Size::new(body.unsigned(4)?, body.unsigned(4)?);
                    let origin = (body.signed()?, body.signed()?);
                    let rule = body.unsigned(1)? & 7;
                    let image = match kind {
                        4..=7 => self.read_text(body, size, &others)?,
                        20..=23 => {
                            let patterns = others
                                .iter()
                                .find_map(|s| match s {
                                    Segment::Patterns(p) => Some(p.as_slice()),
                                    _ => None,
                                })
                                .ok_or(Invalid)?;
                            self.halftone(&mut body, size, patterns)?
                        }
                        36..=39 => self.read_generic(&mut body, size)?,
                        _ => {
                            let old = others.iter().find_map(|s| match s {
                                Segment::Region(image) => Some(image),
                                _ => None,
                            });
                            let offset = if old.is_some() { (0, 0) } else { (-origin.0, -origin.1) };
                            self.read_refinement(&mut body, size, old.unwrap_or(page), offset)?
                        }
                    };
                    if matches!(kind, 4 | 20 | 36 | 40) {
                        Some(Segment::Region(image))
                    } else {
                        page.draw(&image, origin, rule);
                        None
                    }
                }
                48 => {
                    let width = body.unsigned(4)?;
                    let height = match body.unsigned(4)? {
                        0xffff_ffff => page.size.height,
                        h => h,
                    };
                    body.take(8)?;
                    let black = body.unsigned(1)? & 4 != 0;
                    *page = Bitmap::new(Size::new(width, height), self.budget, black)?;
                    None
                }
                _ => None,
            };
            if let Some(segment) = segment {
                segments.insert(number, segment);
            } else {
                segments.remove(&number);
            }
        }
        Ok(())
    }
}
