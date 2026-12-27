use std::ops::RangeInclusive;

use telegram_chat_position::*;

use super::support::harness::{assert_approx, run_checked, EngineRun, DEFAULT_INVARIANTS};
use super::support::invariants::InvariantId;
use super::support::scenario::{LocationSpec, RowRef, Scenario, ScenarioEvent, ScenarioStart, SimInput};
use super::support::world::Viewport;

const PROMPT: RowKey = RowKey(800_001);
const REPLY: RowKey = RowKey(800_002);

fn lifted(frames: usize) -> Scenario {
    Scenario::new("prompt", ScenarioStart::Pinned, frames).at_many(
        2,
        vec![ScenarioEvent::Incoming { height_pt: 60.0 }, ScenarioEvent::PromptHold(RowRef::Key(PROMPT.0), 0.0)],
    )
}

fn streaming(mut scenario: Scenario, start: usize, end: usize, step: usize, growth: f64) -> Scenario {
    scenario = scenario.at(start, ScenarioEvent::Incoming { height_pt: 40.0 });
    let mut f = start + 1;
    while f <= end {
        scenario = scenario.at(f, ScenarioEvent::Grow { target: RowRef::Key(REPLY.0), by_pt: growth, at: LocationSpec::End, by_user: false });
        f += step;
    }
    scenario
}

fn prompt_top(r: &EngineRun, frame: isize) -> f64 {
    r.result.row(PROMPT, frame).map_or(f64::NAN, |s| s.presented_top_pt)
}

fn decisions_in<'a>(r: &'a EngineRun, frames: RangeInclusive<isize>) -> Vec<&'a (Decision, isize)> {
    r.decisions().iter().filter(|(_, f)| frames.contains(f)).collect()
}

#[test]
fn testLiftAndStreamingConsumeSlackPixelFixed() {
    let viewport = Viewport::default();
    let lift_line_pt = viewport.top_pt + viewport.top_clearance_pt;
    let pin_pt = viewport.bottom_pt - viewport.rest_gap_pt;

    let lift = run_checked(lifted(60), PositionConfiguration::new(), Some("lift"), &DEFAULT_INVARIANTS);
    let start = &lift.decisions().iter().find(|(_, f)| *f == 2).unwrap().0;
    assert!(matches!(start.navigation, NavigationCommand::Start(_)), "did not start");
    assert!(start.mode.bottom_slack_px > 0);
    assert_eq!(lift.result.mode(59).and_then(|m| m.hold), Some(HoldKind::Prompt));
    assert_approx(prompt_top(&lift, 59), lift_line_pt, 0.5, "lift top");
    assert_eq!(lift.result.navigation_ends.iter().map(|(e, _)| e.landed).collect::<Vec<_>>(), vec![true]);
    assert_approx((lift.engine().summary().bottom_slack_px as f64) / 2.0, pin_pt - lift.result.row(PROMPT, 59).unwrap().presented_bottom_pt(), 0.5, "lift slack");

    let stream = run_checked(
        streaming(lifted(140), 60, 100, 1, 10.0),
        PositionConfiguration::new(),
        Some("stream"),
        &[InvariantId::Instant, InvariantId::Anchor, InvariantId::Side, InvariantId::Presence, InvariantId::Rest],
    );
    stream.assert_still(&[PROMPT], 55..=139, 1e-6, "stream");
    let growing = decisions_in(&stream, 61..=100);
    assert_eq!(growing.len(), 40);
    let mut previous = decisions_in(&stream, 60..=60).last().unwrap().0.mode.bottom_slack_px;
    for (dec, _) in growing {
        assert_eq!(previous - dec.mode.bottom_slack_px, 20);
        assert_eq!(dec.mode.hold, Some(HoldKind::Prompt));
        previous = dec.mode.bottom_slack_px;
    }
}

