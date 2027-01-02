use telegram_chat_position::row_plan::{RowChanges, RowWindow, WindowRow, plan};
use telegram_chat_position::*;

use super::support::harness::row_hits;
use super::support::world::Viewport;
use super::support::{open_fixture, test_snapshot};

fn rows(count: usize) -> Vec<RowSpec> {
    (0..count as i64)
        .map(|i| RowSpec::new(RowKey(i), 60 + (i * 37) % 400, RowFlags::EMPTY, HistoryOrder::new(i, 0), false))
        .collect()
}

fn assert_row_layout(rows: &[RowSpec], engine: &PositionEngine) -> Px {
    assert_eq!(engine.row_count(), rows.len());
    let mut top: Px = 0;
    let mut layout = Vec::new();
    for (index, row) in rows.iter().enumerate() {
        assert_eq!(engine.geometry().index(row.key), Some(index));
        assert_eq!(engine.top_px(row.key), Some(top));
        assert_eq!(engine.geometry().height_px(row.key), Some(row.height_px()));
        if top + row.height_px() > 0 {
            layout.push((row.key, index, top, row.height_px()));
        }
        top += row.height_px();
    }
    assert_eq!(engine.geometry().total_px(), top);
    let hits: Vec<_> = row_hits(engine).iter().map(|h| (h.key(), h.index(), h.top_px(), h.height_px())).collect();
    assert_eq!(hits, layout);
    top
}

struct Driver {
    engine: PositionEngine,
    time: f64,
    offset: Px,
}

impl Driver {
    fn new(lines: Lines, init_rows: Vec<RowSpec>) -> Self {
        let mut engine = PositionEngine::new(lines, PositionConfiguration::new(), init_rows.len());
        let mut d = Self { engine: PositionEngine::new(lines, PositionConfiguration::new(), 0), time: 1000.0, offset: 0 };
        let snap = d.snapshot();
        let off = open_fixture(&mut engine, init_rows, OpeningPlacement::Newest, WindowEdges::WHOLE, Some(lines), TransactionAnimation::Structural, snap).offset_px;
        d.engine = engine;
        d.offset = off;
        d
    }

    fn highlight(&mut self, key: RowKey) -> IntentId {
        let id = self.engine.mint_intent_id();
        self.apply(&PositionTransaction {
            intents: vec![Intent::new(
                id,
                IntentKind::Jump(Jump::new(JumpTarget::Loaded(key), JumpPlacement::Center, None, false, Some(HighlightRequest::new(HighlightKind::Message, 0)), true)),
            )],
            ..PositionTransaction::new()
        });
        id
    }

    fn snapshot(&mut self) -> Snapshot {
        self.time += 1.0 / 120.0;
        test_snapshot(self.time, self.offset, None, true)
    }

    fn apply(&mut self, transaction: &PositionTransaction) -> Decision {
        let snap = self.snapshot();
        let decision = self.engine.apply(transaction, snap);
        self.offset = decision.offset_px;
        decision
    }

    fn handle(&mut self, event: PositionEvent) -> Decision {
        let snap = self.snapshot();
        let decision = self.engine.handle(event, snap);
        self.offset = decision.offset_px;
        decision
    }
}

#[test]
fn testRegroupKeepsTheEarliestSlotAcrossMissingAndReorderedMembers() {
    let lines = Viewport::default().lines();
    let original = rows(80);
    for indices in [vec![21usize, 22], vec![25, 24, 23, 22, 21], vec![28, 21, 26, 22]] {
        for survivor in [original[indices[0]].key, RowKey(100)] {
            let mut driver = Driver::new(lines, original.clone());
            let merged = RowSpec::new(survivor, 320, RowFlags::EMPTY, original[21].order, false);
            let mut members = vec![RowKey(101)];
            members.extend(indices.iter().map(|&i| original[i].key));
            driver.apply(&PositionTransaction {
                ops: vec![RowOp::Regroup { members: members.clone(), into: merged, location: ChangeLocation::Whole }],
                ..PositionTransaction::new()
            });
            let mut expected: Vec<RowSpec> = original.iter().copied().filter(|r| !members.contains(&r.key)).collect();
            expected.insert(21, merged);
            let _ = assert_row_layout(&expected, &driver.engine);
            for &key in &members {
                if key != survivor {
                    assert_eq!(driver.engine.geometry().index(key), None);
                    assert_eq!(driver.engine.top_px(key), None);
                }
            }
        }
    }
}

