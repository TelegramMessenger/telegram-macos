use crate::bytes::{Reader, Writer};
use crate::json::{Json, Printer, utf8};
use crate::limits::{INPUT_BYTES, PICTURE_SIDE, REPLY_BYTES, WALLPAPER_BYTES, WALLPAPER_JSON_BYTES, WALLPAPER_SLOTS};
use crate::pictures::Preview;

const INPUT: &[u8; 8] = b"DOCWALI\x02";
const RESULT: &[u8; 8] = b"DOCWALO\x01";
const PREVIEW_BYTES: usize = INPUT_BYTES + 128;
const SIDE: f64 = 4096.0;
const FARTHEST: f64 = 1_000_000.0;
const VERSION: u32 = 1;

fn is_near(value: &f64) -> bool {
    value.abs() <= FARTHEST
}

fn optional<'a, T>(bytes: &'a [u8], read: impl FnOnce(&'a [u8]) -> Option<T>) -> Option<Option<T>> {
    if bytes.is_empty() { Some(None) } else { read(bytes).map(Some) }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Wallpaper<'a> {
    pub data: &'a [u8],
    pub size: [f64; 2],
    pub scale: f64,
    pub pattern: Option<Preview<'a>>,
    pub render: bool,
}

impl<'a> Wallpaper<'a> {
    pub fn is_valid(&self) -> bool {
        (1..=WALLPAPER_BYTES).contains(&self.data.len())
            && (1.0..=3.0).contains(&self.scale)
            && self.size.iter().all(|&side| side >= 1.0 && side * self.scale <= SIDE)
            && self.pattern.is_none_or(|pattern| pattern.is_valid())
    }

    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut reader = Reader::open(bytes, INPUT, INPUT_BYTES)?;
        let (size, scale, render) = (reader.numbers()?, reader.number()?, reader.flag()?);
        let data = reader.content(WALLPAPER_BYTES)?;
        let pattern = optional(reader.content(PREVIEW_BYTES)?, Preview::read)?;
        reader.close(Self { data, size, scale, pattern, render }).filter(Self::is_valid)
    }

    pub fn write(&self) -> Option<Vec<u8>> {
        if !self.is_valid() {
            return None;
        }
        let pixels = self.pattern.map_or(0, |pattern| pattern.pixels.len());
        let mut writer = Writer::new(INPUT, self.data.len() + pixels + 72);
        writer.numbers(&self.size);
        writer.numbers(&[self.scale]);
        writer.flag(self.render);
        writer.content(self.data);
        append(&mut writer, self.pattern);
        Some(writer.bytes)
    }
}

