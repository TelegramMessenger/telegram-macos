use telegram_chat_position::*;

use super::support::harness::{assert_approx, default_tolerance, key, run_checked, DEFAULT_INVARIANTS};
use super::support::scenario::{JumpSpec, RowRef, Scenario, ScenarioEvent, ScenarioStart, SimInput};
use super::support::world::{Viewport, World};

#[test]
fn testInputHoldsPinsAndReleases() {
    let v = Viewport::default();
    let pin_pt = v.bottom_pt - v.rest_gap_pt;

    let c85 = run_checked(
        Scenario::new("C85", ScenarioStart::Held(150, JumpPlacement::Center), 40).at(5, ScenarioEvent::Input(SimInput::Wheel(-2))),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert!(c85.decisions().iter().any(|(d, _)| d.hold_release == Some(HoldRelease::UserInput)));
    assert_eq!(c85.result.mode(39).map(|m| m.kind), Some(ModeKind::Reading));

    let c47 = run_checked(
        Scenario::new("C47", ScenarioStart::Pinned, 60)
            .at(3, ScenarioEvent::Input(SimInput::Wheel(0)))
            .at(5, ScenarioEvent::Incoming { height_pt: 90.0 }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert!(c47.decisions().iter().any(|(d, _)| {
        d.motion == Motion::Animated(MotionCurve::EaseOut { duration: 0.2 }) && d.mode.kind == ModeKind::Pinned && d.mode.tracking.is_none()
    }));
    assert_eq!(c47.result.mode(59).map(|m| m.kind), Some(ModeKind::Pinned));
    assert_approx(c47.result.row(RowKey(800_001), 59).unwrap().presented_bottom_pt(), pin_pt, 0.5, "C47");

    let release = run_checked(
        Scenario::new("release", ScenarioStart::Pinned, 60)
            .at(3, ScenarioEvent::Input(SimInput::Wheel(-4)))
            .at(30, ScenarioEvent::Incoming { height_pt: 90.0 })
            .at(32, ScenarioEvent::Incoming { height_pt: 60.0 }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(release.result.mode(59).map(|m| m.kind), Some(ModeKind::Reading));
    release.assert_still(&[key(299)], 25..=59, default_tolerance(), "release");

    let c95 = run_checked(
        Scenario::new("C95", ScenarioStart::Reading(296, 0.0), 80)
            .at(3, ScenarioEvent::Input(SimInput::Wheel(60)))
            .at(40, ScenarioEvent::Incoming { height_pt: 80.0 }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(c95.result.mode(39).map(|m| m.kind), Some(ModeKind::Pinned));
    assert_approx(c95.result.row(RowKey(800_001), 79).unwrap().presented_bottom_pt(), pin_pt, 0.5, "C95");
}

#[test]
fn testInputInterruptsGlidesAndWindowLoads() {
    let c94 = run_checked(
        Scenario::new("C94", ScenarioStart::Reading(110, 0.0), 60)
            .at(2, ScenarioEvent::Jump(RowRef::R(105), JumpSpec::default()))
            .at(14, ScenarioEvent::Input(SimInput::Wheel(0))),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(c94.ends(c94.result.jump_ids()[0]).into_iter().map(|e| e.reason).collect::<Vec<_>>(), vec![NavigationEndReason::UserInput]);
    assert_eq!(c94.result.highlight_starts.iter().map(|h| h.frame).collect::<Vec<_>>(), vec![14]);
    assert_eq!(c94.result.mode(59).map(|m| m.kind), Some(ModeKind::Reading));
    c94.assert_still(&[key(105)], 16..=59, default_tolerance(), "C94");

    let c127 = run_checked(
        Scenario::new("C127", ScenarioStart::Pinned, 40)
            .at(2, ScenarioEvent::Jump(RowRef::R(100), JumpSpec::default()))
            .at(3, ScenarioEvent::Input(SimInput::Wheel(0))),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(c127.ends(c127.result.jump_ids()[0]).into_iter().map(|e| e.reason).collect::<Vec<_>>(), vec![NavigationEndReason::UserInput]);
    assert!(c127.result.highlight_starts.is_empty());

    let c39 = run_checked(
        Scenario::new("C39", ScenarioStart::Pinned, 40)
            .with_world(World::w300(Some(200..300), None))
            .at(2, ScenarioEvent::JumpUnloaded(50, JumpSpec::default()))
            .at(4, ScenarioEvent::Input(SimInput::Wheel(-1))),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(c39.ends(c39.result.jump_ids()[0]).into_iter().map(|e| e.reason).collect::<Vec<_>>(), vec![NavigationEndReason::UserInput]);
    assert_eq!(c39.requests_matching(|r| matches!(r, AdapterRequest::CancelWindow(_))).len(), 1);
    assert_eq!(c39.runner.server.outstanding_windows(), Vec::<IntentId>::new());
}
