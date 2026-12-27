use crate::json::{Json, Printer, utf8};
use crate::limits::{MARKS, REPLY_BYTES, TEXT_UNITS};
use crate::units::units;
use std::borrow::Cow;

const MARGIN: f64 = 0.01;
const LEAST_MARK: usize = 160;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MarkKind {
    Text,
    Code,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Mark<'a> {
    pub kind: MarkKind,
    pub text: Cow<'a, str>,
    pub top_left: [f64; 2],
    pub top_right: [f64; 2],
    pub bottom_left: [f64; 2],
    pub bottom_right: [f64; 2],
    pub bounds: [f64; 4],
}

pub(crate) fn is_in_the_picture(&[x, y, width, height]: &[f64; 4]) -> bool {
    [x, y, x + width, y + height].iter().all(is_a_share)
}

fn is_a_share(value: &f64) -> bool {
    (-MARGIN..=1.0 + MARGIN).contains(value)
}

impl<'a> Mark<'a> {
    fn is_valid(&self) -> bool {
        let corners = [self.top_left, self.top_right, self.bottom_left, self.bottom_right];
        corners.as_flattened().iter().all(is_a_share) && is_in_the_picture(&self.bounds)
    }

    fn read(json: &mut Json<'a>) -> Option<Self> {
        let (mut kind, mut text, mut bounds) = (None, None, None);
        let (mut top_left, mut top_right, mut bottom_left, mut bottom_right) = (None, None, None, None);
        json.object(|json, key| match key {
            "kind" => json.field(&mut kind, |json| match &*json.string()? {
                "text" => Some(MarkKind::Text),
                "qr" => Some(MarkKind::Code),
                _ => None,
            }),
            "text" => json.field(&mut text, Json::string),
            "topLeft" => json.field(&mut top_left, Json::pair),
            "topRight" => json.field(&mut top_right, Json::pair),
            "bottomLeft" => json.field(&mut bottom_left, Json::pair),
            "bottomRight" => json.field(&mut bottom_right, Json::pair),
            "boundingBox" => json.field(&mut bounds, Json::rect),
            _ => json.skip(),
        })?;
        Some(Self {
            kind: kind?,
            text: text?,
            top_left: top_left?,
            top_right: top_right?,
            bottom_left: bottom_left?,
            bottom_right: bottom_right?,
            bounds: bounds?,
        })
    }

    fn write(&self, printer: &mut Printer) {
        printer.raw("{\"bottomLeft\":");
        printer.pair(self.bottom_left);
        printer.raw(",\"bottomRight\":");
        printer.pair(self.bottom_right);
        printer.raw(",\"boundingBox\":");
        printer.rect(self.bounds);
        printer.raw(match self.kind {
            MarkKind::Text => ",\"kind\":\"text\",\"text\":",
            MarkKind::Code => ",\"kind\":\"qr\",\"text\":",
        });
        printer.string(&self.text);
        printer.raw(",\"topLeft\":");
        printer.pair(self.top_left);
        printer.raw(",\"topRight\":");
        printer.pair(self.top_right);
        printer.raw("}");
    }

    fn into_owned(self) -> Mark<'static> {
        Mark { text: Cow::Owned(self.text.into_owned()), ..self }
    }
}

fn are_valid(marks: &[Mark]) -> bool {
    marks.len() <= MARKS
        && marks.iter().all(Mark::is_valid)
        && marks.iter().map(|mark| units(&mark.text)).sum::<usize>() <= TEXT_UNITS
}

fn read(bytes: &[u8]) -> Option<Vec<Mark<'_>>> {
    let mut marks = Vec::new();
    Json::read(bytes, |json| {
        json.array(|json| {
            let mark = Mark::read(json)?;
            (marks.len() < MARKS).then(|| marks.push(mark))
        })
    })?;
    are_valid(&marks).then_some(marks)
}

pub fn read_marks(bytes: &[u8]) -> Option<Vec<Mark<'_>>> {
    match utf8(bytes).filter(|_| bytes.len() <= REPLY_BYTES)? {
        Cow::Borrowed(bytes) => read(bytes),
        Cow::Owned(bytes) => Some(read(&bytes)?.into_iter().map(Mark::into_owned).collect()),
    }
}

pub fn write_marks(marks: &[Mark]) -> Option<Vec<u8>> {
    if !are_valid(marks) {
        return None;
    }
    let mut printer = Printer::default();
    printer.reserve(marks.iter().map(|mark| LEAST_MARK + mark.text.len()).sum());
    printer.list(marks, |printer, mark| mark.write(printer));
    printer.finish(REPLY_BYTES)
}
