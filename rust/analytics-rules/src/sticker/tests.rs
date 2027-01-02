use super::*;
use crate::answer as ask;
use crate::journey::tests::{describe, text};

fn call(state: &[u8], event: &[u8]) -> (Vec<u8>, String) {
    let mut message = vec![4, state.len() as u8];
    message.extend_from_slice(state);
    message.extend_from_slice(event);
    let reply = ask(&message).unwrap();
    let length = usize::from(reply[0]);
    (reply[1..=length].to_vec(), describe(&reply[1 + length..]))
}

/// The state after the events, and the effects of the last one as readable text.
fn run(entry: &str, events: &[&[u8]]) -> (Vec<u8>, String) {
    let mut result = call(&[], &text(0, entry));
    for event in events {
        result = call(&result.0, event);
    }
    result
}

fn last(entry: &str, events: &[&[u8]]) -> String {
    run(entry, events).1
}

fn with(event: u8, before: u8, rest: &[u8]) -> Vec<u8> {
    let mut message = vec![event, before];
    message.extend_from_slice(rest);
    message
}

fn counted(value: &str) -> Vec<u8> {
    text(0, value).split_off(1)
}

const IMAGE: &[u8] = &[1];
const EDITOR: &[u8] = &[2];
const STICKER: &[u8] = &[4];
const ACCEPT_NAME: &[u8] = &[7];
const CANCEL_NAME: &[u8] = &[8];
const PREPARE: &[u8] = &[11];
const SUBMIT: &[u8] = &[15];
const CANCEL: &[u8] = &[24];
const END_INTERACTION: &[u8] = &[25];
const END_EDITOR: &[u8] = &[26];

fn applied() -> Vec<u8> {
    text(3, "cutout")
}

fn ready(destination: &str) -> Vec<Vec<u8>> {
    vec![IMAGE.to_vec(), EDITOR.to_vec(), applied(), text(5, destination)]
}

fn after(entry: &str, before: &[Vec<u8>], events: &[&[u8]]) -> (Vec<u8>, String) {
    let all: Vec<&[u8]> = before.iter().map(Vec::as_slice).chain(events.iter().copied()).collect();
    run(entry, &all)
}

#[test]
fn every_entry_starts_at_its_own_picker_with_its_destination() {
    assert_eq!(last("composer_create", &[]), "open_image_picker destination=nil");
    assert_eq!(last("pack_add_image", &[]), "open_image_picker destination=existing_pack");
    assert_eq!(last("pack_add_existing", &[]), "open_sticker_picker destination=existing_pack");
    assert_eq!(last("pack_replace", &[]), "open_image_picker destination=replacement");
    assert_eq!(last("pack_rename", &[]), "open_name destination=rename");
    assert_eq!(run("composer_create", &[]).0, [ACQUIRING_IMAGE, COMPOSER_CREATE, NONE, 0, 0, 0]);
}

#[test]
fn an_image_is_edited_and_a_ready_one_is_edited_again_unless_the_entry_has_no_editor() {
    assert_eq!(last("composer_create", &[IMAGE]), "image_selected");
    assert_eq!(last("composer_create", &[IMAGE, IMAGE]), "");
    assert_eq!(last("composer_create", &[EDITOR]), "");
    assert_eq!(last("composer_create", &[IMAGE, EDITOR]), "open_editor");
    assert_eq!(last("composer_create", &[IMAGE, &applied()]), "");
    assert_eq!(last("composer_create", &[IMAGE, EDITOR, &applied()]), "image_mode=cutout apply_editor");
    assert_eq!(last("composer_create", &[IMAGE, EDITOR, &applied(), EDITOR]), "open_editor");
    assert_eq!(last("composer_create", &[IMAGE, EDITOR, &applied(), &applied()]), "image_mode=cutout apply_editor");
    assert_eq!(last("composer_create", &[STICKER]), "");
    assert_eq!(last("pack_add_existing", &[STICKER]), "sticker_selected");
    assert_eq!(last("pack_add_existing", &[STICKER, EDITOR]), "");
    assert_eq!(last("pack_add_existing", &[STICKER, &applied()]), "");
    assert_eq!(run("pack_rename", &[ACCEPT_NAME, EDITOR]).1, "");
    assert_eq!(run("pack_rename", &[ACCEPT_NAME, &applied()]).1, "");
}

#[test]
fn only_a_new_sticker_chooses_where_it_goes() {
    assert_eq!(after("composer_create", &ready("send"), &[]).1, "destination=send choose_destination granted 0");
    assert_eq!(after("composer_create", &ready("send"), &[&text(5, "send")]).1, "granted 0");
    for refused in ["replacement", "rename"] {
        assert_eq!(after("composer_create", &ready(refused), &[]).1, "");
    }
    assert_eq!(last("composer_create", &[IMAGE, &text(5, "send")]), "");
    assert_eq!(last("pack_add_existing", &[STICKER, &text(5, "send")]), "");
    assert_eq!(after("composer_create", &ready("new_pack"), &[&text(6, "new_pack")]).1, "open_name");
    assert_eq!(after("composer_create", &ready("send"), &[&text(6, "send")]).1, "");
    assert_eq!(last("composer_create", &[IMAGE, &text(6, "new_pack")]), "");
}

