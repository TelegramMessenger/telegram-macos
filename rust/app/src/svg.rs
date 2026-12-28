use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::sync::{Mutex, PoisonError};
use telegram_svg::{
    Document, Error, Picture,
    color::{
        ColorPicture, Family, FontFace, FontMetrics, FontReader, FontStyle, Limits, PictureReader, PreparedTexture,
    },
    is_acceptable, layout_of_slots, prepare, prepared_size,
};

const MOST_INPUT_BYTES: usize = 1 << 26;
const MOST_COLOR_BYTES: usize = 1 << 23;
const DEFAULT_PICTURE_LIMIT: usize = 1 << 29;

const TAG_REFUSED: u8 = 0;
const TAG_OK: u8 = 1;
const TAG_MEMORY_LIMIT: u8 = 2;
const TAG_LEFT_OUT: u8 = 3;
const TAG_SIZE: u8 = 4;
const TAG_NEED: u8 = 5;

const CMD_MEASURE: u8 = 1;
const CMD_RENDER: u8 = 2;

const SUPPLY_STYLE: u8 = 1;
const SUPPLY_GLYPH: u8 = 2;
const SUPPLY_KERNING: u8 = 3;
const SUPPLY_OUTLINE: u8 = 4;
const SUPPLY_PICTURE: u8 = 5;

const NEED_STYLES: u8 = 1;
const NEED_GLYPHS: u8 = 2;
const NEED_KERNING: u8 = 3;
const NEED_OUTLINES: u8 = 4;
const NEED_PICTURE: u8 = 5;

const MAX_STEPS: usize = 512;
const MAX_CACHE_BYTES: usize = 1 << 28;
const MAX_FONTS_PER_STYLE: usize = 64;
const MAX_GLYPHS_PER_BATCH: usize = 4096;
const MAX_KERNING_PER_BATCH: usize = 16384;
const MAX_OUTLINES_PER_BATCH: usize = 256;
const MAX_OUTLINES_CACHE: usize = 4096;
const MAX_CONTOURS_PER_GLYPH: usize = 4096;
const MAX_POINTS_PER_CONTOUR: usize = 65536;

fn picture_limit(raw: u64) -> Option<usize> {
    if raw == 0 {
        None
    } else {
        let limit = usize::try_from(raw).unwrap_or(DEFAULT_PICTURE_LIMIT);
        Some(limit.min(DEFAULT_PICTURE_LIMIT))
    }
}

fn error_tag(error: Error) -> Vec<u8> {
    match error {
        Error::MemoryLimit => vec![TAG_MEMORY_LIMIT],
        Error::LeftOut => vec![TAG_LEFT_OUT],
        Error::Refused => vec![TAG_REFUSED],
    }
}

fn put_u32(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn put_u64(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn put_f32(out: &mut Vec<u8>, value: f32) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn put_f64(out: &mut Vec<u8>, value: f64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn encode_style(style: FontStyle) -> u8 {
    let family = match style.family {
        Family::Sans => 0,
        Family::Serif => 1,
        Family::Mono => 2,
    };
    family | (u8::from(style.is_bold) << 2) | (u8::from(style.is_italic) << 3)
}

fn decode_style(raw: u8) -> Option<FontStyle> {
    let family = match raw & 3 {
        0 => Family::Sans,
        1 => Family::Serif,
        2 => Family::Mono,
        _ => return None,
    };
    if raw & !0x0F != 0 {
        return None;
    }
    Some(FontStyle::new(family, raw & 4 != 0, raw & 8 != 0))
}

struct Wire<'a> {
    bytes: &'a [u8],
    at: usize,
}

impl<'a> Wire<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, at: 0 }
    }

    fn is_empty(&self) -> bool {
        self.at >= self.bytes.len()
    }

    fn take(&mut self, count: usize) -> Option<&'a [u8]> {
        let end = self.at.checked_add(count)?;
        let slice = self.bytes.get(self.at..end)?;
        self.at = end;
        Some(slice)
    }

    fn u8(&mut self) -> Option<u8> {
        Some(self.take(1)?[0])
    }

    fn u32(&mut self) -> Option<u32> {
        let raw: [u8; 4] = self.take(4)?.try_into().ok()?;
        Some(u32::from_le_bytes(raw))
    }

    fn u64(&mut self) -> Option<u64> {
        let raw: [u8; 8] = self.take(8)?.try_into().ok()?;
        Some(u64::from_le_bytes(raw))
    }

    fn f32(&mut self) -> Option<f32> {
        Some(f32::from_bits(self.u32()?))
    }

    fn f64(&mut self) -> Option<f64> {
        Some(f64::from_bits(self.u64()?))
    }
}

struct CachedImage {
    width: usize,
    height: usize,
    pixels: Vec<u8>,
}

struct CachedPicture {
    asked_pixels: usize,
    refused_pixels: usize,
    image: Option<CachedImage>,
}

#[derive(Default)]
struct ResourceCache {
    styles: HashMap<FontStyle, Vec<FontMetrics>>,
    glyphs: HashMap<(FontStyle, char), Option<(usize, u32)>>,
    advances: HashMap<(FontStyle, usize, u32), f32>,
    kerning: HashMap<(FontStyle, usize, u32, u32), f32>,
    outlines: HashMap<(FontStyle, usize, u32), Vec<Vec<[f32; 2]>>>,
    pictures: HashMap<usize, CachedPicture>,
    picture_uris: HashMap<usize, (usize, usize)>,
    outline_bytes: usize,
    picture_bytes: usize,
    steps: usize,
    probed: bool,
}

