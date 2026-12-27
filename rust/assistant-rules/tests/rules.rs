use telegram_assistant_rules::*;

#[test]
fn restored_card_moves_above_new_steps() {
    let r = restore(&[
        (1, None, Unfinished::Words),
        (2, Some(7), Unfinished::Words),
        (3, Some(7), Unfinished::Steps(Some(5.))),
    ]);
    assert_eq!(r.edits, [Edit::Write(String::new(), 2), Edit::Remove(1)]);
    assert_eq!(r.turns, [RestoredTurn { id: 7, bubble: Some(2), card: Some(3), started: Some(5.) }]);
    let rows = [HistoryRecord { id: 3, widget: true, agent: Some(8), ..Default::default() }];
    let h = History { records: &rows, next: 4 };
    let mut a = Answer::new(5., None, Some(7), Some(3), "");
    assert!(a.begin(h, None).is_empty());
    assert_eq!(a.write(" yes ", h), [Edit::MoveCard(3, 4), Edit::Link(4, 7), Edit::Write(" yes ".into(), 3)]);
    assert_eq!(a.fail(None, 5), [Edit::SettleCard(4, CardState::Failed), Edit::CloseBubble(3, "yes".into())]);
    assert!(a.show("late", 5).is_empty());
}

#[test]
fn group_turns_close_in_bubble_order() {
    let mut group = GroupAnswer::new(1.9, History { records: &[], next: 1 });
    group.write("a", 1, 1);
    group.write("b", 2, 2);
    group.start(Speaker { agent: 1, summary: true, round: Some(2) }, 3);
    assert_eq!(group.reply(" done ", Speaker::new(1), 4), [Edit::Reply("done".into(), 1, Speaker::new(1))]);
    assert_eq!(
        group.stop(None, 4, 9.5).unwrap(),
        [Edit::CloseBubble(2, "b".into()), Edit::Remove(3), Edit::AddStopped(4, 1, 9, None, None)]
    );
}

#[test]
fn pending_removals_and_retries() {
    let mut groups = GroupList::default();
    groups.removals.extend([2, 5]);
    assert_eq!(
        groups.loaded(&[3, 2], &[(7, Some(2)), (8, None)]),
        [GroupEdit::RemoveAgain(2), GroupEdit::Join(3), GroupEdit::Leave(7)]
    );
    assert!(groups.saved(2).is_none());
    assert_eq!(groups.saved(5), Some(GroupEdit::Join(5)));
    for delay in [2, 4, 8, 16, 32, 60] {
        assert_eq!(groups.failed(), Some(delay));
        assert_eq!(groups.failed(), None);
        groups.retries();
    }
    assert_eq!(groups.failed(), None);
}

#[test]
fn retry_stops_at_the_next_question() {
    let rows = [
        HistoryRecord { id: 3, can_continue: Some(true), ..Default::default() },
        HistoryRecord { id: 4, outgoing: true, ..Default::default() },
    ];
    assert!(followed(&rows, 3));
    assert!(live(&rows, None).is_none());
    assert_eq!(retry_command(&rows, Some(4), |_| panic!(), |_| false), RetryCommand::Run(3, Action::Resume));
}

#[test]
fn call_limits_count_whole_characters() {
    let mut live = LiveTranscript::default();
    let word = "👩‍💻";
    live.keep(&word.repeat(12001), "a", 0.);
    assert_eq!(live.context(false).unwrap(), "…\n".to_owned() + &word.repeat(12000));
    let line = live.next(&word.repeat(1199), "é", 0., 1.);
    live.shown(line, 3);
    assert_eq!(live.next(word, "é", 1., 2.).id, None);
    assert_eq!(live.next("", "e\u{301}", 20., 21.).id, Some(3));
    assert_eq!(live.next("", "é", 21., 22.).id, None);
}

