use super::{Budget, Coder, Contexts, Decoder, Hold, Input, Invalid, Places, Point, Result, check, spend};
use telegram_picture_compression::{FaxReader, Layout, Scheme};

#[derive(Clone, Copy, PartialEq, Eq)]
pub(super) struct Size {
    pub width: usize,
    pub height: usize,
}

impl Size {
    pub(super) fn new(width: usize, height: usize) -> Self {
        Self { width, height }
    }

    fn fits(self, limit: usize) -> bool {
        self.width <= 1 << 16
            && self.height <= 1 << 16
            && self.width.checked_mul(self.height).is_some_and(|n| n <= limit)
    }

    fn line(self) -> usize {
        self.width.div_ceil(8)
    }

    pub(super) fn bytes(self) -> usize {
        self.line() * self.height
    }

    pub(super) fn pixels(self) -> usize {
        self.width * self.height
    }
}

pub(super) struct Bitmap {
    pub size: Size,
    bytes: Vec<u8>,
    _hold: Hold,
}

fn tail(width: usize) -> u8 {
    u8::MAX << ((8 - (width & 7)) & 7)
}

fn apply_full<const RULE: usize>(dst: &mut u8, src: u8) {
    match RULE {
        0 => *dst |= src,
        1 => *dst &= src,
        2 => *dst ^= src,
        3 => *dst = !(*dst ^ src),
        _ => *dst = src,
    }
}

fn apply_masked<const RULE: usize>(dst: &mut u8, src: u8, mask: u8) {
    match RULE {
        0 => *dst |= src & mask,
        1 => *dst &= src | !mask,
        2 => *dst ^= src & mask,
        3 => *dst ^= !src & mask,
        _ => *dst = (*dst & !mask) | (src & mask),
    }
}

struct DrawSpan {
    x0: usize,
    count: usize,
    target: usize,
    from: usize,
    to: usize,
    top: i64,
    dst_line: usize,
    src_line: usize,
}

fn draw_with_rule<const RULE: usize>(dst: &mut [u8], src: &[u8], span: DrawSpan, aligned: bool) {
    if aligned {
        let full = span.count / 8;
        let has_tail = span.count & 7 != 0;
        let mask = tail(span.count);
        let src_start = span.x0 / 8;
        let dst_start = span.target / 8;
        for y in span.from..span.to {
            let row = &src[y * span.src_line + src_start..];
            let out = &mut dst[(y as i64 + span.top) as usize * span.dst_line + dst_start..];
            if RULE == 4 {
                out[..full].copy_from_slice(&row[..full]);
            } else {
                for (d, &s) in out[..full].iter_mut().zip(&row[..full]) {
                    apply_full::<RULE>(d, s);
                }
            }
            if has_tail {
                apply_masked::<RULE>(&mut out[full], row[full], mask);
            }
        }
        return;
    }
    let first = span.target / 8;
    let last = (span.target + span.count - 1) / 8;
    let skip = span.target & 7;
    let first_mask = u8::MAX >> skip;
    let last_mask = u8::MAX << (7 - ((span.target + span.count - 1) & 7));
    let from_bit = span.x0 as isize - skip as isize;
    let rshift = 8 - (from_bit & 7) as u32;
    let src_base = from_bit >> 3;
    let width = last - first + 1;
    for y in span.from..span.to {
        let row = &src[y * span.src_line..(y + 1) * span.src_line];
        let out = &mut dst[(y as i64 + span.top) as usize * span.dst_line + first..][..width];
        let (mut prev, mut next) = if src_base < 0 {
            (0u16, 0usize)
        } else {
            let start = src_base as usize;
            (u16::from(row[start]), start + 1)
        };
        if let [only] = out {
            let curr = u16::from(row.get(next).copied().unwrap_or(0));
            apply_masked::<RULE>(only, (((prev << 8) | curr) >> rshift) as u8, first_mask & last_mask);
            continue;
        }
        let [head, mid @ .., end] = out else { continue };
        let curr = u16::from(row.get(next).copied().unwrap_or(0));
        next += 1;
        apply_masked::<RULE>(head, (((prev << 8) | curr) >> rshift) as u8, first_mask);
        prev = curr;
        let ready = mid.len().min(row.len().saturating_sub(next));
        for (d, &byte) in mid[..ready].iter_mut().zip(&row[next..next + ready]) {
            let curr = u16::from(byte);
            apply_full::<RULE>(d, (((prev << 8) | curr) >> rshift) as u8);
            prev = curr;
        }
        next += ready;
        for d in &mut mid[ready..] {
            apply_full::<RULE>(d, ((prev << 8) >> rshift) as u8);
            prev = 0;
        }
        let curr = u16::from(row.get(next).copied().unwrap_or(0));
        apply_masked::<RULE>(end, (((prev << 8) | curr) >> rshift) as u8, last_mask);
    }
}