impl ResourceCache {
    fn reset_pictures(&mut self) {
        self.pictures.clear();
        self.picture_uris.clear();
        self.picture_bytes = 0;
        self.steps = 0;
        self.probed = false;
    }

    fn total_bytes(&self) -> usize {
        self.outline_bytes.saturating_add(self.picture_bytes)
    }

    fn apply_supply(&mut self, bytes: &[u8]) -> Option<()> {
        let mut wire = Wire::new(bytes);
        while !wire.is_empty() {
            match wire.u8()? {
                SUPPLY_STYLE => {
                    let style = decode_style(wire.u8()?)?;
                    let count = usize::try_from(wire.u32()?).ok()?;
                    if count > MAX_FONTS_PER_STYLE {
                        return None;
                    }
                    let mut list = Vec::with_capacity(count);
                    for _ in 0..count {
                        let is_italic = wire.u8()? != 0;
                        let ascent = wire.f32()?;
                        let descent = wire.f32()?;
                        let x_height = wire.f32()?;
                        list.push(FontMetrics { is_italic, ascent, descent, x_height });
                    }
                    self.styles.insert(style, list);
                }
                SUPPLY_GLYPH => {
                    let count = usize::try_from(wire.u32()?).ok()?;
                    if count > MAX_GLYPHS_PER_BATCH {
                        return None;
                    }
                    for _ in 0..count {
                        let style = decode_style(wire.u8()?)?;
                        let scalar = char::from_u32(wire.u32()?)?;
                        let found = wire.u8()? != 0;
                        if found {
                            let font = usize::try_from(wire.u32()?).ok()?;
                            let glyph = wire.u32()?;
                            let advance = wire.f32()?;
                            self.glyphs.insert((style, scalar), Some((font, glyph)));
                            self.advances.insert((style, font, glyph), advance);
                        } else {
                            self.glyphs.insert((style, scalar), None);
                        }
                    }
                }
                SUPPLY_KERNING => {
                    let count = usize::try_from(wire.u32()?).ok()?;
                    if count > MAX_KERNING_PER_BATCH {
                        return None;
                    }
                    for _ in 0..count {
                        let style = decode_style(wire.u8()?)?;
                        let font = usize::try_from(wire.u32()?).ok()?;
                        let first = wire.u32()?;
                        let second = wire.u32()?;
                        let value = wire.f32()?;
                        self.kerning.insert((style, font, first, second), value);
                    }
                }
                SUPPLY_OUTLINE => {
                    let count = usize::try_from(wire.u32()?).ok()?;
                    if count > MAX_OUTLINES_PER_BATCH {
                        return None;
                    }
                    for _ in 0..count {
                        let style = decode_style(wire.u8()?)?;
                        let font = usize::try_from(wire.u32()?).ok()?;
                        let glyph = wire.u32()?;
                        let contour_count = usize::try_from(wire.u32()?).ok()?;
                        if contour_count > MAX_CONTOURS_PER_GLYPH {
                            return None;
                        }
                        let mut contours = Vec::with_capacity(contour_count);
                        let mut bytes_added = 0usize;
                        for _ in 0..contour_count {
                            let point_count = usize::try_from(wire.u32()?).ok()?;
                            if point_count > MAX_POINTS_PER_CONTOUR {
                                return None;
                            }
                            bytes_added = bytes_added.checked_add(point_count.checked_mul(8)?)?;
                            if self.total_bytes().checked_add(bytes_added)? > MAX_CACHE_BYTES {
                                return None;
                            }
                            let mut points = Vec::with_capacity(point_count);
                            for _ in 0..point_count {
                                points.push([wire.f32()?, wire.f32()?]);
                            }
                            contours.push(points);
                        }
                        if self.outlines.len() >= MAX_OUTLINES_CACHE {
                            self.outlines.clear();
                            self.outline_bytes = 0;
                        }
                        if let Some(old) = self.outlines.insert((style, font, glyph), contours) {
                            let old_bytes: usize = old.iter().map(|c| c.len() * 8).sum();
                            self.outline_bytes = self.outline_bytes.saturating_sub(old_bytes);
                        }
                        self.outline_bytes = self.outline_bytes.saturating_add(bytes_added);
                    }
                }
                SUPPLY_PICTURE => {
                    let call_id = usize::try_from(wire.u32()?).ok()?;
                    let asked_pixels = usize::try_from(wire.u64()?).ok()?;
                    let refused_pixels = usize::try_from(wire.u64()?).ok()?;
                    let has_image = wire.u8()? != 0;
                    let image = if has_image {
                        let width = usize::try_from(wire.u32()?).ok()?;
                        let height = usize::try_from(wire.u32()?).ok()?;
                        let byte_count = width.checked_mul(height)?.checked_mul(4)?;
                        if self.total_bytes().checked_add(byte_count)? > MAX_CACHE_BYTES {
                            return None;
                        }
                        let pixels = wire.take(byte_count)?.to_vec();
                        self.picture_bytes = self.picture_bytes.saturating_add(byte_count);
                        Some(CachedImage { width, height, pixels })
                    } else {
                        None
                    };
                    if let Some(old) =
                        self.pictures.insert(call_id, CachedPicture { asked_pixels, refused_pixels, image })
                        && let Some(old_img) = old.image
                    {
                        self.picture_bytes = self.picture_bytes.saturating_sub(old_img.pixels.len());
                    }
                }
                _ => return None,
            }
        }
        Some(())
    }
}

