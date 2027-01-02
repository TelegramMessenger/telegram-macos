use crate::bgra::Painter;
use crate::canvas::{Part, Plan, Size};
use crate::host::Host;
use crate::limits::{PROFILE_BYTES, is_valid_source};
use crate::paint::PackedTones;
use crate::poll::Poll;
use crate::profile::Profile;
use std::ops::Range;

const SIGNATURE: &[u8] = b"BM";
const DEVICE: usize = 1;
const SRGB: usize = 0x7352_4742;
const WINDOWS_COLORS: usize = 0x5769_6e20;
const EMBEDDED_PROFILE: usize = 0x4d42_4544;
const LINKED_PROFILE: usize = 0x4c49_4e4b;
const POLL_ROWS: usize = 32;
const POLL_STEPS: usize = 1 << 12;
const MOST_LEVELS: u32 = 1 << 10;

#[derive(Clone, Copy, PartialEq)]
enum Alpha {
    None,
    Always,
    IfUsed,
}

struct Channel {
    shift: u32,
    most: u32,
    levels: Vec<u8>,
}

impl Channel {
    fn new(mask: usize) -> Option<Self> {
        let mask = mask as u32;
        let shift = mask.trailing_zeros();
        let most = mask.checked_shr(shift)?;
        if most & most.wrapping_add(1) != 0 {
            return None;
        }
        let levels = if most < MOST_LEVELS { (0..=most).map(|value| level(value, most)).collect() } else { Vec::new() };
        Some(Self { shift, most, levels })
    }

    #[inline(always)]
    fn byte(&self, pixel: u32) -> u8 {
        let value = pixel >> self.shift & self.most;
        self.levels.get(value as usize).copied().unwrap_or_else(|| level(value, self.most))
    }
}

fn level(value: u32, most: u32) -> u8 {
    ((u64::from(value) * 255 + u64::from(most) / 2) / u64::from(most)) as u8
}

struct Fields {
    red: Channel,
    green: Channel,
    blue: Channel,
    alpha: Option<Channel>,
}

enum Format {
    Tones { tones: Vec<[u8; 4]>, packed: Option<PackedTones> },
    Fields(Fields),
    Rgb565,
    Rgb555,
    Rgb,
    Rgba,
}

pub struct WindowsBitmap<'a> {
    pub width: usize,
    pub height: usize,
    pub has_alpha: bool,
    bits: usize,
    row_bytes: usize,
    is_top_down: bool,
    format: Format,
    alpha: Alpha,
    is_packed: bool,
    pixels: &'a [u8],
    profile: Option<&'a [u8]>,
}

fn integer(bytes: &[u8], range: Range<usize>) -> Option<usize> {
    bytes.get(range).map(|bytes| bytes.iter().rev().fold(0, |value, byte| value << 8 | usize::from(*byte)))
}

impl<'a> WindowsBitmap<'a> {
    pub fn matches(bytes: &[u8]) -> bool {
        bytes.starts_with(SIGNATURE)
    }