#[test]
fn testMovesResolveTheirDestinationAfterRemovingTheSource() {
    let lines = Viewport::default().lines();
    let original = rows(20);
    let key = original[7].key;
    let destinations = [
        (InsertPoint::Start, 0usize),
        (InsertPoint::End, 19),
        (InsertPoint::Index(-1), 0),
        (InsertPoint::Index(7), 7),
        (InsertPoint::Index(27), 19),
        (InsertPoint::Before(RowKey(2)), 2),
        (InsertPoint::After(RowKey(2)), 3),
        (InsertPoint::Before(RowKey(8)), 7),
        (InsertPoint::After(RowKey(8)), 8),
        (InsertPoint::Before(key), 0),
        (InsertPoint::After(key), 19),
        (InsertPoint::Before(RowKey(30)), 0),
        (InsertPoint::After(RowKey(30)), 19),
    ];
    for (point, target) in destinations {
        let mut driver = Driver::new(lines, original.clone());
        let order = HistoryOrder::new(99, 5);
        driver.apply(&PositionTransaction {
            ops: vec![
                RowOp::Move { key, to: point, order: Some(order) },
                RowOp::Move { key: RowKey(30), to: InsertPoint::Start, order: None },
            ],
            ..PositionTransaction::new()
        });
        let mut expected = original.clone();
        let moved = expected.remove(7);
        expected.insert(target, moved);
        let top = assert_row_layout(&expected, &driver.engine);
        let hit = driver.engine.first_row((-driver.offset)..(top - driver.offset), |h| h.key() == key);
        assert_eq!(hit.map(|h| h.order()), Some(order));
        assert_eq!(hit.map(|h| h.height_px()), Some(moved.height_px()));
    }
}

#[test]
fn testWheelIdleCannotSettleANewTrackpadGestureOverAnIncomingRow() {
    let lines = Viewport::default().lines();
    let mut driver = Driver::new(lines, rows(80));
    let idle = driver.handle(PositionEvent::InputStep { kind: UserInputKind::Wheel, settle_after: 0.12 }).timers[0];
    assert!(driver.handle(PositionEvent::InputBegan(UserInputKind::Trackpad)).cancelled_timers.contains(&idle.kind));
    let arrival = RowSpec::new(RowKey(80), 120, RowFlags::EMPTY, HistoryOrder::new(80, 0), true);
    let before = driver.apply(&PositionTransaction { ops: vec![RowOp::Insert { rows: vec![arrival], at: InsertPoint::End }], ..PositionTransaction::new() });
    assert_eq!(before.mode.tracking, Some(UserInputKind::Trackpad));
    driver.time = idle.at.seconds;
    let stale = driver.handle(PositionEvent::Timer(idle));
    assert_eq!(stale.mode.tracking, Some(UserInputKind::Trackpad));
    assert_eq!(stale.offset_px, before.offset_px);
    let end = driver.handle(PositionEvent::InputEnded(UserInputKind::Trackpad));
    assert_eq!(end.mode.tracking, None);
    assert_eq!(end.offset_px, before.offset_px + arrival.height_px());
}

