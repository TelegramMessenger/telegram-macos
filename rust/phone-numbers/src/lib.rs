#![forbid(unsafe_code)]

mod pattern;
mod shown;
mod table;
mod typed;

pub use shown::shown;

use pattern::{at_start, whole};
use table::ROWS;
use typed::Typed;

#[derive(Clone, Debug)]
pub struct PhoneNumber {
    calling_code: u16,
    row: Vec<&'static str>,
    national: String,
    extension: Option<String>,
}

impl PhoneNumber {
    pub fn new(text: &str) -> Option<Self> {
        let Typed { digits, extension } = Typed::new(text)?;
        if digits.len() < 3 || digits.starts_with('0') {
            return None;
        }
        let (length, calling_code, row) = (1..=3).find_map(|length| {
            let code = digits[..length].parse().ok()?;
            let index = ROWS.binary_search_by_key(&code, |row| row.0).ok()?;
            Some((length, code, ROWS[index].1.split(';').collect::<Vec<_>>()))
        })?;
        let rest = &digits[length..];
        if rest.len() < 2 {
            return None;
        }
        let national = without_national_prefix(&row, rest);
        if !(2..=16).contains(&national.len()) {
            return None;
        }
        Some(Self { calling_code, row, national: with_single_leading_zero(national), extension })
    }

    pub fn calling_code(&self) -> u16 {
        self.calling_code
    }

    pub fn international(&self) -> String {
        let mut text = format!("+{} {}", self.calling_code, self.formatted());
        if let Some(extension) = &self.extension {
            text.push_str(if self.row[4].is_empty() { " ext. " } else { self.row[4] });
            text.push_str(extension);
        }
        text
    }

    pub fn region_code(&self) -> Option<&'static str> {
        let mut fields = self.row[0].split('/');
        if !self.row[0].contains('/') {
            return fields.next();
        }
        let mut regions = std::iter::from_fn(|| Some((fields.next()?, fields.next()?)));
        regions.find(|region| whole(region.1, &self.national).is_some()).map(|region| region.0)
    }

    fn formatted(&self) -> String {
        let number = &self.national;
        let mut formats = self.row[5..].chunks_exact(3).filter(|format| at_start(format[0], number).is_some());
        let Some((format, groups)) = formats.find_map(|format| Some((format[2], whole(format[1], number)?.groups)))
        else {
            return number.clone();
        };
        let mut parts = format.split('$');
        let mut text = parts.next().unwrap_or_default().to_owned();
        for part in parts {
            let (group, rest) = part.split_at(1);
            let group = group.parse().ok().and_then(|group: usize| groups.get(group - 1));
            text.push_str(group.map_or("", |group| &number[group.clone()]));
            text.push_str(rest);
        }
        text
    }
}

fn without_national_prefix(row: &[&str], number: &str) -> String {
    let Some(found) = at_start(row[1], number) else { return number.to_owned() };
    let rest = &number[found.end..];
    let result = match found.groups.first() {
        Some(group) if !group.is_empty() => [row[2], &number[group.clone()], rest].concat(),
        _ => rest.to_owned(),
    };
    let is_valid = |number| !row[3].is_empty() && whole(row[3], number).is_some();
    if is_valid(number) && !is_valid(&result) { number.to_owned() } else { result }
}

fn with_single_leading_zero(mut national: String) -> String {
    let zeros = national[..national.len() - 1].bytes().take_while(|&digit| digit == b'0').count();
    if zeros > 1 {
        national.drain(1..zeros);
    }
    national
}
