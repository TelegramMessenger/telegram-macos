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

impl Timed {
    fn check(&self, length: usize) -> Result<(), Refusal> {
        check(&self.range, length)?;
        for range in self.unclear.iter().flatten() {
            check(range, length)?;
        }
        Ok(())
    }

    fn resolve(&self, reference: Reference, calendar: &impl Calendar) -> Result<Option<Extracted>, Refusal> {
        if let (Some(day), Some(clock)) = (self.day, self.clock)
            && let Some(hour) = clock.resolve()?
            && let Some(seconds) = day.resolve(reference, calendar, hour, clock.minute)?
        {
            return Ok(Some(Extracted {
                range: self.range.clone(),
                seconds_since_2001: seconds,
                format: Format::Full,
            }));
        }
        Ok(None)
    }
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
    if day_first.is_empty() && time_first.is_empty() && relative.is_sorted_by_key(|item| item.range.start) {
        let mut dates = Vec::new();
        let mut end = 0;
        for item in relative {
            check(&item.range, utf16_length)?;
            if item.range.start >= end
                && let Some(date) = item.resolve(reference, calendar)?
            {
                end = item.range.end;
                dates.push(date);
            }
        }
        return Ok(dates);
    }
    let timed = day_first.iter().chain(time_first);
    if relative.is_empty() && timed.clone().map(|item| item.range.start).is_sorted() {
        let mut dates = Vec::new();
        let mut end = 0;
        for item in timed {
            item.check(utf16_length)?;
            if item.range.start >= end
                && let Some(date) = item.resolve(reference, calendar)?
            {
                end = item.range.end;
                dates.push(date);
            }
        }
        return Ok(dates);
    }
    let mut dates = Dates::new();
    let mut unclear = Vec::new();
    let mut first_start = usize::MAX;
    let mut last_end = 0;
    for item in timed {
        item.check(utf16_length)?;
        if item.range.end > first_start && item.range.start < last_end && overlaps(&dates, &item.range) {
            continue;
        }
        if let Some(date) = item.resolve(reference, calendar)? {
            first_start = first_start.min(item.range.start);
            last_end = last_end.max(item.range.end);
            dates.insert(item.range.start, date);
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
    if dates.is_empty() && unclear.is_empty() {
        return Ok(durations.into_values().collect());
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
