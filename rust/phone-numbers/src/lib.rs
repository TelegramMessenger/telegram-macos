#![forbid(unsafe_code)]

mod pattern;
mod row;
mod table;
mod typed;

use row::Row;
use typed::Typed;

#[derive(Clone, Debug)]
pub struct PhoneNumber {
    calling_code: u16,
    row: &'static Row,
    national: String,
    extension: Option<String>,
}

impl PhoneNumber {
    pub fn new(text: &str) -> Option<Self> {
        let Typed { digits, extension } = Typed::new(text)?;
        if digits.len() < 3 || digits.starts_with('0') {
            return None;
        }
        let (code, row) =
            (1..=3).find_map(|length| Some((&digits[..length], Row::of(digits[..length].parse().ok()?)?)))?;
        let rest = &digits[code.len()..];
        if rest.len() < 2 {
            return None;
        }
        let national = row.without_national_prefix(rest);
        if !(2..=16).contains(&national.len()) {
            return None;
        }
        Some(Self { calling_code: code.parse().ok()?, row, national: with_single_leading_zero(national), extension })
    }

    pub fn calling_code(&self) -> u16 {
        self.calling_code
    }

    pub fn international(&self) -> String {
        let mut text = format!("+{} ", self.calling_code);
        self.row.format(&self.national, &mut text);
        if let Some(extension) = &self.extension {
            text.push_str(self.row.extension_label());
            text.push_str(extension);
        }
        text
    }

    pub fn region_code(&self) -> Option<&'static str> {
        self.row.region(&self.national)
    }
}

fn with_single_leading_zero(mut national: String) -> String {
    let last = national.len() - 1;
    let zeros = national.bytes().take(last).take_while(|&digit| digit == b'0').count();
    if zeros > 1 {
        national.drain(1..zeros);
    }
    national
}
