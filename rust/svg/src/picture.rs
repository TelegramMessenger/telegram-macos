use crate::document::Document;
use crate::memory::Error;
use crate::number::{larger, smaller};
use crate::playback::{
    BEGIN_PATH, CLOSE, CURVE, EVEN_ODD_FILL, FILL, FILL_STYLE, HEADER, LINE, MOVE, STROKE, STROKE_STYLE,
};
use crate::scan::{find_in_any_case, starts_in_any_case};
use crate::styles::Styles;
use std::borrow::Cow;

pub use crate::document::Shape;
pub use crate::line::Path;
pub use crate::styles::Slot;

const MOST_SIDE: f32 = 2_147_483_648.0;

pub struct Picture {
    pub width: f32,
    pub height: f32,
    pub slots: Vec<Slot>,
    pub shapes: Vec<Shape>,
    pub paths: Vec<Path>,
    pub points: Vec<f32>,
}

impl Picture {
    pub fn read(data: &[u8], limit: Option<usize>) -> Result<Self, Error> {
        Self::open(data, limit, false)
    }

    pub fn read_without_slots(data: &[u8], limit: Option<usize>) -> Result<Self, Error> {
        Self::open(data, limit, true)
    }

    fn open(data: &[u8], limit: Option<usize>, hides_slots: bool) -> Result<Self, Error> {
        let mut styles = Styles::read(data, limit)?;
        check_text(data)?;
        let slots = styles.take_slots();
        let text = if hides_slots { hide_slots(data) } else { Cow::Borrowed(data) };
        let text = styles.applied(&text)?;
        let document = read_document(&text, limit)?;
        Ok(Self {
            width: document.width,
            height: document.height,
            slots,
            shapes: document.shapes,
            paths: document.paths,
            points: document.points,
        })
    }

    fn into_prepared(mut self) -> Vec<u8> {
        let size: usize = self.shapes.iter().map(|shape| self.prepared_size(shape)).sum();
        let mut result = vec![0; HEADER + size];
        let (header, mut free) = result.split_at_mut(HEADER);
        for (place, side) in header.as_chunks_mut::<4>().0.iter_mut().zip([self.width, self.height]) {
            *place = (side as i32).to_le_bytes();
        }
        while let Some(shape) = self.shapes.pop() {
            let place = free.len() - self.prepared_size(&shape);
            self.write(&shape, free.split_off_mut(place..).unwrap_or_default());
            let first = self.paths[shape.paths].iter().map(|path| path.points.start).min().unwrap_or(self.points.len());
            self.points.truncate(first);
            if first < self.points.capacity() / 8 * 7 {
                self.points.shrink_to_fit();
            }
        }
        result
    }

    fn prepared_size(&self, shape: &Shape) -> usize {
        let paths = &self.paths[shape.paths.clone()];
        let closed = paths.iter().filter(|path| path.is_closed).count();
        let size = |path: &Path| 9 + (path.points.len() - 2) / 6 * 25;
        let lines: usize = paths.iter().map(size).sum();
        let fill = if shape.has_fill { 4 + lines + closed.min(1) * 9 } else { 0 };
        let stroke = if shape.has_stroke { 12 + lines + paths.len() * 2 + closed } else { 0 };
        fill + stroke
    }

    fn write(&self, shape: &Shape, mut free: &mut [u8]) {
        let free = &mut free;
        let level = |opacity: f32| larger(0.0, smaller(255.0, f64::from(opacity) * 255.0)) as u8;
        let paths = &self.paths[shape.paths.clone()];
        if shape.has_fill {
            put(&[FILL_STYLE, level(shape.fill_opacity), BEGIN_PATH], free);
            let mut is_open = true;
            for path in paths {
                self.trace(path, free);
                if path.is_closed && is_open {
                    is_open = false;
                    self.start(LINE, &paths[0], free);
                }
            }
            put(&[if shape.is_even_odd { EVEN_ODD_FILL } else { FILL }], free);
        }
        if shape.has_stroke {
            put(&[STROKE_STYLE, level(shape.stroke_opacity)], free);
            put_values(&[shape.miter_limit, shape.stroke_width], free);
            put(&[shape.cap, shape.join], free);
            for path in paths {
                put(&[BEGIN_PATH], free);
                self.trace(path, free);
                put(if path.is_closed { &[CLOSE, STROKE] } else { &[STROKE] }, free);
            }
        }
    }