#[derive(Default)]
struct Missing {
    styles: Vec<FontStyle>,
    styles_set: HashSet<FontStyle>,
    glyphs: Vec<(FontStyle, char)>,
    glyphs_set: HashSet<(FontStyle, char)>,
    kerning: Vec<(FontStyle, usize, u32, u32)>,
    kerning_set: HashSet<(FontStyle, usize, u32, u32)>,
    outlines: Vec<(FontStyle, usize, u32)>,
    outlines_set: HashSet<(FontStyle, usize, u32)>,
    picture: Option<(usize, usize, (usize, usize), Vec<u8>)>,
}

impl Missing {
    fn is_empty(&self) -> bool {
        self.picture.is_none()
            && self.styles.is_empty()
            && self.glyphs.is_empty()
            && self.kerning.is_empty()
            && self.outlines.is_empty()
    }

    fn only_outlines(&self) -> bool {
        self.picture.is_none()
            && self.styles.is_empty()
            && self.glyphs.is_empty()
            && self.kerning.is_empty()
            && !self.outlines.is_empty()
    }

    fn encode(&self) -> Option<Vec<u8>> {
        if let Some((call_id, max_pixels, _, data)) = &self.picture {
            let mut out = Vec::with_capacity(18 + data.len());
            out.push(NEED_PICTURE);
            put_u32(&mut out, u32::try_from(*call_id).ok()?);
            put_u64(&mut out, *max_pixels as u64);
            put_u32(&mut out, u32::try_from(data.len()).ok()?);
            out.extend_from_slice(data);
            out.push(TAG_NEED);
            return Some(out);
        }
        if !self.styles.is_empty() {
            let mut out = Vec::with_capacity(6 + self.styles.len());
            out.push(NEED_STYLES);
            put_u32(&mut out, u32::try_from(self.styles.len()).ok()?);
            for &style in &self.styles {
                out.push(encode_style(style));
            }
            out.push(TAG_NEED);
            return Some(out);
        }
        if !self.glyphs.is_empty() {
            let mut out = Vec::with_capacity(6 + self.glyphs.len() * 5);
            out.push(NEED_GLYPHS);
            put_u32(&mut out, u32::try_from(self.glyphs.len()).ok()?);
            for &(style, scalar) in &self.glyphs {
                out.push(encode_style(style));
                put_u32(&mut out, u32::from(scalar));
            }
            out.push(TAG_NEED);
            return Some(out);
        }
        if !self.kerning.is_empty() {
            let mut out = Vec::with_capacity(6 + self.kerning.len() * 13);
            out.push(NEED_KERNING);
            put_u32(&mut out, u32::try_from(self.kerning.len()).ok()?);
            for &(style, font, first, second) in &self.kerning {
                out.push(encode_style(style));
                put_u32(&mut out, u32::try_from(font).ok()?);
                put_u32(&mut out, first);
                put_u32(&mut out, second);
            }
            out.push(TAG_NEED);
            return Some(out);
        }
        if !self.outlines.is_empty() {
            let mut out = Vec::with_capacity(6 + self.outlines.len() * 9);
            out.push(NEED_OUTLINES);
            put_u32(&mut out, u32::try_from(self.outlines.len()).ok()?);
            for &(style, font, glyph) in &self.outlines {
                out.push(encode_style(style));
                put_u32(&mut out, u32::try_from(font).ok()?);
                put_u32(&mut out, glyph);
            }
            out.push(TAG_NEED);
            return Some(out);
        }
        None
    }
}

struct StepFace<'a> {
    style: FontStyle,
    index: usize,
    metrics: FontMetrics,
    cache: &'a ResourceCache,
    missing: &'a RefCell<Missing>,
}

impl FontFace for StepFace<'_> {
    fn metrics(&self) -> FontMetrics {
        self.metrics
    }

    fn glyph(&self, scalar: char) -> Option<u32> {
        if let Some(found) = self.cache.glyphs.get(&(self.style, scalar)) {
            return found.and_then(|(font, glyph)| (font == self.index).then_some(glyph));
        }
        let mut missing = self.missing.borrow_mut();
        if missing.glyphs.len() < MAX_GLYPHS_PER_BATCH && missing.glyphs_set.insert((self.style, scalar)) {
            missing.glyphs.push((self.style, scalar));
        }
        None
    }

    fn advance(&self, glyph: u32) -> f32 {
        self.cache.advances.get(&(self.style, self.index, glyph)).copied().unwrap_or(0.0)
    }

    fn kerning(&self, first: u32, second: u32) -> f32 {
        let key = (self.style, self.index, first, second);
        if let Some(&value) = self.cache.kerning.get(&key) {
            return value;
        }
        let mut missing = self.missing.borrow_mut();
        if missing.kerning.len() < MAX_KERNING_PER_BATCH && missing.kerning_set.insert(key) {
            missing.kerning.push(key);
        }
        0.0
    }

    fn outline(&self, glyph: u32) -> Vec<Vec<[f32; 2]>> {
        let key = (self.style, self.index, glyph);
        if let Some(contours) = self.cache.outlines.get(&key) {
            return contours.clone();
        }
        let mut missing = self.missing.borrow_mut();
        if missing.outlines.len() < MAX_OUTLINES_PER_BATCH && missing.outlines_set.insert(key) {
            missing.outlines.push(key);
        }
        Vec::new()
    }
}

