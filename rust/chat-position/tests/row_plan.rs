#![forbid(unsafe_code)]

use std::str::SplitWhitespace;

use telegram_chat_position::row_plan::{RowChanges, RowWindow, WindowRow, plan};
use telegram_chat_position::*;

fn number(words: &mut SplitWhitespace<'_>) -> i64 {
    words.next().unwrap().parse().unwrap()
}

fn location(words: &mut SplitWhitespace<'_>) -> ChangeLocation {
    match number(words) {
        0 => ChangeLocation::End,
        1 => ChangeLocation::Start,
        2 => ChangeLocation::At(number(words)),
        3 => ChangeLocation::Whole,
        4 => ChangeLocation::Reflow,
        _ => panic!(),
    }
}

fn input(words: &mut SplitWhitespace<'_>) -> WindowRow {
    let key = RowKey(number(words));
    let height_px = number(words);
    let flags = RowFlags(number(words) as u8);
    let major = words.next().unwrap();
    let order = (major != "-").then(|| HistoryOrder::new(major.parse().unwrap(), number(words) as i32));
    WindowRow { key, height_px, flags, order, location: location(words) }
}

fn window(text: &str) -> (PixelScale, bool, bool, RowWindow) {
    let mut parts = text.split(';').map(str::split_whitespace);
    let mut head = parts.next().unwrap();
    let scale = PixelScale::new(number(&mut head));
    let newest = number(&mut head) != 0;
    let allow = number(&mut head) != 0;
    let mut mode = parts.next().unwrap();
    let rows = match mode.next().unwrap() {
        "F" => RowWindow::Full(parts.map(|mut words| input(&mut words)).collect()),
        "D" => {
            let mut changes = RowChanges { count: number(&mut mode) as usize, ..RowChanges::default() };
            for mut words in parts {
                match words.next().unwrap() {
                    "-" => changes.removed.push(RowKey(number(&mut words))),
                    "+" => changes.inserted.push((number(&mut words) as usize, input(&mut words))),
                    "=" => changes.updated.push((RowKey(number(&mut words)), number(&mut words), location(&mut words))),
                    _ => panic!(),
                }
            }
            RowWindow::Changes(changes)
        }
        _ => panic!(),
    };
    (scale, newest, allow, rows)
}

fn specs(mut words: SplitWhitespace<'_>) -> Vec<RowSpec> {
    let mut rows = Vec::new();
    while let Some(key) = words.next() {
        rows.push(
            RowSpec::try_new_exact(
                RowKey(key.parse().unwrap()),
                number(&mut words),
                RowFlags(number(&mut words) as u8),
                HistoryOrder::new(number(&mut words), number(&mut words) as i32),
                number(&mut words) != 0,
            )
            .unwrap(),
        );
    }
    rows
}

fn operation(text: &str) -> RowOp {
    let mut words = text.split_whitespace();
    match words.next().unwrap() {
        "I" => {
            let at = match words.next().unwrap() {
                "start" => InsertPoint::Start,
                key => InsertPoint::After(RowKey(key.parse().unwrap())),
            };
            RowOp::Insert { rows: specs(words), at }
        }
        "D" => RowOp::Delete(words.map(|k| RowKey(k.parse().unwrap())).collect()),
        "U" => RowOp::Update {
            order: None,
            key: RowKey(number(&mut words)),
            height_px: number(&mut words),
            location: location(&mut words),
            by_user: false,
        },
        "R" => RowOp::ReplaceWindow(specs(words)),
        _ => panic!(),
    }
}

fn engine() -> PositionEngine {
    let lines = Lines::new(1300, 30, 1200, 0, 0, PixelScale::new(2));
    PositionEngine::new(lines, PositionConfiguration::new(), 512)
}

fn apply(engine: &mut PositionEngine, tx: &PositionTransaction) -> Decision {
    let offset = engine.offset_px();
    engine.apply(tx, Snapshot::new(PositionTime::new(1.0), offset, offset, None, true))
}