    fn start(&self, command: u8, path: &Path, free: &mut &mut [u8]) {
        put(&[command], free);
        put_values(&self.points[path.points.start..path.points.start + 2], free);
    }

    fn trace(&self, path: &Path, free: &mut &mut [u8]) {
        self.start(MOVE, path, free);
        for curve in self.points[path.points.start + 2..path.points.end].as_chunks::<6>().0 {
            put(&[CURVE], free);
            put_values(curve, free);
        }
    }
}

fn put(bytes: &[u8], free: &mut &mut [u8]) {
    if let Some(place) = free.split_off_mut(..bytes.len()) {
        place.copy_from_slice(bytes);
    }
}

fn put_values(values: &[f32], free: &mut &mut [u8]) {
    if let Some(place) = free.split_off_mut(..values.len() * 4) {
        for (place, value) in place.as_chunks_mut::<4>().0.iter_mut().zip(values) {
            *place = value.to_le_bytes();
        }
    }
}

fn check_text(data: &[u8]) -> Result<(), Error> {
    str::from_utf8(data).map(drop).map_err(|_| Error::Refused)
}

fn read_document(text: &[u8], limit: Option<usize>) -> Result<Document, Error> {
    let document = Document::read(text, limit)?;
    if document.width >= 1.0 && document.height >= 1.0 { Ok(document) } else { Err(Error::Refused) }
}

fn hide_slots(text: &[u8]) -> Cow<'_, [u8]> {
    const SLOTS: [&[u8]; 2] = [b"fill=\"#ff00ff\"", b"fill=\"#f0f\""];
    let Some(start) = find_in_any_case(text, 0, b"<g id=\"giftpatterns\"") else {
        return Cow::Borrowed(text);
    };
    let Some(end) = find_in_any_case(text, start, b"</g>") else {
        return Cow::Borrowed(text);
    };
    let mut result = Vec::with_capacity(text.len());
    let mut done = 0;
    let mut index = start;
    while let Some(place) = find_in_any_case(&text[..end], index, b"fill=\"#f") {
        index = place + 1;
        if let Some(slot) = SLOTS.iter().find(|slot| starts_in_any_case(text, place, slot)) {
            result.extend_from_slice(&text[done..place]);
            result.extend_from_slice(b"fill=\"none\"");
            index = place + slot.len();
            done = index;
        }
    }
    result.extend_from_slice(&text[done..]);
    Cow::Owned(result)
}

pub fn prepare(data: &[u8], limit: Option<usize>) -> Result<Vec<u8>, Error> {
    let picture = Picture::read(data, limit)?;
    if picture.width < MOST_SIDE && picture.height < MOST_SIDE {
        Ok(picture.into_prepared())
    } else {
        Err(Error::Refused)
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Layout {
    pub scale: f64,
    pub x: f64,
    pub y: f64,
    pub slots: Vec<Slot>,
}

pub fn layout_of_slots(data: &[u8], width: f64, height: f64, limit: Option<usize>) -> Result<Layout, Error> {
    let mut styles = Styles::read(data, limit)?;
    let mut slots = styles.take_slots();
    if slots.is_empty() {
        return Err(Error::Refused);
    }
    check_text(data)?;
    styles.check_size(data.len())?;
    let document = read_document(data, limit)?;
    let (across, down) = (f64::from(document.width), f64::from(document.height));
    let scale = larger(width / larger(1.0, across), height / larger(1.0, down));
    let x = (width - across * scale) * 0.5;
    let y = (height - down * scale) * 0.5;
    for slot in &mut slots {
        let left = slot.x * scale + x;
        let right = (slot.x + slot.width) * scale + x;
        let top = height - (slot.y * scale + y);
        let bottom = height - ((slot.y + slot.height) * scale + y);
        *slot = Slot {
            x: smaller(left, right),
            y: smaller(top, bottom),
            width: (right - left).abs(),
            height: (bottom - top).abs(),
        };
    }
    Ok(Layout { scale, x, y, slots })
}

pub fn neat_slot(count: usize, hash: i64) -> usize {
    let last = i64::try_from(count.saturating_sub(1)).unwrap_or(i64::MAX);
    ((count / 2) as i64).saturating_add(hash % 5 - 2).clamp(0, last) as usize
}
