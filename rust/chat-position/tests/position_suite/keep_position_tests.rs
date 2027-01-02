use telegram_chat_position::*;

use super::support::harness::{assert_approx, default_tolerance, key, run_checked, EngineRun};
use super::support::invariants::InvariantId;
use super::support::scenario::{InsertSpec, LocationSpec, OpeningSpec, RowRef, RowSelection, Scenario, ScenarioEvent, ScenarioStart};
use super::support::world::{Viewport, World, WorldRow};
use super::support::{open_fixture, test_snapshot};

const FULL: [InvariantId; 5] = [InvariantId::Instant, InvariantId::Anchor, InvariantId::Side, InvariantId::Presence, InvariantId::Rest];

fn reading(name: &str, row: usize, offset_pt: f64, frames: usize) -> Scenario {
    Scenario::new(name, ScenarioStart::Reading(row, offset_pt), frames)
}

fn moved(r: &EngineRun, row: usize, from: isize, to: isize) -> f64 {
    r.result.displacement(key(row), from, to).unwrap_or(f64::NAN)
}

#[test]
fn testGrowthAboveBelowAtAndInAnchorRow() {
    let viewport = Viewport::default();
    let below = run_checked(
        reading("C58", 100, 0.0, 50).at(20, ScenarioEvent::Grow { target: RowRef::R(102), by_pt: 80.0, at: LocationSpec::End, by_user: false }),
        PositionConfiguration::new(),
        None,
        &FULL,
    );
    assert_approx(moved(&below, 100, 15, 49), 0.0, 0.5, "C58 100");
    assert_approx(moved(&below, 103, 15, 49), 80.0, 0.5, "C58 103");
    assert_eq!(below.result.mode(49).map(|m| m.kind), Some(ModeKind::Reading));

    let oldest = run_checked(
        Scenario::new("C58 oldest", ScenarioStart::Open(OpeningSpec::Oldest), 40).at(
            5,
            ScenarioEvent::Grow { target: RowRef::R(0), by_pt: 100.0, at: LocationSpec::End, by_user: false },
        ),
        PositionConfiguration::new(),
        None,
        &FULL,
    );
    oldest.assert_placed(key(0), viewport.top_pt, 39, default_tolerance(), "C58 oldest");

    for (at, offset, growth) in [
        (LocationSpec::End, 0.0, 60.0),
        (LocationSpec::Start, 20.0, 60.0),
        (LocationSpec::Start, 0.0, 60.0),
        (LocationSpec::Start, 0.0, -20.0),
        (LocationSpec::Start, 10.0, -20.0),
    ] {
        let invs: &[InvariantId] = if growth > 0.0 { &FULL } else { &[InvariantId::Instant, InvariantId::Presence, InvariantId::Rest] };
        let r = run_checked(
            reading(&format!("C59 {at:?} {offset} {growth}"), 100, offset, 50).at(
                20,
                ScenarioEvent::Grow { target: RowRef::R(100), by_pt: growth, at, by_user: false },
            ),
            PositionConfiguration::new(),
            None,
            invs,
        );
        assert_approx(moved(&r, if at == LocationSpec::End { 100 } else { 101 }, 15, 49), 0.0, 0.5, "C59 fixed");
        assert_approx(
            moved(&r, if at == LocationSpec::End { 101 } else { 99 }, 15, 49),
            if at == LocationSpec::End { growth } else { -growth },
            0.5,
            "C59 shift",
        );
    }

    for (y, above, below_dy) in [(10.0, -40.0, 0.0), (200.0, 0.0, 40.0)] {
        let r = run_checked(
            reading(&format!("C66 {y}"), 107, 100.0, 50).at(
                20,
                ScenarioEvent::Grow { target: RowRef::R(107), by_pt: 40.0, at: LocationSpec::At(y), by_user: false },
            ),
            PositionConfiguration::new(),
            None,
            &FULL,
        );
        assert_approx(moved(&r, 106, 15, 49), above, 0.5, "C66 above");
        assert_approx(moved(&r, 108, 15, 49), below_dy, 0.5, "C66 below");
    }

    let above = run_checked(
        reading("C64", 100, 10.0, 50)
            .at(20, ScenarioEvent::SetHeight { target: RowRef::R(98), pt: 160.0, at: LocationSpec::Whole })
            .at(22, ScenarioEvent::Grow { target: RowRef::R(99), by_pt: 30.0, at: LocationSpec::Start, by_user: false }),
        PositionConfiguration::new(),
        None,
        &FULL,
    );
    assert_approx(moved(&above, 100, 15, 49), 0.0, 0.5, "C64 100");
    assert_approx(moved(&above, 97, 15, 49), -(160.0 - 72.0 + 30.0), 0.5, "C64 97");
}