impl Bitmap {
    pub(super) fn new(size: Size, budget: &mut Budget<'_>, black: bool) -> Result<Self> {
        check(size.fits(1 << 27))?;
        let hold = budget.hold(size.pixels() + 128).ok_or(Invalid)?;
        check(budget.spend(size.pixels() / 8 + 64))?;
        let mut image = Self { size, bytes: vec![if black { 255 } else { 0 }; size.bytes()], _hold: hold };
        if black {
            image.mask_tail();
        }
        Ok(image)
    }

    fn mask_tail(&mut self) {
        let line = self.size.line();
        if self.size.width & 7 != 0 {
            let mask = tail(self.size.width);
            for row in self.bytes.chunks_exact_mut(line) {
                row[line - 1] &= mask;
            }
        }
    }

    pub(super) fn is_blank(&self) -> bool {
        self.bytes.iter().all(|&byte| byte == 0)
    }

    pub(super) fn into_image(mut self, frame: Size) -> Vec<u8> {
        if frame == self.size {
            for b in &mut self.bytes {
                *b = !*b;
            }
            return self.bytes;
        }
        let mut output = vec![255; frame.bytes()];
        if frame.width != 0 && self.size.width != 0 {
            for (out, row) in output.chunks_exact_mut(frame.line()).zip(self.bytes.chunks_exact(self.size.line())) {
                for (dest, src) in out.iter_mut().zip(row) {
                    *dest = !src;
                }
                out[frame.line() - 1] |= !tail(frame.width);
            }
        }
        output
    }

    #[inline]
    fn at(&self, x: i64, y: i64) -> usize {
        let (x, y) = (x as usize, y as usize);
        if x < self.size.width && y < self.size.height {
            usize::from((self.bytes[y * self.size.line() + x / 8] >> (7 - (x & 7))) & 1)
        } else {
            0
        }
    }

    #[inline]
    fn set(&mut self, x: usize, y: usize, bit: usize) {
        self.bytes[y * self.size.line() + x / 8] |= (bit as u8) << (7 - (x & 7));
    }

    pub(super) fn draw(&mut self, image: &Self, (left, top): Point, rule: usize) {
        let (w, h) = (self.size.width as i64, self.size.height as i64);
        let (iw, ih) = (image.size.width as i64, image.size.height as i64);
        if left >= w || top >= h || left <= -iw || top <= -ih || w == 0 || iw == 0 {
            return;
        }
        let (x0, x1) = ((-left).max(0) as usize, iw.min(w - left) as usize);
        let span = DrawSpan {
            x0,
            count: x1 - x0,
            target: (left + x0 as i64) as usize,
            from: (-top).max(0) as usize,
            to: ih.min(h - top) as usize,
            top,
            dst_line: self.size.line(),
            src_line: image.size.line(),
        };
        let aligned = left & 7 == 0;
        match rule {
            0 => draw_with_rule::<0>(&mut self.bytes, &image.bytes, span, aligned),
            1 => draw_with_rule::<1>(&mut self.bytes, &image.bytes, span, aligned),
            2 => draw_with_rule::<2>(&mut self.bytes, &image.bytes, span, aligned),
            3 => draw_with_rule::<3>(&mut self.bytes, &image.bytes, span, aligned),
            _ => draw_with_rule::<4>(&mut self.bytes, &image.bytes, span, aligned),
        }
    }