fn include_window_orders(
    mut expected: Vec<RowOp>,
    rows: &RowWindow,
    engine: &PositionEngine,
    scale: PixelScale,
) -> Vec<RowOp> {
    let RowWindow::Full(window) = rows else { return expected };
    if matches!(expected.first(), Some(RowOp::ReplaceWindow(_))) {
        return expected;
    }
    let mut order = HistoryOrder::new(i64::MIN / 2, 0);
    let mut index = expected.iter().position(|op| matches!(op, RowOp::Update { .. })).unwrap_or(expected.len());
    for row in window {
        order = row.order.unwrap_or_else(|| HistoryOrder::new(order.major, order.minor.wrapping_add(1)));
        let Some(hit) = engine.geometry().hit(row.key) else { continue };
        if let Some(RowOp::Update { key, order: revised, .. }) = expected.get_mut(index)
            && *key == row.key
        {
            if hit.order() != order {
                *revised = Some(order);
            }
            index += 1;
        } else if hit.order() != order {
            assert_eq!(engine.lines().scale.rescale(hit.height_px(), scale), row.height_px);
            expected.insert(
                index,
                RowOp::Update {
                    key: row.key,
                    height_px: row.height_px,
                    order: Some(order),
                    location: row.location,
                    by_user: false,
                },
            );
            index += 1;
        }
    }
    expected
}

#[test]
fn swift_row_operations() {
    let mut engine = engine();
    let mut tx = PositionTransaction::new();
    let mut count = 0;
    for line in include_str!("swift_rows.txt").lines() {
        count += 1;
        let (before, answer) = line.split_once('|').unwrap();
        let (scale, newest, allow, rows) = window(before);
        tx.window = Some(WindowEdges::new(true, newest));
        tx.lines = Some(Lines { scale, ..engine.lines() });
        let expected: Vec<_> = answer.split_terminator(';').map(operation).collect();
        let forgotten = match expected.first() {
            Some(RowOp::Delete(keys)) => keys.clone(),
            Some(RowOp::ReplaceWindow(rows)) => {
                let mut missing = Vec::new();
                if let Some(first) = engine.geometry().first() {
                    engine.geometry().walk_keys(&first, |key, _| {
                        if !rows.iter().any(|row| row.key == key) {
                            missing.push(key);
                        }
                        true
                    });
                }
                missing
            }
            _ => Vec::new(),
        };
        let expected = include_window_orders(expected, &rows, &engine, scale);
        let removed = plan(&engine, &mut tx, rows, allow).unwrap();
        assert_eq!(tx.ops, expected, "Swift transaction {count}");
        assert_eq!(removed, forgotten, "forgotten keys at Swift transaction {count}");
        apply(&mut engine, &tx);
        assert!(removed.iter().all(|&key| !engine.geometry().contains(key)));
    }
    assert_eq!(count, 250);
}

#[test]
fn stale_changes_can_retry_the_window_without_losing_the_revised_order() {
    let mut engine = engine();
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    for rows in ["2 1 1;F;1 10 0 42 0 0", "2 1 1;F;1 10 0 99 2147483647 0"] {
        plan(&engine, &mut tx, window(rows).3, true).unwrap();
        apply(&mut engine, &tx);
    }
    for bad in [
        "D 1;- 2",
        "D 1;= 2 50 0",
        "D 2;+ 2 2 10 0 - 0",
        "D 2;+ 0 1 10 0 - 0",
        "D 3;+ 0 2 10 0 - 0;+ 0 3 10 0 - 0",
        "D 3;+ 0 2 10 0 - 0;+ 1 2 10 0 - 0",
        "D 1;- 1;+ 0 2 10 0 - 0",
    ] {
        let rows = window(&format!("2 1 1;{bad}")).3;
        assert!(plan(&engine, &mut tx, rows, true).is_none());
    }
    let rows = window("2 1 1;D 2;+ 1 2 10 0 - 0").3;
    plan(&engine, &mut tx, rows, true).unwrap();
    assert_eq!(tx.ops, [operation("I 1 2 10 0 99 -2147483648 1")]);
    apply(&mut engine, &tx);
    let rows = window("2 1 1;F;9 80 0 - 0").3;
    assert_eq!(plan(&engine, &mut tx, rows, true), Some(vec![RowKey(1), RowKey(2)]));
    assert_eq!(tx.ops, [operation("R 9 80 0 -4611686018427387904 1 0")]);
}

