use crate::{NotAscii, ascii};

const JUMP_DURATION: f64 = 0.25;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Reading<'a> {
    pub identity: &'a str,
    pub fraction: f64,
    pub jumps: bool,
    pub snaps: bool,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Follow {
    None,
    Jump,
    Glide,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Take {
    pub sends: bool,
    pub follow: Follow,
}

/// `sent` is what the caller sent last; the caller sets it, as in Swift.
#[derive(Clone, Copy, Debug, Default)]
pub struct Relay<'a> {
    jumps_until: f64,
    pub sent: Option<Reading<'a>>,
}

impl<'a> Relay<'a> {
    pub fn snaps(&self, reading: Option<&Reading>) -> Result<bool, NotAscii> {
        let identity = reading.map(|reading| ascii(reading.identity)).transpose()?;
        let sent = self.sent.map(|sent| ascii(sent.identity)).transpose()?;
        Ok(identity != sent || self.sent.is_none_or(|sent| !sent.snaps))
    }

    pub fn take(&mut self, reading: &Reading<'a>, now: f64) -> Result<Take, NotAscii> {
        let identity = ascii(reading.identity)?;
        let sent = self.sent.map(|sent| ascii(sent.identity)).transpose()?;
        let moved = now >= self.jumps_until && Some(reading.fraction) != self.sent.map(|sent| sent.fraction);
        let sends = reading.jumps || Some(identity) != sent || moved;
        if reading.jumps {
            self.jumps_until = now + JUMP_DURATION;
        }
        let follow = if reading.jumps {
            Follow::Jump
        } else if now >= self.jumps_until {
            Follow::Glide
        } else {
            Follow::None
        };
        Ok(Take { sends, follow })
    }
}