struct StepFonts<'a> {
    cache: &'a ResourceCache,
    missing: &'a RefCell<Missing>,
}

impl<'a> FontReader for StepFonts<'a> {
    fn fonts(&self, style: FontStyle) -> Vec<Box<dyn FontFace + '_>> {
        if let Some(list) = self.cache.styles.get(&style) {
            return list
                .iter()
                .enumerate()
                .map(|(index, &metrics)| {
                    Box::new(StepFace { style, index, metrics, cache: self.cache, missing: self.missing })
                        as Box<dyn FontFace + '_>
                })
                .collect();
        }
        let mut missing = self.missing.borrow_mut();
        if missing.styles_set.insert(style) {
            missing.styles.push(style);
        }
        Vec::new()
    }

    fn is_ready_for_outlines(&self) -> bool {
        let missing = self.missing.borrow();
        missing.picture.is_none()
            && missing.styles.is_empty()
            && missing.glyphs.is_empty()
            && missing.kerning.is_empty()
            && missing.outlines.len() < MAX_OUTLINES_PER_BATCH
    }

    fn stop_for_missing(&self) -> bool {
        self.missing.borrow().outlines.len() >= MAX_OUTLINES_PER_BATCH
    }
}

struct StepPictures<'a> {
    has_reader: bool,
    is_probe: bool,
    cache: &'a ResourceCache,
    missing: &'a RefCell<Missing>,
    call_id: Cell<usize>,
}

impl<'a> PictureReader for StepPictures<'a> {
    fn picture(&self, uri: &[u8], allows: &mut dyn FnMut(usize) -> bool) -> Option<PreparedTexture<'_>> {
        self.picture_with_limit(uri, 1 << 24, allows)
    }

    fn picture_with_limit(
        &self,
        uri: &[u8],
        max_pixels: usize,
        allows: &mut dyn FnMut(usize) -> bool,
    ) -> Option<PreparedTexture<'_>> {
        if !self.has_reader {
            return None;
        }
        let id = self.call_id.get();
        let uri_key = (uri.as_ptr().addr(), uri.len());
        if self.cache.picture_uris.get(&id).copied() == Some(uri_key)
            && let Some(entry) = self.cache.pictures.get(&id)
        {
            self.call_id.set(id + 1);
            if entry.asked_pixels > 0 {
                let _ = allows(entry.asked_pixels);
            }
            if entry.refused_pixels > 0 {
                let _ = allows(entry.refused_pixels);
            }
            if self.is_probe {
                return None;
            }
            return entry
                .image
                .as_ref()
                .and_then(|image| PreparedTexture::new([image.width, image.height], image.width * 4, &image.pixels));
        }
        let decoded = decode_data_uri(uri)?;
        self.call_id.set(id + 1);
        let mut missing = self.missing.borrow_mut();
        if missing.picture.is_none() {
            missing.picture = Some((id, max_pixels, uri_key, decoded));
        }
        None
    }
}

fn is_ascii_space(byte: u8) -> bool {
    byte == b' ' || (9..=13).contains(&byte)
}

fn hex_value(byte: u8) -> Option<u8> {
    match byte {
        b'0'..=b'9' => Some(byte - b'0'),
        b'a'..=b'f' => Some(byte - b'a' + 10),
        b'A'..=b'F' => Some(byte - b'A' + 10),
        _ => None,
    }
}

const BASE64_INVALID: u8 = 0xFF;
const BASE64_TABLE: [u8; 256] = {
    let mut table = [BASE64_INVALID; 256];
    let mut i = 0u8;
    while i < 26 {
        table[(b'A' + i) as usize] = i;
        table[(b'a' + i) as usize] = i + 26;
        i += 1;
    }
    let mut d = 0u8;
    while d < 10 {
        table[(b'0' + d) as usize] = d + 52;
        d += 1;
    }
    table[b'+' as usize] = 62;
    table[b'/' as usize] = 63;
    table
};

