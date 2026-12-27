use crate::{Calendar, Extracted, Format, Reference, Refusal, day::checked};
use std::ops::Range;

#[derive(Clone, Copy, Debug)]
pub enum Unit {
    Seconds,
    Minutes,
    Hours,
    Days,
    Weeks,
    Months,
}

#[derive(Clone, Copy, Debug)]
pub enum Amount<'a> {
    Digits(&'a str),
    Spelled(f64),
    One,
    NextMonth(Option<u8>),
}

#[derive(Clone, Debug)]
pub struct Relative<'a> {
    pub range: Range<usize>,
    pub amount: Amount<'a>,
    pub unit: Unit,
    pub dimension_label: bool,
}

impl Relative<'_> {
    pub(crate) fn resolve(&self, reference: Reference, calendar: &impl Calendar) -> Result<Option<Extracted>, Refusal> {
        let value = match self.amount {
            Amount::NextMonth(day) => {
                let length = calendar.next_month_length().unwrap_or(31);
                if length == 0 {
                    return Err(Refusal::InvalidCalendar);
                }
                let day = day.unwrap_or(1).clamp(1, 31).min(length);
                return Ok(checked(calendar.next_month_noon(day))?.map(|seconds| Extracted {
                    range: self.range.clone(),
                    seconds_since_2001: seconds,
                    format: Format::Full,
                }));
            }
            Amount::One => 1.0,
            Amount::Spelled(value) if !value.is_finite() || value < 0.0 => return Err(Refusal::InvalidAmount),
            Amount::Spelled(value) => value,
            Amount::Digits(text) => {
                if !text.is_ascii() {
                    return Ok(None);
                }
                let mut fields = text.splitn(2, ['.', ',']);
                if !fields.all(|s| !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit())) {
                    return Err(Refusal::InvalidAmount);
                }
                let number = if text.contains(',') { text.replace(',', ".").parse() } else { text.parse() };
                number.map_err(|_| Refusal::InvalidAmount)?
            }
        };
        let now = reference.seconds_since_2001;
        let seconds = match self.unit {
            Unit::Seconds => now + value,
            Unit::Minutes => now + value * 60.0,
            Unit::Hours => now + value * 3600.0,
            Unit::Days if self.dimension_label => return Ok(None),
            Unit::Days => now + value * 86400.0,
            Unit::Weeks => now + value * 604800.0,
            Unit::Months => checked(calendar.after_months(value.round().min(1_000_000.0) as u32))?.unwrap_or(now),
        };
        Ok(Some(Extracted { range: self.range.clone(), seconds_since_2001: seconds, format: Format::Relative }))
    }
}
