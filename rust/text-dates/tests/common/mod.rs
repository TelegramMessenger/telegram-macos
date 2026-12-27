use std::ops::Range;
use std::str::SplitWhitespace;
use telegram_text_dates::*;

pub const NOW: Reference = Reference { seconds_since_2001: 819720000.0, year: 2026, weekday: 3 };

pub struct Utc;

fn instant(y: i32, m: u8, d: u8, h: u8, min: u8) -> Option<(f64, u8)> {
    let leap = u8::from(y % 4 == 0 && (y % 100 != 0 || y % 400 == 0));
    let lengths = [31, 28 + leap, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
    let month = usize::from(m.checked_sub(1)?);
    if d == 0 || d > *lengths.get(month)? {
        return None;
    }
    let prev = i64::from(y) - 1;
    let days = (prev - 2000) * 365 + prev / 4 - prev / 100 + prev / 400 - 485
        + lengths[..month].iter().copied().map(i64::from).sum::<i64>()
        + i64::from(d)
        - 1;
    Some(((days * 86400 + i64::from(h) * 3600 + i64::from(min) * 60) as f64, (days + 1).rem_euclid(7) as u8))
}

impl Calendar for Utc {
    fn moment(&self, y: i32, m: u8, d: u8, h: u8, min: u8) -> Option<(f64, u8)> {
        instant(y, m, d, h, min)
    }
    fn after_days(&self, days: i32, h: u8, min: u8) -> Option<f64> {
        Some(
            NOW.seconds_since_2001 + f64::from(days) * 86400.0 + (f64::from(h) - 12.0) * 3600.0 + f64::from(min) * 60.0,
        )
    }
    fn after_months(&self, count: u32) -> Option<f64> {
        let month = count + 11;
        instant(2026 + (month / 12) as i32, (month % 12 + 1) as u8, 23, 12, 0).map(|p| p.0)
    }
    fn next_month_length(&self) -> Option<u8> {
        Some(31)
    }
    fn next_month_noon(&self, day: u8) -> Option<f64> {
        instant(2027, 1, day, 12, 0).map(|p| p.0)
    }
}

pub struct Case<'a> {
    length: usize,
    day_first: Vec<Timed>,
    time_first: Vec<Timed>,
    relative: Vec<Relative<'a>>,
}

fn read<T: std::str::FromStr>(input: &mut SplitWhitespace<'_>) -> T
where
    T::Err: std::fmt::Debug,
{
    input.next().unwrap().parse().unwrap()
}

fn span(input: &mut SplitWhitespace<'_>) -> Range<usize> {
    read(input)..read(input)
}

fn timed(input: &mut SplitWhitespace<'_>, range: Range<usize>) -> Timed {
    let day = match input.next().unwrap() {
        "r" => Some(Day::Relative(read(input))),
        "w" => Some(Day::Weekday(read(input))),
        "c" => Some(Day::Calendar {
            day: read(input),
            month: read(input),
            year: input.next().unwrap().parse().ok(),
            order: match input.next().unwrap() {
                "d" => Order::DayFirst,
                "m" => Order::MonthFirst,
                "?" => Order::Unknown,
                "f" => Order::Fixed,
                _ => unreachable!(),
            },
            weekday: input.next().unwrap().parse().ok(),
        }),
        "-" => None,
        _ => unreachable!(),
    };
    let written = input.next().unwrap();
    let clock = (written != "-").then(|| Clock {
        written: written.parse().unwrap(),
        minute: read(input),
        colon_or_hour_unit: read::<u8>(input) == 1,
        evening: read::<u8>(input) == 1,
        periods: std::array::from_fn(|_| {
            let code: i32 = read(input);
            (code >= 0).then_some(Period { hours: code as u32 & 0xffffff, am_or_pm: code >= 1 << 24 })
        }),
    });
    let unclear = std::array::from_fn(|_| input.clone().next().map(|_| span(input)));
    Timed { range, day, clock, unclear }
}

pub fn parse(line: &str) -> Case<'_> {
    let mut records = line.split('|');
    let mut case = Case {
        length: records.next().unwrap().parse().unwrap(),
        day_first: vec![],
        time_first: vec![],
        relative: vec![],
    };
    for record in records {
        let mut input = record.split_whitespace();
        let kind = input.next().unwrap();
        let range = span(&mut input);
        match kind {
            "D" => case.day_first.push(timed(&mut input, range)),
            "T" => case.time_first.push(timed(&mut input, range)),
            "N" => case.relative.push(Relative {
                range,
                amount: Amount::NextMonth(input.next().unwrap().parse().ok()),
                unit: Unit::Months,
                dimension_label: false,
            }),
            _ => {
                let amount = match kind {
                    "n" => Amount::Digits(input.next().unwrap()),
                    "s" => Amount::Spelled(read(&mut input)),
                    "o" => Amount::One,
                    _ => unreachable!(),
                };
                let unit = [Unit::Seconds, Unit::Minutes, Unit::Hours, Unit::Days, Unit::Weeks, Unit::Months]
                    [read::<usize>(&mut input)];
                case.relative.push(Relative { range, amount, unit, dimension_label: input.next() == Some("1") });
            }
        }
        assert_eq!(input.next(), None);
    }
    case
}

impl Case<'_> {
    pub fn run(&self) -> Vec<Extracted> {
        extract(self.length, NOW, &Utc, &self.day_first, &self.time_first, &self.relative).unwrap()
    }
    pub fn answer(&self) -> String {
        let dates = self.run();
        if dates.is_empty() {
            return "-".into();
        }
        dates
            .iter()
            .map(|item| {
                let kind = if item.format == Format::Relative { "r" } else { "f" };
                format!("{} {} {kind} {}", item.range.start, item.range.end, item.seconds_since_2001.to_bits())
            })
            .collect::<Vec<_>>()
            .join("|")
    }
}
