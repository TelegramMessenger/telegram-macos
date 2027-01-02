use crate::json::{Json, Printer, utf8};
use crate::limits::{PICTURE_SIDE, PIXEL_BYTES, REPLY_BYTES, SUBJECT_SIDE};
use crate::marks::is_in_the_picture;

const LEAST_ALPHA: u8 = 8;
const REPLY_HEADER: usize = 40;
const BYTES_FOR_A_THREAD: usize = 2 << 20;
const MOST_THREADS: usize = 4;
const ALPHA_LO: u64 = 0x0000_00FF_0000_00FF;
const ALPHA_ADD: u64 = 0x0000_0077_0000_0077;
const ALPHA_HI: u64 = 0x0000_0080_0000_0080;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Subject {
    pub width: u32,
    pub height: u32,
    pub rect: [f64; 4],
}

impl Subject {
    pub fn is_valid(&self) -> bool {
        let is_a_side = |side| (1..=SUBJECT_SIDE).contains(&side);
        let [_, _, width, height] = self.rect;
        is_a_side(self.width)
            && is_a_side(self.height)
            && is_in_the_picture(&self.rect)
            && width != 0.0
            && height != 0.0
    }

    pub fn read(bytes: &[u8]) -> Option<Self> {
        let bytes = utf8(bytes).filter(|_| bytes.len() <= REPLY_BYTES)?;
        let (mut width, mut height, mut rect) = (None, None, None);
        Json::read(&bytes, |json| {
            json.object(|json, key| match key {
                "width" => json.field(&mut width, Json::integer),
                "height" => json.field(&mut height, Json::integer),
                "rect" => json.field(&mut rect, Json::rect),
                _ => json.skip(),
            })
        })?;
        Some(Self { width: width?, height: height?, rect: rect? }).filter(Self::is_valid)
    }

    pub fn write(&self) -> Option<Vec<u8>> {
        if !self.is_valid() {
            return None;
        }
        let mut printer = Printer::default();
        printer.raw("{\"height\":");
        printer.number(self.height.into());
        printer.raw(",\"rect\":");
        printer.rect(self.rect);
        printer.raw(",\"width\":");
        printer.number(self.width.into());
        printer.raw("}");
        printer.finish(REPLY_BYTES)
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Crop {
    pub subject: Subject,
    pub rgba: Vec<u8>,
}

fn is_seen(pixel: &[u8; 4]) -> bool {
    pixel[3] > LEAST_ALPHA
}

#[inline]
fn alpha_over_8(word: u64) -> u64 {
    let alpha = (word >> 24) & ALPHA_LO;
    (alpha.wrapping_add(ALPHA_ADD) | alpha) & ALPHA_HI
}

#[inline]
fn block_has_seen(block: &[u8; 32]) -> bool {
    let (words, _) = block.as_chunks::<8>();
    (alpha_over_8(u64::from_le_bytes(words[0]))
        | alpha_over_8(u64::from_le_bytes(words[1]))
        | alpha_over_8(u64::from_le_bytes(words[2]))
        | alpha_over_8(u64::from_le_bytes(words[3])))
        != 0
}

#[inline]
fn swap_rb_pair(word: u64) -> u64 {
    (word & 0xFF00_FF00_FF00_FF00)
        | ((word & 0x00FF_0000_00FF_0000) >> 16)
        | ((word & 0x0000_00FF_0000_00FF) << 16)
}

fn has_seen(row: &[u8]) -> bool {
    let (wide, rest) = row.as_chunks::<64>();
    for chunk in wide {
        let (blocks, _) = chunk.as_chunks::<32>();
        if block_has_seen(&blocks[0]) || block_has_seen(&blocks[1]) {
            return true;
        }
    }
    let (blocks, tail) = rest.as_chunks::<32>();
    for block in blocks {
        if block_has_seen(block) {
            return true;
        }
    }
    tail.as_chunks::<4>().0.iter().any(is_seen)
}

fn first_seen(row: &[u8]) -> Option<usize> {
    let (blocks, tail) = row.as_chunks::<32>();
    for (index, block) in blocks.iter().enumerate() {
        if block_has_seen(block) {
            let offset = block.as_chunks::<4>().0.iter().position(is_seen)?;
            return Some(index * 8 + offset);
        }
    }
    tail.as_chunks::<4>().0.iter().position(is_seen).map(|offset| blocks.len() * 8 + offset)
}

fn last_seen(row: &[u8]) -> Option<usize> {
    let (blocks, tail) = row.as_chunks::<32>();
    if let Some(offset) = tail.as_chunks::<4>().0.iter().rposition(is_seen) {
        return Some(blocks.len() * 8 + offset);
    }
    for (index, block) in blocks.iter().enumerate().rev() {
        if block_has_seen(block) {
            let offset = block.as_chunks::<4>().0.iter().rposition(is_seen)?;
            return Some(index * 8 + offset);
        }
    }
    None
}

struct Cut<'a> {
    bgra: &'a [u8],
    bytes_per_row: usize,
    left: usize,
    top: usize,
    subject: Subject,
}

impl Cut<'_> {
    fn bytes(&self) -> usize {
        self.subject.width as usize * self.subject.height as usize * 4
    }

