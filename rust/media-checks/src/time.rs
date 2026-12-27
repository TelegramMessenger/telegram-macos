use std::cmp::Ordering;
use std::hash::{Hash, Hasher};
use std::ops::{Add, AddAssign, Sub};

const LARGEST_TIMESCALE: i32 = 1_000_000_000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Kind {
    Numeric,
    NegativeInfinity,
    PositiveInfinity,
    Invalid,
}

#[derive(Clone, Copy, Debug)]
pub struct PortableMediaTime {
    value: i64,
    timescale: i32,
    kind: Kind,
}

impl PortableMediaTime {
    pub const ZERO: Self = Self { value: 0, timescale: 1, kind: Kind::Numeric };
    pub const INVALID: Self = Self { value: 0, timescale: 0, kind: Kind::Invalid };
    pub const POSITIVE_INFINITY: Self = Self { value: 0, timescale: 0, kind: Kind::PositiveInfinity };
    pub const NEGATIVE_INFINITY: Self = Self { value: 0, timescale: 0, kind: Kind::NegativeInfinity };

    pub const fn from_ticks(value: i64, timescale: i32) -> Self {
        if timescale <= 0 { Self::INVALID } else { Self { value, timescale, kind: Kind::Numeric } }
    }

    pub fn from_seconds(seconds: f64, preferred_timescale: i32) -> Self {
        if !seconds.is_finite() || preferred_timescale <= 0 {
            return if seconds == f64::INFINITY {
                Self::POSITIVE_INFINITY
            } else if seconds == f64::NEG_INFINITY {
                Self::NEGATIVE_INFINITY
            } else {
                Self::INVALID
            };
        }
        let scaled = (seconds * f64::from(preferred_timescale)).trunc();
        if scaled >= (i64::MIN as f64) && scaled < (i64::MAX as f64) {
            Self::from_ticks(scaled as i64, preferred_timescale)
        } else if seconds > 0.0 {
            Self::POSITIVE_INFINITY
        } else {
            Self::NEGATIVE_INFINITY
        }
    }

    pub const fn value(self) -> i64 {
        self.value
    }

    pub const fn timescale(self) -> i32 {
        self.timescale
    }

    pub const fn is_valid(self) -> bool {
        !matches!(self.kind, Kind::Invalid)
    }

    pub const fn is_numeric(self) -> bool {
        matches!(self.kind, Kind::Numeric)
    }

    pub fn seconds(self) -> f64 {
        match self.kind {
            Kind::Numeric => (self.value as f64) / f64::from(self.timescale),
            Kind::PositiveInfinity => f64::INFINITY,
            Kind::NegativeInfinity => f64::NEG_INFINITY,
            Kind::Invalid => f64::NAN,
        }
    }

    pub const fn rounded_up(self, target: i32) -> i64 {
        if !self.is_numeric() || target <= 0 {
            return 0;
        }
        let own = self.timescale as i64;
        let target64 = target as i64;
        let whole = self.value / own;
        let scaled = (self.value % own) * target64;
        let (result, overflow) = whole.overflowing_mul(target64);
        if overflow {
            if self.value > 0 { i64::MAX } else { i64::MIN }
        } else {
            result.wrapping_add(scaled / own).wrapping_add(if scaled % own > 0 { 1 } else { 0 })
        }
    }

    const fn rank(self) -> u8 {
        match self.kind {
            Kind::NegativeInfinity => 0,
            Kind::Numeric => 1,
            Kind::PositiveInfinity => 2,
            Kind::Invalid => 3,
        }
    }

    fn combine(left: Self, right: Self, subtract: bool) -> Self {
        if !left.is_numeric() || !right.is_numeric() {
            return if left.rank() == 1 { right } else { left };
        }
        let addend = if subtract { right.value.wrapping_neg() } else { right.value };
        if left.timescale == right.timescale {
            return Self::from_ticks(left.value.wrapping_add(addend), left.timescale);
        }
        let left_scale = i64::from(left.timescale);
        let right_scale = i64::from(right.timescale);
        let common = left_scale / gcd(left_scale, right_scale) * right_scale;
        if let Ok(timescale) = i32::try_from(common) {
            let scaled_left = left.value.wrapping_mul(common / left_scale);
            let scaled_right = addend.wrapping_mul(common / right_scale);
            Self::from_ticks(scaled_left.wrapping_add(scaled_right), timescale)
        } else {
            let addend_f64 = if subtract { -(right.value as f64) } else { right.value as f64 };
            Self::from_seconds(left.seconds() + addend_f64 / (right_scale as f64), LARGEST_TIMESCALE)
        }
    }
}

const fn gcd(mut first: i64, mut second: i64) -> i64 {
    while second != 0 {
        let remainder = first % second;
        first = second;
        second = remainder;
    }
    first
}

impl Ord for PortableMediaTime {
    fn cmp(&self, other: &Self) -> Ordering {
        if !self.is_numeric() || !other.is_numeric() {
            return self.rank().cmp(&other.rank());
        }
        let left = i128::from(self.value) * i128::from(other.timescale);
        let right = i128::from(other.value) * i128::from(self.timescale);
        left.cmp(&right)
    }
}

impl PartialOrd for PortableMediaTime {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

impl PartialEq for PortableMediaTime {
    fn eq(&self, other: &Self) -> bool {
        self.cmp(other) == Ordering::Equal
    }
}

impl Eq for PortableMediaTime {}

impl Hash for PortableMediaTime {
    fn hash<H: Hasher>(&self, state: &mut H) {
        let seconds = self.seconds();
        let normalized = if seconds.is_nan() {
            f64::MAX
        } else if seconds == 0.0 {
            0.0
        } else {
            seconds
        };
        normalized.to_bits().hash(state);
    }
}

impl Add for PortableMediaTime {
    type Output = Self;

    fn add(self, rhs: Self) -> Self::Output {
        Self::combine(self, rhs, false)
    }
}

impl Sub for PortableMediaTime {
    type Output = Self;

    fn sub(self, rhs: Self) -> Self::Output {
        Self::combine(self, rhs, true)
    }
}

impl AddAssign for PortableMediaTime {
    fn add_assign(&mut self, rhs: Self) {
        *self = *self + rhs;
    }
}
