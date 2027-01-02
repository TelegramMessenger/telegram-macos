use super::*;
use crate::answer as ask;

/// The state after the events, and the effects of the last one as readable text.
fn run(voice: bool, locked: bool, events: &[&[u8]]) -> (Vec<u8>, String) {
    let mut state = Vec::new();
    let mut last = String::new();
    let start = [0, u8::from(voice), u8::from(locked)];
    for event in std::iter::once(&start[..]).chain(events.iter().copied()) {
        let mut message = vec![3, state.len() as u8];
        message.extend_from_slice(&state);
        message.extend_from_slice(event);
        let reply = ask(&message).unwrap();
        let length = usize::from(reply[0]);
        state = reply[1..=length].to_vec();
        last = describe(&reply[1 + length..]);
    }
    (state, last)
}

fn describe(mut bytes: &[u8]) -> String {
    fn byte(bytes: &mut &[u8]) -> u8 {
        let (first, rest) = bytes.split_first().unwrap();
        *bytes = rest;
        *first
    }
    fn name<'a>(bytes: &mut &'a [u8]) -> &'a str {
        let length = usize::from(byte(bytes));
        let (name, rest) = bytes.split_at(length);
        *bytes = rest;
        std::str::from_utf8(name).unwrap()
    }
    let mut out = Vec::new();
    while !bytes.is_empty() {
        out.push(match byte(&mut bytes) {
            SET => {
                let key = name(&mut bytes);
                match byte(&mut bytes) {
                    0 => format!("{key}=nil"),
                    1 => format!("{key}={}", byte(&mut bytes)),
                    _ => format!("{key}={}", name(&mut bytes)),
                }
            }
            STEP => name(&mut bytes).to_owned(),
            FINISH => format!("!{}", name(&mut bytes)),
            DISCARD => "discard".to_owned(),
            _ => format!("granted {}", byte(&mut bytes)),
        });
    }
    out.join(" ")
}

fn text(event: u8, text: &str) -> Vec<u8> {
    let mut message = vec![event];
    message.extend_from_slice(&(text.len() as u32).to_le_bytes());
    message.extend_from_slice(text.as_bytes());
    message
}

fn last(voice: bool, events: &[&[u8]]) -> String {
    run(voice, false, events).1
}

const STARTED: &[u8] = &[2];
const LOCK: &[u8] = &[3];
const PAUSE: &[u8] = &[4];
const REVIEW: &[u8] = &[5];

#[test]
fn a_recording_starts_once_locks_once_and_reviews_once() {
    assert_eq!(run(true, false, &[]).0, [ATTEMPT, VOICE]);
    assert_eq!(run(false, true, &[]).0, [ATTEMPT, LOCKED]);
    assert_eq!(last(true, &[&[1, 1]]), "permission_granted");
    assert_eq!(last(true, &[&[1, 0]]), "permission_denied");
    assert_eq!(last(true, &[STARTED, &[1, 1]]), "");
    assert_eq!(last(true, &[STARTED]), "start");
    assert_eq!(last(true, &[STARTED, STARTED]), "");
    assert_eq!(last(true, &[LOCK]), "");
    assert_eq!(last(true, &[STARTED, LOCK]), "lock");
    assert_eq!(last(true, &[STARTED, LOCK, LOCK]), "");
    assert_eq!(run(true, true, &[STARTED, LOCK]).1, "");
    assert_eq!(last(true, &[PAUSE]), "");
    assert_eq!(last(true, &[STARTED, REVIEW]), "");
    assert_eq!(last(true, &[STARTED, PAUSE, REVIEW]), "review");
    assert_eq!(last(true, &[STARTED, PAUSE, REVIEW, REVIEW]), "");
    assert_eq!(last(true, &[STARTED, &[9]]), "");
    assert_eq!(last(true, &[STARTED, PAUSE, REVIEW, &[9]]), "resume");
    assert_eq!(last(true, &[STARTED, PAUSE, REVIEW, &[9], PAUSE, &[8]]), "");
}

