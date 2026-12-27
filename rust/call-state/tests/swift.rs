mod common;
use telegram_call_state::*;

#[test]
fn swift_answers() {
    let lines = include_str!("swift.txt");
    assert_eq!(lines.lines().count(), 401);
    for line in lines.lines() {
        let (i, expected) = line.split_once(' ').unwrap();
        assert_eq!(common::answer(i.parse().unwrap()), expected, "{i}");
    }
}

#[test]
fn busy_call_stays_until_the_user_hangs_up() {
    let end = Session::Terminated { reason: Reason::Busy, report_rating: false };
    assert!(!step(Some(Session::Active), end, None, false).becomes_removable);
    assert!(step(Some(Session::Active), end, None, true).becomes_removable);
    assert!(!step(Some(end), end, None, true).becomes_removable);
}

#[test]
fn conference_and_failed_connection_have_no_new_display() {
    let prev = Some(Session::Active);
    let failed = step(prev, Session::Active, Some(Connection::Failed), false);
    assert_eq!(failed.display, None);
    assert!(failed.loses_connection);
    let switched = step(prev, Session::SwitchedToConference, None, false);
    assert_eq!(switched.display, None);
    assert_eq!(switched.engine, Engine::Stop);
    assert_eq!(tone(Display::Ringing, true, prev, false, true, true), None);
    assert_eq!(tone(Display::Terminated { reason: None, report_rating: true }, false, prev, true, false, false), None);
    assert_eq!(call_slot(None, 42), None);
}
