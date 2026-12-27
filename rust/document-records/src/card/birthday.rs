use crate::card::property::Property;
use crate::contact::Birthday;
use crate::signs::{is, split_once, trimmed};

const YEAR_OF_NO_YEAR: i64 = 1604;
const LEAP_YEAR: i64 = 2000;

fn days(month: i64, year: i64) -> i64 {
    let is_leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    match month {
        2 => 28 + i64::from(is_leap),
        4 | 6 | 9 | 11 => 30,
        _ => 31,
    }
}

fn numbers<const COUNT: usize>(parts: [&str; COUNT]) -> Option<[i64; COUNT]> {
    let mut numbers = [0; COUNT];
    for (number, part) in numbers.iter_mut().zip(parts) {
        *number = part.parse().ok()?;
    }
    Some(numbers)
}

fn date(text: &str) -> Option<(Option<i64>, i64, i64)> {
    if let Some(rest) = text.strip_prefix("--") {
        let rest = rest.replace('-', "");
        let (month, day) = rest.split_at_checked(2).filter(|_| rest.len() == 4)?;
        let [month, day] = numbers([month, day])?;
        return Some((None, month, day));
    }
    let text = split_once(text, b'T').map_or(text, |(date, _)| date);
    let sign = ['-', '/'].into_iter().find(|&sign| text.contains(sign));
    let parts = match sign {
        Some(sign) => {
            let mut parts = text.split(sign).filter(|part| !part.is_empty());
            [parts.next()?, parts.next()?, parts.next().filter(|_| parts.next().is_none())?]
        }
        None if text.len() == 8 && text.bytes().all(|byte| byte.is_ascii_digit()) => {
            [&text[..4], &text[4..6], &text[6..]]
        }
        None => return None,
    };
    let [year, month, day] = numbers(parts)?;
    Some((Some(if year == 0 { 1 } else { year }), month, day))
}

pub(crate) fn birthday(value: &str, property: &Property) -> Option<Birthday> {
    if property.parameter("VALUE").is_some_and(|kind| is(kind, "TEXT")) {
        return None;
    }
    let (year, mut month, mut day) = date(trimmed(value))?;
    if day < 1 || !(1..=12).contains(&month) {
        return None;
    }
    while day > days(month, year.unwrap_or(LEAP_YEAR)) {
        day -= days(month, year.unwrap_or(LEAP_YEAR));
        month += 1;
        if month > 12 {
            return None;
        }
    }
    let is_without_a_year = year == Some(YEAR_OF_NO_YEAR) || property.parameter("X-APPLE-OMIT-YEAR").is_some();
    let number = |value: i64| u32::try_from(value).unwrap_or(u32::MAX);
    Some(Birthday {
        era: None,
        year: year.filter(|_| !is_without_a_year).map(number),
        month: Some(number(month)),
        day: Some(number(day)),
    })
}