    pub fn new(bytes: &'a [u8]) -> Option<Self> {
        let word = |place: usize| integer(bytes, place..place + 4);
        let short = |place: usize| integer(bytes, place..place + 2);
        let info = word(14)?;
        let header_end = 14 + info;
        if !Self::matches(bytes)
            || ![12, 16, 40, 52, 56, 64, 108, 124].contains(&info)
            || bytes.len() < header_end.max(26)
        {
            return None;
        }
        let signed = |place| word(place).map(|value| value as u32 as i32);
        let (width, height, sizes) =
            if info == 12 { (short(18)? as i32, short(20)? as i32, 22) } else { (signed(18)?, signed(22)?, 26) };
        let (planes, bits) = (short(sizes)?, short(sizes + 2)?);
        let (compression, image_size, color_count) =
            if info <= 16 { (0, 0, 0) } else { (word(30)?, word(34)?, word(46)?) };
        let (is_top_down, height) = (height < 0, height.checked_abs()? as usize);
        let width = usize::try_from(width).ok()?;
        let is_valid = planes == 1 && is_valid_source(width, height) && [1, 2, 4, 8, 16, 24, 32].contains(&bits);
        if !is_valid {
            return None;
        }
        let profile = if info < 108 { None } else { profile(bytes, info)? };
        let is_packed = compression == 1 && bits == 8 || compression == 2 && bits == 4;
        let mut palette = header_end;
        let mut alpha = Alpha::None;
        let mut format = match bits {
            16 => Format::Rgb555,
            24 => Format::Rgb,
            _ => Format::Rgba,
        };
        if compression == 3 {
            if info < 40 || info == 64 || bits != 16 && bits != 32 {
                return None;
            }
            let alpha_mask = if info >= 56 { word(66)? } else { 0 };
            let masks = [word(54)?, word(58)?, word(62)?, alpha_mask];
            if let Some(fields) = fields(masks, bits)? {
                format = fields;
            }
            if info == 40 {
                palette += 12;
            }
            if alpha_mask != 0 {
                alpha = Alpha::Always;
            }
        } else if compression != 0 && !is_packed {
            return None;
        } else if compression == 0 && bits == 32 && info != 40 && info != 64 {
            alpha = Alpha::IfUsed;
        }
        let end = match word(2)? {
            0 => bytes.len(),
            size if matches!(info, 12 | 16 | 64) && size == header_end => bytes.len(),
            size => size.min(bytes.len()),
        };
        let offset = word(10)?;
        if offset < palette || offset > end {
            return None;
        }
        let palette = &bytes[palette..offset];
        let most_colors = if bits <= 8 { 1 << bits } else { 65536 };
        let entry = if info == 12 || info == 16 && palette.len() < most_colors * 4 { 3 } else { 4 };
        let colors = if color_count == 0 && bits <= 8 { most_colors.min(palette.len() / entry) } else { color_count };
        if colors > most_colors || colors * entry > palette.len() || colors == 0 && bits <= 8 {
            return None;
        }
        let row_bytes = (width * bits).div_ceil(32) * 4;
        let room = end - offset;
        let size = if is_packed { if image_size > 0 { image_size } else { room } } else { row_bytes * height };
        let has_room = size <= room && (!is_packed || size > 0 && !is_top_down);
        if !has_room || !is_packed && image_size != 0 && image_size < size {
            return None;
        }
        if bits <= 8 {
            let mut tones: Vec<[u8; 4]> =
                palette.chunks_exact(entry).take(colors).map(|color| [color[0], color[1], color[2], 255]).collect();
            tones.resize(1 << bits, [0; 4]);
            format = Format::Tones { packed: (bits < 8 && !is_packed).then(|| PackedTones::new(&tones, bits)), tones };
        }
        Some(Self {
            width,
            height,
            has_alpha: alpha != Alpha::None,
            bits,
            row_bytes,
            is_top_down,
            format,
            alpha,
            is_packed,
            pixels: &bytes[offset..offset + size],
            profile,
        })
    }

    pub fn buffer_bytes(&self) -> usize {
        let profile = self.profile.map_or(0, |bytes| bytes.len() + PROFILE_BYTES);
        self.width * 8 + if self.is_packed { self.width * self.height } else { 0 } + profile + 256
    }

    pub fn premultiplied_bgra(&self, target: Size, host: &dyn Host) -> Option<(Vec<u8>, bool)> {
        if !(1..=self.width).contains(&target.width) || !(1..=self.height).contains(&target.height) {
            return None;
        }
        let poll = Poll::new(host);
        let mut plan = Plan::rows(Size { width: self.width, height: self.height }, target);
        let uses_alpha = match self.alpha {
            Alpha::None => false,
            Alpha::Always => true,
            Alpha::IfUsed => self.has_used_alpha(&poll)?,
        };
        if self.is_packed {
            plan.threads = 1;
        }
        let profile = self.profile.and_then(|bytes| Profile::new(bytes, 256));
        let painter = profile.filter(|profile| profile.channels == 3).and_then(Painter::new);
        let painter = painter.as_ref();
        let start = || vec![0; if self.is_packed { self.width } else { 0 }];
        let pixels = plan.render(start, |line, part| {
            part.start_band(part.rows());
            if self.is_packed {
                self.draw_packed(part, line, &poll, painter)?;
            } else {
                self.draw(part, &poll, uses_alpha, painter)?;
            }
            part.finish_band();
            Some(())
        })?;
        Some((pixels, !uses_alpha))
    }

