#![forbid(unsafe_code)]

mod clock;
mod day;
mod relative;

pub use clock::{Clock, Period};
pub use day::{Calendar, Day, Order, Reference};
pub use relative::{Amount, Relative, Unit};

use std::collections::BTreeMap;
use std::ops::Range;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    InvalidRange,
    InvalidReference,
    InvalidCalendar,
    InvalidAmount,
    InvalidPeriod,
    InvalidWeekday,
}

#[derive(Clone, Debug)]
pub struct Timed {
    pub range: Range<usize>,
    pub day: Option<Day>,
    pub clock: Option<Clock>,
    pub unclear: [Option<Range<usize>>; 3],
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    Relative,
    Full,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Extracted {
    pub range: Range<usize>,
    pub seconds_since_2001: f64,
    pub format: Format,
}

type Dates = BTreeMap<usize, Extracted>;

fn overlaps(dates: &Dates, range: &Range<usize>) -> bool {
    dates.range(..range.end).next_back().is_some_and(|(_, item)| item.range.end > range.start)
}

fn check(range: &Range<usize>, length: usize) -> Result<(), Refusal> {
    if range.start >= range.end || range.end > length {
        return Err(Refusal::InvalidRange);
    }
    Ok(())
}

pub fn extract(
    utf16_length: usize,
    reference: Reference,
    calendar: &impl Calendar,
    day_first: &[Timed],
    time_first: &[Timed],
    relative: &[Relative<'_>],
) -> Result<Vec<Extracted>, Refusal> {
    if !reference.seconds_since_2001.is_finite() || !(1..i32::MAX).contains(&reference.year) || reference.weekday > 6 {
        return Err(Refusal::InvalidReference);
    }
    let mut dates = Dates::new();
    let mut unclear = Vec::new();
    for item in day_first.iter().chain(time_first) {
        check(&item.range, utf16_length)?;
        for range in item.unclear.iter().flatten() {
            check(range, utf16_length)?;
        }
        if overlaps(&dates, &item.range) {
            continue;
        }
        if let (Some(day), Some(clock)) = (item.day, item.clock)
            && let Some(hour) = clock.resolve()?
            && let Some(seconds) = day.resolve(reference, calendar, hour, clock.minute)?
        {
            dates.insert(
                item.range.start,
                Extracted { range: item.range.clone(), seconds_since_2001: seconds, format: Format::Full },
            );
        } else {
            unclear.extend(item.unclear.iter().flatten().cloned());
        }
    }
    let mut durations = Dates::new();
    for item in relative {
        check(&item.range, utf16_length)?;
        if !overlaps(&durations, &item.range)
            && let Some(date) = item.resolve(reference, calendar)?
        {
            durations.insert(item.range.start, date);
        }
    }
    unclear.sort_unstable_by_key(|r| r.start);
    let mut blocked_until = 0;
    let mut blocks = unclear.into_iter().peekable();
    for (start, item) in durations {
        while let Some(range) = blocks.next_if(|r| r.start <= start) {
            blocked_until = blocked_until.max(range.end);
        }
        if start >= blocked_until && !overlaps(&dates, &item.range) {
            dates.insert(start, item);
        }
    }
    Ok(dates.into_values().collect())
}