    pub(super) fn part(&self, left: usize, width: usize, budget: &mut Budget<'_>) -> Result<Self> {
        let mut result = Self::new(Size::new(width, self.size.height), budget, false)?;
        spend(budget, width, self.size.height, 1)?;
        result.draw(self, (-(left as i64), 0), 4);
        Ok(result)
    }

    pub(super) fn packed(lines: &[u8], size: Size, budget: &mut Budget<'_>) -> Result<Self> {
        let mut image = Self::new(size, budget, false)?;
        spend(budget, size.width, size.height, 1)?;
        if size.width > 0 {
            let n = lines.len().min(size.bytes()) / size.line() * size.line();
            image.bytes[..n].copy_from_slice(&lines[..n]);
            image.mask_tail();
        }
        Ok(image)
    }
}

pub(super) struct Template {
    pub id: usize,
    pub places: Places,
    pub predicted: bool,
}

impl Template {
    fn usual(id: usize) -> Self {
        Self { id, places: [(if id < 2 { 3 } else { 2 }, -1), (-3, -1), (2, -2), (-2, -2)], predicted: false }
    }
}

impl Decoder<'_, '_> {
    pub(super) fn fax(&mut self, input: &mut Input<'_>, size: Size) -> Result<Bitmap> {
        spend(self.budget, size.width, size.height, 1)?;
        check((1..=1 << 16).contains(&size.width) && (1..=1 << 16).contains(&size.height))?;
        let layout = Layout { scheme: Scheme::Compared, alignment: 1 };
        let mut reader = FaxReader::new(input.rest, size.width, layout, || !self.budget.spend(size.width));
        let lines = reader.rows(size.height);
        reader.skip_end();
        let used = reader.used_bytes();
        input.take(used)?;
        Bitmap::packed(&lines, size, self.budget)
    }

    pub(super) fn patterns(&mut self, input: &mut Input<'_>) -> Result<Vec<Bitmap>> {
        let flags = input.unsigned(1)?;
        let width = input.unsigned(1)?;
        let height = input.unsigned(1)?;
        let count = input.unsigned(4)?.checked_add(1).ok_or(Invalid)?;
        check(width > 0 && height > 0 && count <= (1 << 16) / width)?;
        let size = Size::new(count * width, height);
        let image = if flags & 1 != 0 {
            self.fax(input, size)?
        } else {
            let mut coder = Coder::new(input.rest);
            let mut contexts = Contexts::new(1 << 16, self.budget)?;
            let mut template = Template::usual((flags >> 1) & 3);
            template.places[0] = (-(width as i64), 0);
            self.generic(&mut coder, &mut contexts, size, &template, None)?
        };
        (0..count).map(|index| image.part(index * width, width, self.budget)).collect()
    }