#[test]
fn a_trim_is_recorded_once_and_only_when_committed_after_a_change() {
    let reviewed: [&[u8]; 3] = [STARTED, PAUSE, REVIEW];
    let after = |rest: &[&'static [u8]]| last(true, &[&reviewed[..], rest].concat());
    assert_eq!(last(true, &[STARTED, PAUSE, &[6]]), "");
    assert_eq!(after(&[&[6]]), "granted 0");
    assert_eq!(after(&[&[7, 1, 0], &[6]]), "granted 1");
    assert_eq!(after(&[&[7, 1, 0]]), "");
    assert_eq!(after(&[&[7, 1, 1]]), "trim");
    assert_eq!(after(&[&[7, 0, 1]]), "");
    assert_eq!(after(&[&[7, 1, 0], &[7, 1, 1], &[6]]), "granted 0");
    assert_eq!(after(&[&[7, 1, 0], PAUSE, &[6]]), "granted 1");
    assert_eq!(after(&[&[7, 1, 0], &[9], PAUSE, REVIEW, &[6]]), "granted 0");
    assert_eq!(after(&[&[8]]), "trim");
    assert_eq!(last(true, &[STARTED, &[7, 1, 1]]), "");
}

#[test]
fn one_time_and_transcription() {
    assert_eq!(last(true, &[&[10, 1]]), "");
    assert_eq!(last(true, &[STARTED, &[10, 0]]), "");
    assert_eq!(last(true, &[STARTED, &[10, 1]]), "one_time=1 one_time_on");
    assert_eq!(last(true, &[STARTED, &[10, 1], &[10, 1]]), "");
    assert_eq!(last(true, &[STARTED, &[10, 1], PAUSE, &[10, 0]]), "one_time=0 one_time_off");
    assert_eq!(last(false, &[STARTED, &[11]]), "");
    assert_eq!(last(true, &[&[11]]), "");
    assert_eq!(last(true, &[STARTED, &[11]]), "one_time=nil transcribe");
    assert_eq!(run(true, false, &[STARTED, &[10, 1], &[11]]).0, [TRANSCRIBING, VOICE]);
    assert_eq!(last(true, &[STARTED, &[12]]), "");
    assert_eq!(last(true, &[STARTED, &[11], &[12]]), "result=draft_inserted draft_inserted !success");
    assert_eq!(last(true, &[STARTED, &[11], &[1, 1]]), "permission_granted");
}

#[test]
fn delivery_steps_blockers_and_the_ways_out() {
    let schedule = text(13, "open_schedule");
    let confirm = text(13, "open_confirmation");
    assert_eq!(last(true, &[&schedule]), "");
    assert_eq!(last(true, &[&confirm]), "open_confirmation");
    assert_eq!(last(true, &[STARTED, &schedule]), "open_schedule");
    assert_eq!(last(true, &[STARTED, &text(13, "submit")]), "");
    let blocked = text(14, "slow_mode");
    let fail = text(15, "preparation");
    assert_eq!(last(true, &[&blocked]), "last_blocker=slow_mode blocked");
    assert_eq!(last(true, &[&fail]), "last_blocker=preparation blocked !fail");
    assert_eq!(last(true, &[&[16]]), "cancel !cancelled");
    let send = text(17, "send_control");
    for closed in [schedule, confirm, blocked, vec![16], send.clone()] {
        assert_eq!(last(true, &[STARTED, &send, &closed]), "", "{closed:?}");
    }
    assert_eq!(last(true, &[STARTED, &send, &fail]), "last_blocker=preparation blocked !fail");
}

#[test]
fn a_submission_goes_through_preparation_to_one_result() {
    let send = text(17, "send_control");
    assert_eq!(last(true, &[&send]), "");
    assert_eq!(
        last(true, &[STARTED, &[10, 1], &send]),
        "submit_via=send_control one_time=1 prepare_submission granted 0"
    );
    assert_eq!(
        last(true, &[STARTED, &[11], &send]),
        "submit_via=send_control one_time=nil prepare_submission granted 0"
    );
    let limit = text(17, "duration_limit");
    assert_eq!(last(true, &[STARTED, &limit]), "");
    assert_eq!(last(false, &[STARTED, PAUSE, &limit]), "");
    assert!(last(false, &[STARTED, &limit]).starts_with("submit_via=duration_limit"));
    assert_eq!(last(true, &[STARTED, &[18, 1]]), "");
    assert_eq!(last(true, &[STARTED, &send, &[18, 1]]), "scheduled=1 submit granted 0");
    let prepared = |event: &[u8]| last(true, &[STARTED, &send, event]);
    assert_eq!(prepared(&text(19, "open_schedule")), "open_schedule");
    assert_eq!(prepared(&text(19, "cancel_confirmation")), "cancel_confirmation");
    assert_eq!(prepared(&text(19, "lock")), "");
    assert_eq!(prepared(&[20]), "cancel !cancelled");
    assert_eq!(prepared(&text(21, "preparation")), "last_blocker=preparation blocked !fail");
    assert_eq!(prepared(&[22]), "discard");
    assert_eq!(prepared(&[23]), "");
    for event in [&[20][..], &[22], &text(19, "open_schedule"), &text(21, "preparation")] {
        assert_eq!(last(true, &[STARTED, event]), "", "{event:?}");
    }
    let result = |transcribe: bool, event: &[u8]| {
        let first: &[u8] = if transcribe { &[11] } else { PAUSE };
        last(true, &[STARTED, first, &send, &[18, 0], event])
    };
    assert_eq!(result(false, &[23]), format!("granted {SUBMITTING_MEDIA}"));
    assert_eq!(result(true, &[23]), format!("granted {SUBMITTING_TEXT}"));
    assert_eq!(result(false, &[24, SUBMITTING_MEDIA, 1]), "result=media_accepted accepted !success");
    assert_eq!(result(true, &[24, SUBMITTING_TEXT, 1]), "result=text_accepted accepted !success");
    assert_eq!(result(false, &[24, SUBMITTING_MEDIA, 2]), "discard");
    assert_eq!(
        result(true, &[24, SUBMITTING_TEXT, 2]),
        "result=text_partially_accepted last_blocker=enqueue_rejected partially_accepted !fail"
    );
    assert_eq!(
        result(false, &[24, SUBMITTING_MEDIA, 3]),
        "result=rejected last_blocker=enqueue_rejected rejected !fail"
    );
    assert_eq!(result(false, &[24, SUBMITTING_MEDIA, 0]), "discard");
    assert_eq!(result(false, &[24, SUBMITTING_TEXT, 1]), "");
    assert_eq!(result(false, &[16]), "");
    assert_eq!(result(false, &[22]), "");
}

#[test]
fn nothing_answers_an_ended_journey_and_unreadable_messages_get_no_answer() {
    assert_eq!(ask(&[3, 0, 2]), Some(vec![0]));
    assert_eq!(ask(&[3, 0, 24, 7, 1]), Some(vec![0]));
    for message in [&[3][..], &[3, 2, 1], &[3, 2, 9, 0, 2], &[3, 2, 1, 1, 99], &[3, 2, 1, 1, 1], &[3, 2, 1, 1, 2, 0]] {
        assert_eq!(ask(message), None, "{message:?}");
    }
}
