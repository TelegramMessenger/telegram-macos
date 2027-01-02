use telegram_call_state::{
    Connection, Display, Engine, Reason, Session, Tone, hang_up_removes, step, termination_outcome, tone,
};

pub fn flag(byte: u8) -> Option<bool> {
    (byte < 2).then_some(byte == 1)
}

fn reason(code: u8) -> Option<Reason> {
    use Reason::*;
    [Busy, HungUp, Missed, SwitchedToConference, Disconnected, OtherError].get(usize::from(code)).copied()
}

fn session([tag, why, rating]: [u8; 3]) -> Option<Option<Session>> {
    Some(match tag {
        0 => None,
        1 => Some(Session::Ringing),
        2 => Some(Session::Accepting),
        3 | 4 => Some(Session::Requesting(tag == 4)),
        5 => Some(Session::Active),
        6 => Some(Session::Dropping(reason(why)?)),
        7 => Some(Session::Terminated { reason: reason(why)?, report_rating: flag(rating)? }),
        8 => Some(Session::SwitchedToConference),
        _ => return None,
    })
}

fn display(tag: u8, why: u8) -> Option<Display> {
    let ended = if why == 6 { None } else { Some(reason(why)?) };
    Some(match tag {
        1 => Display::Waiting,
        2 => Display::Ringing,
        3 | 4 => Display::Requesting(tag == 4),
        5 | 6 => Display::Connecting { with_key: tag == 6 },
        7 => Display::Active,
        8 => Display::Reconnecting,
        9 => Display::Terminating(ended.unwrap_or(Reason::OtherError)),
        10 => Display::Terminated { reason: ended, report_rating: false },
        _ => return None,
    })
}

fn code(shown: Option<Display>) -> u8 {
    match shown {
        None => 0,
        Some(Display::Waiting) => 1,
        Some(Display::Ringing) => 2,
        Some(Display::Requesting(ringing)) => 3 + u8::from(ringing),
        Some(Display::Connecting { with_key }) => 5 + u8::from(with_key),
        Some(Display::Active) => 7,
        Some(Display::Reconnecting) => 8,
        Some(Display::Terminating(_)) => 9,
        Some(Display::Terminated { .. }) => 10,
    }
}

fn moved(input: &[u8]) -> Option<Vec<u8>> {
    let &[a, b, c, d, e, f, connection, hang_up] = input else {
        return None;
    };
    let connection = match connection {
        0 => None,
        1 => Some(Connection::Initializing),
        2 => Some(Connection::Connected),
        3 => Some(Connection::Reconnecting),
        4 => Some(Connection::Failed),
        _ => return None,
    };
    let step = step(session([a, b, c])?, session([d, e, f])??, connection, flag(hang_up)?);
    let engine = match step.engine {
        Engine::Keep => 0,
        Engine::Start => 1,
        Engine::Stop => 2,
    };
    let flags = u8::from(step.loses_connection) | u8::from(step.is_over) << 1 | u8::from(step.becomes_removable) << 2;
    Some(vec![code(step.display), engine, flags])
}

fn sound(input: &[u8]) -> Option<Vec<u8>> {
    let &[shown, why, reconnecting, a, b, c, context, outgoing, conference] = input else {
        return None;
    };
    let tone = tone(
        display(shown, why)?,
        flag(reconnecting)?,
        session([a, b, c])?,
        flag(context)?,
        flag(outgoing)?,
        flag(conference)?,
    );
    Some(vec![match tone {
        None => 0,
        Some(Tone::Ringback) => 1,
        Some(Tone::Busy) => 2,
        Some(Tone::Connecting) => 3,
        Some(Tone::Failed) => 4,
        Some(Tone::Ended) => 5,
        Some(Tone::Ringing) => 6,
    }])
}

pub fn answer(operation: u8, input: &[u8]) -> Option<Vec<u8>> {
    match (operation, input) {
        (75, _) => moved(input),
        (76, _) => sound(input),
        (77, &[a, b, c, has_id]) => {
            let outcome = termination_outcome(session([a, b, c])??, flag(has_id)?)?;
            Some(vec![u8::from(outcome.report_error), u8::from(outcome.request_rating)])
        }
        (78, &[a, b, c, outgoing, context]) => {
            Some(vec![u8::from(hang_up_removes(session([a, b, c])?, flag(outgoing)?, flag(context)?))])
        }
        _ => None,
    }
}
