use telegram_chat_position::*;

use super::support::harness::{assert_approx, default_tolerance, key, run, run_checked, EngineRun, DEFAULT_INVARIANTS};
use super::support::invariants::InvariantId;
use super::support::scenario::{InsertSpec, JumpSpec, LocationSpec, RowRef, Scenario, ScenarioEvent, ScenarioStart};
use super::support::world::{Viewport, World};

fn centre(r: &EngineRun, row: usize, at_frame: isize) -> f64 {
    r.result.row(key(row), at_frame).map_or(f64::NAN, |s| s.presented_top_pt + s.presented_height_pt / 2.0)
}

fn jump_id(r: &EngineRun, index: usize) -> IntentId {
    r.result.jump_ids()[index]
}

#[test]
fn testNearFarUnloadedAndMissingJumps() {
    let viewport = Viewport::default();
    let mid = (viewport.top_pt + viewport.bottom_pt) / 2.0;

    let near = run_checked(
        Scenario::new("C17", ScenarioStart::Reading(106, 0.0), 80).at(2, ScenarioEvent::Jump(RowRef::R(104), JumpSpec::default())),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    near.assert_ended(jump_id(&near, 0), true, "C17");
    let hl_frames: Vec<isize> = near.result.highlight_starts.iter().map(|h| h.frame).collect();
    assert_eq!(hl_frames, vec![near.result.landing_frame(0).unwrap()]);
    assert_approx(centre(&near, 104, 79), mid, 0.5, "C17");
    assert_eq!(near.result.mode(79).and_then(|m| m.hold), Some(HoldKind::Jump));
    assert_eq!(near.teleports(0), 0);

    let far = run_checked(
        Scenario::new("C18", ScenarioStart::Pinned, 80).at(2, ScenarioEvent::Jump(RowRef::R(100), JumpSpec::default())),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(far.teleports(0), 1);
    far.assert_ended(jump_id(&far, 0), true, "C18");
    assert_approx(centre(&far, 100, 79), mid, 0.5, "C18");

    let unloaded = run_checked(
        Scenario::new("C19", ScenarioStart::Pinned, 120)
            .with_world(World::w300(Some(200..300), None))
            .at(2, ScenarioEvent::JumpUnloaded(60, JumpSpec::default())),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(unloaded.requests_matching(|r| matches!(r, AdapterRequest::LoadWindow { .. })).len(), 1);
    assert_eq!(unloaded.requests_matching(|r| matches!(r, AdapterRequest::Progress { .. })).len(), 2);
    assert_eq!(unloaded.result.mode(5).map(|m| m.awaiting_window), Some(true));
    unloaded.assert_ended(jump_id(&unloaded, 0), true, "C19");
    assert_approx(centre(&unloaded, 60, 119), mid, 0.5, "C19");
    assert_eq!(unloaded.result.highlight_starts.len(), 1);

    let missing = run_checked(
        Scenario::new("C36", ScenarioStart::Pinned, 40)
            .with_world(World::w300(Some(200..300), None))
            .at(2, ScenarioEvent::JumpUnloaded(5_000, JumpSpec::default())),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    let reasons: Vec<NavigationEndReason> = missing.ends(jump_id(&missing, 0)).into_iter().map(|e| e.reason).collect();
    assert_eq!(reasons, vec![NavigationEndReason::Missing]);
    assert_eq!(missing.requests_matching(|r| matches!(r, AdapterRequest::Toast(_))).len(), 1);
    assert_eq!(missing.result.mode(39).map(|m| m.kind), Some(ModeKind::Pinned));
    assert!(missing.result.highlight_starts.is_empty());
}

#[test]
fn testVisibleDateSearchAndInstantJumps() {
    let viewport = Viewport::default();
    let mid = (viewport.top_pt + viewport.bottom_pt) / 2.0;

    let visible = run_checked(
        Scenario::new("C22", ScenarioStart::Reading(100, 0.0), 30).at(2, ScenarioEvent::Jump(RowRef::R(101), JumpSpec::default())),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    let reasons: Vec<NavigationEndReason> = visible.ends(jump_id(&visible, 0)).into_iter().map(|e| e.reason).collect();
    assert_eq!(reasons, vec![NavigationEndReason::NoMotion]);
    assert_eq!(visible.result.highlight_starts.iter().map(|h| h.frame).collect::<Vec<_>>(), vec![2]);
    visible.assert_still(&[key(101)], 1..=29, default_tolerance(), "C22");
    assert_eq!(visible.result.mode(29).and_then(|m| m.hold), Some(HoldKind::Jump));

    let date = run_checked(
        Scenario::new("C24", ScenarioStart::Pinned, 80).at(
            2,
            ScenarioEvent::Jump(
                RowRef::R(200),
                JumpSpec { placement: JumpPlacement::Top { gap_px: 80 }, highlight: None, ..JumpSpec::default() },
            ),
        ),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    date.assert_placed(key(200), viewport.top_pt + 40.0, 79, default_tolerance(), "C24");
    assert!(date.result.highlight_starts.is_empty());

    let search = run_checked(
        Scenario::new("C33", ScenarioStart::Pinned, 30).at(
            2,
            ScenarioEvent::Jump(
                RowRef::R(120),
                JumpSpec { animated: false, skips_when_fully_visible: false, ..JumpSpec::default() },
            ),
        ),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Presence, InvariantId::Rest],
    );
    assert_eq!(search.ends(jump_id(&search, 0)).into_iter().map(|e| e.reason).collect::<Vec<_>>(), vec![NavigationEndReason::Landed]);
    assert_eq!(search.decisions().iter().find(|(_, f)| *f == 2).and_then(|(d, _)| d.instant_reason), Some(InstantReason::InstantPlacement));
    assert_eq!(search.result.highlight_starts.iter().map(|h| h.frame).collect::<Vec<_>>(), vec![2]);
    assert_approx(centre(&search, 120, 2), mid, 0.5, "C33");

    let multi = run_checked(
        Scenario::new("C165", ScenarioStart::Pinned, 30)
            .at(2, ScenarioEvent::Jump(RowRef::R(100), JumpSpec { animated: false, ..JumpSpec::default() }))
            .at(4, ScenarioEvent::Jump(RowRef::R(100), JumpSpec { animated: false, ..JumpSpec::default() }))
            .at(6, ScenarioEvent::Jump(RowRef::R(200), JumpSpec { animated: false, highlight: None, ..JumpSpec::default() })),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    for id in multi.result.jump_ids() {
        assert_eq!(multi.ends(id).len(), 1);
    }
}

#[test]
fn testDisplayScaleChangePreservesDateGapAndQuoteFocusDuringJump() {
    let viewport = Viewport::default();
    let mid = (viewport.top_pt + viewport.bottom_pt) / 2.0;
    for awaiting in [false, true] {
        for quote in [false, true] {
            let mut world = World::w300(None, None);
            world.history[100].height_pt = 1800.0;
            if awaiting {
                world.loaded = 200..300;
            }
            let spec = if quote {
                JumpSpec { rect: Some(FocusRect::new(1580, 1620)), highlight: Some(HighlightKind::Quote), ..JumpSpec::default() }
            } else {
                JumpSpec { placement: JumpPlacement::Top { gap_px: 144 }, highlight: None, ..JumpSpec::default() }
            };
            let ev = if awaiting { ScenarioEvent::JumpUnloaded(100, spec) } else { ScenarioEvent::Jump(RowRef::R(100), spec) };
            let r = run(
                Scenario::new(format!("scale {awaiting} {quote}"), ScenarioStart::Pinned, 120)
                    .with_world(world)
                    .at(2, ev)
                    .at(6, ScenarioEvent::Scale(1)),
                PositionConfiguration::new(),
            );
            assert_eq!(r.result.mode(5).map(|m| m.awaiting_window), Some(awaiting));
            r.assert_ended(jump_id(&r, 0), true, "scale jump");
            assert_approx(r.result.row(key(100), 119).unwrap().presented_top_pt, if quote { mid - 800.0 } else { viewport.top_pt + 72.0 }, 1.0, "scale top");
        }
    }
}

#[test]
fn testEdgeJumpsToNewestAndToOldest() {
    let viewport = Viewport::default();
    let reply = run_checked(
        Scenario::new("reply", ScenarioStart::Pinned, 40)
            .at(2, ScenarioEvent::Jump(RowRef::R(298), JumpSpec::default()))
            .at(8, ScenarioEvent::Insets { top_pt: None, bottom_pt: Some(660.0), curve: Some(MotionCurve::EaseOut { duration: 0.25 }) }),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Presence, InvariantId::Rest],
    );
    assert_approx(reply.result.row(key(299), 39).unwrap().presented_bottom_pt(), 660.0 - viewport.rest_gap_pt, 0.5, "reply");
    let newest = run_checked(
        Scenario::new("C26", ScenarioStart::Reading(280, 0.0), 80)
            .at(2, ScenarioEvent::ToNewest)
            .at(10, ScenarioEvent::Incoming { height_pt: 90.0 }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(newest.result.mode(79).map(|m| m.kind), Some(ModeKind::Pinned));
    assert!(newest.result.highlight_starts.is_empty());
    assert_eq!(newest.result.navigation_ends.iter().map(|(e, _)| e.landed).collect::<Vec<_>>(), vec![true]);

    let unloaded = run_checked(
        Scenario::new("C27", ScenarioStart::Reading(100, 0.0), 100)
            .with_world(World::w300(Some(50..150), None))
            .at(2, ScenarioEvent::ToNewest),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(
        unloaded.requests_matching(|r| matches!(r, AdapterRequest::LoadWindow { target: WindowTarget::Newest, .. })).len(),
        1
    );
    assert_eq!(unloaded.result.mode(99).map(|m| m.kind), Some(ModeKind::Pinned));

    let mut tall_world = World::w300(None, None);
    tall_world.history[299].height_pt = 1400.0;
    let tall = run_checked(
        Scenario::new("C28", ScenarioStart::Reading(290, 0.0), 140)
            .with_world(tall_world)
            .at(2, ScenarioEvent::ToNewest)
            .at(70, ScenarioEvent::ToNewest),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(tall.result.mode(69).and_then(|m| m.hold), Some(HoldKind::Jump));
    tall.assert_placed(key(299), viewport.top_pt + viewport.top_clearance_pt, 69, default_tolerance(), "C28");
    assert_eq!(tall.result.mode(139).map(|m| m.kind), Some(ModeKind::Pinned));

    let oldest = run_checked(
        Scenario::new("C29", ScenarioStart::Reading(4, 0.0), 80).at(2, ScenarioEvent::ToOldest),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    oldest.assert_placed(key(0), viewport.top_pt, 79, default_tolerance(), "C29");
    assert_eq!(oldest.result.mode(79).and_then(|m| m.hold), Some(HoldKind::Jump));
}

#[test]
fn testSupersessionDedupReaimDeleteAndRenameDuringGlide() {
    let viewport = Viewport::default();
    let mid = (viewport.top_pt + viewport.bottom_pt) / 2.0;

    let sup = run_checked(
        Scenario::new("C38", ScenarioStart::Reading(150, 0.0), 90)
            .at(2, ScenarioEvent::Jump(RowRef::R(146), JumpSpec::default()))
            .at(12, ScenarioEvent::Jump(RowRef::R(155), JumpSpec::default())),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(sup.ends(jump_id(&sup, 0)).into_iter().map(|e| e.reason).collect::<Vec<_>>(), vec![NavigationEndReason::Superseded]);
    sup.assert_ended(jump_id(&sup, 1), true, "C38");
    assert_eq!(sup.result.highlight_starts.iter().map(|h| h.id).collect::<Vec<_>>(), vec![jump_id(&sup, 1)]);
    assert_approx(centre(&sup, 155, 89), mid, 0.5, "C38");

    let dedup = run_checked(
        Scenario::new("C41", ScenarioStart::Reading(150, 0.0), 90)
            .at(2, ScenarioEvent::Jump(RowRef::R(146), JumpSpec::default()))
            .at(60, ScenarioEvent::ReSetLocation),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    let jid = jump_id(&dedup, 0);
    let applied_count = dedup.decisions().iter().flat_map(|(d, _)| d.applied_intents.iter()).filter(|&&id| id == jid).count();
    assert_eq!(applied_count, 1);
    assert_eq!(dedup.result.highlight_starts.len(), 1);
    dedup.assert_still(&[key(146)], 59..=89, default_tolerance(), "C41");

    let reaim = run_checked(
        Scenario::new("C42", ScenarioStart::Reading(160, 0.0), 100)
            .at(2, ScenarioEvent::Jump(RowRef::R(140), JumpSpec::default()))
            .at(5, ScenarioEvent::Grow { target: RowRef::R(145), by_pt: 120.0, at: LocationSpec::End, by_user: false })
            .at_many(
                9,
                vec![
                    ScenarioEvent::Grow { target: RowRef::R(140), by_pt: 80.0, at: LocationSpec::End, by_user: false },
                    ScenarioEvent::Insert { count: 3, height_pt: 50.0, at: InsertSpec::Before(RowRef::R(138)) },
                ],
            )
            .at(14, ScenarioEvent::Delete(vec![RowRef::R(150)])),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    reaim.assert_ended(jump_id(&reaim, 0), true, "C42");
    assert_approx(centre(&reaim, 140, 99), mid, 0.5, "C42");
    assert!(reaim.teleports(0) <= 1);

    let deleted = run_checked(
        Scenario::new("C44", ScenarioStart::Reading(160, 0.0), 100)
            .at(2, ScenarioEvent::Jump(RowRef::R(150), JumpSpec::default()))
            .at(8, ScenarioEvent::Delete(vec![RowRef::R(150)])),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(deleted.ends(jump_id(&deleted, 0)).into_iter().map(|e| e.landed).collect::<Vec<_>>(), vec![false]);
    assert!(deleted.result.highlight_starts.is_empty());
    assert_eq!(deleted.result.mode(99).map(|m| m.kind), Some(ModeKind::Reading));

    let renamed = run_checked(
        Scenario::new("C71 glide", ScenarioStart::Reading(160, 0.0), 100)
            .at(2, ScenarioEvent::Jump(RowRef::R(150), JumpSpec::default()))
            .at(8, ScenarioEvent::Rename { target: RowRef::R(150), to_key: 88_150 }),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    renamed.assert_ended(jump_id(&renamed, 0), true, "C71 glide");
    assert_eq!(renamed.result.highlight_starts.iter().map(|h| h.key).collect::<Vec<_>>(), vec![RowKey(88_150)]);
}

#[test]
fn testAReplyAfterAJumpNearTheEndKeepsTheNewestRowInView() {
    let reply = run_checked(
        Scenario::new("reply", ScenarioStart::Pinned, 40)
            .at(2, ScenarioEvent::Jump(RowRef::R(298), JumpSpec::default()))
            .at(
                8,
                ScenarioEvent::Insets {
                    top_pt: None,
                    bottom_pt: Some(660.0),
                    curve: Some(MotionCurve::EaseOut { duration: 0.25 }),
                },
            ),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Presence, InvariantId::Rest],
    );
    let newest = reply.result.row(key(299), 39).unwrap();
    assert_approx(newest.presented_bottom_pt(), 660.0 - Viewport::default().rest_gap_pt, 0.5, "reply");
}
