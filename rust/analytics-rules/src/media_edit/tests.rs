use super::*;
use crate::answer as ask;
use crate::journey::tests::{describe, text};

fn call(state: &[u8], event: &[u8]) -> (Vec<u8>, String) {
    let mut message = vec![5, state.len() as u8];
    message.extend_from_slice(state);
    message.extend_from_slice(event);
    let reply = ask(&message).unwrap();
    let length = usize::from(reply[0]);
    (reply[1..=length].to_vec(), describe(&reply[1 + length..]))
}

/// The state after the events, and the effects of the last one as readable text.
fn run(events: &[&[u8]]) -> (Vec<u8>, String) {
    let mut result = call(&[], &[0]);
    for event in events {
        result = call(&result.0, event);
    }
    result
}

fn after(before: &[Vec<u8>], events: &[&[u8]]) -> (Vec<u8>, String) {
    let all: Vec<&[u8]> = before.iter().map(Vec::as_slice).chain(events.iter().copied()).collect();
    run(&all)
}

fn last(before: &[Vec<u8>], event: &[u8]) -> String {
    after(before, &[event]).1
}

fn counted(value: &str) -> Vec<u8> {
    text(0, value).split_off(1)
}

fn begin(entry: &str, mode: &str) -> Vec<u8> {
    [vec![3], counted(entry), counted(mode)].concat()
}

fn token(event: u8, token: u16) -> Vec<u8> {
    [&[event][..], &token.to_le_bytes()].concat()
}

fn failed(token_number: u16) -> Vec<u8> {
    [token(6, token_number), counted("preparation")].concat()
}

fn result(before: u8, result: u8) -> Vec<u8> {
    let mut message = vec![14, before, result];
    if result == 2 {
        message.extend(counted("size_limit"));
    }
    message
}

const REOPEN: &[u8] = &[1];
const SUPERSEDE: &[u8] = &[2];
const END_EDITING: &[u8] = &[10];
const CANCEL_SUBMISSION: &[u8] = &[11];
const CANCEL: &[u8] = &[12];

fn submit(scheduled: bool, allows: bool) -> Vec<u8> {
    vec![9, u8::from(scheduled), u8::from(allows)]
}

fn replaced() -> Vec<Vec<u8>> {
    vec![begin("clipboard", "file"), token(7, 1)]
}

fn submitted(allows: bool) -> Vec<Vec<u8>> {
    [replaced(), vec![submit(false, allows)]].concat()
}

#[test]
fn a_replacement_is_recorded_by_its_entry_and_answers_only_to_its_own_number() {
    for (name, step) in ENTRIES {
        assert_eq!(run(&[&begin(name, "media")]).1, step);
        assert_eq!(run(&[&[vec![4], counted(name)].concat()]).1, format!("{step} granted 0"));
    }
    let chosen = vec![begin("clipboard", "file")];
    assert_eq!(last(&chosen, SUPERSEDE), "supersede_replacement granted 0");
    assert_eq!(run(&[SUPERSEDE]).1, "granted 0");
    assert_eq!(last(&chosen, &begin("attachment", "media")), "attach");
    assert_eq!(last(&chosen, &token(7, 1)), "media_mode=file replacement_count=1 apply_replacement");
    assert_eq!(last(&chosen, &failed(1)), "last_blocker=preparation blocked");
    assert_eq!(last(&chosen, &token(8, 1)), "cancel_selection");
    assert_eq!(last(&[begin("photo_editor", "media")], &token(8, 1)), "cancel_editor");
    for stale in [token(7, 0), token(7, 2), failed(2), token(8, 2)] {
        assert_eq!(last(&chosen, &stale), "");
    }
    assert_eq!(last(&replaced(), &token(7, 1)), "");
    assert_eq!(run(&[&token(7, 0)]).1, "");
}

