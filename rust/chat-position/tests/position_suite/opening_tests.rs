use telegram_chat_position::*;

use super::support::harness::{self, assert_approx, default_tolerance, key, run_checked, DEFAULT_INVARIANTS};
use super::support::invariants::InvariantId;
use super::support::scenario::{InsertSpec, JumpSpec, LocationSpec, OpeningSpec, RowRef, RowSelection, Scenario, ScenarioEvent, ScenarioStart, SimInput};
use super::support::world::{Viewport, World, WorldRow};
use super::support::{open_fixture, test_snapshot};

#[test]
fn testNewestAndShortOpenings() {
    let viewport = Viewport::default();
    let c1 = run_checked(
        Scenario::new("C1", ScenarioStart::Open(OpeningSpec::Newest), 40)
            .with_world(World::w300(Some(250..300), None))
            .at(3, ScenarioEvent::ReplaceWindow(200..300)),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(c1.result.mode(0).map(|m| m.kind), Some(ModeKind::Pinned));
    assert_eq!(c1.decisions().first().and_then(|d| d.0.instant_reason), Some(InstantReason::OpeningFrameZero));
    assert_approx(c1.result.row(key(299), 0).unwrap().presented_bottom_pt(), viewport.bottom_pt - viewport.rest_gap_pt, 0.5, "C1");
    c1.assert_still(&[key(299), key(298)], 0..=39, default_tolerance(), "C1");

    let c2 = run_checked(
        Scenario::new("C2", ScenarioStart::Open(OpeningSpec::Newest), 50)
            .with_world(World::w5())
            .at(5, ScenarioEvent::Incoming { height_pt: 60.0 }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_approx(c2.result.row(key(4), 0).unwrap().presented_bottom_pt(), viewport.bottom_pt - viewport.rest_gap_pt, 0.5, "C2");
    assert_approx(c2.result.displacement(key(0), 4, 49).unwrap_or(f64::NAN), -60.0, 0.5, "C2 disp");
    assert_eq!(c2.result.mode(49).map(|m| m.kind), Some(ModeKind::Pinned));

    let world = World::w300(None, None);
    let mut engine = PositionEngine::new(world.lines(), PositionConfiguration::new(), 512);
    let opened = open_fixture(
        &mut engine,
        world.loaded_specs(),
        OpeningPlacement::Newest,
        WindowEdges::WHOLE,
        Some(world.lines()),
        TransactionAnimation::Structural,
        test_snapshot(1_000.0, 0, None, true),
    );
    let loading = engine.apply(
        &PositionTransaction { ops: vec![RowOp::ReplaceWindow(vec![])], cause: TransactionCause::Loading, ..PositionTransaction::new() },
        test_snapshot(1_000.0, opened.offset_px, None, true),
    );
    assert_eq!(loading.offset_px, opened.offset_px);
    assert_eq!(engine.row_count(), 300);
    assert_eq!(loading.mode.kind, ModeKind::Pinned);
}

#[test]
fn testUnreadDividerHoldsAndYieldsNearNewest() {
    let viewport = Viewport::default();
    let mut world = World::w300d();
    let divider = RowKey(600_192);
    let insert_idx = world.history.iter().position(|r| r.key == 1_192).unwrap();
    world.history.insert(
        insert_idx,
        WorldRow::new(
            divider.0,
            30.0,
            RowFlags::UNREAD_DIVIDER.union(RowFlags::NOT_ANCHORABLE),
            HistoryOrder::new(1_700_000_000 + 192 * 60, -2),
        ),
    );
    world.loaded = 0..world.history.len();
    let div_idx = world.history.iter().position(|r| r.key == divider.0).unwrap();
    let last_idx = world.history.len() - 1;
    let c3 = run_checked(
        Scenario::new("C3", ScenarioStart::Open(OpeningSpec::Unread(div_idx)), 70)
            .with_world(world)
            .at(4, ScenarioEvent::Grow { target: RowRef::R(last_idx), by_pt: 50.0, at: LocationSpec::End, by_user: false })
            .at(6, ScenarioEvent::Incoming { height_pt: 90.0 })
            .at(8, ScenarioEvent::Insets { top_pt: Some(104.0), bottom_pt: None, curve: Some(MotionCurve::EaseOut { duration: 0.25 }) }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(c3.result.mode(0).and_then(|m| m.hold), Some(HoldKind::OpeningUnread));
    c3.assert_placed(divider, viewport.top_pt, 0, default_tolerance(), "C3");
    c3.assert_still(&[divider], 0..=7, default_tolerance(), "C3");
    c3.assert_placed(divider, 104.0, 69, default_tolerance(), "C3 end");

    let c4 = run_checked(
        Scenario::new("C4", ScenarioStart::Open(OpeningSpec::Unread(298)), 40).at(4, ScenarioEvent::Incoming { height_pt: 70.0 }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(c4.result.mode(0).map(|m| m.kind), Some(ModeKind::Pinned));
    assert_eq!(c4.result.mode(39).map(|m| m.kind), Some(ModeKind::Pinned));
}

#[test]
fn testSavedOpeningHoldsFallsBackAndClamps() {
    let viewport = Viewport::default();
    let full = [InvariantId::Instant, InvariantId::Anchor, InvariantId::Side, InvariantId::Presence, InvariantId::Rest];
    let c5 = run_checked(
        Scenario::new("C5", ScenarioStart::Open(OpeningSpec::Saved(120, 30.0)), 40)
            .at(3, ScenarioEvent::Grow { target: RowRef::R(119), by_pt: 40.0, at: LocationSpec::End, by_user: false })
            .at(5, ScenarioEvent::Grow { target: RowRef::R(125), by_pt: 40.0, at: LocationSpec::End, by_user: false }),
        PositionConfiguration::new(),
        None,
        &full,
    );
    assert_eq!(c5.result.mode(0).and_then(|m| m.hold), Some(HoldKind::OpeningSaved));
    c5.assert_placed(key(120), viewport.top_pt + 30.0, 0, default_tolerance(), "C5");
    c5.assert_still(&[key(120), key(121)], 0..=39, default_tolerance(), "C5");

    let world = World::w300(None, None);
    let mut engine = PositionEngine::new(world.lines(), PositionConfiguration::new(), 512);
    let fallback = open_fixture(
        &mut engine,
        world.loaded_specs(),
        OpeningPlacement::Saved { key: RowKey(9_999), distance_px: 300, order: world.history[140].order },
        WindowEdges::WHOLE,
        Some(world.lines()),
        TransactionAnimation::Structural,
        test_snapshot(1_000.0, 0, None, true),
    );
    assert_eq!(fallback.mode.anchor.map(|a| a.key), Some(key(140)));
    assert_eq!(fallback.mode.anchor.map(|a| a.distance_px), Some(0));
    assert_eq!(engine.top_px(key(140)).unwrap() - fallback.offset_px, world.lines().top_px);

    let clamped = run_checked(
        Scenario::new("C5 clamp", ScenarioStart::Open(OpeningSpec::Saved(299, 0.0)), 10),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Presence, InvariantId::Rest],
    );
    assert_eq!(clamped.result.mode(0).map(|m| m.kind), Some(ModeKind::Pinned));

    let c13 = run_checked(
        Scenario::new("C13", ScenarioStart::Open(OpeningSpec::Saved(100, 0.0)), 50)
            .at(2, ScenarioEvent::Insert { count: 5, height_pt: 64.0, at: InsertSpec::Before(RowRef::R(90)) })
            .at(4, ScenarioEvent::Grow { target: RowRef::R(100), by_pt: 30.0, at: LocationSpec::End, by_user: false })
            .at(6, ScenarioEvent::Insert { count: 3, height_pt: 50.0, at: InsertSpec::After(RowRef::R(104)) }),
        PositionConfiguration::new(),
        None,
        &full,
    );
    c13.assert_still(&[key(100)], 0..=49, default_tolerance(), "C13");
    assert_eq!(c13.result.mode(49).and_then(|m| m.hold), Some(HoldKind::OpeningSaved));
}

#[test]
fn testFocusAnchorOnlyOldestAndHiddenOpenings() {
    let viewport = Viewport::default();
    let mid = (viewport.top_pt + viewport.bottom_pt) / 2.0;
    let c6 = run_checked(
        Scenario::new("C6", ScenarioStart::Open(OpeningSpec::Focus(150, None)), 30).at(5, ScenarioEvent::Incoming { height_pt: 80.0 }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(c6.result.mode(0).and_then(|m| m.hold), Some(HoldKind::OpeningFocus));
    let row = c6.result.row(key(150), 0).unwrap();
    assert_approx(row.presented_top_pt + row.presented_height_pt / 2.0, mid, 0.5, "C6");
    let hl_frames: Vec<isize> = c6.result.highlight_starts.iter().map(|h| h.frame).collect();
    assert_eq!(hl_frames, vec![-1]);
    assert_eq!(c6.result.highlight_starts.first().map(|h| h.key), Some(key(150)));

    let c6_clamp = run_checked(
        Scenario::new("C6 clamp", ScenarioStart::Open(OpeningSpec::Focus(298, None)), 30).at(5, ScenarioEvent::Incoming { height_pt: 80.0 }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(c6_clamp.result.mode(29).map(|m| m.kind), Some(ModeKind::Held));
    c6_clamp.assert_still(&[key(298)], 0..=29, default_tolerance(), "C6 clamp");

    let mut tall_world = World::w300(None, None);
    tall_world.history[150].height_pt = 1500.0;
    let c7 = run_checked(
        Scenario::new("C7", ScenarioStart::Open(OpeningSpec::Focus(150, None)), 10).with_world(tall_world.clone()),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Rest],
    );
    c7.assert_placed(key(150), viewport.top_pt + viewport.top_clearance_pt, 0, default_tolerance(), "C7");
    let c7_quote = run_checked(
        Scenario::new("C7 quote", ScenarioStart::Open(OpeningSpec::Focus(150, Some(FocusRect::new(1600, 1800)))), 10).with_world(tall_world),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Rest],
    );
    assert_approx(c7_quote.result.row(key(150), 0).unwrap().presented_top_pt + 850.0, mid, 0.5, "C7 quote");

    let c8 = run_checked(
        Scenario::new("C8", ScenarioStart::Open(OpeningSpec::AnchorOnly(150)), 40).at_many(
            4,
            vec![
                ScenarioEvent::KeepInPlace(RowRef::R(150)),
                ScenarioEvent::Insert { count: 2, height_pt: 70.0, at: InsertSpec::After(RowRef::R(150)) },
            ],
        ),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(c8.result.mode(0).and_then(|m| m.hold), Some(HoldKind::OpeningAnchorOnly));
    assert_approx(c8.result.row(key(150), 0).unwrap().presented_bottom_pt(), viewport.bottom_pt, 0.5, "C8");
    assert_eq!(c8.result.mode(39).and_then(|m| m.hold), Some(HoldKind::OpeningAnchorOnly));
    c8.assert_still(&[key(150)], 0..=39, default_tolerance(), "C8");

    let c9 = run_checked(
        Scenario::new("C9", ScenarioStart::Open(OpeningSpec::Oldest), 30).at(
            3,
            ScenarioEvent::Grow { target: RowRef::R(3), by_pt: 50.0, at: LocationSpec::End, by_user: false },
        ),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Instant, InvariantId::Anchor, InvariantId::Side, InvariantId::Presence, InvariantId::Rest],
    );
    assert_eq!(c9.result.mode(0).and_then(|m| m.hold), Some(HoldKind::OpeningOldest));
    c9.assert_placed(key(0), viewport.top_pt, 29, default_tolerance(), "C9");

    let c16 = run_checked(
        Scenario::new("C16", ScenarioStart::Pinned, 60)
            .at(2, ScenarioEvent::Hide)
            .at(4, ScenarioEvent::Incoming { height_pt: 120.0 })
            .at(6, ScenarioEvent::Jump(RowRef::R(150), JumpSpec::default()))
            .at(8, ScenarioEvent::Incoming { height_pt: 60.0 })
            .at(20, ScenarioEvent::Show),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Presence, InvariantId::Rest],
    );
    let hidden: Vec<_> = c16.decisions().iter().filter(|(_, f)| *f >= 2 && *f < 20).collect();
    assert!(!hidden.is_empty());
    assert!(hidden.iter().all(|(d, _)| d.motion == Motion::Instant));
    c16.assert_still(&[key(150)], 20..=59, default_tolerance(), "C16");
    assert_eq!(c16.result.highlight_starts.first().map(|h| h.frame), Some(20));
    let _ = harness::DEFAULT_INVARIANTS;
}
#[test]
fn testSavedOpeningKeepsItsPlaceWhileTheWindowChangesSize() {
    let steps = [700.0, 860.0, 640.0, 1_032.0, 760.0, 800.0];
    for distance_pt in [-60.0, -20.0, 0.0, 30.0] {
        let mut scenario =
            Scenario::new("Saved window size", ScenarioStart::Open(OpeningSpec::Saved(120, distance_pt)), 60);
        for (step, height_pt) in steps.into_iter().enumerate() {
            let factor = if step % 2 == 0 { 1.25 } else { 0.8 };
            scenario = scenario
                .at(5 + step * 8, ScenarioEvent::Reflow { rows: RowSelection::All, factor })
                .at(5 + step * 8, ScenarioEvent::Viewport(height_pt));
        }
        let run =
            run_checked(scenario, PositionConfiguration::new(), None, &[InvariantId::Presence, InvariantId::Rest]);
        assert_eq!(run.result.mode(59).and_then(|m| m.hold), Some(HoldKind::OpeningSaved));
        assert_approx(
            run.result.displacement(key(120), 0, 59).unwrap_or(f64::NAN),
            0.0,
            0.5,
            "same message, same offset",
        );
    }
}

#[test]
fn testAJumpAfterReopeningKeepsItsRowInViewWhenTheWindowShrinks() {
    let height_pt = 520.0;
    let bottom_pt = height_pt - (Viewport::default().height_pt - Viewport::default().bottom_pt);
    let centred = JumpSpec { animated: false, ..JumpSpec::default() };
    let edge = JumpSpec { placement: JumpPlacement::MinimalVisible, ..centred };
    let openings = [
        (OpeningSpec::Saved(120, -20.0), Some((140, centred)), 140, HoldKind::Jump),
        (OpeningSpec::Saved(120, -20.0), Some((140, edge)), 140, HoldKind::Jump),
        (OpeningSpec::Saved(120, -20.0), Some((102, edge)), 102, HoldKind::Jump),
        (OpeningSpec::Saved(120, -20.0), Some((122, centred)), 122, HoldKind::Jump),
        (OpeningSpec::Focus(125, None), None, 125, HoldKind::OpeningFocus),
        (OpeningSpec::AnchorOnly(125), None, 125, HoldKind::OpeningAnchorOnly),
    ];
    for (opening, jump, target, hold) in openings {
        let mut scenario = Scenario::new("Jump then shrink", ScenarioStart::Open(opening), 60);
        if let Some((row, spec)) = jump {
            scenario = scenario.at(5, ScenarioEvent::Jump(RowRef::R(row), spec));
        }
        let run = run_checked(
            scenario.at(30, ScenarioEvent::Viewport(height_pt)),
            PositionConfiguration::new(),
            None,
            &[InvariantId::Presence, InvariantId::Rest],
        );
        assert_eq!(run.result.mode(59).and_then(|m| m.hold), Some(hold));
        let row = run.result.row(key(target), 59).expect("the row jumped to");
        assert!(row.presented_top_pt >= Viewport::default().top_pt - 0.5, "{target} top {}", row.presented_top_pt);
        assert!(
            row.presented_bottom_pt() <= bottom_pt + 0.5,
            "{target} bottom {} > {bottom_pt}",
            row.presented_bottom_pt()
        );
    }
}

#[test]
fn an_unread_divider_stands_below_the_header_only_when_the_new_posts_fill_the_screen() {
    for height in [54., 1200.] {
        let mut world = World::w300d();
        let divider = RowKey(600_299);
        let index = world.history.len() - 1;
        world.history[index].height_pt = height;
        let order = HistoryOrder::new(world.history[index].order.major, -2);
        world.history.insert(index, WorldRow::new(divider.0, 30., RowFlags::UNREAD_DIVIDER.union(RowFlags::NOT_ANCHORABLE), order));
        world.loaded = 0..world.history.len();
        let run = run_checked(
            Scenario::new("divider", ScenarioStart::Open(OpeningSpec::Unread(index)), 54)
                .with_world(world)
                .at(21, ScenarioEvent::Insets { top_pt: Some(104.), bottom_pt: None, curve: Some(MotionCurve::EaseOut { duration: 0.2 }) })
                .at(50, ScenarioEvent::Input(SimInput::Wheel(-3))),
            PositionConfiguration::new(),
            None,
            &DEFAULT_INVARIANTS,
        );
        if height < 100. {
            let view = Viewport::default();
            assert!(run.result.row(divider, 0).unwrap().presented_top_pt > view.top_pt + view.height_pt / 2.);
            run.assert_still(&[divider], 0..=49, default_tolerance(), "opening at the newest post");
            continue;
        }
        run.assert_placed(divider, Viewport::default().top_pt, 0, default_tolerance(), "first frame");
        run.assert_still(&[divider], 0..=20, default_tolerance(), "opening");
        run.assert_placed(divider, 104., 49, default_tolerance(), "late panel");
        assert!(run.decisions().iter().any(|(d, f)| *f == 50 && d.hold_release == Some(HoldRelease::UserInput)));
    }
}
