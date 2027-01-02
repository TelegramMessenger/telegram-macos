use telegram_animation_upload::{
    Document, Effect, Machine, Notice, OwnedFile, Refusal, Reply, SendResult, Timing, Window,
};

fn owned(files: &[(&str, &[u8])], timing: Timing) -> Machine<'static> {
    let mut packet = vec![9];
    let mut ranges = Vec::new();
    for (name, bytes) in files {
        let start = packet.len();
        packet.extend_from_slice(name.as_bytes());
        let end = packet.len();
        packet.extend_from_slice(bytes);
        ranges.push(OwnedFile { name: start..end, bytes: end..packet.len() });
    }
    Machine::owned(packet, ranges, timing).unwrap()
}

fn doc(source: usize, id: i32, name: Option<&str>, size: i64) -> Document {
    Document { source, message_id: id, file_name: name.map(str::to_owned), caption: String::new(), size }
}

fn window(ids: &[i32], documents: Vec<Document>) -> Reply<'static> {
    Reply::Scanned(Some(Window { message_ids: ids.to_vec(), documents }))
}

fn empty() -> Reply<'static> {
    window(&[], vec![])
}

fn begin_empty_history(machine: &mut Machine<'_>) {
    assert_eq!(machine.advance(Reply::Begin), Ok(Effect::Scan(0)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(100)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(200)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(0)));
}

#[test]
fn stable_window_order_byte_aliases_and_failed_download_rechecked_before_send() {
    let mut machine = owned(&[("a", b"x"), ("b", b"y"), ("c", b"x")], Timing::default());
    assert_eq!(machine.advance(Reply::Begin), Ok(Effect::Scan(0)));
    assert_eq!(
        machine.advance(window(
            &[1, 2, 3],
            vec![doc(9, 3, Some("b.tgs"), 17), doc(3, 2, Some("a.tgs"), 1), doc(7, 1, None, 1)]
        )),
        Ok(Effect::Download { source: 7, message_id: 1 })
    );
    assert_eq!(machine.pending_document().unwrap().source, 7);
    assert_eq!(machine.advance(Reply::Downloaded(Some(b"x"))), Ok(Effect::Download { source: 3, message_id: 2 }));
    assert_eq!(machine.notices(), [Notice::Found(0, 1), Notice::Found(2, 1)]);
    assert_eq!(machine.advance(Reply::Downloaded(Some(b"z"))), Ok(Effect::Download { source: 9, message_id: 3 }));
    assert!(machine.notices().is_empty());
    assert_eq!(machine.advance(Reply::Downloaded(None)), Ok(Effect::Scan(100)));
    assert_eq!(machine.notices(), [Notice::CannotDownload(3)]);
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(200)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(300)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(0)));
    assert_eq!(machine.notices(), [Notice::Scanned { posted: 2, missing: 1, newest: 3 }]);
    assert_eq!(
        machine.advance(window(&[1, 3], vec![doc(0, 1, None, 1), doc(1, 3, Some("b.bin"), 17)])),
        Ok(Effect::Download { source: 1, message_id: 3 })
    );
    assert_eq!(machine.advance(Reply::Downloaded(Some(b"y"))), Ok(Effect::Done));
    assert_eq!(machine.notices(), [Notice::Found(1, 3)]);
    let outcome = machine.outcome().unwrap();
    assert_eq!(outcome.posted, [("a", 1), ("b", 3), ("c", 1)].into());
    assert!(outcome.unconfirmed.is_empty());
    assert!(outcome.mismatched.is_empty());
    assert_eq!(outcome.posts_made, 0);
    assert!(!outcome.stopped_early && outcome.history_readable);
}