#[test]
fn applied_replacements_are_counted_in_buckets() {
    let mut state = run(&[]).0;
    for (number, bucket) in [(1, "1"), (2, "2_3"), (3, "2_3"), (4, "4_plus"), (5, "4_plus")] {
        state = call(&state, &begin("drop_target", "media")).0;
        let (next, effects) = call(&state, &token(7, number));
        assert_eq!(effects, format!("media_mode=media replacement_count={bucket} apply_replacement"));
        state = next;
    }
}

#[test]
fn only_an_applied_replacement_with_nothing_pending_is_submitted() {
    assert_eq!(run(&[&submit(false, true)]).1, "discard");
    assert_eq!(last(&[replaced(), vec![begin("clipboard", "media")]].concat(), &submit(false, true)), "discard");
    assert_eq!(last(&replaced(), &submit(true, true)), "scheduled=1 submit granted 0");
    assert_eq!(last(&submitted(true), &submit(false, true)), "");
    assert_eq!(last(&submitted(true), &[5, 0, 0, 0, 0]), "");
    assert_eq!(last(&submitted(true), CANCEL), "");
    assert_eq!(last(&replaced(), CANCEL), "cancel !cancelled");
}

#[test]
fn a_submission_can_be_taken_back_only_while_the_edit_allows_it() {
    assert_eq!(last(&submitted(true), CANCEL_SUBMISSION), "cancel_submission");
    assert_eq!(last(&submitted(true), REOPEN), "supersede_submission");
    assert_eq!(last(&submitted(false), CANCEL_SUBMISSION), "");
    assert_eq!(last(&submitted(false), REOPEN), "");
    assert_eq!(last(&replaced(), CANCEL_SUBMISSION), "");
    assert_eq!(last(&replaced(), REOPEN), "");
    assert_eq!(last(&submitted(true), END_EDITING), "");
    for event in [CANCEL_SUBMISSION, REOPEN] {
        assert_eq!(after(&submitted(true), &[END_EDITING, event]).1, "");
    }
    assert_eq!(last(&replaced(), END_EDITING), "discard");
    let again = after(&submitted(true), &[CANCEL_SUBMISSION, &submit(false, true)]).1;
    assert_eq!(again, "retry_count=1 retry scheduled=0 submit granted 1");
}

#[test]
fn a_result_is_taken_for_the_awaited_submission_only() {
    assert_eq!(last(&submitted(true), &[13, 0]), "granted 0");
    assert_eq!(last(&submitted(true), &[13, 1]), "");
    assert_eq!(last(&replaced(), &[13, 0]), "");
    assert_eq!(last(&submitted(true), &result(0, 0)), "discard");
    assert_eq!(last(&submitted(true), &result(0, 1)), "applied !success");
    assert_eq!(last(&submitted(true), &result(0, 2)), "last_blocker=size_limit rejected granted 0");
    assert_eq!(last(&submitted(false), &result(0, 2)), "last_blocker=size_limit rejected !fail");
    let detached = after(&submitted(true), &[END_EDITING, &result(0, 2)]).1;
    assert_eq!(detached, "last_blocker=size_limit rejected !fail");
    assert_eq!(last(&submitted(true), &result(1, 1)), "");
    assert_eq!(last(&submitted(true), &[16, 0]), "discard");
    assert_eq!(last(&submitted(true), &[16, 1]), "");
    // The journey stays submitted until the rejection is recorded.
    assert_eq!(after(&submitted(true), &[&result(0, 2)]).0[0], SUBMITTING);
    let reopened = [submitted(true), vec![result(0, 2), vec![15]]].concat();
    assert_eq!(after(&reopened, &[]).0[0], EDITING);
    assert_eq!(last(&reopened, &submit(false, true)), "retry_count=1 retry scheduled=0 submit granted 1");
}