#[test]
fn testPinnedHeldAndOffscreenUpdates() {
    let viewport = Viewport::default();
    let pinned = run_checked(
        Scenario::new("C60", ScenarioStart::Pinned, 60)
            .at(3, ScenarioEvent::Grow { target: RowRef::R(299), by_pt: 90.0, at: LocationSpec::End, by_user: false })
            .at(8, ScenarioEvent::Grow { target: RowRef::R(297), by_pt: 40.0, at: LocationSpec::Start, by_user: false }),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Instant, InvariantId::Pin, InvariantId::Presence, InvariantId::Rest],
    );
    assert_approx(pinned.result.row(key(299), 59).unwrap().presented_bottom_pt(), viewport.bottom_pt - viewport.rest_gap_pt, 0.5, "C60");
    assert_eq!(pinned.result.mode(59).map(|m| m.kind), Some(ModeKind::Pinned));

    let held = run_checked(
        Scenario::new("C61", ScenarioStart::Held(150, JumpPlacement::Center), 50)
            .at(5, ScenarioEvent::Grow { target: RowRef::R(150), by_pt: 60.0, at: LocationSpec::End, by_user: false })
            .at(9, ScenarioEvent::Grow { target: RowRef::R(149), by_pt: 30.0, at: LocationSpec::End, by_user: false }),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Instant, InvariantId::Anchor, InvariantId::Presence, InvariantId::Rest],
    );
    assert_eq!(held.result.mode(49).map(|m| m.kind), Some(ModeKind::Held));
    assert_approx(moved(&held, 150, 0, 49), 0.0, 0.5, "C61");

    let offscreen = run_checked(
        reading("C62", 100, 0.0, 50).at_many(
            20,
            vec![
                ScenarioEvent::Grow { target: RowRef::R(40), by_pt: 300.0, at: LocationSpec::End, by_user: false },
                ScenarioEvent::Grow { target: RowRef::R(180), by_pt: -20.0, at: LocationSpec::End, by_user: false },
                ScenarioEvent::Insert { count: 4, height_pt: 100.0, at: InsertSpec::Before(RowRef::R(50)) },
                ScenarioEvent::Delete(vec![RowRef::R(200), RowRef::R(201)]),
            ],
        ),
        PositionConfiguration::new(),
        None,
        &FULL,
    );
    offscreen.assert_still(&[key(100), key(101), key(103)], 15..=49, default_tolerance(), "C62");

    let batch = run_checked(
        reading("C67", 100, 0.0, 50).at_many(
            20,
            vec![
                ScenarioEvent::Grow { target: RowRef::R(97), by_pt: 20.0, at: LocationSpec::End, by_user: false },
                ScenarioEvent::Grow { target: RowRef::R(98), by_pt: 30.0, at: LocationSpec::End, by_user: false },
                ScenarioEvent::Grow { target: RowRef::R(101), by_pt: 40.0, at: LocationSpec::End, by_user: false },
                ScenarioEvent::Grow { target: RowRef::R(103), by_pt: -10.0, at: LocationSpec::End, by_user: false },
            ],
        ),
        PositionConfiguration::new(),
        None,
        &FULL,
    );
    assert_approx(moved(&batch, 97, 15, 49), -50.0, 0.5, "C67 97");
    assert_approx(moved(&batch, 102, 15, 49), 40.0, 0.5, "C67 102");
    assert_approx(moved(&batch, 104, 15, 49), 30.0, 0.5, "C67 104");
    assert_eq!(batch.result.records.iter().filter(|r| r.frame == 20).count(), 1);
}