    pub(super) fn halftone(&mut self, input: &mut Input<'_>, size: Size, patterns: &[Bitmap]) -> Result<Bitmap> {
        let flags = input.unsigned(1)?;
        let grid = Size::new(input.unsigned(4)?, input.unsigned(4)?);
        let (left, top) = (input.signed()?, input.signed()?);
        let (across, down) = (input.unsigned(2)? as i64, input.unsigned(2)? as i64);
        let first = patterns.first().ok_or(Invalid)?.size;
        check(grid.fits(1 << 24))?;
        spend(self.budget, grid.pixels(), 2, 1)?;
        let place = |x: usize, y: usize| {
            let (x, y) = (x as i64, y as i64);
            ((left + y * down + x * across) >> 8, (top + y * across - x * down) >> 8)
        };
        let skipped = if flags & 8 != 0 {
            let mut mask = Bitmap::new(grid, self.budget, false)?;
            for y in 0..grid.height {
                for x in 0..grid.width {
                    let (u, v) = place(x, y);
                    if u + first.width as i64 <= 0
                        || u >= size.width as i64
                        || v + first.height as i64 <= 0
                        || v >= size.height as i64
                    {
                        mask.set(x, y, 1);
                    }
                }
            }
            Some(mask)
        } else {
            None
        };
        let mut levels = vec![0u16; grid.pixels()];
        let mut coder = Coder::new(input.rest);
        let mut last = None;
        let mut contexts = Contexts::new(1 << 16, self.budget)?;
        let template = Template::usual((flags >> 1) & 3);
        for _ in 0..patterns.len().next_power_of_two().ilog2() {
            let mut plane = if flags & 1 != 0 {
                self.fax(input, grid)?
            } else {
                self.generic(&mut coder, &mut contexts, grid, &template, skipped.as_ref())?
            };
            if let Some(previous) = &last {
                plane.draw(previous, (0, 0), 2);
            }
            for (row, packed) in levels.chunks_mut(grid.width.max(1)).zip(plane.bytes.chunks(grid.line().max(1))) {
                for (group, &bits) in row.chunks_mut(8).zip(packed) {
                    for (position, level) in group.iter_mut().enumerate() {
                        *level = *level << 1 | u16::from((bits >> (7 - position)) & 1);
                    }
                }
            }
            last = Some(plane);
        }
        let mut image = Bitmap::new(size, self.budget, flags & 128 != 0)?;
        spend(self.budget, grid.width, grid.height, first.pixels() + 8)?;
        for y in 0..grid.height {
            for x in 0..grid.width {
                let level = usize::from(levels[y * grid.width + x]);
                image.draw(&patterns[level.min(patterns.len() - 1)], place(x, y), (flags >> 4) & 7);
            }
        }
        Ok(image)
    }

    pub(super) fn read_generic(&mut self, input: &mut Input<'_>, size: Size) -> Result<Bitmap> {
        let flags = input.unsigned(1)?;
        if flags & 1 != 0 {
            return self.fax(input, size);
        }
        let id = (flags >> 1) & 3;
        let template = Template { id, places: input.places(if id == 0 { 4 } else { 1 })?, predicted: flags & 8 != 0 };
        let mut contexts = Contexts::new(1 << 16, self.budget)?;
        self.generic(&mut Coder::new(input.rest), &mut contexts, size, &template, None)
    }

    pub(super) fn generic(
        &mut self,
        coder: &mut Coder<'_>,
        contexts: &mut Contexts,
        size: Size,
        template: &Template,
        skipped: Option<&Bitmap>,
    ) -> Result<Bitmap> {
        spend(self.budget, size.width, size.height, 1)?;
        let mut image = Bitmap::new(size, self.budget, false)?;
        if size.width == 0 {
            return Ok(image);
        }
        let id = template.id;
        let mark = [0x9b25, 0x795, 0xe5, 0x195][id];
        let near = [4, 3, 2, 4][id];
        let usual = Template::usual(id);
        let count = if id == 0 { 4 } else { 1 };
        let fast = template.places[..count] == usual.places[..count] && skipped.is_none();
        let line = size.line();
        let mut same = false;
        for y in 0..size.height {
            if template.predicted && coder.bit(&mut contexts.states, mark) != 0 {
                same = !same;
            }
            if same {
                if y != 0 {
                    image.bytes.copy_within((y - 1) * line..y * line, y * line);
                }
            } else if fast {
                let (before, after) = image.bytes.split_at_mut(y * line);
                let mut preceding = before.rchunks_exact(line);
                let above = preceding.next().unwrap_or_default();
                let far = preceding.next().unwrap_or_default();
                let row = &mut after[..line];
                decode_row(coder, &mut contexts.states, row, above, far, size.width, id);
            } else {
                let mut left = 0;
                for x in 0..size.width {
                    let context = left | template.neighbors(&image, x as i64, y as i64);
                    let bit = if skipped.is_some_and(|s| s.at(x as i64, y as i64) != 0) {
                        0
                    } else {
                        coder.bit(&mut contexts.states, context)
                    };
                    image.set(x, y, bit);
                    left = ((left << 1) | bit) & ((1 << near) - 1);
                }
            }
        }
        Ok(image)
    }