fn append(writer: &mut Writer, preview: Option<Preview>) {
    match preview {
        Some(preview) => preview.append_whole(writer),
        None => writer.content(&[]),
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Metadata {
    pub image_size: [f64; 2],
    pub scale: f64,
    pub offset: [f64; 2],
    pub slots: Vec<[f64; 4]>,
    pub neat_spot: u32,
}

fn fields<const COUNT: usize>(json: &mut Json, names: [&str; COUNT]) -> Option<[f64; COUNT]> {
    let mut values = [None; COUNT];
    json.object(|json, key| match names.iter().position(|&name| name == key) {
        Some(index) => json.field(&mut values[index], Json::number),
        None => json.skip(),
    })?;
    values.iter().all(Option::is_some).then(|| values.map(Option::unwrap_or_default))
}

fn slot(json: &mut Json, expected: u32) -> Option<[f64; 4]> {
    let (mut index, mut pixel) = (None, None);
    json.object(|json, key| match key {
        "i" => json.field(&mut index, Json::integer),
        "pixel" => json.field(&mut pixel, |json| fields(json, ["x", "y", "w", "h"])),
        _ => json.skip(),
    })?;
    pixel.filter(|_| index == Some(expected))
}

impl Metadata {
    pub fn is_valid(&self) -> bool {
        let is_a_slot = |slot: &[f64; 4]| slot.iter().all(is_near) && slot[2] >= 0.0 && slot[3] >= 0.0;
        self.image_size.iter().all(|side| (1.0..=f64::from(PICTURE_SIDE)).contains(side))
            && self.scale > 0.0
            && self.scale <= f64::from(PICTURE_SIDE)
            && self.offset.iter().all(is_near)
            && self.slots.len() <= WALLPAPER_SLOTS
            && (self.neat_spot as usize) < self.slots.len()
            && self.slots.iter().all(is_a_slot)
    }

    pub fn read(bytes: &[u8]) -> Option<Self> {
        let bytes = utf8(bytes).filter(|_| bytes.len() <= WALLPAPER_JSON_BYTES)?;
        let (mut version, mut image_size, mut scale) = (None, None, None);
        let (mut offset, mut slots, mut neat_spot) = (None, None, None);
        Json::read(&bytes, |json| {
            json.object(|json, key| match key {
                "version" => json.field(&mut version, Json::integer),
                "imageSize" => json.field(&mut image_size, |json| fields(json, ["w", "h"])),
                "scale" => json.field(&mut scale, Json::number),
                "offset" => json.field(&mut offset, |json| fields(json, ["x", "y"])),
                "slots" => json.field(&mut slots, |json| {
                    let mut slots = Vec::new();
                    json.array(|json| {
                        let slot = slot(json, slots.len() as u32)?;
                        (slots.len() < WALLPAPER_SLOTS).then(|| slots.push(slot))
                    })?;
                    Some(slots)
                }),
                "neatSpot" => json.field(&mut neat_spot, Json::integer),
                _ => json.skip(),
            })
        })?;
        let (image_size, scale, offset) = (image_size?, scale?, offset?);
        let metadata = Self { image_size, scale, offset, slots: slots?, neat_spot: neat_spot? };
        (version == Some(VERSION) && metadata.is_valid()).then_some(metadata)
    }

    pub fn write(&self) -> Option<Vec<u8>> {
        if !self.is_valid() {
            return None;
        }
        let mut printer = Printer::default();
        let mut number = |name: &str, value: f64| {
            printer.raw(name);
            printer.number(value);
        };
        number("{\"imageSize\":{\"h\":", self.image_size[1]);
        number(",\"w\":", self.image_size[0]);
        number("},\"neatSpot\":", self.neat_spot.into());
        number(",\"offset\":{\"x\":", self.offset[0]);
        number(",\"y\":", self.offset[1]);
        number("},\"scale\":", self.scale);
        printer.raw(",\"slots\":");
        printer.list(self.slots.iter().enumerate(), |printer, (index, &[x, y, width, height])| {
            let names = ["{\"i\":", ",\"pixel\":{\"h\":", ",\"w\":", ",\"x\":", ",\"y\":"];
            for (name, value) in names.into_iter().zip([index as f64, height, width, x, y]) {
                printer.raw(name);
                printer.number(value);
            }
            printer.raw("}}");
        });
        printer.raw(",\"version\":1}");
        printer.finish(WALLPAPER_JSON_BYTES)
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct WallpaperResult<'a> {
    pub image: Option<Preview<'a>>,
    pub metadata: Option<Metadata>,
}

impl<'a> WallpaperResult<'a> {
    pub fn read(bytes: &'a [u8]) -> Option<Self> {
        let mut reader = Reader::open(bytes, RESULT, REPLY_BYTES)?;
        let image = optional(reader.content(PREVIEW_BYTES)?, Preview::read)?;
        let metadata = optional(reader.content(WALLPAPER_JSON_BYTES)?, Metadata::read)?;
        reader.close(Self { image, metadata })
    }

    pub fn write(&self) -> Option<Vec<u8>> {
        if !self.image.is_none_or(|image| image.is_valid()) {
            return None;
        }
        let metadata = match &self.metadata {
            Some(metadata) => metadata.write()?,
            None => Vec::new(),
        };
        let pixels = self.image.map_or(0, |image| image.pixels.len());
        let mut writer = Writer::new(RESULT, metadata.len() + pixels + 64);
        append(&mut writer, self.image);
        writer.content(&metadata);
        Some(writer.bytes)
    }
}