#[test]
fn testReflowAppliesRepeatedUpdatesInOrderAcrossMissingKeysAndRenames() {
    let lines = Viewport::default().lines();
    let window = rows(400);
    let mut driver = Driver::new(lines, window.clone());
    let middle = window[200].key;
    let replacement = RowKey(910);
    let jid = driver.engine.mint_intent_id();
    driver.apply(&PositionTransaction {
        intents: vec![Intent::new(jid, IntentKind::Jump(Jump::new(JumpTarget::Loaded(middle), JumpPlacement::Center, None, false, None, true)))],
        ..PositionTransaction::new()
    });
    let before = driver.offset;
    let mut changes = Vec::new();
    let mut expected = window.clone();
    for index in (0..window.len()).rev() {
        let height = if index % 3 == 0 { 0 } else { window[index].height_px() + 64 };
        changes.push(RowOp::Update {
            key: window[index].key,
            height_px: height,
            location: ChangeLocation::Start,
            order: None,
            by_user: false,
        });
        expected[index].set_height_px(height);
    }
    changes.push(RowOp::Rename { key: middle, to: replacement });
    changes.push(RowOp::Update {
        key: middle,
        height_px: 0,
        location: ChangeLocation::Start,
        order: None,
        by_user: true,
    });
    changes.push(RowOp::Update {
        key: replacement,
        height_px: 940,
        location: ChangeLocation::End,
        order: None,
        by_user: false,
    });
    changes.push(RowOp::Update {
        key: replacement,
        height_px: 980,
        location: ChangeLocation::Start,
        order: None,
        by_user: false,
    });
    expected[200].key = replacement;
    expected[200].set_height_px(980);
    let decision = driver.apply(&PositionTransaction { ops: changes, cause: TransactionCause::Width, ..PositionTransaction::new() });
    let shift: Px = expected[..200].iter().map(|r| r.height_px()).sum::<Px>() - window[..200].iter().map(|r| r.height_px()).sum::<Px>();
    assert_eq!(decision.offset_px, before + shift + 104);
    assert_eq!(driver.engine.top_px(middle), None);
    let _ = assert_row_layout(&expected, &driver.engine);
}

#[test]
fn testDeletingRunsMatchesIndividualDeletionsInTheSameTransaction() {
    let lines = Viewport::default().lines();
    let window = rows(400);
    let middle = window[200].key;
    let run = |operations: Vec<RowOp>, animated: bool| -> (Decision, Driver) {
        let mut driver = Driver::new(lines, window.clone());
        let jid = driver.engine.mint_intent_id();
        driver.apply(&PositionTransaction {
            intents: vec![Intent::new(
                jid,
                IntentKind::Jump(Jump::new(JumpTarget::Loaded(middle), JumpPlacement::Center, None, animated, Some(HighlightRequest::new(HighlightKind::Message, 0)), true)),
            )],
            ..PositionTransaction::new()
        });
        let dec = driver.apply(&PositionTransaction { ops: operations, ..PositionTransaction::new() });
        (dec, driver)
    };
    let mut cases: Vec<Vec<RowKey>> = [0..80, 188..214, 200..400, 350..400, 0..400]
        .into_iter()
        .map(|r| window[r].iter().map(|s| s.key).collect())
        .collect();
    cases.push([210, 211, 209, 209, 900, 199, 200, 201, 214, 1, 2, 0].into_iter().map(RowKey).collect());
    for keys in cases {
        for animated in [false, true] {
            let (ref_d, old) = run(keys.iter().map(|&k| RowOp::Delete(vec![k])).collect(), animated);
            let (res, new) = run(vec![RowOp::Delete(keys.clone())], animated);
            assert_eq!(res.offset_px, ref_d.offset_px);
            assert_eq!(res.anchor, ref_d.anchor);
            assert_eq!(res.mode, ref_d.mode);
            assert_eq!(res.navigation, ref_d.navigation);
            assert_eq!(res.highlights, ref_d.highlights);
            assert_eq!(res.cancelled_timers, ref_d.cancelled_timers);
            assert_eq!(res.hold_release, ref_d.hold_release);
            assert_eq!(new.engine.row_count(), old.engine.row_count());
            assert_eq!(new.engine.geometry().total_px(), old.engine.geometry().total_px());
            assert_eq!(row_hits(&new.engine), row_hits(&old.engine));
        }
    }
}

