use telegram_call_state::{Connection as C, Display as D, Engine, Reason as R, Session as S, Step, Tone, *};

fn run(states: &[(S, Option<C>)], hang_up: bool) -> Vec<Step> {
    let mut previous = None;
    states.iter().map(|&(next, connection)| step(std::mem::replace(&mut previous, Some(next)), next, connection, hang_up)).collect()
}

fn shown(display: Option<D>, engine: Engine) -> Step {
    Step { display, engine, loses_connection: false, is_over: false, becomes_removable: false }
}

fn over(display: D, engine: Engine, becomes_removable: bool) -> Step {
    Step { display: Some(display), engine, loses_connection: false, is_over: true, becomes_removable }
}

fn done(reason: R, report_rating: bool) -> S {
    S::Terminated { reason, report_rating }
}

fn closed(reason: R, report_rating: bool) -> D {
    D::Terminated { reason: Some(reason), report_rating }
}

const KEYED: D = D::Connecting { with_key: true };
const BARE: D = D::Connecting { with_key: false };

#[test]
fn an_accepted_call_starts_its_engine_once_and_stops_it_once() {
    let states = [
        (S::Ringing, None),
        (S::Accepting, None),
        (S::Active, None),
        (S::Active, Some(C::Initializing)),
        (S::Active, Some(C::Connected)),
        (S::Dropping(R::HungUp), Some(C::Connected)),
        (done(R::HungUp, true), Some(C::Connected)),
    ];
    assert_eq!(
        run(&states, false),
        [
            shown(Some(D::Ringing), Engine::Keep),
            shown(Some(BARE), Engine::Keep),
            shown(Some(KEYED), Engine::Start),
            shown(Some(KEYED), Engine::Keep),
            shown(Some(D::Active), Engine::Keep),
            over(D::Terminating(R::HungUp), Engine::Stop, false),
            over(closed(R::HungUp, true), Engine::Keep, true),
        ]
    );
}

#[test]
fn a_placed_call_shows_when_the_other_side_rings() {
    let states = [(S::Requesting(false), None), (S::Requesting(true), None), (S::Active, None)];
    let displays: Vec<_> = run(&states, false).into_iter().map(|step| step.display).collect();
    assert_eq!(displays, [Some(D::Requesting(false)), Some(D::Requesting(true)), Some(KEYED)]);
}

#[test]
fn a_declined_call_never_starts_an_engine_and_closes() {
    let steps = run(&[(S::Ringing, None), (done(R::HungUp, false), None)], true);
    assert_eq!(steps[1], over(closed(R::HungUp, false), Engine::Keep, true));
}

#[test]
fn a_busy_call_stays_for_calling_again_unless_the_user_hung_up() {
    let states = [(S::Requesting(true), None), (done(R::Busy, false), None)];
    assert!(!run(&states, false)[1].becomes_removable);
    assert!(run(&states, true)[1].becomes_removable);
}

#[test]
fn network_loss_reconnects_and_then_drops_the_call() {
    let states = [
        (S::Active, Some(C::Connected)),
        (S::Active, Some(C::Reconnecting)),
        (S::Active, Some(C::Connected)),
        (S::Active, Some(C::Failed)),
        (done(R::Disconnected, false), Some(C::Failed)),
    ];
    assert_eq!(
        run(&states, false),
        [
            shown(Some(D::Active), Engine::Start),
            shown(Some(D::Reconnecting), Engine::Keep),
            shown(Some(D::Active), Engine::Keep),
            Step { loses_connection: true, ..shown(None, Engine::Keep) },
            over(closed(R::Disconnected, false), Engine::Stop, false),
        ]
    );
}

#[test]
fn hanging_up_while_connecting_stops_the_engine_and_closes() {
    let ended = done(R::HungUp, false);
    let states =
        [(S::Accepting, None), (S::Active, Some(C::Initializing)), (ended, Some(C::Initializing)), (ended, None)];
    assert_eq!(
        run(&states, true),
        [
            shown(Some(BARE), Engine::Keep),
            shown(Some(KEYED), Engine::Start),
            over(closed(R::HungUp, false), Engine::Stop, true),
            over(closed(R::HungUp, false), Engine::Keep, false),
        ]
    );
}

#[test]
fn a_conference_takes_the_call_over_silently() {
    let states = [(S::Active, Some(C::Connected)), (S::SwitchedToConference, Some(C::Connected))];
    assert_eq!(run(&states, false)[1], shown(None, Engine::Stop));
}

fn heard(display: D, previous: Option<S>) -> Option<Tone> {
    tone(display, false, previous, true, false, false)
}

#[test]
fn accepting_conference_invite_stops_ringtone() {
    let invite = |display, previous| tone(display, false, previous, false, false, true);
    assert_eq!(invite(D::Ringing, Some(S::Ringing)), None);
    assert_eq!(invite(D::Ringing, None), None);
    assert_eq!(invite(closed(R::SwitchedToConference, false), Some(S::Ringing)), None);
}

#[test]
fn incoming_ringing_starts_ringtone() {
    assert_eq!(tone(D::Ringing, false, None, false, false, false), Some(Tone::Ringing));
}

#[test]
fn outgoing_first_state_starts_ringback() {
    assert_eq!(tone(D::Waiting, false, None, false, true, false), Some(Tone::Ringback));
}

