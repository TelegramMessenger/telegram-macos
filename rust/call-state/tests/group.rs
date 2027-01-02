use telegram_call_state::Engine;
use telegram_call_state::group::*;

const REQUESTING: Phase = Phase::Requesting;
const UNSCHEDULED: Phase = Phase::Active { scheduled: false };
const SCHEDULED: Phase = Phase::Active { scheduled: true };
const ESTABLISHED: Phase = Phase::Established;

#[test]
fn session_transition_matrix() {
    use Post::{Established as Up, Nothing as No, ScheduledActive as Waiting};
    let cases = [
        (REQUESTING, REQUESTING, false, false, No),
        (REQUESTING, UNSCHEDULED, true, false, No),
        (REQUESTING, SCHEDULED, false, false, Waiting),
        (REQUESTING, ESTABLISHED, false, false, Up),
        (UNSCHEDULED, REQUESTING, false, true, No),
        (UNSCHEDULED, UNSCHEDULED, false, false, No),
        (UNSCHEDULED, SCHEDULED, false, false, Waiting),
        (UNSCHEDULED, ESTABLISHED, false, false, Up),
        (SCHEDULED, REQUESTING, false, true, No),
        (SCHEDULED, UNSCHEDULED, true, false, No),
        (SCHEDULED, SCHEDULED, false, false, Waiting),
        (SCHEDULED, ESTABLISHED, false, false, Up),
        (ESTABLISHED, REQUESTING, false, true, No),
        (ESTABLISHED, UNSCHEDULED, true, false, No),
        (ESTABLISHED, SCHEDULED, false, false, No),
        (ESTABLISHED, ESTABLISHED, false, false, No),
    ];
    for (previous, next, wants_join, resets_connecting, post) in cases {
        let expected = Transition { wants_join, resets_connecting, post };
        assert_eq!(transition(previous, next), expected, "{previous:?} -> {next:?}");
    }
}

#[test]
fn join_connection_action_matrix() {
    let external = Mode::Broadcast { external: true };
    let internal = Mode::Broadcast { external: false };
    let cases = [
        (Mode::Rtc, false, Join::Rtc),
        (Mode::Rtc, true, Join::Remove),
        (external, true, Join::StreamPlayer),
        (internal, true, Join::Remove),
        (external, false, Join::Remove),
        (internal, false, Join::CallContext),
    ];
    for (mode, player, expected) in cases {
        assert_eq!(join(mode, player), expected, "{mode:?} {player}");
    }
}

#[test]
fn network_transition_matrix() {
    let cases = [
        (true, None, Engine::Stop),
        (true, Some(true), Engine::Stop),
        (true, Some(false), Engine::Keep),
        (false, None, Engine::Start),
        (false, Some(false), Engine::Start),
        (false, Some(true), Engine::Keep),
    ];
    for (connected, connecting, expected) in cases {
        assert_eq!(check_call(connected, connecting), expected, "{connected} {connecting:?}");
    }
}

const WAITS: Request = Request {
    wants_join: true,
    has_stream_player: false,
    is_stream: false,
    is_conference: false,
    has_engine: false,
    waits_for_weights: true,
};
const NO_JOIN: Request = Request { wants_join: false, ..WAITS };
const STREAM: Request = Request { has_stream_player: true, is_stream: true, ..WAITS };
const HOLD: Decision = Decision::Hold { start_settling: true };

#[test]
fn a_held_join_resumes_when_the_weights_settle() {
    let mut gate = Gate::default();
    assert_eq!(gate.decide(WAITS), HOLD);
    assert_eq!(gate.decide(NO_JOIN), Decision::Nothing);
    assert_eq!(gate.decide(WAITS), Decision::Hold { start_settling: false });
    assert!(gate.settle());
    assert_eq!(gate.decide(NO_JOIN), Decision::Join);
    assert!(!gate.holding);
    assert_eq!(gate.decide(NO_JOIN), Decision::Nothing);
}

