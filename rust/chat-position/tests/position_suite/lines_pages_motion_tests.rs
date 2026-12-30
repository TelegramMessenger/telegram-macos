use telegram_chat_position::*;

use super::support::harness::{assert_approx, default_tolerance, key, run, run_checked, DEFAULT_INVARIANTS};
use super::support::invariants::InvariantId;
use super::support::scenario::{InsertSpec, JumpSpec, LocationSpec, RowRef, Scenario, ScenarioEvent, ScenarioStart, SimInput};
use super::support::world::{Viewport, World};
use super::support::{open_fixture, test_snapshot};

#[test]
fn testInsetsViewportAndScaleChanges() {
    let viewport = Viewport::default();
    let c14 = run_checked(
        Scenario::new("C14", ScenarioStart::Reading(100, 0.0), 50).at(
            20,
            ScenarioEvent::Insets { top_pt: Some(104.0), bottom_pt: None, curve: Some(MotionCurve::EaseOut { duration: 0.25 }) },
        ),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Instant, InvariantId::Anchor, InvariantId::Presence, InvariantId::Rest],
    );
    c14.assert_still(&[key(100), key(101)], 15..=49, default_tolerance(), "C14");

    let c102 = run_checked(
        Scenario::new("C102", ScenarioStart::Held(150, JumpPlacement::Top { gap_px: 0 }), 60).at(
            5,
            ScenarioEvent::Insets { top_pt: Some(104.0), bottom_pt: None, curve: Some(MotionCurve::EaseOut { duration: 0.25 }) },
        ),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    c102.assert_still(&[key(150), key(151)], 4..=59, default_tolerance(), "C102");

    let c101 = run_checked(
        Scenario::new("C101", ScenarioStart::Reading(100, 0.0), 40).at(20, ScenarioEvent::Viewport(700.0)),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Presence, InvariantId::Rest],
    );
    assert_approx(c101.result.displacement(key(102), 19, 39).unwrap_or(f64::NAN), -100.0, 0.5, "C101");
    assert_eq!(c101.decisions().iter().rev().find(|(_, f)| *f == 20).and_then(|(d, _)| d.instant_reason), Some(InstantReason::ViewportHeight));

    let pinned = run_checked(
        Scenario::new("C103 pinned", ScenarioStart::Pinned, 60).at(
            5,
            ScenarioEvent::Insets { top_pt: None, bottom_pt: Some(660.0), curve: Some(MotionCurve::EaseOut { duration: 0.25 }) },
        ),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Instant, InvariantId::Pin, InvariantId::Presence, InvariantId::Rest],
    );
    assert_approx(pinned.result.row(key(299), 59).unwrap().presented_bottom_pt(), 640.0, 0.5, "C103 pinned");
    assert!(pinned.decisions().iter().any(|(d, _)| d.motion == Motion::Animated(MotionCurve::EaseOut { duration: 0.25 })));

    let reading = run_checked(
        Scenario::new("C103 reading", ScenarioStart::Reading(100, 0.0), 60).at(
            20,
            ScenarioEvent::Insets { top_pt: None, bottom_pt: Some(660.0), curve: Some(MotionCurve::EaseOut { duration: 0.25 }) },
        ),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Instant, InvariantId::Anchor, InvariantId::Presence, InvariantId::Rest],
    );
    reading.assert_still(&[key(100), key(103)], 15..=59, default_tolerance(), "C103 reading");

    let c150 = run_checked(
        Scenario::new("C150", ScenarioStart::Held(150, JumpPlacement::MinimalVisible), 60).at(
            5,
            ScenarioEvent::Insets { top_pt: None, bottom_pt: Some(600.0), curve: Some(MotionCurve::EaseOut { duration: 0.25 }) },
        ),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert!(c150.result.row(key(150), 59).unwrap().presented_bottom_pt() <= 600.5);

    let c106 = run_checked(
        Scenario::new("C106", ScenarioStart::Reading(100, 0.0), 40)
            .at(20, ScenarioEvent::Scale(1))
            .at(30, ScenarioEvent::Grow { target: RowRef::R(98), by_pt: 20.0, at: LocationSpec::End, by_user: false }),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Presence, InvariantId::Rest],
    );
    assert_eq!(c106.decisions().iter().rev().find(|(_, f)| *f == 20).and_then(|(d, _)| d.instant_reason), Some(InstantReason::Scale));
    c106.assert_placed(key(100), viewport.top_pt, 39, 1.0, "C106");
}