    pub(super) fn read_refinement(
        &mut self,
        input: &mut Input<'_>,
        size: Size,
        old: &Bitmap,
        offset: Point,
    ) -> Result<Bitmap> {
        let flags = input.unsigned(1)?;
        let id = flags & 1;
        let template = Template { id, places: input.places(if id == 0 { 2 } else { 0 })?, predicted: flags & 2 != 0 };
        let mut contexts = Contexts::new(1 << 13, self.budget)?;
        self.refine(&mut Coder::new(input.rest), &mut contexts, size, old, offset, &template)
    }

    pub(super) fn refine(
        &mut self,
        coder: &mut Coder<'_>,
        contexts: &mut Contexts,
        size: Size,
        old: &Bitmap,
        (left, top): Point,
        template: &Template,
    ) -> Result<Bitmap> {
        spend(self.budget, size.width, size.height, 2)?;
        let mut image = Bitmap::new(size, self.budget, false)?;
        let mut same = false;
        // The three pixels of a row around a column, leftmost in the highest bit.
        let three =
            |bitmap: &Bitmap, x: i64, y: i64| bitmap.at(x - 1, y) << 2 | bitmap.at(x, y) << 1 | bitmap.at(x + 1, y);
        for y in 0..size.height as i64 {
            if template.predicted && coder.bit(&mut contexts.states, 0x100 >> template.id) != 0 {
                same = !same;
            }
            let v = y - top;
            let (mut upper, mut middle, mut lower) =
                (three(old, -left, v - 1), three(old, -left, v), three(old, -left, v + 1));
            let mut above = three(&image, 0, y - 1);
            let mut previous = 0;
            for x in 0..size.width as i64 {
                let u = x - left;
                let value = if same && upper == middle && middle == lower && (middle == 0 || middle == 7) {
                    middle >> 1 & 1
                } else {
                    let mut context = previous | (above & 1) << 1 | (above >> 1 & 1) << 2;
                    if template.id == 0 {
                        let [a, b, _, _] = template.places;
                        context |= image.at(x + a.0, y + a.1) << 3
                            | (lower & 1) << 4
                            | (lower >> 1 & 1) << 5
                            | (lower >> 2) << 6
                            | (middle & 1) << 7;
                        context |= (middle >> 1 & 1) << 8
                            | (middle >> 2) << 9
                            | (upper & 1) << 10
                            | (upper >> 1 & 1) << 11
                            | old.at(u + b.0, v + b.1) << 12;
                    } else {
                        context |= (above >> 2) << 3
                            | (lower & 1) << 4
                            | (lower >> 1 & 1) << 5
                            | (middle & 1) << 6
                            | (middle >> 1 & 1) << 7
                            | (middle >> 2) << 8
                            | (upper >> 1 & 1) << 9;
                    }
                    coder.bit(&mut contexts.states, context)
                };
                image.set(x as usize, y as usize, value);
                previous = value;
                upper = (upper << 1 & 7) | old.at(u + 2, v - 1);
                middle = (middle << 1 & 7) | old.at(u + 2, v);
                lower = (lower << 1 & 7) | old.at(u + 2, v + 1);
                above = (above << 1 & 7) | image.at(x + 2, y - 1);
            }
        }
        Ok(image)
    }
}

impl Template {
    fn neighbors(&self, image: &Bitmap, x: i64, y: i64) -> usize {
        let near = [4, 3, 2, 4][self.id];
        let (first, last) = [(-2, 2), (-2, 2), (-2, 1), (-3, 1)][self.id];
        let above = (first..=last).fold(0, |bits, i| (bits << 1) | image.at(x + i, y - 1));
        let place = |(dx, dy): Point| image.at(x + dx, y + dy);
        let extra = place(self.places[0]);
        let mut context = extra << near | above << (near + 1);
        if self.id != 3 {
            let end = if self.id == 1 { 2 } else { 1 };
            let far = (-1..=end).fold(0, |bits, i| (bits << 1) | image.at(x + i, y - 2));
            if self.id == 0 {
                context |=
                    place(self.places[1]) << 10 | place(self.places[2]) << 11 | far << 12 | place(self.places[3]) << 15;
            } else {
                context |= far << (near + 2 + last - first);
            }
        }
        context
    }
}

