use crate::{Display, Reason, Session};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tone {
    Ringback,
    Busy,
    Connecting,
    Failed,
    Ended,
    Ringing,
}

impl Tone {
    pub fn sound(self) -> (&'static str, &'static str, i32) {
        match self {
            Self::Busy => ("voip_busy", "caf", 3),
            Self::Ringback => ("voip_ringback", "caf", -1),
            Self::Connecting => ("voip_connecting", "mp3", -1),
            Self::Failed => ("voip_fail", "caf", 1),
            Self::Ended => ("voip_end", "caf", 1),
            Self::Ringing => ("opening", "m4a", -1),
        }
    }
}

pub fn tone(
    display: Display,
    reconnecting: bool,
    previous: Option<Session>,
    has_context: bool,
    outgoing: bool,
    accepting_conference: bool,
) -> Option<Tone> {
    if accepting_conference {
        return None;
    }
    if reconnecting {
        return Some(Tone::Connecting);
    }
    match previous {
        None => (!has_context).then_some(if outgoing { Tone::Ringback } else { Tone::Ringing }),
        Some(Session::Ringing) => (display == Display::Ringing).then_some(Tone::Ringing),
        Some(Session::Terminated { .. } | Session::SwitchedToConference) => None,
        Some(Session::Accepting | Session::Active | Session::Dropping(_) | Session::Requesting(_)) => match display {
            Display::Connecting { .. } if matches!(previous, Some(Session::Requesting(_))) => Some(Tone::Ringback),
            Display::Connecting { .. } => Some(Tone::Connecting),
            Display::Requesting(true) => Some(Tone::Ringback),
            Display::Ringing => Some(Tone::Ringing),
            Display::Terminated { reason, .. } => match reason {
                Some(Reason::Busy) => Some(Tone::Busy),
                Some(Reason::HungUp | Reason::Missed) => Some(Tone::Ended),
                Some(Reason::Disconnected | Reason::OtherError) => Some(Tone::Failed),
                _ => None,
            },
            _ => None,
        },
    }
}
