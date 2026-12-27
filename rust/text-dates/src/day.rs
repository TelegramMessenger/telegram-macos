use crate::Refusal;

#[derive(Clone, Copy, Debug)]
pub struct Reference {
    pub seconds_since_2001: f64,
    pub year: i32,
    pub weekday: u8,
}

pub trait Calendar {
    fn moment(&self, year: i32, month: u8, day: u8, hour: u8, minute: u8) -> Option<(f64, u8)>;
    fn after_days(&self, offset: i32, hour: u8, minute: u8) -> Option<f64>;
    fn after_months(&self, count: u32) -> Option<f64>;
    fn next_month_length(&self) -> Option<u8>;
    fn next_month_noon(&self, day: u8) -> Option<f64>;
}

#[derive(Clone, Copy, Debug)]
pub enum Order {
    Fixed,
    DayFirst,
    MonthFirst,
    Unknown,
}

#[derive(Clone, Copy, Debug)]
pub enum Day {
    Relative(i32),
    Weekday(u8),
    Calendar { day: u8, month: u8, year: Option<i32>, order: Order, weekday: Option<u8> },
}

pub(crate) fn checked(value: Option<f64>) -> Result<Option<f64>, Refusal> {
    if value.is_some_and(|v| !v.is_finite()) { Err(Refusal::InvalidCalendar) } else { Ok(value) }
}

impl Day {
    pub(crate) fn resolve(
        self,
        reference: Reference,
        calendar: &impl Calendar,
        hour: u8,
        minute: u8,
    ) -> Result<Option<f64>, Refusal> {
        let now = reference.seconds_since_2001;
        match self {
            Self::Relative(offset) => checked(calendar.after_days(offset, hour, minute)),
            Self::Weekday(weekday) => {
                if weekday > 6 {
                    return Err(Refusal::InvalidWeekday);
                }
                let days = i32::from((weekday + 7 - reference.weekday) % 7);
                let date = checked(calendar.after_days(days, hour, minute))?;
                if date.is_some_and(|v| v <= now) {
                    checked(calendar.after_days(days + 7, hour, minute))
                } else {
                    Ok(date)
                }
            }
            Self::Calendar { mut day, mut month, year, order, weekday } => {
                if weekday.is_some_and(|w| w > 6) {
                    return Err(Refusal::InvalidWeekday);
                }
                if !matches!(order, Order::Fixed) && day != month {
                    if day.max(month) > 12 {
                        (day, month) = (day.max(month), day.min(month));
                    } else if matches!(order, Order::MonthFirst) {
                        std::mem::swap(&mut day, &mut month);
                    } else if matches!(order, Order::Unknown) {
                        return Ok(None);
                    }
                }
                let years = match year {
                    Some(y @ 0..=99) => y + 2000..=y + 2000,
                    Some(y) => y..=y,
                    None => reference.year - 1..=reference.year + 1,
                };
                for y in years {
                    if let Some((date, actual)) = calendar.moment(y, month, day, hour, minute) {
                        if !date.is_finite() || actual > 6 {
                            return Err(Refusal::InvalidCalendar);
                        }
                        if year.is_some() || date > now - 31.0 * 86400.0 {
                            return Ok(weekday.is_none_or(|w| w == actual).then_some(date));
                        }
                    }
                }
                Ok(None)
            }
        }
    }
}