#[test]
fn first_occurrence_decides_height_order_and_arrivals() {
    let mut engine = engine();
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    let rows = window("2 1 1;F;1 10 0 42 0 0;1 12 0 99 0 0;2 20 0 - 0").3;
    assert_eq!(plan(&engine, &mut tx, rows, true), Some(vec![]));
    assert_eq!(tx.ops, [operation("R 1 10 0 42 0 0 2 20 0 42 1 0")]);
    apply(&mut engine, &tx);
    let rows = window("2 1 1;F;1 10 0 42 0 0;1 12 0 99 0 0;3 30 0 - 0;1 15 0 22 0 0").3;
    assert_eq!(plan(&engine, &mut tx, rows, true), Some(vec![RowKey(2)]));
    assert_eq!(tx.ops, [operation("D 2"), operation("I 1 3 30 0 42 1 1")]);
}

#[test]
fn sparse_edits_across_leaves_match_the_complete_window() {
    let mut engine = engine();
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    let mut rows: Vec<_> = (0..8192)
        .map(|n| WindowRow {
            key: RowKey(n),
            height_px: n % 127,
            flags: RowFlags::EMPTY,
            order: Some(HistoryOrder::new(n, 0)),
            location: ChangeLocation::End,
        })
        .collect();
    plan(&engine, &mut tx, RowWindow::Full(rows.clone()), false).unwrap();
    apply(&mut engine, &tx);
    let mut changes = RowChanges::default();
    rows.retain(|row| {
        let drop = row.key.0 % 11 == 0 || (2047..=2345).contains(&row.key.0);
        if drop {
            changes.removed.push(row.key);
        }
        !drop
    });
    let count = rows.len() + 8;
    for position in [0, 1, 120, 400, 1861, 4500, count - 2, count - 1] {
        let row = WindowRow { key: RowKey(10_000 + position as i64), order: None, height_px: 45, ..rows[0] };
        rows.insert(position, row);
        changes.inserted.push((position, row));
    }
    changes.count = count;
    changes.inserted.reverse();
    for row in rows.iter_mut().filter(|row| row.key.0 % 37 == 0 && row.order.is_some()) {
        row.height_px += 2;
        row.location = ChangeLocation::At(6);
        changes.updated.push((row.key, row.height_px, row.location));
    }
    let mut full = tx.clone();
    let expected = plan(&engine, &mut full, RowWindow::Full(rows.clone()), true).unwrap();
    let removed = plan(&engine, &mut tx, RowWindow::Changes(changes), true).unwrap();
    assert_eq!(removed, expected);
    assert_eq!(tx.ops, full.ops);
    apply(&mut engine, &tx);
    assert_eq!(engine.row_count(), rows.len());
    for (index, row) in rows.iter().enumerate() {
        assert_eq!(engine.geometry().index(row.key), Some(index));
        assert_eq!(engine.geometry().height_px(row.key), Some(row.height_px));
    }
}

#[test]
fn full_window_order_becomes_the_next_sparse_insertion_base() {
    let mut engine = engine();
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    plan(&engine, &mut tx, window("2 1 1;F;1 10 0 42 0 0;3 20 0 100 0 0").3, false).unwrap();
    apply(&mut engine, &tx);
    plan(&engine, &mut tx, window("2 1 1;F;1 10 0 71 8 0;3 20 0 100 0 0").3, false).unwrap();
    assert_eq!(engine.geometry().order(RowKey(1)), Some(HistoryOrder::new(42, 0)));
    assert!(!apply(&mut engine, &tx).changes_geometry);
    assert_eq!(engine.geometry().hit(RowKey(1)).unwrap().order(), HistoryOrder::new(71, 8));
    plan(&engine, &mut tx, window("2 1 1;D 3;+ 1 2 15 0 - 0").3, false).unwrap();
    assert_eq!(tx.ops, [operation("I 1 2 15 0 71 9 0")]);
    apply(&mut engine, &tx);
    assert_eq!(engine.geometry().order(RowKey(2)), Some(HistoryOrder::new(71, 9)));
}