fn decode_base64_clean(clean: &[u8]) -> Option<Vec<u8>> {
    if clean.len() % 4 == 1 {
        return None;
    }
    let mut out = Vec::with_capacity((clean.len() / 4) * 3 + 3);
    let chunks = clean.chunks_exact(4);
    let remainder = chunks.remainder();
    for chunk in chunks {
        let a = BASE64_TABLE[usize::from(chunk[0])];
        let b = BASE64_TABLE[usize::from(chunk[1])];
        let c = BASE64_TABLE[usize::from(chunk[2])];
        let d = BASE64_TABLE[usize::from(chunk[3])];
        if (a | b | c | d) >= 64 {
            return None;
        }
        out.push((a << 2) | (b >> 4));
        out.push((b << 4) | (c >> 2));
        out.push((c << 6) | d);
    }
    match remainder {
        [] => {}
        [c0, c1] => {
            let a = BASE64_TABLE[usize::from(*c0)];
            let b = BASE64_TABLE[usize::from(*c1)];
            if (a | b) >= 64 {
                return None;
            }
            out.push((a << 2) | (b >> 4));
        }
        [c0, c1, c2] => {
            let a = BASE64_TABLE[usize::from(*c0)];
            let b = BASE64_TABLE[usize::from(*c1)];
            let c = BASE64_TABLE[usize::from(*c2)];
            if (a | b | c) >= 64 {
                return None;
            }
            out.push((a << 2) | (b >> 4));
            out.push((b << 4) | (c >> 2));
        }
        _ => return None,
    }
    Some(out)
}

fn decode_base64(input: &[u8]) -> Option<Vec<u8>> {
    let trimmed = input.strip_suffix(b"==").or_else(|| input.strip_suffix(b"=")).unwrap_or(input);
    if let Some(fast) = decode_base64_clean(trimmed) {
        return Some(fast);
    }
    let mut clean = Vec::with_capacity(input.len());
    for &byte in input {
        if !is_ascii_space(byte) && byte != b'=' {
            clean.push(byte);
        }
    }
    decode_base64_clean(&clean)
}

fn decode_data_uri(uri: &[u8]) -> Option<Vec<u8>> {
    if uri.len() < 5 || !uri[..5].eq_ignore_ascii_case(b"data:") {
        return None;
    }
    let comma = uri.iter().position(|&byte| byte == b',')?;
    let head: Vec<u8> = uri[..comma]
        .iter()
        .copied()
        .filter(|&byte| !is_ascii_space(byte))
        .map(|byte| byte.to_ascii_lowercase())
        .collect();
    let tail = &head[head.len().saturating_sub(16)..];
    let is_base64 = tail.ends_with(b";base64");
    let raw = &uri[comma + 1..];
    if !raw.contains(&b'%') {
        return if is_base64 { decode_base64(raw) } else { Some(raw.to_vec()) };
    }
    let mut body = Vec::with_capacity(raw.len());
    let mut index = 0;
    while index < raw.len() {
        if raw[index] == b'%'
            && index + 2 < raw.len()
            && let (Some(hi), Some(lo)) = (hex_value(raw[index + 1]), hex_value(raw[index + 2]))
        {
            body.push((hi << 4) | lo);
            index += 3;
        } else {
            body.push(raw[index]);
            index += 1;
        }
    }
    if is_base64 { decode_base64(&body) } else { Some(body) }
}

struct ColorSession {
    picture: Mutex<ColorPicture>,
    cache: Mutex<ResourceCache>,
}

pub fn tint(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(tint) = telegram_svg::color::parse_tint(input) else { return false };
    write_floats(tint, output)
}

pub fn transform(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let matrix = telegram_svg::color::Matrix::parse(input);
    write_floats([matrix.a, matrix.b, matrix.c, matrix.d, matrix.x, matrix.y], output)
}

fn write_floats<const N: usize>(values: [f32; N], output: &mut [u8]) -> bool {
    if output.len() != N * 4 {
        return false;
    }
    for (part, value) in output.as_chunks_mut::<4>().0.iter_mut().zip(values) {
        *part = value.to_ne_bytes();
    }
    true
}

pub fn preflight(flags: u64, input: &[u8], _output: &mut [u8]) -> bool {
    if input.len() > MOST_INPUT_BYTES {
        return false;
    }
    is_acceptable(input, flags & 1 != 0)
}

pub fn playback_validate(_id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 8 || input.len() > MOST_INPUT_BYTES {
        return false;
    }
    let Some((width, height)) = prepared_size(input) else {
        return false;
    };
    output[0..4].copy_from_slice(&width.to_le_bytes());
    output[4..8].copy_from_slice(&height.to_le_bytes());
    true
}

pub fn prepare_svg(limit: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() > MOST_INPUT_BYTES {
            return Some(vec![TAG_REFUSED]);
        }
        match prepare(input, picture_limit(limit)) {
            Ok(prepared) => {
                let mut out = Vec::with_capacity(1 + prepared.len());
                out.push(TAG_OK);
                out.extend_from_slice(&prepared);
                Some(out)
            }
            Err(error) => Some(error_tag(error)),
        }
    })
}