    fn has_used_alpha(&self, poll: &Poll) -> Option<bool> {
        for (y, row) in self.pixels.chunks_exact(self.row_bytes).enumerate() {
            if y.is_multiple_of(POLL_ROWS) {
                poll.go_on()?;
            }
            if row.as_chunks::<4>().0.iter().fold(0, |alpha, pixel| alpha | pixel[3]) != 0 {
                return Some(true);
            }
        }
        Some(false)
    }

    fn draw(&self, part: &mut Part, poll: &Poll, uses_alpha: bool, painter: Option<&Painter>) -> Option<()> {
        for y in part.rows() {
            if y.is_multiple_of(POLL_ROWS) {
                poll.go_on()?;
            }
            let row = if self.is_top_down { y } else { self.height - 1 - y };
            let row = &self.pixels[row * self.row_bytes..][..self.row_bytes];
            let mut is_valid = true;
            part.paint(0..self.width, y, |output| match painter {
                None => is_valid = self.paint(row, output, uses_alpha, premultiplied),
                Some(painter) => {
                    is_valid = self.paint(row, output, uses_alpha, |pixel| pixel);
                    let output = output.as_chunks_mut().0;
                    painter.paint(output);
                    for pixel in output {
                        *pixel = premultiplied(*pixel);
                    }
                }
            });
            is_valid.then_some(())?;
        }
        Some(())
    }

    fn paint(&self, row: &[u8], output: &mut [u8], uses_alpha: bool, finish: impl Fn([u8; 4]) -> [u8; 4]) -> bool {
        match &self.format {
            Format::Tones { tones, packed } => {
                match packed {
                    Some(packed) => packed.paint(row, output),
                    None => each(row, output, |[index]| tones[usize::from(index)]),
                }
                return is_opaque(output);
            }
            Format::Fields(fields) if self.bits == 16 => {
                each(row, output, |pixel| finish(fields.color(u32::from(u16::from_le_bytes(pixel)))));
            }
            Format::Fields(fields) => each(row, output, |pixel| finish(fields.color(u32::from_le_bytes(pixel)))),
            Format::Rgb565 => each(row, output, |pixel| {
                let word = u16::from_le_bytes(pixel);
                let level = |value: u16, most: u16| ((value * 255 + most / 2) / most) as u8;
                [level(word & 31, 31), level(word >> 5 & 63, 63), level(word >> 11, 31), 255]
            }),
            Format::Rgb555 => each(row, output, |pixel| {
                let word = u16::from_le_bytes(pixel);
                let level = |value: u16| (((value & 31) * 255 + 15) / 31) as u8;
                [level(word), level(word >> 5), level(word >> 10), 255]
            }),
            Format::Rgb => each(row, output, |[blue, green, red]| [blue, green, red, 255]),
            Format::Rgba if uses_alpha => each(row, output, finish),
            Format::Rgba => each(row, output, |[blue, green, red, _]| [blue, green, red, 255]),
        }
        true
    }

    fn draw_packed(&self, part: &mut Part, line: &mut [u8], poll: &Poll, painter: Option<&Painter>) -> Option<()> {
        let Format::Tones { tones, .. } = &self.format else {
            return None;
        };
        let mut stream = self.pixels;
        let (mut x, mut y) = (0, 0);
        let mut steps = 0usize;
        let mut finish = |line: &mut [u8], y: usize| {
            if y.is_multiple_of(POLL_ROWS) {
                poll.go_on()?;
            }
            let mut is_valid = true;
            part.paint(0..self.width, self.height - 1 - y, |output| {
                each(line, output, |[index]| tones[usize::from(index)]);
                is_valid = is_opaque(output);
                if let Some(painter) = painter {
                    painter.paint(output.as_chunks_mut().0);
                }
            });
            line.fill(0);
            is_valid.then_some(())
        };
        loop {
            steps += 1;
            if steps.is_multiple_of(POLL_STEPS) {
                poll.go_on()?;
            }
            let ([count, code], rest) = stream.split_first_chunk()?;
            stream = rest;
            if (*count, *code) == (0, 1) {
                break;
            }
            if y >= self.height {
                return None;
            }
            match (*count, *code) {
                (0, 0) => {
                    finish(line, y)?;
                    (x, y) = (0, y + 1);
                }
                (0, 2) => {
                    let ([right, up], rest) = stream.split_first_chunk()?;
                    stream = rest;
                    x += usize::from(*right);
                    let next = y + usize::from(*up);
                    if x >= self.width || next >= self.height {
                        return None;
                    }
                    for y in y..next {
                        finish(line, y)?;
                    }
                    y = next;
                }
                (0, length) => {
                    let length = usize::from(length);
                    let output = &mut line[x..self.width.min(x + length)];
                    let (values, rest) = stream.split_at_checked((length * self.bits).div_ceil(16) * 2)?;
                    stream = rest;
                    if self.bits == 8 {
                        output.copy_from_slice(&values[..output.len()]);
                    } else {
                        for (pair, value) in output.chunks_mut(2).zip(values) {
                            spread(pair, *value);
                        }
                    }
                    x += output.len();
                }
                (length, value) => {
                    let output = &mut line[x..self.width.min(x + usize::from(length))];
                    if self.bits == 8 {
                        output.fill(value);
                    } else {
                        for pair in output.chunks_mut(2) {
                            spread(pair, value);
                        }
                    }
                    x += output.len();
                }
            }
        }
        for y in y..self.height {
            finish(line, y)?;
        }
        Some(())
    }
}