#[test]
fn testRenameRegroupAndMoveKeepAnchor() {
    let r = run_checked(
        reading("C71", 100, 30.0, 50)
            .at(20, ScenarioEvent::Rename { target: RowRef::R(100), to_key: 77_100 })
            .at(24, ScenarioEvent::Regroup { members: vec![RowRef::Key(77_100), RowRef::R(101)], into_key: 77_200, height_pt: 106.0 }),
        PositionConfiguration::new(),
        None,
        &FULL,
    );
    assert_eq!(r.result.mode(49).and_then(|m| m.anchor).map(|a| a.key), Some(RowKey(77_200)));
    r.assert_still(&[key(99), key(102)], 15..=49, default_tolerance(), "C71");

    for members in [vec![RowRef::R(100), RowRef::R(101)], vec![RowRef::R(101), RowRef::R(100)]] {
        let album = run_checked(
            reading("album", 100, 30.0, 50).at(20, ScenarioEvent::Regroup { members, into_key: 1_101, height_pt: 106.0 }),
            PositionConfiguration::new(),
            None,
            &FULL,
        );
        assert_eq!(album.result.mode(49).and_then(|m| m.anchor).map(|a| a.key), Some(key(101)));
        assert_eq!(
            album.result.mode(49).and_then(|m| m.anchor).map(|a| a.point_px),
            album.result.mode(15).and_then(|m| m.anchor).map(|a| a.point_px)
        );
        album.assert_still(&[key(99), key(102)], 15..=49, default_tolerance(), "album");
    }

    let moved_run = run_checked(
        reading("C140", 100, 0.0, 50).at(20, ScenarioEvent::Move { target: RowRef::R(98), to: InsertSpec::After(RowRef::R(103)) }),
        PositionConfiguration::new(),
        None,
        &FULL,
    );
    assert_approx(moved(&moved_run, 100, 15, 49), 0.0, 0.5, "C140 100");
    assert_approx(moved(&moved_run, 104, 15, 49), 72.0, 0.5, "C140 104");
}

#[test]
fn testDeletionsInReadingHeldAndPinned() {
    let viewport = Viewport::default();
    let below = run_checked(
        reading("C74", 100, 0.0, 50).at(20, ScenarioEvent::Delete(vec![RowRef::R(102)])),
        PositionConfiguration::new(),
        None,
        &FULL,
    );
    assert_approx(moved(&below, 103, 15, 49), -88.0, 0.5, "C74 103");
    assert_approx(moved(&below, 101, 15, 49), 0.0, 0.5, "C74 101");

    let anchor_del = run_checked(
        reading("C75", 105, 100.0, 50).at(20, ScenarioEvent::Delete(vec![RowRef::R(105)])),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Instant, InvariantId::Presence, InvariantId::Rest],
    );
    anchor_del.assert_placed(key(106), viewport.top_pt, 49, default_tolerance(), "C75");
    assert_eq!(anchor_del.result.mode(49).and_then(|m| m.anchor).map(|a| a.key), Some(key(106)));

    let held_del = run_checked(
        Scenario::new("C76", ScenarioStart::Held(150, JumpPlacement::Center), 50).at(5, ScenarioEvent::Delete(vec![RowRef::R(150)])),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Instant, InvariantId::Presence, InvariantId::Rest],
    );
    assert_eq!(held_del.result.mode(49).map(|m| m.kind), Some(ModeKind::Reading));
    assert!(held_del.decisions().iter().any(|(d, _)| d.hold_release == Some(HoldRelease::HeldRowDeleted)));
    assert_approx(
        held_del.result.row(key(151), 49).unwrap().presented_top_pt,
        held_del.result.row(key(149), 4).unwrap().presented_bottom_pt(),
        0.5,
        "C76",
    );

    let pinned_del = run_checked(
        Scenario::new("C78", ScenarioStart::Pinned, 50).at(4, ScenarioEvent::Delete(vec![RowRef::R(299)])),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Instant, InvariantId::Pin, InvariantId::Presence, InvariantId::Rest],
    );
    assert_approx(pinned_del.result.row(key(298), 49).unwrap().presented_bottom_pt(), viewport.bottom_pt - viewport.rest_gap_pt, 0.5, "C78");
    assert_eq!(pinned_del.result.mode(49).map(|m| m.kind), Some(ModeKind::Pinned));
}