pub fn picture_read(flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() > MOST_INPUT_BYTES {
            return Some(vec![TAG_REFUSED]);
        }
        let hides_slots = (flags >> 63) != 0;
        let limit = picture_limit(flags & ((1u64 << 63) - 1));
        let picture = if hides_slots {
            Picture::read_without_slots(input, limit)
        } else {
            Picture::read(input, limit)
        };
        let picture = match picture {
            Ok(picture) => picture,
            Err(error) => return Some(error_tag(error)),
        };
        let header = 1 + 8 + 16;
        let total = header
            + picture.slots.len() * 32
            + picture.shapes.len() * 24
            + picture.paths.len() * 12
            + picture.points.len() * 4;
        let mut out = Vec::with_capacity(total);
        out.push(TAG_OK);
        put_f32(&mut out, picture.width);
        put_f32(&mut out, picture.height);
        put_u32(&mut out, u32::try_from(picture.slots.len()).ok()?);
        put_u32(&mut out, u32::try_from(picture.shapes.len()).ok()?);
        put_u32(&mut out, u32::try_from(picture.paths.len()).ok()?);
        put_u32(&mut out, u32::try_from(picture.points.len()).ok()?);
        for slot in &picture.slots {
            put_f64(&mut out, slot.x);
            put_f64(&mut out, slot.y);
            put_f64(&mut out, slot.width);
            put_f64(&mut out, slot.height);
        }
        for shape in &picture.shapes {
            put_u32(&mut out, u32::try_from(shape.paths.start).ok()?);
            put_u32(&mut out, u32::try_from(shape.paths.end).ok()?);
            put_f32(&mut out, shape.opacity);
            put_f32(&mut out, shape.stroke_width);
            put_f32(&mut out, shape.miter_limit);
            let bits = u8::from(shape.has_fill)
                | (u8::from(shape.has_stroke) << 1)
                | (u8::from(shape.is_even_odd) << 2);
            out.extend_from_slice(&[shape.cap, shape.join, bits, 0]);
        }
        for path in &picture.paths {
            put_u32(&mut out, u32::try_from(path.points.start).ok()?);
            put_u32(&mut out, u32::try_from(path.points.end).ok()?);
            put_u32(&mut out, u32::from(path.is_closed));
        }
        for &point in &picture.points {
            put_f32(&mut out, point);
        }
        Some(out)
    })
}

pub fn slots_layout(limit: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() < 16 || input.len() - 16 > MOST_INPUT_BYTES {
            return Some(vec![TAG_REFUSED]);
        }
        let width = f64::from_le_bytes(input[0..8].try_into().ok()?);
        let height = f64::from_le_bytes(input[8..16].try_into().ok()?);
        let layout = match layout_of_slots(&input[16..], width, height, picture_limit(limit)) {
            Ok(layout) => layout,
            Err(error) => return Some(error_tag(error)),
        };
        let mut out = Vec::with_capacity(1 + 24 + 4 + layout.slots.len() * 32);
        out.push(TAG_OK);
        put_f64(&mut out, layout.scale);
        put_f64(&mut out, layout.x);
        put_f64(&mut out, layout.y);
        put_u32(&mut out, u32::try_from(layout.slots.len()).ok()?);
        for slot in &layout.slots {
            put_f64(&mut out, slot.x);
            put_f64(&mut out, slot.y);
            put_f64(&mut out, slot.width);
            put_f64(&mut out, slot.height);
        }
        Some(out)
    })
}

pub fn document_size(limit: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 12 || input.len() > MOST_INPUT_BYTES {
        return false;
    }
    match Document::read(input, picture_limit(limit)) {
        Ok(document) => {
            output[0..4].copy_from_slice(&document.width.to_le_bytes());
            output[4..8].copy_from_slice(&document.height.to_le_bytes());
            output[8..12].copy_from_slice(&0u32.to_le_bytes());
            true
        }
        Err(Error::MemoryLimit) => {
            output[0..4].copy_from_slice(&0f32.to_le_bytes());
            output[4..8].copy_from_slice(&0f32.to_le_bytes());
            output[8..12].copy_from_slice(&1u32.to_le_bytes());
            true
        }
        Err(_) => false,
    }
}

pub fn color_open(_id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |session: &ColorSession| {
            usize::from(session.picture.lock().unwrap_or_else(PoisonError::into_inner).size.is_some())
        },
        || {
            if input.len() > MOST_COLOR_BYTES {
                return None;
            }
            let picture = ColorPicture::read(input.to_vec()).ok()?;
            Some(ColorSession { picture: Mutex::new(picture), cache: Mutex::new(ResourceCache::default()) })
        },
    )
}

pub fn color_size(id: u64, _input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != 8 {
        return false;
    }
    let Some(session) = find::<ColorSession>(id) else {
        return false;
    };
    let picture = session.picture.lock().unwrap_or_else(PoisonError::into_inner);
    let Some([width, height]) = picture.size else {
        return false;
    };
    output[0..4].copy_from_slice(&width.to_le_bytes());
    output[4..8].copy_from_slice(&height.to_le_bytes());
    true
}

pub fn color_image(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        if input.len() != 24 {
            return None;
        }
        let session = find::<ColorSession>(id)?;
        let picture = session.picture.lock().unwrap_or_else(PoisonError::into_inner);
        let scale = f64::from_le_bytes(input[0..8].try_into().ok()?);
        if !scale.is_finite() || scale <= 0.0 {
            return Some(vec![TAG_REFUSED]);
        }
        let work = usize::try_from(u64::from_le_bytes(input[8..16].try_into().ok()?))
            .unwrap_or(Limits::PICTURE.work)
            .min(Limits::PICTURE.work);
        let most_bytes = usize::try_from(u64::from_le_bytes(input[16..24].try_into().ok()?))
            .unwrap_or(Limits::PICTURE.bytes)
            .min(Limits::PICTURE.bytes);
        match picture.image_within(scale, Limits { work, bytes: most_bytes }) {
            Ok(image) => {
                let width = u32::try_from(image.width).ok()?;
                let height = u32::try_from(image.height).ok()?;
                let mut out = Vec::with_capacity(9 + image.pixels.len());
                out.push(TAG_OK);
                put_u32(&mut out, width);
                put_u32(&mut out, height);
                out.extend_from_slice(&image.pixels);
                Some(out)
            }
            Err(error) => Some(error_tag(error)),
        }
    })
}