#[test]
fn timed_out_post_is_never_repeated_and_confirmation_preserves_f64_bits() {
    let nan = f64::from_bits(0x7ff8_1234_5678_9abc);
    let mut machine = owned(&[("a", b"exact")], Timing { attempts: 2, interval: nan, post_delay: -0.0 });
    begin_empty_history(&mut machine);
    assert_eq!(machine.advance(Reply::Sent(SendResult::Left)), Err(Refusal::InvalidStep));
    assert_eq!(machine.notices(), [Notice::Scanned { posted: 0, missing: 1, newest: 0 }]);
    assert_eq!(machine.advance(empty()), Ok(Effect::Send(0)));
    assert_eq!(machine.file(0).unwrap().bytes, b"exact");
    assert_eq!(machine.advance(Reply::Sent(SendResult::TimedOut)), Ok(Effect::Scan(0)));
    assert_eq!(machine.notices(), [Notice::TimedOut(0)]);
    match machine.advance(Reply::Scanned(None)).unwrap() {
        Effect::Sleep(seconds) => assert_eq!(seconds.to_bits(), nan.to_bits()),
        action => panic!("unexpected {action:?}"),
    }
    assert_eq!(machine.notices(), [Notice::CannotReadRecent]);
    assert_eq!(machine.advance(Reply::Slept), Ok(Effect::Scan(0)));
    assert_eq!(
        machine.advance(window(&[11], vec![doc(0, 11, None, 5)])),
        Ok(Effect::Download { source: 0, message_id: 11 })
    );
    match machine.advance(Reply::Downloaded(Some(b"exact"))).unwrap() {
        Effect::Sleep(seconds) => assert_eq!(seconds.to_bits(), (-0.0f64).to_bits()),
        action => panic!("unexpected {action:?}"),
    }
    assert_eq!(machine.notices(), [Notice::Found(0, 11)]);
    assert_eq!(machine.advance(Reply::Slept), Ok(Effect::Done));
    assert_eq!(machine.advance(Reply::Begin), Err(Refusal::InvalidStep));
    let outcome = machine.outcome().unwrap();
    assert_eq!(outcome.posted, [("a", 11)].into());
    assert_eq!(outcome.posts_made, 1);
    assert!(!outcome.stopped_early && outcome.history_readable);
}

#[test]
fn zero_confirmation_attempts_stop_after_failed_first_post() {
    let mut machine = owned(&[("a", b"x"), ("b", b"y")], Timing { attempts: 0, ..Timing::default() });
    begin_empty_history(&mut machine);
    assert_eq!(machine.advance(empty()), Ok(Effect::Send(0)));
    assert_eq!(machine.advance(Reply::Sent(SendResult::Failed)), Ok(Effect::Done));
    assert_eq!(machine.notices(), [Notice::Failed(0), Notice::Unconfirmed(0)]);
    let o = machine.outcome().unwrap();
    assert_eq!(o.unconfirmed, ["a", "b"]);
    assert_eq!(o.posts_made, 1);
    assert!(o.stopped_early && o.history_readable);
}

#[test]
fn unicode_canonical_identity_and_original_match_spelling_are_preserved() {
    let mut machine = owned(&[("e\u{301}", b"x"), ("é", b"y"), ("f", b"z")], Timing::default());
    assert_eq!(machine.advance(Reply::Begin), Ok(Effect::Scan(0)));
    assert_eq!(
        machine.advance(window(
            &[1, 2, 3],
            vec![doc(0, 1, Some("é.tgs"), 1), doc(1, 2, None, 1), doc(2, 3, Some("f.bin"), 1)]
        )),
        Ok(Effect::Download { source: 0, message_id: 1 })
    );
    assert_eq!(machine.advance(Reply::Downloaded(Some(b"w"))), Ok(Effect::Download { source: 1, message_id: 2 }));
    assert_eq!(machine.notices(), [Notice::Mismatch(0, 1)]);
    assert_eq!(machine.advance(Reply::Downloaded(Some(b"y"))), Ok(Effect::Download { source: 2, message_id: 3 }));
    assert_eq!(machine.notices(), [Notice::Found(1, 2)]);
    assert_eq!(machine.advance(Reply::Downloaded(Some(b"w"))), Ok(Effect::Scan(100)));
    assert_eq!(machine.notices(), [Notice::Mismatch(2, 3)]);
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(200)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(300)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(0)));
    assert_eq!(machine.advance(Reply::Scanned(None)), Ok(Effect::Done));
    let o = machine.outcome().unwrap();
    assert_eq!(o.posted, [("é", 2)].into());
    assert_eq!(o.unconfirmed, ["f"]);
    assert_eq!(o.mismatched, ["f"]);
    assert!(o.stopped_early && !o.history_readable);
}

