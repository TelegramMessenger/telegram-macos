use crate::wire::{Reader, Writer};
use crate::{MAXIMUM_COLOR_SPACE_BYTES, MAXIMUM_SIDE, valid_output};

const MAXIMUM_FRAMES: i64 = 4096;
const MAXIMUM_ENDED_SESSIONS: usize = 16;
const MAXIMUM_SLOTS: usize = 16;
const MAXIMUM_SLOT_BYTES: usize = 4 * 1024 * 1024;
const MAXIMUM_PLUGIN_IMAGE_SIDE: i64 = 1024;

pub fn valid_frame(index: i64, count: i64) -> bool {
    (1..=MAXIMUM_FRAMES).contains(&count) && (0..count).contains(&index)
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Format {
    Automatic,
    WebP,
    Svg,
    SvgNano,
    SvgPrepared,
    SvgSlots,
    PluginPng,
    PluginJpeg,
    StickerThumbnail,
}

impl Format {
    pub fn from_raw(raw: u8) -> Option<Self> {
        use Format::*;
        [Automatic, WebP, Svg, SvgNano, SvgPrepared, SvgSlots, PluginPng, PluginJpeg, StickerThumbnail]
            .get(usize::from(raw))
            .copied()
    }

    fn is_plugin_image(self) -> bool {
        matches!(self, Self::PluginPng | Self::PluginJpeg)
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct SvgSlot<'a> {
    pub pixels: &'a [u8],
    pub width: i64,
    pub height: i64,
    pub pattern: bool,
}

impl<'a> SvgSlot<'a> {
    pub fn new(pixels: &'a [u8], width: i64, height: i64, pattern: bool) -> Option<Self> {
        let fits = valid_output(width, height, 4)
            && pixels.len() as i64 == width * height * 4
            && pixels.len() <= MAXIMUM_SLOT_BYTES;
        fits.then_some(Self { pixels, width, height, pattern })
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Request<'a> {
    pub max_pixel_size: i64,
    pub frame_index: i64,
    pub format: Format,
    pub thumbnail: bool,
    pub transform: bool,
    pub incremental: bool,
    pub probe_only: bool,
    pub opaque: bool,
    pub gif_session: bool,
    pub web_p_session: bool,
    pub preserve_source_color_space: bool,
    pub preserve_source_bit_depth: bool,
    pub restricts_formats: bool,
    pub size: Option<[f64; 2]>,
    pub sticker_side: Option<f64>,
    pub scale: f64,
    pub background: Option<Vec<f64>>,
    pub foreground: Option<Vec<f64>>,
    pub profile: Option<&'a [u8]>,
    pub session: u64,
    pub ended_sessions: Vec<u64>,
    pub svg_slots: Vec<SvgSlot<'a>>,
}

impl<'a> Request<'a> {
    pub fn decode(head: &'a [u8]) -> Option<Self> {
        let mut reader = Reader(head);
        let request = Self::read(&mut reader)?;
        reader.0.is_empty().then_some(request)
    }

    fn read(reader: &mut Reader<'a>) -> Option<Self> {
        let max_pixel_size = reader.long().filter(|size| (1..=MAXIMUM_SIDE).contains(size))?;
        let frame_index = reader.long().filter(|index| valid_frame(*index, MAXIMUM_FRAMES))?;
        let format = Format::from_raw(reader.byte()?)?;
        let thumbnail = reader.bool()?;
        let transform = reader.bool()?;
        let incremental = reader.bool()?;
        let probe_only = reader.bool()?;
        let opaque = reader.bool()?;
        let gif_session = reader.bool()?;
        let web_p_session = reader.bool()?;
        let preserve_source_color_space = reader.bool()?;
        let preserve_source_bit_depth = reader.bool()?;
        let restricts_formats = reader.bool()?;
        let size = reader.optional(|r| Some([r.double()?, r.double()?]))?;
        let sticker_side = reader.optional(Reader::double)?;
        let scale = reader.double()?;
        let background = reader.optional(|r| r.array(4, Reader::double))?;
        let foreground = reader.optional(|r| r.array(4, Reader::double))?;
        let profile = reader.optional(|r| r.bytes(MAXIMUM_COLOR_SPACE_BYTES))?;
        let session = reader.word64()?;
        let ended_sessions = reader.array(MAXIMUM_ENDED_SESSIONS, Reader::word64)?;
        let svg_slots = reader.array(MAXIMUM_SLOTS, |r| {
            let (width, height, pattern) = (r.word32()?, r.word32()?, r.bool()?);
            let pixels = r.bytes(MAXIMUM_SLOT_BYTES)?;
            SvgSlot::new(pixels, width.into(), height.into(), pattern)
        })?;
        Some(Self {
            max_pixel_size,
            frame_index,
            format,
            thumbnail,
            transform,
            incremental,
            probe_only,
            opaque,
            gif_session,
            web_p_session,
            preserve_source_color_space,
            preserve_source_bit_depth,
            restricts_formats,
            size,
            sticker_side,
            scale,
            background,
            foreground,
            profile,
            session,
            ended_sessions,
            svg_slots,
        })
    }

    pub fn encode(&self) -> Vec<u8> {
        let slots: usize = self.svg_slots.iter().map(|slot| slot.pixels.len() + 13).sum();
        let profile = self.profile.map_or(0, <[u8]>::len);
        let mut writer = Writer(Vec::with_capacity(160 + slots + profile));
        writer.long(self.max_pixel_size);
        writer.long(self.frame_index);
        writer.byte(self.format as u8);
        for flag in [
            self.thumbnail,
            self.transform,
            self.incremental,
            self.probe_only,
            self.opaque,
            self.gif_session,
            self.web_p_session,
            self.preserve_source_color_space,
            self.preserve_source_bit_depth,
            self.restricts_formats,
        ] {
            writer.byte(u8::from(flag));
        }
        writer.optional(self.size, |w, [width, height]| {
            w.double(width);
            w.double(height);
        });
        writer.optional(self.sticker_side, Writer::double);
        writer.double(self.scale);
        for color in [&self.background, &self.foreground] {
            writer.optional(color.as_ref(), |w, values| {
                w.word32(values.len() as u32);
                for &value in values {
                    w.double(value);
                }
            });
        }
        writer.optional(self.profile, Writer::bytes);
        writer.word64(self.session);
        writer.word32(self.ended_sessions.len() as u32);
        for &session in &self.ended_sessions {
            writer.word64(session);
        }
        writer.word32(self.svg_slots.len() as u32);
        for slot in &self.svg_slots {
            writer.word32(slot.width.clamp(0, u32::MAX.into()) as u32);
            writer.word32(slot.height.clamp(0, u32::MAX.into()) as u32);
            writer.byte(u8::from(slot.pattern));
            writer.bytes(slot.pixels);
        }
        writer.0
    }

    pub fn has_valid_options(&self) -> bool {
        Options {
            max_pixel_size: self.max_pixel_size,
            frame_index: self.frame_index,
            format: self.format,
            slot_count: self.svg_slots.len(),
            slot_bytes: self.svg_slots.iter().map(|slot| slot.pixels.len()).sum(),
            incremental: self.incremental,
            gif_session: self.gif_session,
            web_p_session: self.web_p_session,
            preserve_source_color_space: self.preserve_source_color_space,
            preserve_source_bit_depth: self.preserve_source_bit_depth,
            has_profile: self.profile.is_some(),
            size: self.size.unwrap_or([self.max_pixel_size as f64; 2]),
            scale: self.scale,
            sticker_side: self.sticker_side.unwrap_or(512.0),
        }
        .valid()
    }
}

pub struct Options {
    pub max_pixel_size: i64,
    pub frame_index: i64,
    pub format: Format,
    pub slot_count: usize,
    pub slot_bytes: usize,
    pub incremental: bool,
    pub gif_session: bool,
    pub web_p_session: bool,
    pub preserve_source_color_space: bool,
    pub preserve_source_bit_depth: bool,
    pub has_profile: bool,
    pub size: [f64; 2],
    pub scale: f64,
    pub sticker_side: f64,
}

impl Options {
    pub fn valid(&self) -> bool {
        let (maximum, format, scale) = (self.max_pixel_size, self.format, self.scale);
        if !(1..=MAXIMUM_SIDE).contains(&maximum) || !valid_frame(self.frame_index, MAXIMUM_FRAMES) {
            return false;
        }
        let [width, height] = self.size;
        let side = MAXIMUM_SIDE as f64;
        let fits = width.is_finite()
            && height.is_finite()
            && scale.is_finite()
            && width > 0.0
            && height > 0.0
            && scale > 0.0
            && scale <= 4.0
            && width * scale <= side
            && height * scale <= side;
        if !fits {
            return false;
        }
        let is_free = matches!(format, Format::Automatic | Format::WebP) || format.is_plugin_image();
        if !is_free && !valid_output((width * scale).ceil() as i64, (height * scale).ceil() as i64, 4) {
            return false;
        }
        if self.slot_count > MAXIMUM_SLOTS
            || self.slot_bytes > 16 * 1024 * 1024
            || !(1.0..=65536.0).contains(&self.sticker_side)
            || (self.preserve_source_color_space && self.has_profile)
        {
            return false;
        }
        if format.is_plugin_image() && !self.is_valid_plugin_image() {
            return false;
        }
        if self.gif_session && (format != Format::Automatic || self.incremental) {
            return false;
        }
        !self.web_p_session
            || (matches!(format, Format::Automatic | Format::WebP) && !self.incremental && !self.gif_session)
    }

    pub fn is_valid_plugin_image(&self) -> bool {
        self.max_pixel_size <= MAXIMUM_PLUGIN_IMAGE_SIDE
            && self.frame_index == 0
            && !self.incremental
            && !self.gif_session
            && !self.web_p_session
            && !self.preserve_source_color_space
            && !self.preserve_source_bit_depth
            && !self.has_profile
            && self.slot_count == 0
    }
}