#[test]
fn transcript_preserves_ties_and_the_first_speaker_spelling() {
    let parts = [
        Part { start: -0.0, speaker: Some("é".into()), text: "a".into() },
        Part { start: 0.0, speaker: Some("e\u{301}".into()), text: "b".into() },
        Part { start: 0.0, speaker: None, text: "c".into() },
        Part { start: 5999.9, speaker: Some("A".into()), text: "d".into() },
        Part { start: 6000.0, speaker: None, text: "e".into() },
    ];
    let expected = "[00:00] é: a b\n[00:00] c\n[99:59] A: d\n[100:00] e";
    assert_eq!(transcript(&parts).unwrap(), expected);
    let mut shuffled = parts;
    shuffled.rotate_right(2);
    assert_eq!(transcript(&shuffled).unwrap(), expected);
}

#[test]
fn transcript_checks_every_time_even_when_speakers_match() {
    let mut parts = [
        Part { start: -61.9, speaker: None, text: "a".into() },
        Part { start: 128_849_018_880.0, speaker: Some("A".into()), text: "b".into() },
        Part { start: 128_849_018_881.0, speaker: Some("A".into()), text: "c".into() },
    ];
    assert_eq!(transcript(&parts).unwrap(), "[-1:-1] a\n[-2147483648:00] A: b c");
    for time in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -(i64::MIN as f64), f64::MIN] {
        parts[2].start = time;
        assert_eq!(transcript(&parts), Err(Refusal::InvalidTime));
    }
}

#[test]
fn three_votes_and_an_interrupted_call() {
    let mut notes = CallNotes::new(Journal {
        heading: "Call".into(),
        started: 0.,
        agent: Some(1),
        agent_name: None,
        parts: vec![],
    });
    for start in [0., 1., 120.] {
        assert!(notes.hear("We meet on Friday at noon.", Some("en"), None, start, |_| false));
    }
    assert_eq!(notes.language.as_deref(), Some("en"));
    assert!(
        matches!(notes.journal.cut_off("today"),Ok(Ending::Ask(s,News::CutOff)) if s.contains("3 min]") && s.contains("stops early"))
    );
    assert!(matches!(notes.end(90., None, "today", false), Ok(Ending::Ask(_, News::Writing(2)))));
    for time in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, f64::MAX] {
        assert_eq!(notes.end(time, None, "", false), Err(Refusal::InvalidTime));
        assert_eq!(Answer::new(time, None, None, None, "").stop(None, 1, 2., None), Err(Refusal::InvalidTime));
    }
}

struct Store(Record<'static>, bool);

impl QueueStore for Store {
    fn records(&self) -> &[Record<'_>] {
        std::slice::from_ref(&self.0)
    }
    fn persistent(&self) -> bool {
        true
    }
    fn unsaved(&self) -> bool {
        true
    }
    fn update(&mut self, id: i32, update: Update<'_>) {
        assert_eq!(id, 1);
        assert_eq!(update, Update::Resolve { text: Some("old"), clear: false });
        self.1 = true;
    }
    fn flush(&mut self) {}
    fn begin_delivery(&mut self, token: Key) -> Vec<i32> {
        assert_eq!(token, 7);
        vec![1]
    }
}

#[test]
fn failed_save_releases_the_batch_and_a_late_confirmation_keeps_the_new_edit() {
    let change = Some(Change { revision: 2, text: Some("new") });
    let native = Some(Native { after: 1, turn: Some(3), change });
    let delivery = Delivery { token: 7, order: i32::MAX, plan: false, file: false, attempted: true, native };
    let mut store = Store(Record { id: 1, text: "first", delivery: Some(delivery) }, false);
    let mut outbox = Outbox::default();
    assert_eq!(next_order(store.records()), Err(Refusal::OrderOverflow));
    assert!(outbox.begin(&mut store, true, false, 0).is_empty());
    assert_eq!(outbox.active(), None);
    resolve_change(&mut store, 1, Change { revision: 1, text: Some("old") }, true);
    assert!(store.1);
}