#[test]
fn a_name_is_accepted_or_taken_back_and_a_rename_is_cancelled_with_it() {
    let naming = [ready("new_pack"), vec![text(6, "new_pack")]].concat();
    assert_eq!(after("composer_create", &naming, &[ACCEPT_NAME]).1, "accept_name");
    let (state, effects) = after("composer_create", &naming, &[CANCEL_NAME]);
    assert_eq!((state[0], state[2], effects.as_str()), (READY, NONE, "destination=nil cancel_name"));
    assert_eq!(last("pack_rename", &[CANCEL_NAME]), "cancel !cancelled");
    assert_eq!(last("composer_create", &[ACCEPT_NAME]), "");
    assert_eq!(last("composer_create", &[CANCEL_NAME]), "");
}

#[test]
fn a_blocker_cancel_or_end_counts_only_where_the_journey_can_still_take_it() {
    let preparing_send = [ready("send"), vec![PREPARE.to_vec()]].concat();
    let submitting = [ready("favorites"), vec![SUBMIT.to_vec()]].concat();
    let blocked = text(9, "preparation");
    let failed = text(10, "preparation");
    assert_eq!(last("composer_create", &[&blocked]), "last_blocker=preparation blocked");
    assert_eq!(last("composer_create", &[&failed]), "last_blocker=preparation blocked !fail");
    assert_eq!(after("composer_create", &preparing_send, &[&blocked]).1, "last_blocker=preparation blocked");
    assert_eq!(after("composer_create", &preparing_send, &[CANCEL]).1, "cancel !cancelled");
    for event in [&blocked[..], &failed, CANCEL, END_INTERACTION, END_EDITOR] {
        assert_eq!(after("composer_create", &submitting, &[event]).1, "");
    }
    assert_eq!(last("composer_create", &[END_INTERACTION]), "discard");
    assert_eq!(last("composer_create", &[END_EDITOR]), "discard");
    assert_eq!(last("pack_rename", &[END_INTERACTION]), "discard");
    assert_eq!(last("pack_rename", &[END_EDITOR]), "");
    for event in [END_INTERACTION, END_EDITOR] {
        assert_eq!(after("composer_create", &preparing_send, &[event]).1, "");
    }
}

#[test]
fn a_send_is_prepared_once_and_its_request_speaks_only_for_its_own_attempt() {
    assert_eq!(after("composer_create", &ready("favorites"), &[PREPARE]).1, "");
    assert_eq!(last("composer_create", &[PREPARE]), "");
    let prepared = [ready("send"), vec![PREPARE.to_vec()]].concat();
    assert_eq!(after("composer_create", &prepared, &[]).1, "prepare_send granted 0");
    assert_eq!(after("composer_create", &prepared, &[PREPARE]).1, "");
    assert_eq!(after("composer_create", &prepared, &[&[12]]).1, "granted 0");
    assert_eq!(after("composer_create", &ready("send"), &[&[12]]).1, "");
    let schedule = counted("open_schedule");
    let other = counted("retry");
    assert_eq!(after("composer_create", &prepared, &[&with(13, 0, &schedule)]).1, "open_schedule");
    assert_eq!(after("composer_create", &prepared, &[&with(13, 1, &schedule)]).1, "");
    assert_eq!(after("composer_create", &prepared, &[&with(13, 0, &other)]).1, "");
    assert_eq!(after("composer_create", &prepared, &[&with(17, 0, &[])]).1, "cancel !cancelled");
    let full = counted("slow_mode");
    assert_eq!(after("composer_create", &prepared, &[&with(18, 0, &full)]).1, "last_blocker=slow_mode blocked !fail");
    assert_eq!(after("composer_create", &prepared, &[&with(19, 0, &[])]).1, "discard");
    for event in [17, 19] {
        assert_eq!(after("composer_create", &prepared, &[&with(event, 1, &[])]).1, "");
    }
    assert_eq!(after("composer_create", &prepared, &[&with(18, 1, &full)]).1, "");
    assert_eq!(after("composer_create", &prepared, &[&with(20, 0, &[])]).1, "granted 0");
    assert_eq!(after("composer_create", &prepared, &[&with(20, 1, &[])]).1, "");
    let committed = with(14, 0, &[1, 0]);
    let (state, effects) = after("composer_create", &prepared, &[&committed]);
    assert_eq!((state[0], effects.as_str()), (SUBMITTING, "scheduled=1 silent=0 submit granted 0"));
    assert_eq!(after("composer_create", &prepared, &[&with(14, 1, &[1, 0])]).1, "");
    assert_eq!(after("composer_create", &prepared, &[&committed, &with(20, 0, &[])]).1, "granted 0");
    assert_eq!(after("composer_create", &prepared, &[&committed, &[16]]).1, "granted 0");
}