#[test]
fn republishing_ringing_keeps_ringtone() {
    assert_eq!(tone(D::Ringing, false, Some(S::Ringing), false, false, false), Some(Tone::Ringing));
}

#[test]
fn accepting_stops_ringtone() {
    assert_eq!(heard(BARE, Some(S::Ringing)), None);
}

#[test]
fn declining_incoming_is_silent() {
    assert_eq!(heard(closed(R::HungUp, false), Some(S::Ringing)), None);
    assert_eq!(heard(D::Terminating(R::HungUp), Some(S::Ringing)), None);
}

#[test]
fn outgoing_ringback_while_peer_rings() {
    assert_eq!(heard(D::Requesting(true), Some(S::Requesting(false))), Some(Tone::Ringback));
    assert_eq!(heard(D::Requesting(true), Some(S::Requesting(true))), Some(Tone::Ringback));
    assert_eq!(heard(D::Requesting(false), Some(S::Requesting(false))), None);
}

#[test]
fn connecting_after_request_keeps_ringback() {
    assert_eq!(heard(BARE, Some(S::Requesting(true))), Some(Tone::Ringback));
    assert_eq!(heard(BARE, Some(S::Accepting)), Some(Tone::Connecting));
}

#[test]
fn end_tones() {
    let end = |reason, previous| heard(closed(reason, false), Some(previous));
    assert_eq!(end(R::Busy, S::Requesting(true)), Some(Tone::Busy));
    assert_eq!(end(R::HungUp, S::Accepting), Some(Tone::Ended));
    assert_eq!(end(R::Missed, S::Requesting(true)), Some(Tone::Ended));
    assert_eq!(end(R::OtherError, S::Accepting), Some(Tone::Failed));
    assert_eq!(end(R::Disconnected, S::Dropping(R::Disconnected)), Some(Tone::Failed));
    assert_eq!(end(R::SwitchedToConference, S::Accepting), None);
    assert_eq!(heard(D::Terminated { reason: None, report_rating: false }, Some(S::Accepting)), None);
}

#[test]
fn reconnecting_always_plays_connecting() {
    for (display, previous) in [(D::Reconnecting, Some(S::Accepting)), (D::Ringing, Some(S::Ringing)), (D::Ringing, None)]
    {
        assert_eq!(tone(display, true, previous, true, false, false), Some(Tone::Connecting));
    }
}

#[test]
fn active_call_is_silent() {
    assert_eq!(heard(D::Active, Some(S::Accepting)), None);
    assert_eq!(heard(D::Ringing, None), None);
}

#[test]
fn switched_to_conference_is_silent() {
    assert_eq!(heard(closed(R::SwitchedToConference, false), Some(S::SwitchedToConference)), None);
}

const REASONS: [R; 6] = [R::Busy, R::HungUp, R::Missed, R::SwitchedToConference, R::Disconnected, R::OtherError];

#[test]
fn non_terminated_states_have_no_outcome() {
    for state in [S::Ringing, S::Accepting, S::Requesting(true), S::Dropping(R::HungUp), S::SwitchedToConference] {
        assert_eq!(termination_outcome(state, true), None);
    }
}

fn outcome(reason: R, report_rating: bool, has_id: bool) -> (bool, bool) {
    let outcome = termination_outcome(done(reason, report_rating), has_id).unwrap();
    (outcome.report_error, outcome.request_rating)
}

#[test]
fn normal_hang_up_without_rating() {
    assert_eq!(outcome(R::HungUp, false, true), (false, false));
}

#[test]
fn rating_requested() {
    assert_eq!(outcome(R::HungUp, true, true), (false, true));
}

#[test]
fn rating_needs_call_id() {
    assert_eq!(outcome(R::HungUp, true, false), (false, false));
}

#[test]
fn errors_are_reported() {
    assert_eq!(outcome(R::Disconnected, false, true), (true, false));
    assert_eq!(outcome(R::OtherError, false, true), (true, false));
}

#[test]
fn error_and_rating_together() {
    assert_eq!(outcome(R::Disconnected, true, true), (true, true));
}

#[test]
fn ended_types_are_not_errors() {
    for reason in &REASONS[..4] {
        assert!(!outcome(*reason, false, true).0);
    }
}

#[test]
fn hanging_up_a_disconnected_call_makes_it_removable() {
    assert!(hang_up_removes(Some(done(R::Disconnected, false)), false, true));
    assert!(hang_up_removes(Some(done(R::Disconnected, false)), true, true));
}

#[test]
fn hanging_up_a_busy_call_makes_it_removable() {
    assert!(hang_up_removes(Some(done(R::Busy, false)), true, false));
}

#[test]
fn hanging_up_an_outgoing_call_before_it_connects_makes_it_removable() {
    assert!(hang_up_removes(Some(S::Requesting(true)), true, false));
}

#[test]
fn hanging_up_a_live_call_waits_for_termination() {
    assert!(!hang_up_removes(Some(S::Ringing), false, false));
    assert!(!hang_up_removes(Some(S::Requesting(true)), true, true));
    assert!(!hang_up_removes(None, true, false));
}

#[test]
fn recall_screen_stays_only_when_the_user_did_not_hang_up() {
    let removable = |reason, hang_up| step(None, done(reason, false), None, hang_up).becomes_removable;
    for reason in [R::Disconnected, R::Busy] {
        assert!(!removable(reason, false));
        assert!(removable(reason, true));
    }
    assert!(removable(R::HungUp, false));
}