#[test]
fn falling_order_refreshes_lower_bound_across_subtrees() {
    let mut engine = engine();
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    let mut rows: Vec<_> = (0..4096)
        .map(|n| WindowRow {
            key: RowKey(n),
            height_px: 10,
            flags: RowFlags::EMPTY,
            order: Some(HistoryOrder::new(n * 10, 0)),
            location: ChangeLocation::End,
        })
        .collect();
    let probe = HistoryOrder::new(10230, 0);
    plan(&engine, &mut tx, RowWindow::Full(rows.clone()), false).unwrap();
    apply(&mut engine, &tx);
    assert_eq!(engine.geometry().lower_bound(probe).unwrap().key(), RowKey(1023));
    rows[1023].order = Some(HistoryOrder::new(10225, 4));
    rows[1023].height_px = 25;
    plan(&engine, &mut tx, RowWindow::Full(rows), false).unwrap();
    assert_eq!(tx.ops.len(), 1);
    let saved = OpeningPlacement::Saved { key: RowKey(5000), distance_px: 70, order: probe };
    tx.intents.push(Intent::new(engine.mint_intent_id(), IntentKind::Open(Opening::new(saved, None))));
    let decision = apply(&mut engine, &tx);
    assert!(decision.changes_geometry);
    assert_eq!(decision.mode.anchor.map(|anchor| anchor.key), Some(RowKey(1024)));
    let next = engine.geometry().lower_bound(probe).unwrap();
    assert_eq!(next.key(), RowKey(1024));
    assert_eq!(next.top_px(), 10255);
    assert_eq!(engine.geometry().order(RowKey(1023)), Some(HistoryOrder::new(10225, 4)));
    assert_eq!(engine.geometry().total_px(), 40975);
}

#[test]
fn discarded_and_refused_plans_leave_the_committed_row_unchanged() {
    let mut engine = engine();
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    plan(&engine, &mut tx, window("2 1 1;F;1 10 0 42 7 0;2 20 0 80 0 0").3, false).unwrap();
    apply(&mut engine, &tx);
    let before = engine.geometry().hit(RowKey(1)).unwrap();
    plan(&engine, &mut tx, window("2 1 1;F;1 25 0 99 0 0").3, false).unwrap();
    assert_eq!(engine.geometry().hit(RowKey(1)), Some(before));
    assert!(plan(&engine, &mut tx, window("2 1 1;D 1;- 2;= 1 25 0;= 9 15 0").3, false).is_none());
    assert!(tx.ops.is_empty());
    assert_eq!(engine.geometry().hit(RowKey(1)), Some(before));
    assert_eq!(engine.row_count(), 2);
    assert_eq!(engine.geometry().total_px(), 30);
    plan(&engine, &mut tx, window("2 1 1;D 3;+ 1 3 10 0 - 0").3, false).unwrap();
    assert_eq!(tx.ops, [operation("I 1 3 10 0 42 8 0")]);
}

fn wrow(key: i64, height_px: Px, location: ChangeLocation) -> WindowRow {
    WindowRow { key: RowKey(key), height_px, flags: RowFlags::EMPTY, order: Some(HistoryOrder::new(key, 0)), location }
}

fn wrow_default(key: i64) -> WindowRow {
    wrow(key, 80, ChangeLocation::End)
}

fn viewport_lines() -> Lines {
    let s = PixelScale::TWO;
    Lines::new(s.px(800.0), s.px(60.0), s.px(720.0), s.px(20.0), s.px(40.0), s)
}

fn snap(time: f64, offset: Px, visible: bool) -> Snapshot {
    Snapshot::new(PositionTime::new(time), offset, offset, None, visible)
}

fn open_window(engine: &mut PositionEngine, rows: Vec<WindowRow>) -> Decision {
    let mut tx = PositionTransaction {
        window: Some(WindowEdges::WHOLE),
        lines: Some(engine.lines()),
        intents: vec![Intent::new(engine.mint_intent_id(), IntentKind::Open(Opening::new(OpeningPlacement::Newest, None)))],
        cause: TransactionCause::Opening,
        ..PositionTransaction::new()
    };
    plan(engine, &mut tx, RowWindow::Full(rows), true).unwrap();
    engine.apply(&tx, snap(1_000.0, 0, true))
}

fn all_hits(engine: &PositionEngine) -> Vec<RowHit> {
    let mut hits = Vec::new();
    engine.first_row(-engine.offset_px()..Px::MAX, |hit| {
        hits.push(hit);
        false
    });
    hits
}