#[test]
fn once_settled_later_joins_go_at_once() {
    let mut gate = Gate::default();
    assert_eq!(gate.decide(WAITS), HOLD);
    assert!(gate.settle());
    assert_eq!(gate.decide(WAITS), Decision::Join);
    assert_eq!(gate.decide(WAITS), Decision::Join);
}

#[test]
fn no_join_wanted_holds_nothing_and_starts_no_timer() {
    let mut gate = Gate::default();
    assert_eq!(gate.decide(NO_JOIN), Decision::Nothing);
    assert!(!gate.settling);
    assert!(!gate.settle());
}

#[test]
fn leaving_during_the_wait_drops_the_join() {
    let mut gate = Gate::default();
    assert_eq!(gate.decide(WAITS), HOLD);
    gate.cancel();
    assert!(!gate.settle());
    assert_eq!(gate.decide(WAITS), Decision::Nothing);
    assert_eq!(gate.decide(NO_JOIN), Decision::Nothing);
}

#[test]
fn a_join_that_need_not_wait_is_not_held() {
    let existing_engine = Request { has_engine: true, ..WAITS };
    let weights_in_memory_or_no_dred = Request { waits_for_weights: false, ..WAITS };
    for request in [STREAM, existing_engine, weights_in_memory_or_no_dred] {
        let mut gate = Gate::default();
        assert_eq!(gate.decide(request), Decision::Join, "{request:?}");
        assert!(!gate.settling);
    }
}

#[test]
fn a_held_join_that_becomes_a_stream_goes_without_waiting() {
    let mut gate = Gate::default();
    assert_eq!(gate.decide(WAITS), HOLD);
    assert_eq!(gate.decide(STREAM), Decision::Join);
    assert!(!gate.holding);
}

#[test]
fn the_stream_player_is_used_for_a_non_conference_stream_only() {
    for (is_stream, is_conference) in [(true, false), (true, true), (false, false), (false, true)] {
        let request = Request { is_stream, is_conference, ..STREAM };
        let expected = if is_stream && !is_conference { Decision::Join } else { HOLD };
        assert_eq!(Gate::default().decide(request), expected, "{is_stream} {is_conference}");
    }
}

const ABSENT: Setting = Setting::Other;
const ON: Setting = Setting::Flag(true);
const OFF: Setting = Setting::Flag(false);

fn loss(value: Setting) -> u8 {
    media(false, ABSENT, value, ABSENT).dred_loss_percent
}

#[test]
fn no_configuration_sends_twenty_five_percent_and_receives() {
    let expected = Media { uses_reference_engine: true, dred_loss_percent: 25, receives_dred: true };
    assert_eq!(media(false, ABSENT, ABSENT, ABSENT), expected);
}

#[test]
fn the_loss_figure_from_the_server() {
    use Setting::Number;
    let cases = [
        (ON, 25),
        (OFF, 0),
        (Number(0.0), 0),
        (Number(10.0), 10),
        (Number(1.0), 1),
        (Number(100.0), 100),
        (Number(12.7), 12),
        (Number(150.0), 100),
        (Number(-3.0), 0),
        (Number(f64::NAN), 25),
        (Number(f64::INFINITY), 25),
        (ABSENT, 25),
    ];
    for (value, expected) in cases {
        assert_eq!(loss(value), expected, "{value:?}");
    }
    assert!(media(false, ABSENT, OFF, ABSENT).receives_dred);
}

#[test]
fn the_killswitch_turns_receiving_off() {
    use Setting::Number;
    for (value, receives) in [(Number(1.0), false), (ON, false), (Number(0.0), true), (OFF, true), (ABSENT, true)] {
        assert_eq!(media(false, ABSENT, ABSENT, value).receives_dred, receives, "{value:?}");
    }
    assert_eq!(media(false, ABSENT, ABSENT, ON).dred_loss_percent, 25);
}