#[test]
fn testWindowReplacementAndRunDeleteClearDisplacedHighlights() {
    let lines = Viewport::default().lines();
    let window = rows(80);
    for keep_live in [false, true] {
        let mut driver = Driver::new(lines, window.clone());
        let lost = driver.highlight(window[20].key);
        let kept = driver.highlight(window[40].key);
        let live = driver.highlight(window[60].key);
        let slice = window[30..(if keep_live { 70 } else { 50 })].to_vec();
        let result = driver.apply(&PositionTransaction { ops: vec![RowOp::ReplaceWindow(slice)], ..PositionTransaction::new() });
        assert_eq!(result.highlights.len(), if keep_live { 1 } else { 2 });
        assert!(result.highlights.contains(&HighlightCommand::Clear { key: window[20].key, id: lost }));
        assert!(result.cancelled_timers.contains(&TimerKind::HighlightFadeEnd(lost)));
        assert_eq!(result.cancelled_timers.contains(&TimerKind::HighlightEnd(live)), !keep_live);
        assert!(!result.cancelled_timers.contains(&TimerKind::HighlightFadeEnd(kept)));
        driver.apply(&PositionTransaction { ops: vec![RowOp::ReplaceWindow(window.clone())], ..PositionTransaction::new() });
        driver.time += 0.2;
        let t = driver.time;
        assert!(driver.handle(PositionEvent::Timer(TimerRequest::new(TimerKind::HighlightFadeEnd(lost), PositionTime::new(t)))).highlights.is_empty());
        assert_eq!(
            driver.handle(PositionEvent::Timer(TimerRequest::new(TimerKind::HighlightFadeEnd(kept), PositionTime::new(t)))).highlights,
            vec![HighlightCommand::Clear { key: window[40].key, id: kept }]
        );
    }
    let keys: Vec<RowKey> = window[29..=34].iter().map(|r| r.key).collect();
    for reverse in [false, true] {
        let mut driver = Driver::new(lines, window.clone());
        let fading = driver.highlight(if reverse { keys[4] } else { keys[1] });
        let live = driver.highlight(if reverse { keys[1] } else { keys[4] });
        let decision = driver.apply(&PositionTransaction { ops: vec![RowOp::Delete(keys.clone())], ..PositionTransaction::new() });
        assert_eq!(
            decision.highlights,
            vec![
                HighlightCommand::Clear { key: keys[1], id: if reverse { live } else { fading } },
                HighlightCommand::Clear { key: keys[4], id: if reverse { fading } else { live } },
            ]
        );
        let mut cancelled = vec![TimerKind::HighlightFadeEnd(fading), TimerKind::HighlightEnd(live)];
        if reverse {
            cancelled.reverse();
        }
        assert_eq!(decision.cancelled_timers, cancelled);
        assert_eq!(driver.engine.geometry().index(window[35].key), Some(29));
        let hits = row_hits(&driver.engine);
        assert_eq!(hits.iter().find(|h| h.key() == window[35].key).map(RowHit::index), Some(29));
    }
}