#[test]
fn there_are_at_most_256_replacements_and_submissions() {
    let mut state = run(&[]).0;
    for number in 0..=255 {
        assert!(call(&state, SUPERSEDE).1.ends_with("granted 0"), "{number}");
        state = call(&state, &begin("clipboard", "media")).0;
        assert_eq!(call(&state, &[17]).1, format!("granted {number}"));
    }
    assert_eq!(call(&state, SUPERSEDE).1, "discard");
    assert_eq!(call(&state, &[vec![4], counted("clipboard")].concat()).1, "discard");
    let mut state = after(&replaced(), &[]).0;
    for number in 0..=255 {
        let (next, effects) = call(&state, &submit(false, true));
        assert!(effects.ends_with(&format!("submit granted {number}")), "{number}: {effects}");
        state = call(&next, CANCEL_SUBMISSION).0;
    }
    assert_eq!(call(&state, &submit(false, true)).1, "discard");
}

#[test]
fn a_journey_that_ended_takes_nothing_and_a_broken_message_has_no_answer() {
    assert_eq!(call(&[], CANCEL), (Vec::new(), String::new()));
    assert_eq!(call(&[], &token(7, 1)), (Vec::new(), String::new()));
    let state = run(&[]).0;
    let message = |event: &[u8]| ask(&[&[5, state.len() as u8][..], &state, event].concat());
    assert_eq!(message(&[19]), None);
    assert_eq!(message(&[12, 0]), None);
    assert_eq!(message(&begin("unknown", "media")), None);
    assert_eq!(message(&begin("clipboard", "unknown")), None);
    assert_eq!(ask(&[5, 1, EDITING, 12]), None);
}

#[test]
fn what_belongs_to_a_submission_or_to_editing_counts_only_there() {
    // A submitted edit takes no replacement until it is taken back.
    assert_eq!(last(&submitted(true), SUPERSEDE), "");
    assert_eq!(last(&submitted(true), &[vec![4], counted("clipboard")].concat()), "");
    // An edit taken back is edited again: nothing of the submission is left to take back or to answer.
    let back = [submitted(true), vec![CANCEL_SUBMISSION.to_vec()]].concat();
    for event in [REOPEN, CANCEL_SUBMISSION, &result(0, 1), &[13, 0], &[16, 0]] {
        assert_eq!(last(&back, event), "");
    }
    // A pending number that a submitted state can't have is not answered either.
    let mut state = after(&submitted(true), &[]).0;
    state[9] = 1;
    assert_eq!(call(&state, &token(7, 1)).1, "");
}

#[test]
fn a_blocker_or_a_reopening_makes_the_next_submission_a_retry_once() {
    let retried = "retry_count=1 retry scheduled=0 submit granted 0";
    assert_eq!(after(&replaced(), &[&[5, 0, 0, 0, 0], &submit(false, true)]).1, retried);
    let reopened = [submitted(true), vec![REOPEN.to_vec()]].concat();
    let (state, effects) = after(&reopened, &[&submit(false, true)]);
    assert_eq!(effects, "retry_count=1 retry scheduled=0 submit granted 1");
    assert_eq!(state[1] & RETRY_PENDING, 0);
}

#[test]
fn a_replacement_that_failed_or_was_left_is_no_longer_pending() {
    let chosen = [replaced(), vec![begin("clipboard", "media")]].concat();
    for event in [failed(2), token(8, 2)] {
        let effects = after(&chosen, &[&event, &submit(false, true)]).1;
        assert!(effects.ends_with("submit granted 0"), "{effects}");
    }
}

#[test]
fn the_newest_numbers_are_told_once_there_are_any() {
    for event in [17, 18] {
        assert_eq!(run(&[&[event]]).1, "");
    }
    let two = [submitted(true), vec![REOPEN.to_vec(), begin("clipboard", "media")]].concat();
    assert_eq!(last(&two, &[17]), "granted 1");
    assert_eq!(last(&two, &[18]), "granted 0");
    let again = [two, vec![token(7, 2), submit(false, true)]].concat();
    assert_eq!(last(&again, &[18]), "granted 1");
}

#[test]
fn a_replacement_refused_at_once_takes_a_number_too() {
    let refused = [vec![4], counted("clipboard")].concat();
    assert_eq!(run(&[&refused, &[17]]).1, "granted 0");
    assert_eq!(run(&[&refused, &refused, &[17]]).1, "granted 1");
}
