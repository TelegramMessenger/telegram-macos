use super::*;
use crate::answer as ask;
use crate::journey::tests::{describe, text};

fn call(state: &[u8], event: &[u8]) -> (Vec<u8>, String) {
    let mut message = vec![6, state.len() as u8];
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

fn selected(negative: u8, count: u8) -> Vec<u8> {
    [vec![1, negative, count], counted("file")].concat()
}

fn begin(parts: u16) -> Vec<u8> {
    let [low, high] = parts.to_le_bytes();
    [vec![9, 1, 0, low, high], counted("enter")].concat()
}

fn group(part: u16, count: u8) -> Vec<u8> {
    let [low, high] = part.to_le_bytes();
    vec![13, low, high, count]
}

fn result(part: u16, result: &str) -> Vec<u8> {
    let [low, high] = part.to_le_bytes();
    [vec![14, low, high], counted(result)].concat()
}

const PREPARE: &[u8] = &[2];
const PREVIEW: &[u8] = &[3];
const RETRY: &[u8] = &[6];
const RETRY_BLOCKED: &[u8] = &[8];
const CANCEL: &[u8] = &[10];
const ASKED: &[u8] = &[12];
const SELECTED: &[u8] = &[15];

fn ready() -> Vec<Vec<u8>> {
    vec![selected(0, 1), SELECTED.to_vec()]
}

fn submitted(parts: u16) -> Vec<Vec<u8>> {
    [ready(), vec![begin(parts)]].concat()
}

#[test]
fn a_selection_says_how_many_and_in_which_mode() {
    for (count, bucket) in [
        (1, "1"),
        (2, "2_5"),
        (5, "2_5"),
        (6, "6_20"),
        (20, "6_20"),
        (21, "21_100"),
        (100, "21_100"),
        (101, "101_plus"),
    ] {
        let effects = run(&[&selected(0, count)]).1;
        assert_eq!(effects, format!("attachment_count={bucket} media_mode=file acquired granted 0"));
    }
    assert_eq!(run(&[&selected(0, 0)]).1, "attachment_count=0 media_mode=file");
    assert_eq!(run(&[&selected(1, 0)]).1, "discard");
    assert_eq!(run(&[&selected(0, 0)]).0[0], ACQUIRING);
    // Nothing is ready while the steps of a selection are being recorded.
    assert_eq!(run(&[&selected(0, 1)]).0[0], ACQUIRING);
    assert_eq!(run(&[&selected(0, 1), &begin(1)]).1, "");
    assert_eq!(run(&[&selected(0, 1), PREPARE, SELECTED]).0[0], READY);
    assert_eq!(last(&submitted(1), &selected(1, 0)), "");
}

#[test]
fn a_preview_and_a_submission_need_attachments() {
    assert_eq!(run(&[PREPARE]).1, "prepare");
    assert_eq!(run(&[PREVIEW]).1, "");
    assert_eq!(run(&[&begin(1)]).1, "");
    assert_eq!(last(&ready(), PREVIEW), "preview");
    assert_eq!(after(&ready(), &[&selected(0, 0), PREVIEW]).1, "");
    assert_eq!(after(&ready(), &[&selected(0, 0), &begin(1)]).1, "");
    assert_eq!(after(&ready(), &[PREPARE, &begin(1)]).1, "");
    assert_eq!(
        after(&ready(), &[PREPARE, PREVIEW, &begin(1)]).1,
        "submit_via=enter scheduled=1 silent=0 submit granted 0"
    );
    let [low, high] = 3u16.to_le_bytes();
    let from_menu = [vec![9, 0, 1, low, high], counted("send_menu")].concat();
    assert_eq!(last(&ready(), &from_menu), "submit_via=send_menu scheduled=0 silent=1 submit granted 0");
    assert_eq!(last(&ready(), &begin(0)), "discard");
    assert_eq!(last(&ready(), &begin(257)), "discard");
    assert!(last(&ready(), &begin(256)).ends_with("granted 0"));
    assert_eq!(last(&submitted(1), &begin(1)), "");
}

#[test]
fn only_the_listed_steps_are_recorded_by_name() {
    let named = "add_paste add_drop add_picker add_paste_unchanged add_drop_unchanged remove_media reorder_media \
        open_cover_picker cancel_cover_picker apply_cover remove_cover open_price apply_price cancel_price remove_price \
        open_effect_premium open_editor apply_editor cancel_editor select_grouped select_ungrouped toggle_spoiler \
        open_schedule cancel_schedule open_confirmation cancel_confirmation";
    for step in named.split_whitespace() {
        assert_eq!(run(&[&text(4, step)]).1, step);
    }
    for (step, mode) in [("select_media", "media"), ("select_file", "file"), ("select_archive", "archive")] {
        assert_eq!(run(&[&text(4, step)]).1, format!("media_mode={mode} {step}"));
    }
    for step in
        ["acquire", "acquired", "prepare", "preview", "blocked", "retry", "submit", "accepted", "cancel", "close"]
    {
        assert_eq!(run(&[&text(4, step)]).1, "", "{step}");
    }
    assert_eq!(last(&submitted(1), &text(4, "add_paste")), "");
}

#[test]
fn a_blocked_submission_is_retried_once() {
    assert_eq!(run(&[&text(5, "permission")]).1, "last_blocker=permission blocked");
    assert_eq!(run(&[&text(5, "permission"), RETRY_BLOCKED]).1, "");
    assert_eq!(run(&[&text(7, "slow_mode")]).1, "last_blocker=slow_mode blocked");
    let blocked = vec![text(7, "slow_mode")];
    assert_eq!(last(&blocked, RETRY_BLOCKED), "retry_count=1 retry");
    assert_eq!(after(&blocked, &[RETRY_BLOCKED, RETRY_BLOCKED]).1, "");
    assert_eq!(after(&blocked, &[RETRY, RETRY_BLOCKED]).1, "");
    assert_eq!(run(&[RETRY, RETRY, RETRY, RETRY, RETRY]).1, "retry_count=4_plus retry");
    assert_eq!(run(&[RETRY, RETRY]).1, "retry_count=2_3 retry");
    let sent = [ready(), vec![text(7, "slow_mode"), begin(1)]].concat();
    assert_eq!(after(&sent, &[]).0[1], 0);
    for event in [RETRY, RETRY_BLOCKED, &text(5, "permission"), &text(7, "permission")] {
        assert_eq!(last(&sent, event), "");
    }
}

#[test]
fn an_edit_is_cancelled_or_failed_and_a_submission_is_not() {
    assert_eq!(run(&[CANCEL]).1, "cancel !cancelled");
    assert_eq!(run(&[&text(11, "size_limit")]).1, "last_blocker=size_limit blocked !fail");
    assert_eq!(last(&submitted(1), CANCEL), "");
    assert_eq!(last(&submitted(1), &text(11, "size_limit")), "");
    assert_eq!(last(&submitted(1), PREPARE), "");
    assert_eq!(last(&submitted(1), PREVIEW), "");
    assert_eq!(last(&submitted(1), ASKED), "granted 0");
    assert_eq!(last(&ready(), ASKED), "");
}

#[test]
fn the_results_of_all_parts_make_the_result() {
    const FAILED: &str = "last_blocker=enqueue_rejected";
    let outcome = |results: &[&str]| {
        let mut events = submitted(results.len() as u16);
        events.extend(results.iter().enumerate().map(|(part, name)| result(part as u16, name)));
        after(&events, &[]).1
    };
    assert_eq!(outcome(&["accepted"]), "submission_result=accepted accepted !success");
    assert_eq!(outcome(&["skipped", "accepted"]), "submission_result=accepted accepted !success");
    assert_eq!(outcome(&["rejected", "skipped"]), format!("submission_result=rejected {FAILED} rejected !fail"));
    let partial = format!("submission_result=partially_accepted {FAILED} partially_accepted !fail");
    assert_eq!(outcome(&["accepted", "rejected"]), partial);
    assert_eq!(outcome(&["partially_accepted"]), partial);
    assert_eq!(outcome(&["rejected", "partially_accepted"]), partial);
    assert_eq!(outcome(&["skipped", "skipped"]), "discard");
    assert_eq!(outcome(&["accepted", ""]), "discard");
}

#[test]
fn a_part_has_one_result() {
    let first = [submitted(9), vec![result(8, "rejected")]].concat();
    for event in [result(8, "accepted"), result(8, ""), group(8, 1)] {
        assert_eq!(last(&first, &event), "");
    }
    assert_eq!(last(&first, &result(9, "accepted")), "discard");
    assert_eq!(last(&ready(), &result(0, "accepted")), "");
    let all: Vec<_> = (0..256).map(|part| result(part, "accepted")).collect();
    let (state, effects) = after(&[submitted(256), all[..255].to_vec()].concat(), &[]);
    assert_eq!((state.len(), &state[4..8], effects.as_str()), (41, &[0, 1, 255, 0][..], ""));
    assert_eq!(call(&state, &all[255]).1, "submission_result=accepted accepted !success");
}

#[test]
fn a_group_is_collected_for_one_or_two_messages() {
    for count in [1, 2] {
        assert_eq!(last(&submitted(2), &group(1, count)), "granted 0");
    }
    assert_eq!(last(&submitted(2), &group(1, 3)), "discard");
    assert_eq!(last(&submitted(2), &group(1, 0)), "");
    assert_eq!(last(&submitted(2), &group(2, 1)), "");
    assert_eq!(last(&submitted(2), &group(2, 3)), "");
    assert_eq!(last(&ready(), &group(0, 1)), "");
    assert_eq!(last(&submitted(1), &group(0, 0)), "discard");
    let skipped = [submitted(2), vec![group(1, 0)]].concat();
    assert_eq!(last(&skipped, &group(1, 1)), "");
    assert_eq!(last(&skipped, &result(0, "accepted")), "submission_result=accepted accepted !success");
}

#[test]
fn an_ended_journey_only_starts() {
    assert_eq!(call(&[], &[10]), (Vec::new(), String::new()));
    assert_eq!(call(&[], &group(0, 1)), (Vec::new(), String::new()));
    assert_eq!(call(&[], &[0]).0, [ACQUIRING, 0, 0, 0, 0, 0, 0, 0, 0]);
}

#[test]
fn a_message_that_cannot_be_read_has_no_answer() {
    let state = run(&[]).0;
    let head = |tail: &[u8]| [&[6, state.len() as u8][..], &state, tail].concat();
    assert_eq!(ask(&head(&[16])), None);
    assert_eq!(ask(&head(&[2, 0])), None);
    assert_eq!(ask(&[6, 1, 9, 2]), None);
    assert_eq!(ask(&[6, 10, SUBMITTING, 0, 0, 1, 9, 0, 0, 0, 0, 0, 2]), None);
    let mut unknown = [6, 10].to_vec();
    unknown.extend([SUBMITTING, 0, 0, 1, 1, 0, 0, 0, 0, 0]);
    unknown.extend(result(0, "maybe"));
    assert_eq!(ask(&unknown), None);
}

#[test]
fn a_submission_begun_while_a_selection_was_recorded_is_forgotten_by_its_end() {
    let again = [submitted(9), vec![result(8, "accepted"), SELECTED.to_vec()]].concat();
    assert_eq!(after(&again, &[]).0[0], READY);
    assert_eq!(last(&again, &group(0, 1)), "");
    assert_eq!(last(&again, &result(0, "accepted")), "");
    // The next submission goes on from the results there are.
    let next = [again, vec![begin(2)]].concat();
    assert_eq!(after(&next, &[]).0.len(), 11);
    assert_eq!(last(&next, &result(0, "accepted")), "submission_result=accepted accepted !success");
}