fn step_session(session: &ColorSession, input: &[u8]) -> Option<Vec<u8>> {
    let mut picture = session.picture.lock().unwrap_or_else(PoisonError::into_inner);
    let mut cache = session.cache.lock().unwrap_or_else(PoisonError::into_inner);
    let mut wire = Wire::new(input);
    let cmd = wire.u8()?;
    match cmd {
        CMD_MEASURE => {
            let has_reader = wire.u8()? != 0;
            let supply = &input[wire.at..];
            if !supply.is_empty() {
                cache.steps += 1;
                if cache.steps > MAX_STEPS || cache.apply_supply(supply).is_none() {
                    return Some(vec![TAG_REFUSED]);
                }
            } else {
                cache.reset_pictures();
            }
            if let Some([width, height]) = picture.size {
                let mut out = Vec::with_capacity(9);
                put_f32(&mut out, width);
                put_f32(&mut out, height);
                out.push(TAG_SIZE);
                return Some(out);
            }
            let missing = RefCell::new(Missing::default());
            let fonts = StepFonts { cache: &cache, missing: &missing };
            let pictures =
                StepPictures { has_reader, is_probe: false, cache: &cache, missing: &missing, call_id: Cell::new(0) };
            let measured = picture.with_readers(Some(&fonts), Some(&pictures)).map(|ready| (ready.frame(), ready.size));
            let missing = missing.into_inner();
            if !missing.is_empty() {
                if let Some((id, _, uri_key, _)) = &missing.picture {
                    cache.picture_uris.insert(*id, *uri_key);
                }
                return missing.encode();
            }
            match measured {
                Ok((frame, size)) => {
                    picture.frame = frame;
                    picture.size = Some(size);
                    let mut out = Vec::with_capacity(9);
                    put_f32(&mut out, size[0]);
                    put_f32(&mut out, size[1]);
                    out.push(TAG_SIZE);
                    Some(out)
                }
                Err(error) => Some(error_tag(error)),
            }
        }
        CMD_RENDER => {
            let has_reader = wire.u8()? != 0;
            let reset_pictures = wire.u8()? != 0;
            let scale = wire.f64()?;
            let work = usize::try_from(wire.u64()?).unwrap_or(Limits::PICTURE.work).min(Limits::PICTURE.work);
            let most_bytes = usize::try_from(wire.u64()?).unwrap_or(Limits::PICTURE.bytes).min(Limits::PICTURE.bytes);
            if !scale.is_finite() || scale <= 0.0 {
                return Some(vec![TAG_REFUSED]);
            }
            if reset_pictures {
                cache.reset_pictures();
            }
            let supply = &input[wire.at..];
            if !supply.is_empty() {
                cache.steps += 1;
                if cache.steps > MAX_STEPS || cache.apply_supply(supply).is_none() {
                    return Some(vec![TAG_REFUSED]);
                }
            }
            let limits = Limits { work, bytes: most_bytes };
            if picture.has_resources() && !cache.probed {
                let missing = RefCell::new(Missing::default());
                let fonts = StepFonts { cache: &cache, missing: &missing };
                let pictures = StepPictures {
                    has_reader,
                    is_probe: true,
                    cache: &cache,
                    missing: &missing,
                    call_id: Cell::new(0),
                };
                let _ = picture
                    .with_readers(Some(&fonts), Some(&pictures))
                    .and_then(|ready| ready.probe_within(scale, limits));
                let missing = missing.into_inner();
                if !missing.is_empty() {
                    if let Some((id, _, uri_key, _)) = &missing.picture {
                        cache.picture_uris.insert(*id, *uri_key);
                    }
                    if missing.only_outlines() {
                        cache.probed = true;
                    }
                    return missing.encode();
                }
                cache.probed = true;
            }
            let missing = RefCell::new(Missing::default());
            let fonts = StepFonts { cache: &cache, missing: &missing };
            let pictures =
                StepPictures { has_reader, is_probe: false, cache: &cache, missing: &missing, call_id: Cell::new(0) };
            let rendered = picture
                .with_readers(Some(&fonts), Some(&pictures))
                .and_then(|ready| ready.render_within(scale, limits));
            let missing = missing.into_inner();
            if !missing.is_empty() {
                if let Some((id, _, uri_key, _)) = &missing.picture {
                    cache.picture_uris.insert(*id, *uri_key);
                }
                return missing.encode();
            }
            match rendered {
                Ok((image, stats)) => {
                    cache.pictures.clear();
                    cache.picture_uris.clear();
                    cache.picture_bytes = 0;
                    let width = u32::try_from(image.width).ok()?;
                    let height = u32::try_from(image.height).ok()?;
                    let mut out = image.pixels;
                    out.reserve_exact(34);
                    put_u32(&mut out, width);
                    put_u32(&mut out, height);
                    put_u64(&mut out, stats.work as u64);
                    put_u64(&mut out, stats.aside as u64);
                    put_u64(&mut out, stats.effects as u64);
                    let flags = u8::from(stats.has_room_aside) | (u8::from(stats.has_effects) << 1);
                    out.push(flags);
                    out.push(TAG_OK);
                    Some(out)
                }
                Err(error) => Some(error_tag(error)),
            }
        }
        _ => Some(vec![TAG_REFUSED]),
    }
}