#[test]
fn unicode_mismatch_sort_matches_swift_composed_order() {
    let mut machine = owned(&[("e\u{301}", b"x"), ("f", b"y"), ("K", b"z")], Timing::default());
    assert_eq!(machine.advance(Reply::Begin), Ok(Effect::Scan(0)));
    assert_eq!(
        machine.advance(window(
            &[1, 2, 3],
            vec![doc(0, 1, Some("é.tgs"), 1), doc(1, 2, Some("f.tgs"), 1), doc(2, 3, Some("K.tgs"), 1)]
        )),
        Ok(Effect::Download { source: 0, message_id: 1 })
    );
    assert_eq!(machine.advance(Reply::Downloaded(Some(b"w"))), Ok(Effect::Download { source: 1, message_id: 2 }));
    assert_eq!(machine.advance(Reply::Downloaded(Some(b"w"))), Ok(Effect::Download { source: 2, message_id: 3 }));
    assert_eq!(machine.advance(Reply::Downloaded(Some(b"w"))), Ok(Effect::Scan(100)));
    assert_eq!(machine.advance(Reply::Scanned(None)), Ok(Effect::Done));
    let o = machine.outcome().unwrap();
    assert_eq!(o.mismatched, ["K", "f", "e\u{301}"]);
    assert_eq!(o.unconfirmed, ["e\u{301}", "f", "K"]);
}

#[test]
fn malformed_owned_ranges_are_refused_and_empty_corpus_scans_all_three_windows() {
    for range in [
        OwnedFile { name: 0..4, bytes: 4..4 },
        OwnedFile { name: 0..1, bytes: 0..2 },
        OwnedFile { name: 0..1, bytes: 2..4 },
    ] {
        assert_eq!(
            Machine::owned(vec![0xff, b'x', b'y'], vec![range], Timing::default()).err(),
            Some(Refusal::InvalidCorpus)
        );
    }
    assert_eq!(
        Machine::owned(vec![], vec![], Timing { attempts: -1, ..Timing::default() }).err(),
        Some(Refusal::NegativeAttempts)
    );
    let mut machine = owned(&[], Timing::default());
    assert_eq!(machine.advance(Reply::Begin), Ok(Effect::Scan(0)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(100)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(200)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Done));
    assert_eq!(machine.notices(), [Notice::Scanned { posted: 0, missing: 0, newest: 0 }]);
    assert_eq!(machine.outcome().unwrap().posts_made, 0);
}

#[test]
fn exact_shared_byte_span_does_not_duplicate_owned_corpus() {
    let mut machine = Machine::owned(
        b"abx".to_vec(),
        vec![OwnedFile { name: 0..1, bytes: 2..3 }, OwnedFile { name: 1..2, bytes: 2..3 }],
        Timing::default(),
    )
    .unwrap();
    assert_eq!(machine.file(0).unwrap().bytes.as_ptr(), machine.file(1).unwrap().bytes.as_ptr());
    assert_eq!(machine.advance(Reply::Begin), Ok(Effect::Scan(0)));
    assert_eq!(
        machine.advance(window(&[1], vec![doc(0, 1, None, 1)])),
        Ok(Effect::Download { source: 0, message_id: 1 })
    );
    assert_eq!(machine.advance(Reply::Downloaded(Some(b"x"))), Ok(Effect::Scan(100)));
    assert_eq!(machine.notices(), [Notice::Found(0, 1), Notice::Found(1, 1)]);
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(200)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Scan(300)));
    assert_eq!(machine.advance(empty()), Ok(Effect::Done));
    assert_eq!(machine.outcome().unwrap().posted, [("a", 1), ("b", 1)].into());
}

#[test]
fn legacy_plan_reuse_preserves_post_cap_without_a_second_send() {
    use telegram_animation_upload::{Channel, Event, File, Plan};
    #[derive(Default)]
    struct EmptyChannel {
        sends: usize,
        cap_seen: bool,
    }
    impl Channel for EmptyChannel {
        fn scan(&mut self, _: i32) -> Option<Window> {
            Some(Window::default())
        }
        fn download(&mut self, _: &Document) -> Option<&[u8]> {
            panic!("empty history")
        }
        fn send(&mut self, _: &str, _: &[u8]) -> SendResult {
            self.sends += 1;
            SendResult::Failed
        }
        fn sleep(&mut self, _: f64) {
            panic!("no confirmation attempts")
        }
        fn log(&mut self, event: Event<'_>) {
            if event == Event::CapReached(1) {
                self.cap_seen = true;
            }
        }
    }
    let files = [File { name: "a", bytes: b"x" }];
    let mut plan = Plan::new(&files, Timing { attempts: 0, ..Timing::default() }).unwrap();
    let mut channel = EmptyChannel::default();
    let first = plan.run(&mut channel).unwrap();
    assert_eq!(first.posts_made, 1);
    assert!(first.stopped_early);
    let second = plan.run(&mut channel).unwrap();
    assert_eq!(second.posts_made, 1);
    assert!(second.stopped_early && second.history_readable);
    assert_eq!(channel.sends, 1);
    assert!(channel.cap_seen);
}
