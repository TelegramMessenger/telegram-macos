#![forbid(unsafe_code)]

pub mod group;
mod tone;
pub use tone::{Tone, tone};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reason {
    Busy,
    HungUp,
    Missed,
    SwitchedToConference,
    Disconnected,
    OtherError,
}

impl Reason {
    pub fn recall(self) -> bool {
        matches!(self, Self::Busy | Self::Disconnected)
    }

    pub fn is_error(self) -> bool {
        matches!(self, Self::Disconnected | Self::OtherError)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Session {
    Ringing,
    Accepting,
    Requesting(bool),
    Active,
    Dropping(Reason),
    Terminated { reason: Reason, report_rating: bool },
    SwitchedToConference,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Connection {
    Initializing,
    Connected,
    Reconnecting,
    Failed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Display {
    Waiting,
    Ringing,
    Requesting(bool),
    Connecting { with_key: bool },
    Active,
    Reconnecting,
    Terminating(Reason),
    Terminated { reason: Option<Reason>, report_rating: bool },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Engine {
    Start,
    Stop,
    Keep,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Step {
    pub display: Option<Display>,
    pub engine: Engine,
    pub loses_connection: bool,
    pub is_over: bool,
    pub becomes_removable: bool,
}

pub fn step(previous: Option<Session>, next: Session, connection: Option<Connection>, hang_up_requested: bool) -> Step {
    let was_active = previous == Some(Session::Active);
    let mut engine = if was_active { Engine::Stop } else { Engine::Keep };
    let mut becomes_removable = false;
    let display = match next {
        Session::Ringing => Some(Display::Ringing),
        Session::Accepting => Some(Display::Connecting { with_key: false }),
        Session::Requesting(ringing) => {
            engine = Engine::Keep;
            Some(Display::Requesting(ringing))
        }
        Session::SwitchedToConference => None,
        Session::Dropping(reason) => Some(Display::Terminating(reason)),
        Session::Terminated { reason, report_rating } => {
            becomes_removable =
                !matches!(previous, Some(Session::Terminated { .. })) && (!reason.recall() || hang_up_requested);
            Some(Display::Terminated { reason: Some(reason), report_rating })
        }
        Session::Active => {
            engine = if was_active { Engine::Keep } else { Engine::Start };
            match connection {
                None | Some(Connection::Initializing) => Some(Display::Connecting { with_key: true }),
                Some(Connection::Connected) => Some(Display::Active),
                Some(Connection::Reconnecting) => Some(Display::Reconnecting),
                Some(Connection::Failed) => None,
            }
        }
    };
    Step {
        display,
        engine,
        loses_connection: next == Session::Active && connection == Some(Connection::Failed),
        is_over: matches!(next, Session::Dropping(_) | Session::Terminated { .. }),
        becomes_removable,
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Outcome {
    pub report_error: bool,
    pub request_rating: bool,
}

pub fn termination_outcome(state: Session, has_call_id: bool) -> Option<Outcome> {
    let Session::Terminated { reason, report_rating } = state else {
        return None;
    };
    Some(Outcome { report_error: reason.is_error(), request_rating: report_rating && has_call_id })
}

pub fn hang_up_removes(state: Option<Session>, outgoing: bool, has_context: bool) -> bool {
    match state {
        None => false,
        Some(Session::Terminated { .. }) => true,
        Some(_) => outgoing && !has_context,
    }
}

pub fn call_slot(current: Option<u64>, removing: u64) -> Option<u64> {
    current.filter(|&id| id != removing)
}