#[test]
fn testLoadingOverlappingPagesKeepsTheReadingPosition() {
    let lines = Viewport::default().lines();
    let history = rows(1_000);
    for overlap in [0usize, 20] {
        let mut driver = Driver::new(lines, history[800..].to_vec());
        let target = history[900].key;
        let jid = driver.engine.mint_intent_id();
        let before = driver.apply(&PositionTransaction {
            intents: vec![Intent::new(jid, IntentKind::Jump(Jump::new(JumpTarget::Loaded(target), JumpPlacement::Center, None, false, None, true)))],
            ..PositionTransaction::new()
        });
        let screen_y = driver.engine.top_px(target).unwrap() - before.offset_px;
        let mut index = 700isize;
        while index >= 0 {
            let idx = index as usize;
            let page = history[idx..(idx + 100 + overlap)].to_vec();
            let result = driver.apply(&PositionTransaction {
                ops: vec![RowOp::Insert { rows: page, at: InsertPoint::Start }],
                cause: TransactionCause::PageOlder,
                ..PositionTransaction::new()
            });
            assert_eq!(driver.engine.row_count(), history.len() - idx);
            assert_eq!(driver.engine.top_px(target).unwrap() - result.offset_px, screen_y);
            assert_eq!(driver.engine.geometry().index(history[idx].key), Some(0));
            let hits = row_hits(&driver.engine);
            assert_eq!(hits.iter().find(|h| h.key() == history[idx].key).map(RowHit::index), Some(0));
            index -= 100;
        }
    }
}

#[test]
fn testSparseRunDeletionMatchesTheWindow() {
    let lines = Viewport::default().lines();
    let window = rows(400);
    let middle = window[200].key;
    let to_window_rows = |specs: &[RowSpec]| -> Vec<WindowRow> {
        specs
            .iter()
            .map(|r| WindowRow { key: r.key, height_px: r.height_px(), flags: r.flags, order: Some(r.order), location: ChangeLocation::End })
            .collect()
    };
    let run = |row_window: RowWindow, fallback: &[RowSpec], animated: bool| -> (Decision, Driver, bool) {
        let mut driver = Driver::new(lines, window.clone());
        let jid = driver.engine.mint_intent_id();
        driver.apply(&PositionTransaction {
            intents: vec![Intent::new(
                jid,
                IntentKind::Jump(Jump::new(
                    JumpTarget::Loaded(middle),
                    JumpPlacement::Center,
                    None,
                    animated,
                    Some(HighlightRequest::new(HighlightKind::Message, 0)),
                    true,
                )),
            )],
            ..PositionTransaction::new()
        });
        let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
        let retried = plan(&driver.engine, &mut tx, row_window, true).is_none();
        if retried {
            plan(&driver.engine, &mut tx, RowWindow::Full(to_window_rows(fallback)), true).unwrap();
        }
        let decision = driver.apply(&tx);
        (decision, driver, retried)
    };
    let mut cases: Vec<Vec<RowKey>> = [0..80, 188..214, 200..400, 350..400, 0..400]
        .into_iter()
        .map(|r| window[r].iter().map(|s| s.key).collect())
        .collect();
    cases.push([210, 211, 209, 209, 900, 199, 200, 201, 214, 1, 2, 0].into_iter().map(RowKey).collect());
    for keys in cases {
        for animated in [false, true] {
            let kept: Vec<RowSpec> = window.iter().copied().filter(|r| !keys.contains(&r.key)).collect();
            let (ref_d, old, ref_retried) = run(RowWindow::Full(to_window_rows(&kept)), &kept, animated);
            assert!(!ref_retried);
            let changes = RowWindow::Changes(RowChanges { count: kept.len(), removed: keys.clone(), ..RowChanges::default() });
            let (res, new, retried) = run(changes, &kept, animated);
            assert_eq!(retried, keys.len() != window.len() - kept.len());
            assert_eq!(res.offset_px, ref_d.offset_px);
            assert_eq!(res.anchor, ref_d.anchor);
            assert_eq!(res.mode, ref_d.mode);
            assert_eq!(res.navigation, ref_d.navigation);
            assert_eq!(res.highlights, ref_d.highlights);
            assert_eq!(res.cancelled_timers, ref_d.cancelled_timers);
            assert_eq!(res.hold_release, ref_d.hold_release);
            assert_eq!(new.engine.row_count(), old.engine.row_count());
            assert_eq!(row_hits(&new.engine), row_hits(&old.engine));
        }
    }
}