#[test]
fn testExcludedRowsAdsReflowAndWindowReplacement() {
    let viewport = Viewport::default();
    let dated = World::w300d();
    let first = dated.history.iter().position(|r| r.key == 1_096).unwrap();
    let c72 = run_checked(
        Scenario::new("C72", ScenarioStart::Reading(first, 0.0), 50)
            .with_world(dated)
            .at(20, ScenarioEvent::Insert { count: 1, height_pt: 30.0, at: InsertSpec::Before(RowRef::R(95)) }),
        PositionConfiguration::new(),
        None,
        &FULL,
    );
    assert!(!c72.decisions().iter().any(|(d, _)| d.mode.anchor.map_or(0, |a| a.key.0) >= 500_000));

    let mut ad_world = World::w300(None, None);
    ad_world.history.push(WorldRow::new(990_000, 120.0, RowFlags::SPONSORED, HistoryOrder::new(1_800_000_000, 0)));
    ad_world.loaded = 0..ad_world.history.len();
    let c79 = run_checked(
        Scenario::new("C79", ScenarioStart::Pinned, 40)
            .with_world(ad_world)
            .at(5, ScenarioEvent::Incoming { height_pt: 70.0 }),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Instant, InvariantId::Pin, InvariantId::Presence, InvariantId::Rest],
    );
    assert_approx(c79.result.row(key(299), 4).unwrap().presented_bottom_pt(), viewport.bottom_pt - viewport.rest_gap_pt, 0.5, "C79");

    let mut zero_world = World::w300(None, None);
    zero_world.history[100].height_pt = 0.0;
    let c83 = run_checked(
        Scenario::new("C83", ScenarioStart::Reading(101, 0.0), 40)
            .with_world(zero_world)
            .at(20, ScenarioEvent::Grow { target: RowRef::R(99), by_pt: 20.0, at: LocationSpec::End, by_user: false }),
        PositionConfiguration::new(),
        None,
        &FULL,
    );
    assert!(!c83.decisions().iter().any(|(d, _)| d.mode.anchor.map(|a| a.key) == Some(key(100))));

    let c99 = run_checked(
        reading("C99", 100, 40.0, 50).at(20, ScenarioEvent::Reflow { rows: RowSelection::All, factor: 1.5 }),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Anchor, InvariantId::Presence, InvariantId::Rest],
    );
    assert_approx(c99.result.row(key(100), 49).unwrap().presented_top_pt, viewport.top_pt - 60.0, 1.0, "C99");
    assert_eq!(c99.decisions().iter().rev().find(|(_, f)| *f == 20).and_then(|(d, _)| d.instant_reason), Some(InstantReason::Reflow));

    let c53 = run_checked(
        Scenario::new("C53", ScenarioStart::Reading(150, 20.0), 40)
            .with_world(World::w300(Some(50..250), None))
            .at(20, ScenarioEvent::ReplaceWindow(40..260)),
        PositionConfiguration::new(),
        None,
        &FULL,
    );
    c53.assert_still(&[key(150), key(151)], 15..=39, default_tolerance(), "C53");
}

#[test]
fn testIgnoredDuplicateDoesNotMoveTheFocusedRowOnWindowReplacement() {
    let world = World::w300(None, None);
    let mut engine = PositionEngine::new(world.lines(), PositionConfiguration::new(), 512);
    let mut rows = world.loaded_specs();
    let target = rows[150];
    let before = open_fixture(
        &mut engine,
        rows.clone(),
        OpeningPlacement::Focus(target.key, None),
        WindowEdges::WHOLE,
        Some(world.lines()),
        TransactionAnimation::Structural,
        test_snapshot(1_000.0, 0, None, true),
    );
    assert_eq!(before.mode.anchor.map(|a| a.key), Some(target.key));
    assert!(before.mode.anchor.map_or(0, |a| a.point_px) > 1);
    let mut duplicate = target;
    duplicate.set_height_px(1);
    rows.insert(151, duplicate);
    let after = engine.apply(
        &PositionTransaction { ops: vec![RowOp::ReplaceWindow(rows.clone())], ..PositionTransaction::new() },
        test_snapshot(1_000.0, before.offset_px, None, true),
    );
    assert_eq!(after.sequence, before.sequence + 1);
    assert_eq!(engine.row_count(), rows.len() - 1);
    assert_eq!(engine.geometry().height_px(target.key), Some(target.height_px()));
    let hits = super::support::harness::row_hits(&engine);
    assert_eq!(hits.iter().find(|h| h.key() == target.key).map(RowHit::height_px), Some(target.height_px()));
    assert_eq!(after.mode.anchor, before.mode.anchor);
    assert_eq!(after.offset_px, before.offset_px);
    rows.remove(151);
    rows[150].key = rows[100].key;
    let next = engine.apply(
        &PositionTransaction { ops: vec![RowOp::ReplaceWindow(rows.clone())], ..PositionTransaction::new() },
        test_snapshot(1_000.0, after.offset_px, None, true),
    );
    assert_eq!(next.mode.anchor.map(|a| a.key), Some(rows[151].key));
    assert_eq!(engine.top_px(target.key), None);
}
