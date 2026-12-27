use super::boxes::{Fields, code};
use std::ops::Range;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Color {
    pub primaries: Option<u64>,
    pub matrix: Option<u64>,
    pub is_full_range: Option<bool>,
    pub profile: Option<Range<usize>>,
}

impl Color {
    pub fn read(&mut self, bytes: &[u8], properties: impl Iterator<Item = (u32, Range<usize>)>) {
        for (kind, body) in properties {
            if kind != code(b"colr") {
                continue;
            }
            let mut fields = Fields::new(bytes, body);
            match fields.code() {
                Some(tag) if tag == code(b"nclx") => {
                    if self.primaries.is_some() {
                        continue;
                    }
                    let (Some(first), Some(_), Some(third), Some(range)) =
                        (fields.number(2), fields.number(2), fields.number(2), fields.number(1))
                    else {
                        continue;
                    };
                    (self.primaries, self.matrix, self.is_full_range) =
                        (Some(first), Some(third), Some(range & 0x80 != 0));
                }
                Some(tag) if tag == code(b"prof") || tag == code(b"rICC") => {
                    self.profile.get_or_insert_with(|| fields.rest());
                }
                _ => {}
            }
        }
    }
}