#[test]
fn testSlackExhaustionAndUserScrollRelease() {
    let viewport = Viewport::default();
    let pin_pt = viewport.bottom_pt - viewport.rest_gap_pt;

    let exhaust = run_checked(
        streaming(lifted(240), 60, 170, 1, 12.0),
        PositionConfiguration::new(),
        Some("exhaust"),
        &[InvariantId::Instant, InvariantId::Anchor, InvariantId::Pin, InvariantId::Presence, InvariantId::Rest],
    );
    let (exhausted_dec, exhausted_frame) = exhaust
        .decisions()
        .iter()
        .find(|(d, f)| *f > 60 && d.mode.kind == ModeKind::Pinned)
        .expect("hold never turned into pinned");
    assert_eq!(exhausted_dec.hold_release, Some(HoldRelease::PromptSlackExhausted));
    assert_eq!(exhausted_dec.mode.bottom_slack_px, 0);
    let before = &decisions_in(&exhaust, 60..=(*exhausted_frame - 1)).last().unwrap().0;
    assert!(before.mode.bottom_slack_px <= 24);
    assert!(exhaust.decisions().iter().filter(|(_, f)| *f > *exhausted_frame).all(|(d, _)| d.mode.kind == ModeKind::Pinned));
    assert_approx(exhaust.result.row(REPLY, 239).unwrap().presented_bottom_pt(), pin_pt, 0.5, "exhaust pin");
    assert_eq!(exhausted_dec.offset_px - before.offset_px, 24 - before.mode.bottom_slack_px);

    let scroll = run_checked(
        streaming(lifted(220), 60, 160, 2, 10.0).at(80, ScenarioEvent::Input(SimInput::Wheel(-3))),
        PositionConfiguration::new(),
        Some("scroll"),
        &[InvariantId::Instant, InvariantId::Anchor, InvariantId::Presence, InvariantId::Rest],
    );
    assert!(scroll.decisions().iter().any(|(d, f)| *f == 80 && d.hold_release == Some(HoldRelease::UserInput)));
    let after: Vec<_> = scroll.decisions().iter().filter(|(_, f)| *f >= 80).collect();
    for pair in after.windows(2) {
        assert!(pair[1].0.mode.bottom_slack_px <= pair[0].0.mode.bottom_slack_px);
    }
    assert_eq!(after.last().map(|(d, _)| d.mode.bottom_slack_px), Some(0));
    assert_eq!(scroll.result.mode(219).map(|m| m.kind), Some(ModeKind::Reading));
    scroll.assert_still(&[PROMPT], 100..=219, 1e-6, "scroll");
}

#[test]
fn testSecondPromptAndStreamingDuringLift() {
    let viewport = Viewport::default();
    let lift_line_pt = viewport.top_pt + viewport.top_clearance_pt;
    let second = RowKey(800_003);

    let mut s1 = streaming(lifted(200), 60, 90, 1, 8.0).at_many(
        91,
        vec![ScenarioEvent::Incoming { height_pt: 50.0 }, ScenarioEvent::PromptHold(RowRef::Key(second.0), 0.0)],
    );
    for frame in 93..=120 {
        s1 = s1.at(frame, ScenarioEvent::Grow { target: RowRef::Key(REPLY.0), by_pt: 4.0, at: LocationSpec::End, by_user: false });
    }
    let run1 = run_checked(s1, PositionConfiguration::new(), Some("second prompt"), &DEFAULT_INVARIANTS);
    let lifts: Vec<_> = run1.result.intents.iter().filter(|(i, _)| matches!(i.kind, IntentKind::PromptHold { .. })).collect();
    assert_eq!(lifts.len(), 2);
    assert_eq!(run1.ends(lifts[1].0.id).into_iter().map(|e| e.landed).collect::<Vec<_>>(), vec![true]);
    assert_eq!(run1.result.mode(199).and_then(|m| m.hold), Some(HoldKind::Prompt));
    assert_approx(run1.result.row(second, 199).unwrap().presented_top_pt, lift_line_pt, 0.5, "second prompt");

    let mut s2 = lifted(120).at(6, ScenarioEvent::Incoming { height_pt: 40.0 });
    for frame in 7..=40 {
        s2 = s2.at(frame, ScenarioEvent::Grow { target: RowRef::Key(REPLY.0), by_pt: 5.0, at: LocationSpec::End, by_user: false });
    }
    let run2 = run_checked(s2, PositionConfiguration::new(), Some("stream during lift"), &DEFAULT_INVARIANTS);
    assert_eq!(run2.result.navigation_ends.iter().map(|(e, _)| e.landed).collect::<Vec<_>>(), vec![true]);
    assert_approx(prompt_top(&run2, 119), lift_line_pt, 0.5, "stream during lift");
    assert_eq!(run2.result.mode(119).and_then(|m| m.hold), Some(HoldKind::Prompt));
}