#[test]
fn testAViewThatGetsHigherAndLowerAgainKeepsThePlaceAtTheStartOfTheChat() {
    for (event, moved) in [
        (ScenarioEvent::Viewport(950.0), 0.0),
        (ScenarioEvent::Incoming { height_pt: 90.0 }, 0.0),
        (ScenarioEvent::Input(SimInput::Wheel(0)), 0.0),
        (ScenarioEvent::Scale(1), 0.0),
        (ScenarioEvent::Insert { count: 1, height_pt: 100.0, at: InsertSpec::Before(RowRef::R(0)) }, -260.0),
    ] {
        let name = format!("{event:?}");
        let start = run(
            Scenario::new("start", ScenarioStart::Reading(0, 40.0), 80)
                .at(20, ScenarioEvent::Viewport(1100.0))
                .at(40, event)
                .at(60, ScenarioEvent::Viewport(800.0)),
            PositionConfiguration::new(),
        );
        assert_approx(start.result.displacement(key(2), 19, 79).unwrap_or(f64::NAN), moved, 0.5, &name);
    }
}

#[test]
fn testHeldAnchorSurvivesScaleAndInsetChanges() {
    let held = run_checked(
        Scenario::new("held scale", ScenarioStart::Held(150, JumpPlacement::Top { gap_px: 0 }), 40)
            .at(5, ScenarioEvent::Scale(1))
            .at(15, ScenarioEvent::Insets { top_pt: Some(104.0), bottom_pt: None, curve: Some(MotionCurve::EaseOut { duration: 0.25 }) }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(held.result.mode(39).and_then(|m| m.hold), Some(HoldKind::Jump));
    assert_eq!(held.result.mode(39).and_then(|m| m.anchor).map(|a| a.key), Some(key(150)));
}

#[test]
fn testFirstFrameAcrossDisplaysRequestsThePageInTheScrollDirection() {
    let mk_lines = |scale: PixelScale| Lines::new(scale.px(400.0), 0, scale.px(400.0), 0, 0, scale);
    for direction in [PageDirection::Older, PageDirection::Newer] {
        let old = PixelScale::new(if direction == PageDirection::Older { 1 } else { 2 });
        let new = PixelScale::new(if direction == PageDirection::Older { 2 } else { 1 });
        let mut engine = PositionEngine::new(mk_lines(old), PositionConfiguration::new(), 64);
        let rows: Vec<RowSpec> = (0..40)
            .map(|i| RowSpec::new(key(i), old.px(100.0), RowFlags::EMPTY, HistoryOrder::new(i as i64, 0), false))
            .collect();
        let _ = open_fixture(
            &mut engine,
            rows,
            OpeningPlacement::Oldest,
            WindowEdges::WHOLE,
            None,
            TransactionAnimation::Structural,
            test_snapshot(1_000.0, 0, None, true),
        );
        let start = if direction == PageDirection::Older { 810.0 } else { 2790.0 };
        let tracking = test_snapshot(1_000.0, old.px(start), None, true);
        let _ = engine.handle(PositionEvent::InputBegan(UserInputKind::Trackpad), tracking);
        let changed = engine.apply(
            &PositionTransaction {
                window: Some(WindowEdges::new(false, false)),
                lines: Some(mk_lines(new)),
                cause: TransactionCause::Scale,
                ..PositionTransaction::new()
            },
            tracking,
        );
        assert_eq!(changed.offset_px, new.px(start));
        assert!(changed.requests.is_empty());
        let snapshot = test_snapshot(1_000.0, new.px(if direction == PageDirection::Older { 790.0 } else { 2810.0 }), None, true);
        assert_eq!(engine.handle(PositionEvent::Frame, snapshot).requests, vec![AdapterRequest::LoadPage(direction)]);
        assert!(engine.handle(PositionEvent::Frame, snapshot).requests.is_empty());
    }
}

#[test]
fn testPagingRetriesReducedMotionAndCoalescing() {
    let c93 = run_checked(
        Scenario::new("C93", ScenarioStart::Reading(103, 0.0), 40).with_world(World::w300(Some(100..200), None)),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Presence, InvariantId::Rest],
    );
    assert_eq!(c93.requests_matching(|r| *r == AdapterRequest::LoadPage(PageDirection::Older)).len(), 1);
    assert_eq!(c93.requests_matching(|r| *r == AdapterRequest::LoadPage(PageDirection::Newer)).len(), 0);
    c93.assert_still(&[key(103)], 0..=39, default_tolerance(), "C93");
    assert_eq!(c93.runner.server.loaded.start, 50);

    let c56 = run_checked(
        Scenario::new("C56", ScenarioStart::Reading(230, 0.0), 120)
            .with_world(World::w300(Some(180..250), None))
            .at(5, ScenarioEvent::Input(SimInput::Wheel(-80)))
            .at(30, ScenarioEvent::Input(SimInput::Wheel(-80)))
            .at(55, ScenarioEvent::Input(SimInput::Wheel(-80))),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert!(c56.requests_matching(|r| *r == AdapterRequest::LoadPage(PageDirection::Older)).len() >= 1);
    assert!(c56.runner.server.loaded.start < 180);

    let world = World::w300(None, None);
    let mut engine = PositionEngine::new(world.lines(), PositionConfiguration::new(), 256);
    let opened = open_fixture(
        &mut engine,
        world.loaded_specs()[100..200].to_vec(),
        OpeningPlacement::Oldest,
        WindowEdges::new(false, false),
        Some(world.lines()),
        TransactionAnimation::Structural,
        test_snapshot(1_000.0, 0, None, true),
    );
    assert_eq!(opened.requests.iter().filter(|&&r| r == AdapterRequest::LoadPage(PageDirection::Older)).count(), 1);
    let snapshot = test_snapshot(1_000.0, opened.offset_px, None, true);
    assert!(!engine.handle(PositionEvent::Frame, snapshot).requests.contains(&AdapterRequest::LoadPage(PageDirection::Older)));
    assert_eq!(
        engine
            .handle(PositionEvent::PageFailed(PageDirection::Older), snapshot)
            .requests
            .iter()
            .filter(|&&r| r == AdapterRequest::LoadPage(PageDirection::Older))
            .count(),
        1
    );

    let mut reduced = PositionConfiguration::new();
    reduced.motion = MotionPolicy::Reduced;
    let c139 = run_checked(
        Scenario::new("C139", ScenarioStart::Reading(110, 0.0), 40)
            .at(2, ScenarioEvent::Jump(RowRef::R(104), JumpSpec::default()))
            .at(10, ScenarioEvent::Grow { target: RowRef::R(103), by_pt: 30.0, at: LocationSpec::End, by_user: false }),
        reduced,
        None,
        &[InvariantId::Presence, InvariantId::Rest],
    );
    assert_eq!(c139.result.highlight_starts.iter().map(|h| h.frame).collect::<Vec<_>>(), vec![2]);
    assert!(c139.decisions().iter().filter(|(_, f)| *f >= 2).all(|(d, _)| d.motion == Motion::Instant));
    assert_eq!(c139.decisions().iter().find(|(_, f)| *f == 2).and_then(|(d, _)| d.instant_reason), Some(InstantReason::ReducedMotion));

    let burst = Scenario::new("burst", ScenarioStart::Reading(100, 0.0), 80).at_many(
        20,
        vec![
            ScenarioEvent::Grow { target: RowRef::R(98), by_pt: 40.0, at: LocationSpec::End, by_user: false },
            ScenarioEvent::Grow { target: RowRef::R(102), by_pt: 60.0, at: LocationSpec::End, by_user: false },
            ScenarioEvent::Insert { count: 2, height_pt: 50.0, at: InsertSpec::After(RowRef::R(104)) },
            ScenarioEvent::Delete(vec![RowRef::R(96)]),
        ],
    );
    let mut spread = burst.clone();
    spread.coalesces_per_frame = false;
    let a = run_checked(burst, PositionConfiguration::new(), None, &DEFAULT_INVARIANTS);
    let b = run_checked(spread, PositionConfiguration::new(), None, &DEFAULT_INVARIANTS);
    assert_eq!(a.engine().offset_px(), b.engine().offset_px());
    assert_eq!(a.engine().geometry().total_px(), b.engine().geometry().total_px());
    assert_eq!(super::support::harness::row_hits(a.engine()), super::support::harness::row_hits(b.engine()));
    let tops_a: Vec<f64> = a.result.sample(79).unwrap().rows.iter().map(|r| r.presented_top_pt).collect();
    let tops_b: Vec<f64> = b.result.sample(79).unwrap().rows.iter().map(|r| r.presented_top_pt).collect();
    assert_eq!(tops_a, tops_b);
}

#[test]
fn testAViewThatGetsHigherAndLowerAgainKeepsThePlaceAtTheStartOfTheChatAndItsRows() {
    let events = [
        (ScenarioEvent::Viewport(950.0), 0.0),
        (ScenarioEvent::Incoming { height_pt: 90.0 }, 0.0),
        (ScenarioEvent::Input(SimInput::Wheel(0)), 0.0),
        (ScenarioEvent::Scale(1), 0.0),
        (ScenarioEvent::Insert { count: 1, height_pt: 100.0, at: InsertSpec::Before(RowRef::R(0)) }, -260.0),
    ];
    for (event, moved) in events {
        let run = run_checked(
            Scenario::new("start", ScenarioStart::Reading(0, 40.0), 80)
                .at(20, ScenarioEvent::Viewport(1100.0))
                .at(40, event)
                .at(60, ScenarioEvent::Viewport(800.0)),
            PositionConfiguration::new(),
            None,
            &[InvariantId::Presence],
        );
        assert_approx(run.result.displacement(key(2), 19, 79).unwrap(), moved, 0.5, "start");
    }
}