#[test]
fn sparse_edits_and_unsorted_runs_agree_with_the_window() {
    let mut engine = PositionEngine::new(viewport_lines(), PositionConfiguration::new(), 512);
    let opening = open_window(&mut engine, vec![wrow_default(1), wrow_default(2), wrow_default(4), wrow_default(6)]);
    let changes = RowChanges {
        count: 6,
        removed: vec![RowKey(2)],
        inserted: vec![(5, wrow_default(7)), (2, wrow_default(3)), (0, wrow_default(0))],
        updated: vec![(RowKey(4), 170, ChangeLocation::At(20)), (RowKey(6), 40, ChangeLocation::Reflow)],
    };
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    let removed = plan(&engine, &mut tx, RowWindow::Changes(changes), true).unwrap();
    let result = engine.apply(&tx, snap(1_000.0, opening.offset_px, true));
    assert_eq!(removed, vec![RowKey(2)]);
    assert_eq!(engine.top_px(RowKey(2)), None);
    let hits = all_hits(&engine);
    assert_eq!(hits.iter().map(|h| h.key().0).collect::<Vec<_>>(), vec![0, 1, 3, 4, 6, 7]);
    assert_eq!(hits.iter().map(|h| h.height_px()).collect::<Vec<_>>(), vec![80, 80, 80, 170, 40, 80]);
    let rows = vec![
        wrow_default(0),
        wrow_default(1),
        wrow_default(3),
        wrow(4, 170, ChangeLocation::End),
        wrow(6, 40, ChangeLocation::End),
        wrow_default(7),
    ];
    let mut same_tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    let same_removed = plan(&engine, &mut same_tx, RowWindow::Full(rows), true).unwrap();
    let same = engine.apply(&same_tx, snap(1_000.0, result.offset_px, true));
    assert_eq!(result.offset_px, same.offset_px);
    assert!(same_removed.is_empty());
    assert!(!same.changes_geometry);
}

#[test]
fn replacement_returns_every_forgotten_key_through_overflow() {
    let mut engine = PositionEngine::new(viewport_lines(), PositionConfiguration::new(), 512);
    let initial: Vec<WindowRow> = (1..=500).map(wrow_default).collect();
    let _ = open_window(&mut engine, initial.clone());
    let next = vec![wrow_default(700), wrow_default(600), wrow_default(800)];
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    let removed = plan(&engine, &mut tx, RowWindow::Full(next.clone()), true).unwrap();
    let _ = engine.apply(&tx, snap(1_000.0, 0, true));
    assert_eq!(removed, initial.iter().map(|r| r.key).collect::<Vec<_>>());
    assert_eq!(all_hits(&engine).iter().map(|h| h.key()).collect::<Vec<_>>(), next.iter().map(|r| r.key).collect::<Vec<_>>());
    let _ = engine.handle(PositionEvent::InputBegan(UserInputKind::Trackpad), snap(1_000.0, 0, true));
    assert_eq!(all_hits(&engine).iter().map(|h| h.key()).collect::<Vec<_>>(), next.iter().map(|r| r.key).collect::<Vec<_>>());
}

#[test]
fn reordered_rows_missing_indices_and_scale_changes() {
    let lines = viewport_lines();
    let mut engine = PositionEngine::new(lines, PositionConfiguration::new(), 512);
    let synthetic = WindowRow { key: RowKey(2), height_px: 15, flags: RowFlags::EMPTY, order: None, location: ChangeLocation::End };
    let _ = open_window(&mut engine, vec![wrow_default(1), synthetic, wrow_default(3)]);
    assert_eq!(all_hits(&engine)[1].order(), HistoryOrder::new(1, 1));
    let mut taller = lines;
    taller.scale = PixelScale::new(4);
    let rows = vec![wrow(3, 160, ChangeLocation::End), synthetic, wrow(1, 200, ChangeLocation::At(-10))];
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), lines: Some(taller), animation: TransactionAnimation::Instant, ..PositionTransaction::new() };
    let removed = plan(&engine, &mut tx, RowWindow::Full(rows), true).unwrap();
    let _ = engine.apply(&tx, snap(1_000.0, 0, true));
    assert!(removed.is_empty());
    assert_eq!(engine.lines(), taller);
    let hits = all_hits(&engine);
    assert_eq!(hits.iter().map(|h| h.key().0).collect::<Vec<_>>(), vec![3, 2, 1]);
    assert_eq!(hits.iter().map(|h| h.height_px()).collect::<Vec<_>>(), vec![160, 15, 200]);
    assert_eq!(hits[1].order(), HistoryOrder::new(3, 1));
}

