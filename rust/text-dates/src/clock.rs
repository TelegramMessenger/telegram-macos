use crate::Refusal;

#[derive(Clone, Copy, Debug)]
pub struct Period {
    pub hours: u32,
    pub am_or_pm: bool,
}

impl Period {
    fn hour(self, written: u8) -> Option<u8> {
        if self.am_or_pm && !(1..=12).contains(&written) {
            return None;
        }
        let first = if self.am_or_pm { written % 12 } else { written };
        let mut candidates = 1 << first;
        if first < 12 {
            candidates |= 1 << (first + 12);
        }
        let mut fit = candidates & self.hours;
        if fit == 0 {
            let adjacent = (self.hours << 1) | (self.hours >> 1) | (self.hours >> 23) | (self.hours << 23);
            fit = candidates & adjacent;
        }
        (fit.count_ones() == 1).then(|| fit.trailing_zeros() as u8)
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Clock {
    pub written: u8,
    pub minute: u8,
    pub colon_or_hour_unit: bool,
    pub evening: bool,
    pub periods: [Option<Period>; 3],
}

impl Clock {
    pub(crate) fn resolve(self) -> Result<Option<u8>, Refusal> {
        if self.written > 23 || self.minute > 59 {
            return Ok(None);
        }
        let mut hour = self.evening.then(|| if self.written < 12 { self.written + 12 } else { self.written });
        for part in self.periods.into_iter().flatten() {
            if part.hours >> 24 != 0 {
                return Err(Refusal::InvalidPeriod);
            }
            let Some(candidate) = part.hour(self.written) else { return Ok(None) };
            if hour.is_some_and(|h| h != candidate) {
                return Ok(None);
            }
            hour = Some(candidate);
        }
        Ok(hour.or_else(|| (self.colon_or_hour_unit || self.written > 12).then_some(self.written)))
    }
}