#[test]
fn nothing_is_sent_without_a_destination_or_by_a_request_that_was_not_prepared() {
    let naming = [ready("new_pack"), vec![text(6, "new_pack")]].concat();
    assert_eq!(after("composer_create", &naming, &[CANCEL_NAME, SUBMIT]).1, "");
    let schedule = counted("open_schedule");
    for event in [with(13, 0, &schedule), with(14, 0, &[1, 1]), with(17, 0, &[]), with(19, 0, &[]), with(20, 0, &[])] {
        assert_eq!(after("composer_create", &ready("send"), &[&event]).1, "");
    }
}

#[test]
fn a_result_is_taken_once_for_the_awaited_submission_and_a_retry_is_counted() {
    assert_eq!(after("composer_create", &ready("send"), &[SUBMIT]).1, "");
    assert_eq!(last("composer_create", &[SUBMIT]), "");
    let submitted = [ready("favorites"), vec![SUBMIT.to_vec()]].concat();
    assert_eq!(after("composer_create", &submitted, &[]).1, "submit granted 0");
    assert_eq!(after("composer_create", &submitted, &[SUBMIT]).1, "");
    assert_eq!(after("composer_create", &ready("favorites"), &[&[16]]).1, "");
    assert_eq!(after("composer_create", &submitted, &[&with(21, 0, &[])]).1, "granted 0");
    assert_eq!(after("composer_create", &submitted, &[&with(21, 1, &[])]).1, "");
    let limit = counted("pack_limit");
    let answered = |result: u8| after("composer_create", &submitted, &[&with(22, 0, &[result])]).1;
    assert_eq!(answered(0), "discard");
    assert_eq!(answered(1), "accepted !success");
    let rejected = |result: u8| [vec![22, 0, result], limit.clone()].concat();
    assert_eq!(after("composer_create", &submitted, &[&rejected(3)]).1, "last_blocker=pack_limit rejected !fail");
    assert_eq!(after("composer_create", &submitted, &[&with(22, 1, &[1])]).1, "");
    assert_eq!(after("composer_create", &submitted, &[&with(23, 0, &[])]).1, "discard");
    assert_eq!(after("composer_create", &submitted, &[&with(23, 1, &[])]).1, "");

    let (mut state, effects) = after("composer_create", &submitted, &[&rejected(2)]);
    assert_eq!((state[0], effects.as_str()), (READY, "last_blocker=pack_limit rejected"));
    for (attempt, bucket) in [(1, "1"), (2, "2_3"), (3, "2_3"), (4, "4_plus"), (5, "4_plus")] {
        let (next, effects) = call(&state, SUBMIT);
        assert_eq!(effects, format!("retry_count={bucket} retry submit granted 0"));
        assert_eq!(call(&next, &[16]).1, format!("granted {attempt}"));
        // The retry is used up, and no more than four are told apart.
        assert_eq!((next[3], next[4]), (attempt.min(4), SUBMITTED));
        state = call(&next, &[vec![22, attempt, 2], limit.clone()].concat()).0;
        // The answered submission says nothing any more.
        for stale in [with(21, attempt, &[]), with(22, attempt, &[1]), with(23, attempt, &[]), with(20, attempt, &[])] {
            assert_eq!(call(&state, &stale).1, "");
        }
    }
}

#[test]
fn there_are_at_most_256_submissions() {
    let submitted = [ready("favorites"), vec![SUBMIT.to_vec()]].concat();
    let mut state = after("composer_create", &submitted, &[]).0;
    let busy = [vec![2], counted("request_failed")].concat();
    for before in 0..=255 {
        state = call(&state, &[vec![22, before], busy.clone()].concat()).0;
        let (next, effects) = call(&state, SUBMIT);
        if before == 255 {
            assert_eq!(effects, "discard");
        } else {
            assert!(effects.ends_with("submit granted 0"), "{before}: {effects}");
        }
        state = next;
    }
    let mut send = after("composer_create", &ready("send"), &[]).0;
    (send[4], send[5]) = (SUBMITTED, 254);
    assert_eq!(call(&send, PREPARE).1, "prepare_send granted 0");
    send[5] = 255;
    assert_eq!(call(&send, PREPARE).1, "discard");
}

#[test]
fn a_journey_that_ended_takes_nothing_and_a_broken_message_has_no_answer() {
    assert_eq!(call(&[], CANCEL), (Vec::new(), String::new()));
    assert_eq!(call(&[], &text(3, "cutout")), (Vec::new(), String::new()));
    assert_eq!(ask(&[4, 0, 0]), None);
    assert_eq!(ask(&[[4, 0].as_slice(), &text(0, "unknown")].concat()), None);
    assert_eq!(ask(&[4, 1, 1, 1]), None);
    assert_eq!(ask(&[4, 6, READY, 1, 0, 0, 0, 0, 27]), None);
    assert_eq!(ask(&[4, 6, READY, 1, 0, 0, 0, 0, 1, 1]), None);
    assert_eq!(ask(&[4, 6, 9, 1, 0, 0, 0, 0, 1]), None);
}
