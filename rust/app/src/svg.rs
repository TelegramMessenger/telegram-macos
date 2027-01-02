use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::sync::{Mutex, PoisonError};
use telegram_svg::{
    DEFAULT_MOST_WORK, Error, MonochromeImage, MonochromeOptions, PreparedOptions, SlotImage,
    color::{
        ColorPicture, Family, FontFace, FontMetrics, FontReader, FontStyle, Limits, PictureReader, PreparedTexture,
    },
    decode_data_uri, is_acceptable, layout_of_slots, prepare, prepared_size, render_monochrome, render_prepared,
};

const MOST_INPUT_BYTES: usize = 1 << 26;
const MOST_COLOR_BYTES: usize = 1 << 23;
const DEFAULT_PICTURE_LIMIT: usize = 1 << 29;
const MODE_PREPARED: u8 = 64;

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

struct ColorSession {
    picture: Mutex<ColorPicture>,
    cache: Mutex<ResourceCache>,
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

fn encode_monochrome_result(result: Result<MonochromeImage, Error>) -> Option<Vec<u8>> {
    match result {
        Ok(image) => {
            let w = u32::try_from(image.width).ok()?;
            let h = u32::try_from(image.height).ok()?;
            let mut out = image.pixels;
            out.reserve_exact(17);
            put_u32(&mut out, w);
            put_u32(&mut out, h);
            put_u64(&mut out, image.work as u64);
            out.push(TAG_OK);
            Some(out)
        }
        Err(error) => Some(error_tag(error)),
    }
}

fn monochrome_render_bytes(limit: u64, input: &[u8]) -> Option<Vec<u8>> {
    let mut wire = Wire::new(input);
    let mode = wire.u8()?;
    let width = wire.f64()?;
    let height = wire.f64()?;
    let scale = wire.f64()?;
    let most_work = usize::try_from(wire.u64()?).unwrap_or(DEFAULT_MOST_WORK).min(DEFAULT_MOST_WORK);
    let bg = [wire.f32()?, wire.f32()?, wire.f32()?, wire.f32()?];
    let fg = [wire.f32()?, wire.f32()?, wire.f32()?];
    let svg_len = usize::try_from(wire.u32()?).ok()?;
    if svg_len > MOST_INPUT_BYTES {
        return Some(vec![TAG_REFUSED]);
    }
    let svg_data = wire.take(svg_len)?;
    let background = (mode & 8 != 0).then_some(bg);
    if mode & MODE_PREPARED != 0 {
        if mode & !(8 | MODE_PREPARED) != 0 || !wire.is_empty() {
            return Some(vec![TAG_REFUSED]);
        }
        let options = PreparedOptions { size: [width, height], scale, background, most_work };
        return encode_monochrome_result(render_prepared(svg_data, &options));
    }
    if mode & !63 != 0 {
        return Some(vec![TAG_REFUSED]);
    }
    let hides_slots = mode & 1 != 0;
    let is_upright = mode & 2 != 0;
    let use_picture_size_when_zero = mode & 4 != 0;
    let foreground = if mode & 16 != 0 { fg } else { [0.0, 0.0, 0.0] };
    let has_slots = mode & 32 != 0;
    let mut text_hash = 0i64;
    let mut seed = 0u64;
    let mut slots = Vec::new();
    if has_slots {
        text_hash = wire.u64()? as i64;
        seed = wire.u64()?;
        let count = usize::try_from(wire.u32()?).ok()?;
        if count > 4096 {
            return Some(vec![TAG_REFUSED]);
        }
        slots.reserve_exact(count);
        for _ in 0..count {
            let img_w = usize::try_from(wire.u32()?).ok()?;
            let img_h = usize::try_from(wire.u32()?).ok()?;
            let is_pattern = wire.u8()? != 0;
            let byte_count = img_w.checked_mul(img_h)?.checked_mul(4)?;
            let img_pixels = wire.take(byte_count)?;
            slots.push(SlotImage { width: img_w, height: img_h, is_pattern, pixels: img_pixels });
        }
    }
    if !wire.is_empty() {
        return Some(vec![TAG_REFUSED]);
    }
    let options = MonochromeOptions {
        size: [width, height],
        scale,
        hides_slots,
        is_upright,
        use_picture_size_when_zero,
        background,
        foreground,
        most_work,
        memory_limit: picture_limit(limit),
        text_hash,
        seed,
    };
    encode_monochrome_result(render_monochrome(svg_data, &options, &slots))
}

pub fn monochrome_render(limit: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| monochrome_render_bytes(limit, input))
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
    fn preflight_playback_prepare_monochrome_and_color_check_bounds() {
        assert!(preflight(0, b"<svg/>", &mut []));
        assert!(!preflight(0, b"<!DOCTYPE svg><svg/>", &mut []));
        assert!(preflight(1, b"<!DOCTYPE svg><svg/>", &mut []));
        assert!(!preflight(1, b"<!ENTITY a 'b'><svg/>", &mut []));

        let mut size = [0u8; 8];
        assert!(!playback_validate(0, &[0; 4], &mut size));
        assert!(!playback_validate(0, &[0; 8], &mut [0; 4]));

        let svg = b"<svg viewBox=\"0 0 10 10\"><rect width=\"10\" height=\"10\" fill=\"#f00\"/></svg>";
        assert!(is_done(prepare_svg(0, svg)));
        assert!(is_done(color_open(0, svg)));

        let mut req = Vec::new();
        req.push(4);
        put_f64(&mut req, 0.0);
        put_f64(&mut req, 0.0);
        put_f64(&mut req, 1.0);
        put_u64(&mut req, DEFAULT_MOST_WORK as u64);
        for v in [0.0f32; 7] {
            put_f32(&mut req, v);
        }
        put_u32(&mut req, svg.len() as u32);
        req.extend_from_slice(svg);
        assert!(is_done(monochrome_render(0, &req)));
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

    fn render_request(
        mode: u8,
        size: [f64; 2],
        scale: f64,
        most_work: u64,
        bg: [f32; 4],
        fg: [f32; 3],
        payload: &[u8],
    ) -> Vec<u8> {
        let mut req = Vec::with_capacity(65 + payload.len());
        req.push(mode);
        put_f64(&mut req, size[0]);
        put_f64(&mut req, size[1]);
        put_f64(&mut req, scale);
        put_u64(&mut req, most_work);
        for v in bg {
            put_f32(&mut req, v);
        }
        for v in fg {
            put_f32(&mut req, v);
        }
        put_u32(&mut req, payload.len() as u32);
        req.extend_from_slice(payload);
        req
    }

    #[test]
    fn prepared_render_matches_colors_sizes_and_rejects_bad_wire_or_limits() {
        let svg = b"<svg viewBox=\"0 0 100 100\"><rect width=\"50\" height=\"100\" opacity=\"0.5\"/></svg>";
        let prepared = prepare(svg, None).unwrap();

        let plain = render_request(MODE_PREPARED, [4.0, 4.0], 1.0, DEFAULT_MOST_WORK as u64, [0.0; 4], [0.0; 3], &prepared);
        let out = monochrome_render_bytes(0, &plain).unwrap();
        assert_eq!(*out.last().unwrap(), TAG_OK);
        let at = out.len() - 17;
        assert_eq!(u32::from_le_bytes(out[at..at + 4].try_into().unwrap()), 4);
        assert_eq!(u32::from_le_bytes(out[at + 4..at + 8].try_into().unwrap()), 4);
        let work = u64::from_le_bytes(out[at + 8..at + 16].try_into().unwrap());
        assert_eq!(&out[0..4], &[127, 127, 127, 127]);
        assert_eq!(&out[12..16], &[0, 0, 0, 0]);

        let exact_work = render_request(MODE_PREPARED, [4.0, 4.0], 1.0, work, [0.0; 4], [0.0; 3], &prepared);
        assert_eq!(*monochrome_render_bytes(0, &exact_work).unwrap().last().unwrap(), TAG_OK);
        let under_work = render_request(MODE_PREPARED, [4.0, 4.0], 1.0, work - 1, [0.0; 4], [0.0; 3], &prepared);
        assert_eq!(monochrome_render_bytes(0, &under_work).unwrap(), vec![TAG_REFUSED]);

        let blue = render_request(
            MODE_PREPARED | 8,
            [4.0, 4.0],
            1.0,
            DEFAULT_MOST_WORK as u64,
            [0.0, 0.0, 1.0, 1.0],
            [0.0; 3],
            &prepared,
        );
        let blue_out = monochrome_render_bytes(0, &blue).unwrap();
        assert_eq!(*blue_out.last().unwrap(), TAG_OK);
        assert_eq!(&blue_out[0..4], &[255, 127, 127, 255]);
        assert_eq!(&blue_out[12..16], &[255, 0, 0, 255]);

        let clear = render_request(
            MODE_PREPARED | 8,
            [4.0, 4.0],
            1.0,
            DEFAULT_MOST_WORK as u64,
            [1.0, 0.0, 0.0, 0.0],
            [0.0; 3],
            &prepared,
        );
        let clear_out = monochrome_render_bytes(0, &clear).unwrap();
        assert_eq!(*clear_out.last().unwrap(), TAG_OK);
        assert_eq!(&clear_out[0..4], &[127, 127, 127, 127]);
        assert_eq!(&clear_out[12..16], &[0, 0, 0, 0]);

        let zero_size = render_request(MODE_PREPARED, [0.0, 0.0], 1.0, DEFAULT_MOST_WORK as u64, [0.0; 4], [0.0; 3], &prepared);
        let zero_out = monochrome_render_bytes(0, &zero_size).unwrap();
        assert_eq!(*zero_out.last().unwrap(), TAG_OK);
        let zat = zero_out.len() - 17;
        assert_eq!(u32::from_le_bytes(zero_out[zat..zat + 4].try_into().unwrap()), 100);
        assert_eq!(u32::from_le_bytes(zero_out[zat + 4..zat + 8].try_into().unwrap()), 100);

        for bad_mode in [MODE_PREPARED | 1, MODE_PREPARED | 2, MODE_PREPARED | 4, MODE_PREPARED | 16, MODE_PREPARED | 32, MODE_PREPARED | 128, 128] {
            let req = render_request(bad_mode, [4.0, 4.0], 1.0, DEFAULT_MOST_WORK as u64, [0.0; 4], [0.0; 3], &prepared);
            assert_eq!(monochrome_render_bytes(0, &req).unwrap(), vec![TAG_REFUSED]);
        }

        let mut trailing = plain.clone();
        trailing.push(0);
        assert_eq!(monochrome_render_bytes(0, &trailing).unwrap(), vec![TAG_REFUSED]);

        for bad_size in [[16385.0, 1.0], [1.0, 16385.0], [4096.0, 4097.0], [0.0, 4.0], [-1.0, 4.0], [f64::NAN, 4.0], [f64::INFINITY, 4.0]] {
            let req = render_request(MODE_PREPARED, bad_size, 1.0, DEFAULT_MOST_WORK as u64, [0.0; 4], [0.0; 3], &prepared);
            assert_eq!(monochrome_render_bytes(0, &req).unwrap(), vec![TAG_REFUSED]);
        }

        let edge_wide = render_request(MODE_PREPARED, [16384.0, 1.0], 1.0, DEFAULT_MOST_WORK as u64, [0.0; 4], [0.0; 3], &prepared);
        assert_eq!(*monochrome_render_bytes(0, &edge_wide).unwrap().last().unwrap(), TAG_OK);

        let mut too_long_header = render_request(MODE_PREPARED, [4.0, 4.0], 1.0, DEFAULT_MOST_WORK as u64, [0.0; 4], [0.0; 3], &[]);
        let len_at = too_long_header.len() - 4;
        too_long_header[len_at..].copy_from_slice(&((MOST_INPUT_BYTES + 1) as u32).to_le_bytes());
        assert_eq!(monochrome_render_bytes(0, &too_long_header).unwrap(), vec![TAG_REFUSED]);

        let mut bad_stream = prepared[..8].to_vec();
        bad_stream.push(99);
        let bad_req = render_request(MODE_PREPARED, [4.0, 4.0], 1.0, DEFAULT_MOST_WORK as u64, [0.0; 4], [0.0; 3], &bad_stream);
        assert_eq!(monochrome_render_bytes(0, &bad_req).unwrap(), vec![TAG_REFUSED]);
    }

    #[test]
    fn playback_validate_checks_coordinate_and_size_boundaries() {
        let mut header = Vec::new();
        header.extend_from_slice(&513i32.to_le_bytes());
        header.extend_from_slice(&3i32.to_le_bytes());
        let mut at_limit = header.clone();
        at_limit.push(4);
        put_f32(&mut at_limit, -1_000_000.0);
        put_f32(&mut at_limit, 1_000_000.0);
        let mut out = [0u8; 8];
        assert!(playback_validate(0, &at_limit, &mut out));
        assert_eq!(i32::from_le_bytes(out[0..4].try_into().unwrap()), 513);
        assert_eq!(i32::from_le_bytes(out[4..8].try_into().unwrap()), 3);

        let mut over_limit = header;
        over_limit.push(4);
        put_f32(&mut over_limit, 1_000_000.0f32.next_up());
        put_f32(&mut over_limit, 0.0);
        assert!(!playback_validate(0, &over_limit, &mut out));
    }
}