#[test]
fn only_a_call_with_dred_needs_the_weights() {
    assert!(media(false, ABSENT, ABSENT, ABSENT).needs_weights());
    assert!(media(false, ABSENT, OFF, ABSENT).needs_weights());
    assert!(media(false, ABSENT, ABSENT, ON).needs_weights());
    assert!(!media(false, ABSENT, OFF, ON).needs_weights());
}

#[test]
fn the_engine_selection() {
    use Setting::Number;
    let cases = [
        (false, ABSENT, true),
        (false, Number(1.0), false),
        (false, ON, false),
        (false, Number(0.0), true),
        (false, OFF, true),
        (true, ABSENT, false),
        (true, Number(1.0), false),
    ];
    for (is_stream, custom, reference) in cases {
        let selected = media(is_stream, custom, ABSENT, ABSENT).uses_reference_engine;
        assert_eq!(selected, reference, "{is_stream} {custom:?}");
    }
}

#[test]
fn the_app_config_switch_takes_a_number_or_a_bool() {
    assert!(Setting::Number(1.0).is_on());
    assert!(ON.is_on());
    assert!(!Setting::Number(0.0).is_on());
    assert!(!OFF.is_on());
    assert!(!ABSENT.is_on());
}

#[test]
fn a_scheduled_call() {
    assert_eq!(scheduled_update(true, false), Scheduled::UpdateSummary);
    assert_eq!(scheduled_update(false, false), Scheduled::Join);
    assert_eq!(scheduled_update(false, true), Scheduled::Nothing);
    assert_eq!(scheduled_update(true, true), Scheduled::Nothing);
}

#[test]
fn push_to_talk_press() {
    let opens = (Some(Mute::Held), true);
    assert_eq!(push_to_talk(Press::Speaking, true, true, Some(true), false), opens);
    assert_eq!(push_to_talk(Press::Speaking, true, true, Some(false), false), (None, false));
    assert_eq!(push_to_talk(Press::Speaking, true, true, None, false), (None, false));
    assert_eq!(push_to_talk(Press::Speaking, false, true, Some(true), false), (None, false));
}

#[test]
fn push_to_talk_release() {
    let closes = (Some(Mute::Muted), false);
    assert_eq!(push_to_talk(Press::Waiting, true, false, Some(true), true), closes);
    assert_eq!(push_to_talk(Press::Waiting, false, false, Some(true), true), closes);
    assert_eq!(push_to_talk(Press::Waiting, true, false, Some(true), false), (None, false));
}

#[test]
fn push_to_talk_toggle() {
    let toggle = |connected, muted, can| push_to_talk(Press::Toggle, connected, muted, can, false).0;
    assert_eq!(toggle(true, true, Some(true)), Some(Mute::Unmuted));
    assert_eq!(toggle(true, true, Some(false)), None);
    assert_eq!(toggle(true, false, None), Some(Mute::Muted));
    assert_eq!(toggle(false, true, Some(true)), None);
}

fn level(peer: i64, source: u32, level: f32, has_voice: bool) -> Level {
    Level { peer, source, level, has_voice }
}

fn peers(speakers: &[Speaker]) -> Vec<i64> {
    speakers.iter().map(|speaker| speaker.peer).collect()
}

#[test]
fn a_speaker_who_pauses_stays_for_two_seconds() {
    let quiet = [level(2, 10, 0.0, false)];
    let first = speakers(&[], &[level(2, 10, 0.5, true), level(3, 20, 0.5, false)], 100);
    assert_eq!(peers(&first), [2]);
    let second = speakers(&first, &quiet, 101);
    assert_eq!(peers(&second), [2]);
    assert_eq!(peers(&speakers(&second, &quiet, 102)), [0i64; 0]);
}

#[test]
fn a_speaker_who_is_no_longer_heard_stays_for_three_seconds() {
    let first = speakers(&[], &[level(2, 10, 0.5, true)], 100);
    let second = speakers(&first, &[], 102);
    assert_eq!(peers(&second), [2]);
    assert_eq!(peers(&speakers(&second, &[level(3, 20, 0.1, true)], 103)), [0i64; 0]);
}