#[test]
fn testComposerRenameRegroupAndVisibilityDuringStream() {
    let composer = run_checked(
        streaming(lifted(160), 60, 110, 2, 6.0)
            .at(75, ScenarioEvent::Insets { top_pt: None, bottom_pt: Some(660.0), curve: Some(MotionCurve::EaseOut { duration: 0.25 }) })
            .at(95, ScenarioEvent::Insets { top_pt: None, bottom_pt: Some(720.0), curve: Some(MotionCurve::EaseOut { duration: 0.25 }) }),
        PositionConfiguration::new(),
        Some("composer"),
        &DEFAULT_INVARIANTS,
    );
    composer.assert_still(&[PROMPT], 55..=159, 1e-6, "composer");
    let s75 = composer.decisions().iter().rev().find(|(_, f)| *f == 75).unwrap().0.mode.bottom_slack_px;
    let s74 = composer.decisions().iter().rev().find(|(_, f)| *f <= 74).unwrap().0.mode.bottom_slack_px;
    assert_eq!(s75 - s74, -132);

    let renamed = run_checked(
        streaming(lifted(120), 60, 100, 2, 6.0).at(70, ScenarioEvent::Rename { target: RowRef::Key(PROMPT.0), to_key: 900_001 }),
        PositionConfiguration::new(),
        Some("rename"),
        &[InvariantId::Instant, InvariantId::Anchor, InvariantId::Presence, InvariantId::Rest],
    );
    renamed.assert_still(&[RowKey(900_001)], 70..=119, 1e-6, "rename");
    assert_eq!(renamed.result.mode(119).and_then(|m| m.anchor).map(|a| a.key), Some(RowKey(900_001)));
    assert_eq!(renamed.result.mode(119).and_then(|m| m.hold), Some(HoldKind::Prompt));

    let mut rg = Scenario::new("regroup", ScenarioStart::Pinned, 140)
        .at_many(
            2,
            vec![
                ScenarioEvent::Incoming { height_pt: 60.0 },
                ScenarioEvent::Incoming { height_pt: 80.0 },
                ScenarioEvent::PromptHold(RowRef::Key(PROMPT.0), 0.0),
            ],
        )
        .at(60, ScenarioEvent::Incoming { height_pt: 40.0 })
        .at(70, ScenarioEvent::Regroup { members: vec![RowRef::Key(PROMPT.0), RowRef::Key(800_002)], into_key: 900_002, height_pt: 140.0 });
    let mut f = 61;
    while f <= 110 {
        rg = rg.at(f, ScenarioEvent::Grow { target: RowRef::Key(800_003), by_pt: 6.0, at: LocationSpec::End, by_user: false });
        f += 2;
    }
    let regrouped = run_checked(
        rg,
        PositionConfiguration::new(),
        Some("regroup"),
        &[InvariantId::Instant, InvariantId::Anchor, InvariantId::Presence, InvariantId::Rest],
    );
    regrouped.assert_still(&[RowKey(900_002)], 70..=139, 1e-6, "regroup");
    assert_eq!(regrouped.result.mode(139).and_then(|m| m.hold), Some(HoldKind::Prompt));

    let hidden = run_checked(
        streaming(lifted(160), 60, 130, 2, 6.0).at(80, ScenarioEvent::Hide).at(110, ScenarioEvent::Show),
        PositionConfiguration::new(),
        Some("hide"),
        &DEFAULT_INVARIANTS,
    );
    assert!(hidden.decisions().iter().filter(|(_, f)| *f > 80 && *f < 110).all(|(d, _)| d.motion == Motion::Instant));
    assert_approx(prompt_top(&hidden, 79), prompt_top(&hidden, 159), 1e-6, "hide");
    assert_eq!(hidden.result.mode(159).and_then(|m| m.hold), Some(HoldKind::Prompt));
}
