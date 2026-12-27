use telegram_call_state::*;

pub fn session(i: usize, reason: Reason, flags: usize) -> Session {
    match i {
        0 => Session::Ringing,
        1 => Session::Accepting,
        2 | 3 => Session::Requesting(i == 3),
        4 => Session::Active,
        5 => Session::Dropping(reason),
        6 => Session::Terminated { reason, report_rating: flags & 2 != 0 },
        _ => Session::SwitchedToConference,
    }
}

pub fn answer(i: usize) -> String {
    let flags = i / 2160;
    let on = |mask: usize| flags & mask != 0;
    let reason = [
        Reason::Busy,
        Reason::HungUp,
        Reason::Missed,
        Reason::SwitchedToConference,
        Reason::Disconnected,
        Reason::OtherError,
    ][i / 360 % 6];
    let context = [
        None,
        Some(Connection::Initializing),
        Some(Connection::Connected),
        Some(Connection::Reconnecting),
        Some(Connection::Failed),
    ][i / 72 % 5];
    let prev = i / 8 % 9;
    let previous = (prev != 8).then(|| session(prev, reason, flags));
    let next = session(i % 8, reason, flags);
    let s = step(previous, next, context, on(4));
    let display = s.display.unwrap_or(Display::Waiting);
    let code = match display {
        Display::Waiting => 0,
        Display::Ringing => 1,
        Display::Requesting(r) => 2 + u8::from(r),
        Display::Connecting { with_key } => 4 + u8::from(with_key),
        Display::Active => 6,
        Display::Reconnecting => 7,
        Display::Terminating(r) if r == reason => 8,
        Display::Terminated { reason: Some(r), report_rating } if r == reason => 9 + u8::from(report_rating),
        _ => 99,
    };
    let engine = match s.engine {
        Engine::Start => "start",
        Engine::Stop => "stop",
        Engine::Keep => "keep",
    };
    let sound = tone(display, on(32), previous, on(8), on(16), on(64)).map_or_else(
        || "-".into(),
        |t| {
            let (name, ext, n) = t.sound();
            format!("{name}.{ext} {n}")
        },
    );
    let outcome = termination_outcome(next, on(1));
    let keep = call_slot(Some(u64::from(on(1))), 0).is_some();
    let bits: String = [
        s.loses_connection,
        s.is_over,
        s.becomes_removable,
        hang_up_removes(previous, on(16), on(8)),
        outcome.is_some(),
        outcome.is_some_and(|o| o.report_error),
        outcome.is_some_and(|o| o.request_rating),
        keep,
    ]
    .into_iter()
    .map(|b| if b { '1' } else { '0' })
    .collect();
    format!("{code} {engine} {bits} {sound}")
}