fn window(row: &[u8], i: usize) -> usize {
    let byte = |index| usize::from(row.get(index).copied().unwrap_or(0));
    byte(i.wrapping_sub(1)) << 16 | byte(i) << 8 | byte(i + 1)
}

fn decode_row(
    coder: &mut Coder<'_>,
    states: &mut [u8],
    row: &mut [u8],
    above: &[u8],
    far: &[u8],
    width: usize,
    id: usize,
) {
    let (near_mask, above_shift, above_mask, far_shift, far_mask) =
        [(15, 8, 0x7f0, 2, 0xf800), (7, 9, 0x1f8, 4, 0x1e00), (3, 11, 0x7c, 7, 0x380), (15, 9, 0x3f0, 0, 0)][id];
    let mut bits = 0;
    for (i, out) in row.iter_mut().enumerate() {
        let mut middle = window(above, i);
        let mut top = window(far, i);
        let n = 8.min(width - i * 8);
        for _ in 0..n {
            let context = (bits & near_mask) | ((middle >> above_shift) & above_mask) | ((top >> far_shift) & far_mask);
            bits = (bits << 1) | coder.bit(states, context);
            middle <<= 1;
            top <<= 1;
        }
        *out = (bits << (8 - n)) as u8;
    }
}

#[cfg(test)]
mod tests {
    use super::{Bitmap, Coder, Contexts, Decoder, Size, Template};
    use crate::budget::Budget;

    fn filled(width: usize, height: usize, seed: usize, budget: &mut Budget<'_>) -> Bitmap {
        let lines: Vec<u8> = (0..width.div_ceil(8) * height).map(|at| ((at * 197 + seed * 91) >> 3) as u8).collect();
        Bitmap::packed(&lines, Size::new(width, height), budget).ok().unwrap()
    }

