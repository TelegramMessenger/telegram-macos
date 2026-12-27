use crate::json::{Json, Printer, utf8};
use crate::limits::{PICTURE_SIDE, PIXEL_BYTES, REPLY_BYTES, SUBJECT_SIDE};
use crate::marks::is_in_the_picture;

const LEAST_ALPHA: u8 = 8;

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

fn has_seen(row: &[u8]) -> bool {
    row.chunks(256).any(|part| part.as_chunks::<4>().0.iter().fold(0, |most, pixel| most.max(pixel[3])) > LEAST_ALPHA)
}

pub fn crop(bgra: &[u8], width: u32, height: u32, bytes_per_row: usize) -> Option<Crop> {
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
        if has_seen(&row[..left * 4]) {
            left = row.as_chunks().0.iter().position(is_seen)?;
        }
        if has_seen(&row[right * 4..]) {
            right = row.as_chunks().0.iter().rposition(is_seen)? + 1;
        }
    }
    let (crop_width, crop_height) = (right - left, bottom - top);
    let share = |part: usize, whole: u32| part as f64 / f64::from(whole);
    let rect = [share(left, width), 1.0 - share(bottom, height), share(crop_width, width), share(crop_height, height)];
    let subject = Subject { width: crop_width as u32, height: crop_height as u32, rect };
    if !subject.is_valid() {
        return None;
    }
    let mut rgba = vec![0; crop_width * crop_height * 4];
    for (index, target) in rgba.chunks_exact_mut(crop_width * 4).enumerate() {
        let source = &row(top + index)[left * 4..right * 4];
        for (target, &[blue, green, red, alpha]) in
            target.as_chunks_mut::<4>().0.iter_mut().zip(source.as_chunks::<4>().0)
        {
            *target = [red, green, blue, alpha];
        }
    }
    Some(Crop { subject, rgba })
}
