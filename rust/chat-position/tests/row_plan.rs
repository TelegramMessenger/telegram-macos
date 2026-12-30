#![forbid(unsafe_code)]

use std::str::SplitWhitespace;

use telegram_chat_position::row_plan::{RowChanges, RowPlanner, RowWindow, WindowRow};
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

fn apply(engine: &mut PositionEngine, tx: &PositionTransaction) {
    let offset = engine.offset_px();
    engine.apply(tx, Snapshot::new(PositionTime::new(1.0), offset, offset, None, true));
}

#[test]
fn swift_row_operations() {
    let mut engine = engine();
    let mut planner = RowPlanner::default();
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
        let removed = planner.plan(&engine, &mut tx, rows, allow).unwrap();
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
    let mut planner = RowPlanner::default();
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    for rows in ["2 1 1;F;1 10 0 42 0 0", "2 1 1;F;1 10 0 99 2147483647 0"] {
        planner.plan(&engine, &mut tx, window(rows).3, true).unwrap();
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
        assert!(planner.plan(&engine, &mut tx, rows, true).is_none());
    }
    let rows = window("2 1 1;D 2;+ 1 2 10 0 - 0").3;
    planner.plan(&engine, &mut tx, rows, true).unwrap();
    assert_eq!(tx.ops, [operation("I 1 2 10 0 99 -2147483648 1")]);
    apply(&mut engine, &tx);
    let rows = window("2 1 1;F;9 80 0 - 0").3;
    assert_eq!(planner.plan(&engine, &mut tx, rows, true), Some(vec![RowKey(1), RowKey(2)]));
    assert_eq!(tx.ops, [operation("R 9 80 0 -4611686018427387904 1 0")]);
}

#[test]
fn first_occurrence_decides_height_order_and_arrivals() {
    let mut engine = engine();
    let mut planner = RowPlanner::default();
    let mut tx = PositionTransaction { window: Some(WindowEdges::WHOLE), ..PositionTransaction::new() };
    let rows = window("2 1 1;F;1 10 0 42 0 0;1 12 0 99 0 0;2 20 0 - 0").3;
    assert_eq!(planner.plan(&engine, &mut tx, rows, true), Some(vec![]));
    assert_eq!(tx.ops, [operation("R 1 10 0 42 0 0 2 20 0 42 1 0")]);
    apply(&mut engine, &tx);
    let rows = window("2 1 1;F;1 10 0 42 0 0;1 12 0 99 0 0;3 30 0 - 0;1 15 0 22 0 0").3;
    assert_eq!(planner.plan(&engine, &mut tx, rows, true), Some(vec![RowKey(2)]));
    assert_eq!(tx.ops, [operation("D 2"), operation("I 1 3 30 0 42 1 1")]);
}

#[test]
fn sparse_edits_across_leaves_match_the_complete_window() {
    let mut engine = engine();
    let mut planner = RowPlanner::default();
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
    planner.plan(&engine, &mut tx, RowWindow::Full(rows.clone()), false).unwrap();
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
    let expected = RowPlanner::default().plan(&engine, &mut full, RowWindow::Full(rows.clone()), true).unwrap();
    let removed = planner.plan(&engine, &mut tx, RowWindow::Changes(changes), true).unwrap();
    assert_eq!(removed, expected);
    assert_eq!(tx.ops, full.ops);
    apply(&mut engine, &tx);
    assert_eq!(engine.row_count(), rows.len());
    for (index, row) in rows.iter().enumerate() {
        assert_eq!(engine.geometry().index(row.key), Some(index));
        assert_eq!(engine.geometry().height_px(row.key), Some(row.height_px));
    }
}