pub fn color_step(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let session = find::<ColorSession>(id)?;
        step_session(&session, input)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        answer.state == 0
    }

    #[test]
    fn tint_and_transform_keep_component_order() {
        let mut color = [0; 16];
        assert!(tint(0, b"red", &mut color));
        assert_eq!(color, [0.0f32, 0.0, 1.0, 1.0].map(f32::to_ne_bytes).as_flattened());
        assert!(!tint(0, b"red", &mut color[1..]));
        assert!(!tint(0, b"#xxff00", &mut color));
        let mut matrix = [0; 24];
        assert!(transform(0, b"translate(4,5) scale(2,3)", &mut matrix));
        assert_eq!(matrix, [2.0f32, 0.0, 0.0, 3.0, 4.0, 5.0].map(f32::to_ne_bytes).as_flattened());
        assert!(!transform(0, b"", &mut matrix[1..]));
    }

    #[test]
    fn preflight_playback_prepare_and_color_check_bounds() {
        assert!(preflight(0, b"<svg/>", &mut []));
        assert!(!preflight(0, b"<!DOCTYPE svg><svg/>", &mut []));
        assert!(preflight(1, b"<!DOCTYPE svg><svg/>", &mut []));
        assert!(!preflight(1, b"<!ENTITY a 'b'><svg/>", &mut []));

        let mut size = [0u8; 8];
        assert!(!playback_validate(0, &[0; 4], &mut size));
        assert!(!playback_validate(0, &[0; 8], &mut [0; 4]));

        let svg = b"<svg viewBox=\"0 0 10 10\"><rect width=\"10\" height=\"10\" fill=\"#f00\"/></svg>";
        assert!(is_done(prepare_svg(0, svg)));
        assert!(is_done(picture_read(0, svg)));
        assert!(is_done(color_open(0, svg)));

        let mut doc_out = [0u8; 12];
        assert!(document_size(0, svg, &mut doc_out));
        assert_eq!(f32::from_le_bytes(doc_out[0..4].try_into().unwrap()), 10.0);
        assert!(!document_size(0, svg, &mut [0; 8]));
    }

    #[test]
    fn color_step_handles_data_uri_roundtrip_and_caps() {
        assert_eq!(decode_data_uri(b"data:image/png; base64 ,A Q\n"), Some(vec![1]));
        assert_eq!(decode_data_uri(b"data:,%01"), Some(vec![1]));
        assert_eq!(decode_data_uri(b"http://127.0.0.1/a.png"), None);

        let svg = b"<svg font-size=\"1\"><text y=\"1\" fill=\"red\">a</text><image x=\"1\" y=\"0\" width=\"1\" height=\"1\" href=\"data:,R\"/></svg>";
        let s = ColorSession {
            picture: Mutex::new(ColorPicture::read(svg.to_vec()).unwrap()),
            cache: Mutex::new(ResourceCache::default()),
        };
        let mut out = step_session(&s, &[CMD_MEASURE, 1]).unwrap();
        assert_eq!((out[0], *out.last().unwrap()), (NEED_STYLES, TAG_NEED));

        let mut req = vec![CMD_MEASURE, 1, SUPPLY_STYLE, out[5], 1, 0, 0, 0, 0];
        for v in [1.0, 0.5, 0.5] {
            put_f32(&mut req, v);
        }
        out = step_session(&s, &req).unwrap();
        assert_eq!(out[0], NEED_GLYPHS);

        let mut req = vec![CMD_MEASURE, 1, SUPPLY_GLYPH, 1, 0, 0, 0];
        req.extend_from_slice(&out[5..10]);
        req.extend_from_slice(&[1, 0, 0, 0, 0]);
        req.extend_from_slice(&out[6..10]);
        put_f32(&mut req, 1.0);
        out = step_session(&s, &req).unwrap();
        assert_eq!(*out.last().unwrap(), TAG_SIZE);
        assert_eq!(f32::from_le_bytes(out[0..4].try_into().unwrap()), 2.0);

        let mut render = vec![CMD_RENDER, 1, 1];
        put_f64(&mut render, 1.0);
        put_u64(&mut render, Limits::PICTURE.work as u64);
        put_u64(&mut render, Limits::PICTURE.bytes as u64);
        out = step_session(&s, &render).unwrap();
        assert_eq!((out[0], &out[17..out.len() - 1]), (NEED_PICTURE, b"R".as_slice()));

        render[2] = 0;
        let mut huge = render;
        huge.extend_from_slice(&[SUPPLY_PICTURE, 0, 0, 0, 0]);
        for v in [1, 0] {
            put_u64(&mut huge, v);
        }
        huge.push(1);
        for v in [16384, 16384] {
            put_u32(&mut huge, v);
        }
        assert_eq!(step_session(&s, &huge).unwrap(), vec![TAG_REFUSED]);
    }
}