    #[test]
    fn a_picture_drawn_at_any_column_changes_the_bits_of_each_pixel_alone() {
        let never = || false;
        let mut budget = Budget::new(usize::MAX / 2, &never);
        for width in [1, 7, 8, 9, 16, 23, 40] {
            for inner in [1, 2, 7, 8, 9, 15, 17, 33] {
                let symbol = filled(inner, 3, 5, &mut budget);
                for left in -35..=42_i64 {
                    for rule in 0..=4 {
                        let mut page = filled(width, 4, 11, &mut budget);
                        let before = filled(width, 4, 11, &mut budget);
                        page.draw(&symbol, (left, 1), rule);
                        for y in 0..4_i64 {
                            for x in 0..width.div_ceil(8) as i64 * 8 {
                                let (u, v) = (x - left, y - 1);
                                let old = before.bytes[(y as usize) * width.div_ceil(8) + x as usize / 8]
                                    >> (7 - (x & 7))
                                    & 1;
                                let new =
                                    page.bytes[(y as usize) * width.div_ceil(8) + x as usize / 8] >> (7 - (x & 7)) & 1;
                                let inside = x < width as i64 && (0..inner as i64).contains(&u) && (0..3).contains(&v);
                                let source = symbol.at(u, v) as u8;
                                let expected = match (inside, rule) {
                                    (false, _) => old,
                                    (true, 0) => old | source,
                                    (true, 1) => old & source,
                                    (true, 2) => old ^ source,
                                    (true, 3) => 1 ^ old ^ source,
                                    (true, _) => source,
                                };
                                assert_eq!(new, expected, "{width} {inner} {left} {rule} at {x}, {y}");
                            }
                        }
                    }
                }
            }
        }
    }
    /// The context of every pixel read straight from the two bitmaps.
    fn plain_refine(bytes: &[u8], size: Size, old: &Bitmap, (left, top): (i64, i64), template: &Template) -> Vec<u8> {
        let never = || false;
        let mut budget = Budget::new(1 << 40, &never);
        let mut contexts = Contexts::new(1 << 13, &mut budget).ok().unwrap();
        let mut coder = Coder::new(bytes);
        let mut image = Bitmap::new(size, &mut budget, false).ok().unwrap();
        let mut same = false;
        for y in 0..size.height as i64 {
            if template.predicted && coder.bit(&mut contexts.states, 0x100 >> template.id) != 0 {
                same = !same;
            }
            for x in 0..size.width as i64 {
                let (u, v) = (x - left, y - top);
                if same {
                    let value = old.at(u, v);
                    if (-1..=1).all(|j| (-1..=1).all(|i| old.at(u + i, v + j) == value)) {
                        image.set(x as usize, y as usize, value);
                        continue;
                    }
                }
                let mut context = image.at(x - 1, y) | image.at(x + 1, y - 1) << 1 | image.at(x, y - 1) << 2;
                if template.id == 0 {
                    let [a, b, _, _] = template.places;
                    context |= image.at(x + a.0, y + a.1) << 3
                        | old.at(u + 1, v + 1) << 4
                        | old.at(u, v + 1) << 5
                        | old.at(u - 1, v + 1) << 6
                        | old.at(u + 1, v) << 7;
                    context |= old.at(u, v) << 8
                        | old.at(u - 1, v) << 9
                        | old.at(u + 1, v - 1) << 10
                        | old.at(u, v - 1) << 11
                        | old.at(u + b.0, v + b.1) << 12;
                } else {
                    context |= image.at(x - 1, y - 1) << 3
                        | old.at(u + 1, v + 1) << 4
                        | old.at(u, v + 1) << 5
                        | old.at(u + 1, v) << 6
                        | old.at(u, v) << 7
                        | old.at(u - 1, v) << 8
                        | old.at(u, v - 1) << 9;
                }
                image.set(x as usize, y as usize, coder.bit(&mut contexts.states, context));
            }
        }
        image.bytes
    }

    #[test]
    fn refinement_gives_the_pixels_of_a_context_read_from_each_bitmap() {
        let never = || false;
        let mut seed = 0x2545_f491_4f6c_dd1du64;
        let mut next = move || {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            seed
        };
        for round in 0..120 {
            let mut budget = Budget::new(1 << 40, &never);
            let (width, height): (usize, usize) = [(1, 1), (7, 9), (40, 13), (65, 20), (33, 33)][round % 5];
            let (old_width, old_height) =
                [(width, height), (width + 9, height / 2 + 1), (5, 40), (70, 30)][round / 5 % 4];
            // Rows of the old picture are runs of plain white or black so that the predicted rows meet flat areas.
            let lines: Vec<u8> = (0..old_width.div_ceil(8) * old_height)
                .map(|at| match (at / 3 + round) % 4 {
                    0 => 0,
                    1 => 255,
                    _ => next() as u8,
                })
                .collect();
            let old = Bitmap::packed(&lines, Size::new(old_width, old_height), &mut budget).ok().unwrap();
            let id = round % 2;
            let at = |n: &mut dyn FnMut() -> u64| ((n() % 7) as i64 - 3, (n() % 5) as i64 - 3);
            let template =
                Template { id, places: [at(&mut next), at(&mut next), (0, 0), (0, 0)], predicted: round / 2 % 2 == 1 };
            let offset = ((next() % 9) as i64 - 4, (next() % 9) as i64 - 4);
            let payload: Vec<u8> = (0..400).map(|_| next() as u8).collect();
            let expected = plain_refine(&payload, Size::new(width, height), &old, offset, &template);
            let mut contexts = Contexts::new(1 << 13, &mut budget).ok().unwrap();
            let mut decoder = Decoder { budget: &mut budget };
            let image = decoder
                .refine(&mut Coder::new(&payload), &mut contexts, Size::new(width, height), &old, offset, &template)
                .ok()
                .unwrap();
            assert_eq!(image.bytes, expected, "round {round}");
        }
    }
}