#[test]
fn loading_keeps_rows_and_revised_orders_until_an_intent_applies() {
    let mut engine = PositionEngine::new(viewport_lines(), PositionConfiguration::new(), 512);
    let _ = open_window(&mut engine, vec![wrow_default(1), wrow_default(2)]);
    let mut second = wrow_default(2);
    second.order = Some(HistoryOrder::new(99, 0));
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    let _ = plan(&engine, &mut tx, RowWindow::Full(vec![wrow_default(1), second]), true).unwrap();
    let revised = engine.apply(&tx, snap(1_000.0, 0, true));
    assert!(!revised.changes_geometry);
    assert_eq!(all_hits(&engine).last().map(RowHit::order), second.order);
    let mut ignored_tx = PositionTransaction { window: Some(WindowEdges::WHOLE), cause: TransactionCause::Loading, ..PositionTransaction::new() };
    let ignored_removed = plan(&engine, &mut ignored_tx, RowWindow::Full(Vec::new()), true).unwrap();
    let _ = engine.apply(&ignored_tx, snap(1_000.0, 0, true));
    assert!(ignored_removed.is_empty());
    assert_eq!(all_hits(&engine).iter().map(|h| h.key().0).collect::<Vec<_>>(), vec![1, 2]);
    let third = WindowRow { key: RowKey(3), height_px: 40, flags: RowFlags::EMPTY, order: None, location: ChangeLocation::End };
    let mut edit_tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    let _ = plan(
        &engine,
        &mut edit_tx,
        RowWindow::Changes(RowChanges { count: 3, inserted: vec![(2, third)], ..RowChanges::default() }),
        true,
    )
    .unwrap();
    let _ = engine.apply(&edit_tx, snap(1_000.0, 0, true));
    assert_eq!(all_hits(&engine).last().map(RowHit::order), Some(HistoryOrder::new(99, 1)));
    let mut load_tx = PositionTransaction {
        window: Some(WindowEdges::WHOLE),
        intents: vec![Intent::new(engine.mint_intent_id(), IntentKind::Open(Opening::new(OpeningPlacement::Newest, None)))],
        cause: TransactionCause::Loading,
        ..PositionTransaction::new()
    };
    let loaded_removed = plan(&engine, &mut load_tx, RowWindow::Full(vec![second]), true).unwrap();
    let _ = engine.apply(&load_tx, snap(1_000.0, 0, true));
    assert_eq!(loaded_removed, vec![RowKey(1), RowKey(3)]);
    assert_eq!(all_hits(&engine).iter().map(|h| h.key().0).collect::<Vec<_>>(), vec![2]);
}

#[test]
fn pin_follow_requires_a_visible_arrival_at_the_newest_edge() {
    for sparse in [false, true] {
        for (visible, allowed, newest) in [(true, true, true), (true, false, true), (false, true, true), (true, true, false)] {
            let mut engine = PositionEngine::new(viewport_lines(), PositionConfiguration::new(), 512);
            let mut rows: Vec<WindowRow> = (1..=60).map(|k| wrow(k, 100, ChangeLocation::End)).collect();
            let first = open_window(&mut engine, rows.clone());
            assert_eq!(first.mode.kind, ModeKind::Pinned);
            let last = wrow(61, 100, ChangeLocation::End);
            let update = if sparse {
                RowWindow::Changes(RowChanges { count: 61, inserted: vec![(60, last)], ..RowChanges::default() })
            } else {
                rows.push(last);
                RowWindow::Full(rows)
            };
            let mut tx = PositionTransaction { window: Some(WindowEdges::new(true, newest)), ..PositionTransaction::new() };
            let _ = plan(&engine, &mut tx, update, allowed).unwrap();
            let result = engine.apply(&tx, snap(1_000.02, first.offset_px, visible));
            assert_eq!(engine.row_count(), 61);
            if visible && allowed && newest {
                let follow = result.pin_follow.expect("expected pin follow");
                assert_eq!(result.mode.kind, ModeKind::Pinned);
                assert_eq!(result.offset_px, first.offset_px + 100);
                assert_eq!(follow.from_offset_px, first.offset_px);
                assert_eq!(follow.curve, MotionCurve::ROWS);
                assert_eq!(
                    Some(follow.held.row_top_screen_y_px()),
                    engine.top_px(follow.held.key).map(|top| top - follow.from_offset_px)
                );
            } else {
                assert_eq!(result.pin_follow, None);
            }
        }
    }
}