fn spread(pair: &mut [u8], value: u8) {
    for (output, value) in pair.iter_mut().zip([value >> 4, value & 15]) {
        *output = value;
    }
}

fn profile(bytes: &[u8], info: usize) -> Option<Option<&[u8]>> {
    match integer(bytes, 70..74)? {
        0 | DEVICE | SRGB | WINDOWS_COLORS | 0x206e_6957 => Some(None),
        space @ (EMBEDDED_PROFILE | LINKED_PROFILE) if info == 124 => {
            let (place, size) = (14 + integer(bytes, 126..130)?, integer(bytes, 130..134)?);
            let profile = bytes.get(place..place + size).filter(|profile| !profile.is_empty())?;
            Some((space == EMBEDDED_PROFILE).then_some(profile))
        }
        _ => None,
    }
}

fn fields(masks: [usize; 4], bits: usize) -> Option<Option<Format>> {
    let [red, green, blue, alpha] = masks;
    let is_separate = red & green == 0 && (red | green) & blue == 0 && (red | green | blue) & alpha == 0;
    if (red | green | blue | alpha) >> bits != 0 || !is_separate {
        return None;
    }
    let fields = Fields {
        red: Channel::new(red)?,
        green: Channel::new(green)?,
        blue: Channel::new(blue)?,
        alpha: if alpha == 0 { None } else { Some(Channel::new(alpha)?) },
    };
    Some(match (bits, red, green, blue, alpha) {
        (16, 0xf800, 0x07e0, 0x001f, _) => Some(Format::Rgb565),
        (32, 0xff_0000, 0xff00, 0xff, 0 | 0xff00_0000) => None,
        _ => Some(Format::Fields(fields)),
    })
}

impl Fields {
    #[inline(always)]
    fn color(&self, pixel: u32) -> [u8; 4] {
        [
            self.blue.byte(pixel),
            self.green.byte(pixel),
            self.red.byte(pixel),
            self.alpha.as_ref().map_or(255, |alpha| alpha.byte(pixel)),
        ]
    }
}

#[inline(always)]
fn each<const SIZE: usize>(row: &[u8], output: &mut [u8], color: impl Fn([u8; SIZE]) -> [u8; 4]) {
    for (pixel, output) in row.as_chunks().0.iter().zip(output.as_chunks_mut().0) {
        *output = color(*pixel);
    }
}

fn is_opaque(output: &[u8]) -> bool {
    output.as_chunks::<4>().0.iter().fold(255, |alpha, pixel| alpha & pixel[3]) == 255
}

#[inline(always)]
fn premultiplied([blue, green, red, alpha]: [u8; 4]) -> [u8; 4] {
    let alpha_wide = u32::from(alpha);
    // (v + 127) / 255 for v up to 255 * 255, as a shift-and-add rounding of v / 255.
    let part = |value: u8| {
        let scaled = u32::from(value) * alpha_wide + 128;
        ((scaled + (scaled >> 8)) >> 8) as u8
    };
    [part(blue), part(green), part(red), alpha]
}
