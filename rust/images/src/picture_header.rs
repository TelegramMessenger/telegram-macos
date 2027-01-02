use crate::limits::{MAXIMUM_FRAMES, valid_source};
use crate::reader::Bytes;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Jpeg,
    Png,
    Gif,
    WebP,
}

impl Kind {
    pub fn identifier(self) -> &'static str {
        match self {
            Self::Jpeg => "public.jpeg",
            Self::Png => "public.png",
            Self::Gif => "com.compuserve.gif",
            Self::WebP => "org.webmproject.webp",
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct FileHeader {
    pub kind: Kind,
    pub width: i64,
    pub height: i64,
    pub orientation: i64,
    pub has_alpha: bool,
    pub is_animated: bool,
    pub frame_durations: Vec<f64>,
    pub largest_frame_bytes: i64,
    playing_seconds: f64,
    pub end: Option<usize>,
    exif_blocks: Vec<usize>,
    profile_blocks: Vec<usize>,
}

const GIF_FRAME_BYTES: i64 = 32 * 1024 * 1024;

pub fn retained_animation_bytes(
    width: i64, height: i64, count: i64, webp: bool, input: i64, overhead: i64, limit: i64, convert_side: i64,
) -> Option<i64> {
    if !valid_source(width, height) || !(1..=MAXIMUM_FRAMES as i64).contains(&count) || input < 0 || overhead < 0 {
        return None;
    }
    let pixels = width * height;
    let frames = pixels * 4 * count;
    let keep = count <= 600 && frames <= 256 * 1024 * 1024;
    if webp && !keep {
        return None;
    }
    let copies = input.checked_mul(2)?;
    let opening = copies.checked_add(overhead)?;
    let retained = (65536 + pixels * 8 + if webp { 0 } else { GIF_FRAME_BYTES }
        + if keep { pixels * 8 + frames } else { 0 }).checked_add(copies)?;
    let working = input.checked_add(65536 + pixels * 12)?.checked_add(retained)?;
    if working.checked_add(opening)? > limit {
        return None;
    }
    if convert_side != 0 {
        let ratio = (convert_side as f64 / width.max(height) as f64).min(1.0);
        let output = (pixels as f64 * ratio * ratio) as i64;
        if convert_side < 0 || working.checked_add(output.checked_mul(16)?)? > limit {
            return None;
        }
    }
    Some(retained)
}

impl FileHeader {
    pub fn animation_overhead(&self) -> Option<i64> {
        if !self.is_animated || !valid_source(self.width, self.height) {
            return None;
        }
        let pixels = self.width * self.height;
        if self.kind == Kind::Gif {
            return Some(pixels * 4 + GIF_FRAME_BYTES);
        }
        if self.frame_durations.is_empty() || self.frame_durations.len() > 600 {
            return None;
        }
        if self.playing_seconds > 300.0 {
            return None;
        }
        Some((pixels * 20).max(self.largest_frame_bytes.saturating_mul(200).min((1 << 24) * 20)))
    }

    fn new(kind: Kind) -> Self {
        Self {
            kind,
            width: 0,
            height: 0,
            orientation: 1,
            has_alpha: false,
            is_animated: false,
            frame_durations: Vec::new(),
            largest_frame_bytes: 0,
            playing_seconds: 0.0,
            end: None,
            exif_blocks: Vec::new(),
            profile_blocks: Vec::new(),
        }
    }

    pub fn parse(data: &[u8]) -> Option<Self> {
        let mut bytes = Bytes::new(data);
        let start = bytes.integer(4)?;
        let next = bytes.integer(4)?;
        if next == 0x6674_7970 {
            return None;
        }
        let header = if start >> 8 == 0xffd8ff {
            Self::jpeg(Bytes::new(data))?
        } else if start == 0x8950_4e47 && next == 0x0d0a_1a0a {
            Self::png(bytes)?
        } else if start == 0x4749_4638 && (next >> 16 == 0x3961 || next >> 16 == 0x3761) {
            Self::gif(Bytes::new(data))?
        } else if start == 0x5249_4646 && bytes.integer(4) == Some(0x5745_4250) {
            let end = usize::try_from(i64::from((next as u32).swap_bytes()) + 8).ok()?;
            let mut header = Self::webp(Bytes::new(&data[..end.min(data.len())]))?;
            header.end = Some(end);
            header
        } else {
            return None;
        };
        valid_source(header.width, header.height).then_some(header)
    }

    pub fn hide_blocks(&self, bytes: &mut Vec<u8>, except_first_exif: bool) {
        let skipped = usize::from(except_first_exif).min(self.exif_blocks.len());
        for &offset in self.exif_blocks[skipped..].iter().chain(&self.profile_blocks) {
            if let Some(byte) = bytes.get_mut(offset) {
                *byte = 0;
            }
        }
        if let Some(end) = self.end {
            bytes.truncate(end);
        }
    }

    pub fn exif_blocks(&self) -> &[usize] {
        &self.exif_blocks
    }

    pub fn profile_blocks(&self) -> &[usize] {
        &self.profile_blocks
    }

    fn jpeg(mut bytes: Bytes) -> Option<Self> {
        let mut header = Self::new(Kind::Jpeg);
        if !bytes.skip(2) {
            return None;
        }
        while let Some(marker) = bytes.marker() {
            if marker == 0xda {
                return Some(header);
            }
            if marker == 0x01 || (0xd0..=0xd9).contains(&marker) {
                return None;
            }
            let length = bytes.integer(2)?;
            let mut segment = bytes.slice(length - 2)?;
            let start = segment.position();
            if (0xc0..=0xc2).contains(&marker) {
                if header.width != 0 || !segment.skip(1) {
                    return None;
                }
                let height = segment.integer(2)?;
                let width = segment.integer(2)?;
                (header.width, header.height) = (width, height);
            } else if marker == 0xe1 && segment.integer(4) == Some(0x4578_6966) && segment.integer(2) == Some(0) {
                if header.exif_blocks.is_empty() {
                    header.orientation = orientation(segment);
                }
                header.exif_blocks.push(start);
            }
        }
        None
    }

    fn png(mut bytes: Bytes) -> Option<Self> {
        let mut header = Self::new(Kind::Png);
        if bytes.integer(4) != Some(13) || bytes.integer(4) != Some(0x4948_4452) {
            return None;
        }
        let width = bytes.integer(4)?;
        let height = bytes.integer(4)?;
        if !bytes.skip(1) {
            return None;
        }
        let color = bytes.integer(1)?;
        if !bytes.skip(7) {
            return None;
        }
        (header.width, header.height) = (width, height);
        header.has_alpha = color >= 4;
        let mut seen_data = false;
        while let (Some(length), Some(kind)) = (bytes.integer(4), bytes.integer(4)) {
            if kind == 0x4945_4e44 {
                break;
            }
            seen_data |= kind == 0x4944_4154;
            let Some(chunk) = bytes.slice(length) else { return seen_data.then_some(header) };
            if !bytes.skip(4) {
                return seen_data.then_some(header);
            }
            if kind == 0x4944_4154 {
                continue;
            }
            if kind == 0x7452_4e53 {
                header.has_alpha = true;
            }
            if kind == 0x6943_4350 && length > 4096 {
                header.profile_blocks.push(chunk.position());
            }
            if kind == 0x6558_4966 {
                if header.exif_blocks.is_empty() {
                    header.orientation = prefixed_orientation(chunk);
                }
                header.exif_blocks.push(chunk.position());
            }
        }
        seen_data.then_some(header)
    }

    fn gif(mut bytes: Bytes) -> Option<Self> {
        let mut header = Self::new(Kind::Gif);
        header.has_alpha = true;
        header.is_animated = true;
        if !bytes.skip(6) {
            return None;
        }
        header.width = bytes.little(2)?;
        header.height = bytes.little(2)?;
        Some(header)
    }

    fn webp(mut bytes: Bytes) -> Option<Self> {
        let mut header = Self::new(Kind::WebP);
        if !bytes.skip(12) {
            return None;
        }
        let kind = bytes.integer(4)?;
        let length = bytes.little(4)?;
        match kind {
            0x5650_3858 => {
                let mut fields = bytes.slice(length)?;
                let flags = fields.integer(1)?;
                if !fields.skip(3) {
                    return None;
                }
                let width = fields.little(3)?;
                let height = fields.little(3)?;
                bytes.skip((length & 1) as usize);
                (header.width, header.height) = (width + 1, height + 1);
                header.has_alpha = flags & 0x10 != 0;
                header.is_animated = flags & 0x02 != 0;
                while let (Some(kind), Some(length)) = (bytes.integer(4), bytes.little(4)) {
                    let chunk = bytes.slice(length)?;
                    if kind == 0x414e_4d46 {
                        header.is_animated = true;
                        let mut frame = chunk;
                        if header.frame_durations.len() >= MAXIMUM_FRAMES {
                            return None;
                        }
                        if frame.skip(12)
                            && let Some(milliseconds) = frame.little(3)
                        {
                            let duration = milliseconds as f64 / 1000.0;
                            header.playing_seconds += if duration < 0.011 { 0.1 } else { duration };
                            header.frame_durations.push(duration);
                        }
                        header.largest_frame_bytes = header.largest_frame_bytes.max(length);
                    }
                    if kind == 0x5650_3820 && frame_size(chunk)? != (header.width, header.height) {
                        return None;
                    }
                    if kind == 0x5650_384c {
                        let lossless = lossless_header(chunk)?;
                        if (lossless.0, lossless.1) != (header.width, header.height) {
                            return None;
                        }
                    }
                    if kind == 0x4558_4946 && length > 0 {
                        if header.exif_blocks.is_empty() {
                            header.orientation = prefixed_orientation(chunk);
                        }
                        header.exif_blocks.push(chunk.position());
                    }
                    bytes.skip((length & 1) as usize);
                }
            }
            0x5650_384c => {
                let (width, height, alpha) = lossless_header(bytes)?;
                (header.width, header.height, header.has_alpha) = (width, height, alpha);
            }
            0x5650_3820 => {
                (header.width, header.height) = frame_size(bytes)?;
            }
            _ => return None,
        }
        Some(header)
    }
}

fn frame_size(mut bytes: Bytes) -> Option<(i64, i64)> {
    if !bytes.skip(3) || bytes.integer(3) != Some(0x9d_012a) {
        return None;
    }
    let width = bytes.little(2)?;
    let height = bytes.little(2)?;
    Some((width & 0x3fff, height & 0x3fff))
}

fn lossless_header(mut bytes: Bytes) -> Option<(i64, i64, bool)> {
    if bytes.integer(1) != Some(0x2f) {
        return None;
    }
    let fields = bytes.little(4)?;
    Some(((fields & 0x3fff) + 1, (fields >> 14 & 0x3fff) + 1, fields >> 28 & 1 != 0))
}

/// Some writers put the `Exif\0\0` marker of a JPEG in front of the TIFF data of a PNG or WebP block.
fn prefixed_orientation(chunk: Bytes) -> i64 {
    let mut exif = chunk;
    if exif.integer(4) != Some(0x4578_6966) || exif.integer(2) != Some(0) {
        exif = chunk;
    }
    orientation(exif)
}

fn orientation(mut bytes: Bytes) -> i64 {
    let Some(order) = bytes.integer(2) else { return 1 };
    if order != 0x4949 && order != 0x4d4d {
        return 1;
    }
    let little = order == 0x4949;
    let number = |bytes: &mut Bytes, count| if little { bytes.little(count) } else { bytes.integer(count) };
    if number(&mut bytes, 2) != Some(42) {
        return 1;
    }
    let Some(offset) = number(&mut bytes, 4) else { return 1 };
    let Some(skipped) = offset.checked_sub(8).and_then(|skipped| usize::try_from(skipped).ok()) else {
        return 1;
    };
    if !bytes.skip(skipped) {
        return 1;
    }
    let Some(count) = number(&mut bytes, 2) else { return 1 };
    for _ in 0..count {
        let (Some(tag), Some(kind), Some(count), Some(value)) =
            (number(&mut bytes, 2), number(&mut bytes, 2), number(&mut bytes, 4), number(&mut bytes, 2))
        else {
            return 1;
        };
        if !bytes.skip(2) {
            return 1;
        }
        if tag == 0x0112 {
            return if kind == 3 && count == 1 && (1..=8).contains(&value) { value } else { 1 };
        }
    }
    1
}