    fn fill_rows(&self, first: usize, target: &mut [u8]) {
        let stride = self.subject.width as usize * 4;
        for (index, target) in target.chunks_exact_mut(stride).enumerate() {
            let source = &self.bgra[(self.top + first + index) * self.bytes_per_row + self.left * 4..][..stride];
            let (dst_wide, dst_rem) = target.as_chunks_mut::<32>();
            let (src_wide, src_rem) = source.as_chunks::<32>();
            for (dst, src) in dst_wide.iter_mut().zip(src_wide) {
                let (dst_w, _) = dst.as_chunks_mut::<8>();
                let (src_w, _) = src.as_chunks::<8>();
                dst_w[0] = swap_rb_pair(u64::from_le_bytes(src_w[0])).to_le_bytes();
                dst_w[1] = swap_rb_pair(u64::from_le_bytes(src_w[1])).to_le_bytes();
                dst_w[2] = swap_rb_pair(u64::from_le_bytes(src_w[2])).to_le_bytes();
                dst_w[3] = swap_rb_pair(u64::from_le_bytes(src_w[3])).to_le_bytes();
            }
            let (dst_blocks, dst_tail) = dst_rem.as_chunks_mut::<8>();
            let (src_blocks, src_tail) = src_rem.as_chunks::<8>();
            for (dst, src) in dst_blocks.iter_mut().zip(src_blocks) {
                *dst = swap_rb_pair(u64::from_le_bytes(*src)).to_le_bytes();
            }
            for (dst, &[blue, green, red, alpha]) in
                dst_tail.as_chunks_mut::<4>().0.iter_mut().zip(src_tail.as_chunks::<4>().0)
            {
                *dst = [red, green, blue, alpha];
            }
        }
    }

    fn fill(&self, target: &mut [u8], threads: usize) {
        if threads < 2 {
            return self.fill_rows(0, target);
        }
        let stride = self.subject.width as usize * 4;
        let rows = (self.subject.height as usize).div_ceil(threads);
        std::thread::scope(|scope| {
            let mut parts = target.chunks_mut(rows * stride).enumerate();
            let own = parts.next();
            for (number, part) in parts {
                scope.spawn(move || self.fill_rows(number * rows, part));
            }
            if let Some((_, part)) = own {
                self.fill_rows(0, part);
            }
        });
    }

    fn threads(&self) -> usize {
        let wanted = (self.bytes() / BYTES_FOR_A_THREAD).min(MOST_THREADS);
        if wanted < 2 {
            return 1;
        }
        std::thread::available_parallelism().map_or(1, |cores| cores.get().min(wanted))
    }
}

fn cut(bgra: &[u8], width: u32, height: u32, bytes_per_row: usize) -> Option<Cut<'_>> {
    let is_a_side = |side| (1..=PICTURE_SIDE).contains(&side);
    let (columns, rows) = (width as usize, height as usize);
    let is_valid = is_a_side(width)
        && is_a_side(height)
        && (columns * 4..=PIXEL_BYTES / rows).contains(&bytes_per_row)
        && bgra.len() >= rows * bytes_per_row;
    if !is_valid {
        return None;
    }
    let row = |index: usize| &bgra[index * bytes_per_row..][..columns * 4];
    let top = (0..rows).find(|&index| has_seen(row(index)))?;
    let bottom = (top..rows).rfind(|&index| has_seen(row(index)))? + 1;
    let (mut left, mut right) = (columns, 0);
    for index in top..bottom {
        let row = row(index);
        if left > 0
            && let Some(pos) = first_seen(&row[..left * 4])
        {
            left = pos;
        }
        if right < columns
            && let Some(pos) = last_seen(&row[right * 4..])
        {
            right += pos + 1;
        }
        if left == 0 && right == columns {
            break;
        }
    }
    let (crop_width, crop_height) = (right - left, bottom - top);
    let share = |part: usize, whole: u32| part as f64 / f64::from(whole);
    let rect = [share(left, width), 1.0 - share(bottom, height), share(crop_width, width), share(crop_height, height)];
    let subject = Subject { width: crop_width as u32, height: crop_height as u32, rect };
    if !subject.is_valid() {
        return None;
    }
    Some(Cut { bgra, bytes_per_row, left, top, subject })
}

pub fn crop(bgra: &[u8], width: u32, height: u32, bytes_per_row: usize) -> Option<Crop> {
    let cut = cut(bgra, width, height, bytes_per_row)?;
    let mut rgba = vec![0; cut.bytes()];
    cut.fill(&mut rgba, cut.threads());
    Some(Crop { subject: cut.subject, rgba })
}

pub fn crop_reply(bgra: &[u8], width: u32, height: u32, bytes_per_row: usize) -> Option<Vec<u8>> {
    let cut = cut(bgra, width, height, bytes_per_row)?;
    let mut reply = vec![0; REPLY_HEADER + cut.bytes()];
    let (header, pixels) = reply.split_at_mut(REPLY_HEADER);
    header[..4].copy_from_slice(&cut.subject.width.to_le_bytes());
    header[4..8].copy_from_slice(&cut.subject.height.to_le_bytes());
    for (target, value) in header[8..].as_chunks_mut::<8>().0.iter_mut().zip(cut.subject.rect) {
        *target = value.to_le_bytes();
    }
    cut.fill(pixels, cut.threads());
    Some(reply)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn any_number_of_threads_writes_the_same_pixels() {
        let (width, height, row) = (37, 23, 37 * 4 + 5);
        let pixels: Vec<u8> = (0..height * row).map(|index| (index * 7 % 251) as u8).collect();
        let cut = cut(&pixels, width as u32, height as u32, row).unwrap();
        let mut alone = vec![0; cut.bytes()];
        cut.fill(&mut alone, 1);
        for threads in 2..=30 {
            let mut shared = vec![0; cut.bytes()];
            cut.fill(&mut shared, threads);
            assert_eq!(shared, alone, "{threads}");
        }
    }

    #[test]
    fn swar_alpha_scan_and_channel_swap_match_scalar() {
        for alpha in 0u8..=255 {
            let pixel = [17, 42, 99, alpha];
            let expected = alpha > LEAST_ALPHA;
            assert_eq!(has_seen(&pixel), expected, "{alpha}");
            assert_eq!(first_seen(&pixel), expected.then_some(0), "{alpha}");
            assert_eq!(last_seen(&pixel), expected.then_some(0), "{alpha}");
        }
        for width in 1usize..=33 {
            let pad = (width * 3) % 7;
            let row_len = width * 4 + pad;
            let mut bgra = vec![0u8; 5 * row_len];
            for (idx, byte) in bgra.iter_mut().enumerate() {
                *byte = ((idx * 13 + width * 7) % 251) as u8;
            }
            for y in 0..5 {
                for x in 0..width {
                    bgra[y * row_len + x * 4 + 3] = if (x + y) % 11 == 0 { 9 + (x as u8 % 20) } else { x as u8 % 9 };
                }
            }
            let result = crop(&bgra, width as u32, 5, row_len).unwrap();
            let mut min_x = width;
            let mut max_x = 0;
            let mut min_y = 5;
            let mut max_y = 0;
            for y in 0..5 {
                for x in 0..width {
                    if bgra[y * row_len + x * 4 + 3] > LEAST_ALPHA {
                        min_x = min_x.min(x);
                        max_x = max_x.max(x + 1);
                        min_y = min_y.min(y);
                        max_y = max_y.max(y + 1);
                    }
                }
            }
            assert_eq!(result.subject.width as usize, max_x - min_x);
            assert_eq!(result.subject.height as usize, max_y - min_y);
            for y in min_y..max_y {
                for x in min_x..max_x {
                    let s = y * row_len + x * 4;
                    let d = ((y - min_y) * (max_x - min_x) + (x - min_x)) * 4;
                    assert_eq!(&result.rgba[d..d + 4], &[bgra[s + 2], bgra[s + 1], bgra[s], bgra[s + 3]]);
                }
            }
            for pos in [0, width - 1, width / 2] {
                let mut row = vec![0u8; width * 4];
                row[pos * 4 + 3] = LEAST_ALPHA + 1;
                assert!(has_seen(&row));
                assert_eq!(first_seen(&row), Some(pos));
                assert_eq!(last_seen(&row), Some(pos));
                row[pos * 4 + 3] = LEAST_ALPHA;
                assert!(!has_seen(&row));
                assert_eq!(first_seen(&row), None);
                assert_eq!(last_seen(&row), None);
            }
        }
    }
}
