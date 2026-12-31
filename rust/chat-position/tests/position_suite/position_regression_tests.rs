use telegram_chat_position::*;

use super::support::harness::{assert_approx, default_tolerance, key, run_checked, DEFAULT_INVARIANTS};
use super::support::invariants::InvariantId;
use super::support::scenario::{InsertSpec, JumpSpec, LocationSpec, RowRef, RowSelection, Scenario, ScenarioEvent, ScenarioStart, SimInput};
use super::support::world::World;
use super::support::{make_rows, open_fixture, test_snapshot};

const REST: [InvariantId; 2] = [InvariantId::Presence, InvariantId::Rest];
const FULL_PIN: [InvariantId; 6] = [InvariantId::Instant, InvariantId::Anchor, InvariantId::Side, InvariantId::Pin, InvariantId::Presence, InvariantId::Rest];
const FULL_READ: [InvariantId; 5] = [InvariantId::Instant, InvariantId::Anchor, InvariantId::Side, InvariantId::Presence, InvariantId::Rest];
const SIDE_PIN: [InvariantId; 5] = [InvariantId::Instant, InvariantId::Side, InvariantId::Pin, InvariantId::Presence, InvariantId::Rest];
const SIDE_READ: [InvariantId; 4] = [InvariantId::Instant, InvariantId::Side, InvariantId::Presence, InvariantId::Rest];

#[test]
fn testEverythingSeed26RowsAboveAMorphingPinRowFollowTheRunningPinFollow() {
    let run = run_checked(
        Scenario::new("everything 26", ScenarioStart::Pinned, 75)
            .at(31, ScenarioEvent::Grow { target: RowRef::Newest, by_pt: 4.0, at: LocationSpec::End, by_user: false })
            .at(43, ScenarioEvent::Insert { count: 1, height_pt: 210.0, at: InsertSpec::After(RowRef::R(228)) })
            .at(47, ScenarioEvent::Rename { target: RowRef::R(221), to_key: 700_001 }),
        PositionConfiguration::new(),
        None,
        &FULL_PIN,
    );
    assert_approx(run.result.row(key(299), 74).unwrap().presented_bottom_pt(), 700.0, 0.5, "e26");
    assert_approx(run.result.displacement(key(295), 30, 74).unwrap_or(f64::NAN), -4.0, 0.5, "e26 disp");
}

#[test]
fn testReadingUpdatesSeed27AGrowthAndDeleteOfOneRowInOneTransactionCountOnce() {
    let run = run_checked(
        Scenario::new("readingUpdates 27", ScenarioStart::Pinned, 40)
            .at(2, ScenarioEvent::Insert { count: 3, height_pt: 31.0, at: InsertSpec::After(RowRef::R(299)) })
            .at_many(
                3,
                vec![
                    ScenarioEvent::Grow { target: RowRef::R(299), by_pt: 126.0, at: LocationSpec::Whole, by_user: false },
                    ScenarioEvent::Delete(vec![RowRef::R(299)]),
                ],
            ),
        PositionConfiguration::new(),
        None,
        &FULL_PIN,
    );
    assert_approx(run.result.displacement(key(290), 1, 39).unwrap_or(f64::NAN), 140.0 - 3.0 * 31.0, 0.5, "ru27");
}

#[test]
fn testPromptStreamSeed20AGlideFrozenByInputLeavesNoTrailThatDrawsRowsAwayFromTheirBlock() {
    let reply = RowKey(800_005);
    let mut scenario = Scenario::new("promptStream 20", ScenarioStart::Pinned, 160)
        .at(1, ScenarioEvent::Incoming { height_pt: 104.0 })
        .at(4, ScenarioEvent::Incoming { height_pt: 41.0 })
        .at(13, ScenarioEvent::Incoming { height_pt: 160.0 })
        .at(34, ScenarioEvent::Insets { top_pt: None, bottom_pt: Some(569.0), curve: Some(MotionCurve::EaseOut { duration: 0.35 }) })
        .at(42, ScenarioEvent::Grow { target: RowRef::R(299), by_pt: 56.0, at: LocationSpec::End, by_user: false });
    for (frame, growth) in [(64, 14.0), (65, 15.0), (66, 10.0), (67, 8.0), (69, 10.0), (70, 10.0), (71, 23.0), (72, 11.0)] {
        scenario = scenario.at(frame, ScenarioEvent::Grow { target: RowRef::Key(800_002), by_pt: growth, at: LocationSpec::End, by_user: false });
    }
    scenario = scenario
        .at_many(73, vec![ScenarioEvent::Incoming { height_pt: 102.0 }, ScenarioEvent::PromptHold(RowRef::Key(800_001), 0.0)])
        .at(78, ScenarioEvent::Incoming { height_pt: 53.0 })
        .at(92, ScenarioEvent::Grow { target: RowRef::R(298), by_pt: 29.0, at: LocationSpec::Whole, by_user: false })
        .at(108, ScenarioEvent::Grow { target: RowRef::Key(reply.0), by_pt: 10.0, at: LocationSpec::End, by_user: false })
        .at(110, ScenarioEvent::Grow { target: RowRef::Key(reply.0), by_pt: 9.0, at: LocationSpec::End, by_user: false })
        .at(112, ScenarioEvent::Input(SimInput::Wheel(-3)))
        .at(129, ScenarioEvent::Grow { target: RowRef::Key(reply.0), by_pt: 22.0, at: LocationSpec::End, by_user: false })
        .at(131, ScenarioEvent::Grow { target: RowRef::R(294), by_pt: 59.0, at: LocationSpec::Start, by_user: true });
    let run = run_checked(scenario, PositionConfiguration::new(), None, &FULL_READ);
    assert_eq!(run.result.mode(159).map(|m| m.kind), Some(ModeKind::Reading));
}

#[test]
fn testReadingUpdatesSeed33AnInstantReflowOverARunningMorphKeepsTheAnchorExactlyInTheModel() {
    run_checked(
        Scenario::new("readingUpdates 33", ScenarioStart::Held(132, JumpPlacement::Center), 120)
            .at(80, ScenarioEvent::Grow { target: RowRef::R(132), by_pt: 76.0, at: LocationSpec::At(12.0), by_user: true })
            .at(
                86,
                ScenarioEvent::Reflow {
                    rows: RowSelection::Rows(vec![RowRef::R(134), RowRef::R(132), RowRef::R(131), RowRef::R(130), RowRef::R(136), RowRef::R(135)]),
                    factor: 0.94,
                },
            ),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Anchor, InvariantId::Presence, InvariantId::Rest],
    );
}

#[test]
fn testReadingUpdatesSeed56DeletingARowAboveTheViewportMovesNothing() {
    let run = run_checked(
        Scenario::new("readingUpdates 56", ScenarioStart::Reading(11, 35.0), 80).at(58, ScenarioEvent::Delete(vec![RowRef::R(9)])),
        PositionConfiguration::new(),
        None,
        &FULL_READ,
    );
    run.assert_still(&[key(11), key(12)], 57..=79, default_tolerance(), "ru56");
}

#[test]
fn testDeletingARowThatAShorterViewportPushedOutMovesNothing() {
    let run = run_checked(
        Scenario::new("shorter viewport", ScenarioStart::Reading(100, 35.0), 50)
            .at(20, ScenarioEvent::Viewport(500.0))
            .at(30, ScenarioEvent::Delete(vec![RowRef::R(100)])),
        PositionConfiguration::new(),
        None,
        &REST,
    );
    let seen: Vec<RowKey> = (101..=120).map(key).filter(|&k| run.result.row(k, 29).is_some() && run.result.row(k, 49).is_some()).collect();
    assert!(seen.len() > 1);
    run.assert_still(&seen, 29..=49, default_tolerance(), "shorter viewport");
}

#[test]
fn testTheRowAfterADeletedGroupStartTakesItsPlaceWithTheHeader() {
    let tops: Vec<f64> = [0.0, 20.0]
        .into_iter()
        .map(|header| {
            run_checked(
                Scenario::new("group start", ScenarioStart::Reading(100, 10.0), 90).at_many(
                    20,
                    vec![
                        ScenarioEvent::Delete(vec![RowRef::R(100)]),
                        ScenarioEvent::Grow { target: RowRef::R(101), by_pt: header, at: LocationSpec::Start, by_user: false },
                    ],
                ),
                PositionConfiguration::new(),
                None,
                &REST,
            )
            .result
            .row(key(101), 89)
            .unwrap()
            .presented_top_pt
        })
        .collect();
    assert_approx(tops[1], tops[0], 0.5, "group start");
}

#[test]
fn testHeldPointInsideARemovedSpanIsNotJudgedAgainstAPointThatNoLongerExists() {
    run_checked(
        Scenario::new("linesAndLayout 116", ScenarioStart::Pinned, 50)
            .with_world(World::w300(None, Some(218.0)))
            .at(
                22,
                ScenarioEvent::Jump(
                    RowRef::R(51),
                    JumpSpec { placement: JumpPlacement::Top { gap_px: 0 }, animated: false, highlight: None, ..JumpSpec::default() },
                ),
            )
            .at(30, ScenarioEvent::Grow { target: RowRef::R(51), by_pt: -1.0, at: LocationSpec::Start, by_user: false }),
        PositionConfiguration::new(),
        None,
        &REST,
    );
}

#[test]
fn testReadingUpdatesSeed1100RowsEnteringDuringAnInstantReflowTakeTheirBlocksMotion() {
    run_checked(
        Scenario::new("readingUpdates 1100", ScenarioStart::Reading(239, 7.0), 120)
            .at(6, ScenarioEvent::Insert { count: 2, height_pt: 195.0, at: InsertSpec::After(RowRef::R(243)) })
            .at(80, ScenarioEvent::Grow { target: RowRef::R(241), by_pt: -28.0, at: LocationSpec::Whole, by_user: false })
            .at(
                90,
                ScenarioEvent::Reflow {
                    rows: RowSelection::Rows(vec![RowRef::R(239), RowRef::R(235), RowRef::R(239), RowRef::R(236), RowRef::R(240), RowRef::R(242)]),
                    factor: 0.94,
                },
            ),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Side, InvariantId::Presence, InvariantId::Rest],
    );
}

#[test]
fn testReadingUpdatesSeed1027ARowEnteringBesideAFadingInsertFollowsTheNeighbourItTouches() {
    run_checked(
        Scenario::new("readingUpdates 1027", ScenarioStart::Held(105, JumpPlacement::Center), 150)
            .with_world(World::w300(None, Some(83.0)))
            .at(111, ScenarioEvent::Grow { target: RowRef::R(105), by_pt: 107.0, at: LocationSpec::End, by_user: false })
            .at(117, ScenarioEvent::Insert { count: 3, height_pt: 188.0, at: InsertSpec::Before(RowRef::R(106)) })
            .at(119, ScenarioEvent::Delete(vec![RowRef::R(105)])),
        PositionConfiguration::new(),
        None,
        &SIDE_READ,
    );
}

#[test]
fn testReadingUpdatesSeed102ARowEnteringBetweenNeighboursThatDoNotTouchNeedsToTouchOnlyOne() {
    run_checked(
        Scenario::new("readingUpdates 102", ScenarioStart::Pinned, 90)
            .at(11, ScenarioEvent::Incoming { height_pt: 203.0 })
            .at(19, ScenarioEvent::Grow { target: RowRef::R(299), by_pt: 46.0, at: LocationSpec::End, by_user: false })
            .at(31, ScenarioEvent::Grow { target: RowRef::R(299), by_pt: 34.0, at: LocationSpec::Whole, by_user: false })
            .at(42, ScenarioEvent::Incoming { height_pt: 154.0 })
            .at(44, ScenarioEvent::Grow { target: RowRef::R(299), by_pt: 86.0, at: LocationSpec::At(4.0), by_user: false })
            .at(47, ScenarioEvent::Insert { count: 2, height_pt: 219.0, at: InsertSpec::Before(RowRef::R(299)) })
            .at(53, ScenarioEvent::Delete(vec![RowRef::R(299)])),
        PositionConfiguration::new(),
        None,
        &SIDE_PIN,
    );
}

#[test]
fn testNavigationStormSeed121KeepInPlaceDuringInputKeepsTheUsersScroll() {
    run_checked(
        Scenario::new("navigationStorm 121", ScenarioStart::Held(264, JumpPlacement::Center), 180)
            .at(132, ScenarioEvent::Input(SimInput::Wheel(-11)))
            .at(139, ScenarioEvent::Input(SimInput::Wheel(-12)))
            .at(141, ScenarioEvent::KeepInPlace(RowRef::R(67))),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
}

#[test]
fn testNavigationStormSeed89KeepInPlaceTwiceDuringAGlideLeavesTheGlideAlone() {
    let run = run_checked(
        Scenario::new("navigationStorm 89", ScenarioStart::Held(160, JumpPlacement::Center), 200)
            .with_world(World::w300(None, Some(142.0)))
            .at(
                133,
                ScenarioEvent::Jump(
                    RowRef::R(131),
                    JumpSpec { placement: JumpPlacement::MinimalVisible, highlight: None, skips_when_fully_visible: false, ..JumpSpec::default() },
                ),
            )
            .at_many(134, vec![ScenarioEvent::KeepInPlace(RowRef::R(297)), ScenarioEvent::KeepInPlace(RowRef::R(229))]),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(run.result.navigation_ends.iter().map(|(e, _)| e.landed).collect::<Vec<_>>(), vec![true, true]);
}

#[test]
fn testNavigationStormSeed102AFarStartAfterRowsInsertedAboveIsTheAllowedTeleport() {
    let run = run_checked(
        Scenario::new("navigationStorm 102", ScenarioStart::Held(39, JumpPlacement::Center), 140)
            .with_world(World::w300(None, Some(48.0)))
            .at(67, ScenarioEvent::ToOldest)
            .at_many(75, vec![ScenarioEvent::ToOldest, ScenarioEvent::Insert { count: 3, height_pt: 121.0, at: InsertSpec::Before(RowRef::R(0)) }]),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert_eq!(run.result.mode(139).and_then(|m| m.hold), Some(HoldKind::Jump));
}

#[test]
fn testPromptStreamSeed64AnArrivalDuringInputWhileHiddenSettlesToThePinWhenInputEnds() {
    let run = run_checked(
        Scenario::new("promptStream 64", ScenarioStart::Pinned, 120)
            .at(24, ScenarioEvent::Hide)
            .at(76, ScenarioEvent::Input(SimInput::Wheel(4)))
            .at(77, ScenarioEvent::Incoming { height_pt: 23.0 })
            .at(78, ScenarioEvent::Show),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Pin, InvariantId::Presence, InvariantId::Rest],
    );
    assert_approx(run.result.row(RowKey(800_001), 119).unwrap().presented_bottom_pt(), 700.0, 0.5, "ps64");
}

#[test]
fn testEverythingSeed1015InsertsBesideAnUnloadedRowAreNotSentAndDuplicateKeysAreIgnored() {
    run_checked(
        Scenario::new("everything 1015", ScenarioStart::Held(161, JumpPlacement::Center), 240)
            .with_world(World::w300(Some(106..217), Some(118.0)))
            .at(44, ScenarioEvent::JumpUnloaded(89, JumpSpec::default()))
            .at(136, ScenarioEvent::Insert { count: 3, height_pt: 69.0, at: InsertSpec::Before(RowRef::R(147)) })
            .at(179, ScenarioEvent::Jump(RowRef::R(117), JumpSpec::default())),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    let world = World::w300(None, None);
    let mut engine = PositionEngine::new(world.lines(), PositionConfiguration::new(), 512);
    let specs = world.loaded_specs();
    let _ = open_fixture(
        &mut engine,
        specs.clone(),
        OpeningPlacement::Newest,
        WindowEdges::WHOLE,
        Some(world.lines()),
        TransactionAnimation::Structural,
        test_snapshot(1_000.0, 0, None, true),
    );
    let _ = engine.apply(
        &PositionTransaction { ops: vec![RowOp::Insert { rows: vec![specs[10], specs[20]], at: InsertPoint::End }], ..PositionTransaction::new() },
        test_snapshot(1_000.0, 0, None, true),
    );
    assert_eq!(engine.row_count(), 300);
    assert_eq!(engine.geometry().total_px(), specs.iter().map(|r| r.height_px()).sum::<Px>());
    let hits = super::support::harness::row_hits(&engine);
    assert_eq!(hits.last().map(RowHit::bottom_px), Some(specs.iter().map(|r| r.height_px()).sum::<Px>()));
}

#[test]
fn testReadingUpdatesSeed1072AShrinkPastTheEndOfAHeldRowClampsItsPointAndIsNotJudgedAgainstIt() {
    run_checked(
        Scenario::new("readingUpdates 1072", ScenarioStart::Held(230, JumpPlacement::Center), 60)
            .with_world(World::w300(None, Some(71.0)))
            .at(34, ScenarioEvent::Grow { target: RowRef::R(230), by_pt: -29.0, at: LocationSpec::At(32.0), by_user: false }),
        PositionConfiguration::new(),
        None,
        &REST,
    );
}

#[test]
fn testReadingUpdatesSeed1081AnUndrawnRowAboveADeletionKeepsItsOwnMotionWhenItIsDrawn() {
    run_checked(
        Scenario::new("readingUpdates 1081", ScenarioStart::Reading(27, 43.0), 190)
            .at(103, ScenarioEvent::Grow { target: RowRef::R(27), by_pt: 121.0, at: LocationSpec::Start, by_user: false })
            .at(147, ScenarioEvent::Delete(vec![RowRef::R(27)]))
            .at(154, ScenarioEvent::Grow { target: RowRef::R(26), by_pt: 75.0, at: LocationSpec::End, by_user: true }),
        PositionConfiguration::new(),
        None,
        &SIDE_READ,
    );
}

#[test]
fn testARowThatLeavesTheDrawnWindowMidMotionComesBackWithItsBlock() {
    run_checked(
        Scenario::new("re-entry", ScenarioStart::Reading(262, 52.0), 110)
            .at(72, ScenarioEvent::Grow { target: RowRef::R(264), by_pt: 41.0, at: LocationSpec::At(3.0), by_user: false })
            .at(83, ScenarioEvent::Delete(vec![RowRef::R(264)])),
        PositionConfiguration::new(),
        None,
        &SIDE_READ,
    );
}

#[test]
fn testARowEnteringAcrossAClosingDeletionGapIsJudgedByItsOwnMotion() {
    run_checked(
        Scenario::new("closing gap", ScenarioStart::Pinned, 80)
            .with_world(World::w300(None, Some(87.0)))
            .at(10, ScenarioEvent::Delete(vec![RowRef::R(294)]))
            .at(14, ScenarioEvent::Grow { target: RowRef::R(299), by_pt: -26.0, at: LocationSpec::End, by_user: false })
            .at(32, ScenarioEvent::Grow { target: RowRef::R(295), by_pt: 24.0, at: LocationSpec::Whole, by_user: false })
            .at(36, ScenarioEvent::Insert { count: 2, height_pt: 115.0, at: InsertSpec::After(RowRef::R(299)) })
            .at(43, ScenarioEvent::Delete(vec![RowRef::R(299)])),
        PositionConfiguration::new(),
        None,
        &SIDE_PIN,
    );
}

#[test]
fn testReadingUpdatesSeed58AnUpdateWithoutOpsRestartsEveryRunningMotionTogether() {
    run_checked(
        Scenario::new("readingUpdates 58", ScenarioStart::Held(169, JumpPlacement::Center), 90)
            .at(16, ScenarioEvent::Delete(vec![RowRef::R(173)]))
            .at(36, ScenarioEvent::KeepInPlace(RowRef::R(170)))
            .at(50, ScenarioEvent::Delete(vec![RowRef::R(175)])),
        PositionConfiguration::new(),
        None,
        &SIDE_READ,
    );
}

#[test]
fn testReadingUpdatesSeed1083RowsInsertedOffScreenBesideASlidingRowEnterWhereTheyAre() {
    run_checked(
        Scenario::new("readingUpdates 1083", ScenarioStart::Pinned, 120)
            .with_world(World::w300(None, Some(156.0)))
            .at(7, ScenarioEvent::Incoming { height_pt: 155.0 })
            .at(78, ScenarioEvent::Delete(vec![RowRef::R(299)]))
            .at(83, ScenarioEvent::Insert { count: 3, height_pt: 54.0, at: InsertSpec::Before(RowRef::R(293)) })
            .at(91, ScenarioEvent::Delete(vec![RowRef::R(297)])),
        PositionConfiguration::new(),
        None,
        &SIDE_PIN,
    );
}

#[test]
fn testPartialWindowSeed1020AFarStartAfterAWindowArrivalLeavesNoStaleRowMotion() {
    run_checked(
        Scenario::new("partialWindow 1020", ScenarioStart::Pinned, 200)
            .with_world(World::w300(Some(45..141), None))
            .at(15, ScenarioEvent::Jump(RowRef::R(57), JumpSpec { placement: JumpPlacement::MinimalVisible, ..JumpSpec::default() }))
            .at(17, ScenarioEvent::Grow { target: RowRef::R(138), by_pt: 89.0, at: LocationSpec::At(18.0), by_user: false })
            .at_many(
                110,
                vec![
                    ScenarioEvent::Jump(RowRef::R(109), JumpSpec { placement: JumpPlacement::MinimalVisible, highlight: None, ..JumpSpec::default() }),
                    ScenarioEvent::Input(SimInput::Wheel(-5)),
                ],
            )
            .at(119, ScenarioEvent::JumpUnloaded(145, JumpSpec { highlight: None, ..JumpSpec::default() }))
            .at(138, ScenarioEvent::Jump(RowRef::R(55), JumpSpec::default())),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
}

#[test]
fn testPartialWindowSeed2039AWindowAnswerArrivingWithAJumpToAMissingRowStillStartsItsNavigation() {
    let run = run_checked(
        Scenario::new("partialWindow 2039", ScenarioStart::Held(95, JumpPlacement::Center), 160)
            .with_world(World::w300(Some(83..143), Some(174.0)))
            .at(39, ScenarioEvent::JumpUnloaded(197, JumpSpec { highlight: None, ..JumpSpec::default() }))
            .at(63, ScenarioEvent::JumpUnloaded(244, JumpSpec::default()))
            .at(75, ScenarioEvent::Jump(RowRef::R(132), JumpSpec::default())),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    let awaited: Vec<IntentId> = run
        .result
        .intents
        .iter()
        .filter_map(|(i, _)| match i.kind {
            IntentKind::Jump(j) if matches!(j.target, JumpTarget::Unloaded(_)) => Some(i.id),
            _ => None,
        })
        .collect();
    assert_eq!(run.ends(awaited[1]).into_iter().map(|e| e.landed).collect::<Vec<_>>(), vec![true]);
    assert!(!run.result.mode(159).map_or(true, |m| m.awaiting_window));
}

#[test]
fn testEverythingSeed3100RowsReplacedByATeleportNeedNotStayDrawn() {
    run_checked(
        Scenario::new("everything 3100", ScenarioStart::Reading(30, 38.0), 160)
            .at(38, ScenarioEvent::Jump(RowRef::R(52), JumpSpec::default()))
            .at(97, ScenarioEvent::Insert { count: 3, height_pt: 178.0, at: InsertSpec::Before(RowRef::R(208)) })
            .at(
                103,
                ScenarioEvent::Jump(RowRef::R(71), JumpSpec { placement: JumpPlacement::MinimalVisible, skips_when_fully_visible: false, ..JumpSpec::default() }),
            ),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
}

#[test]
fn testPinnedArrivalsSeed4053ARowDeletedAsTheComposerGrowsOverItStillFadesOut() {
    let run = run_checked(
        Scenario::new("pinnedArrivals 4053", ScenarioStart::Pinned, 70)
            .with_world(World::w300(None, Some(52.0)))
            .at(19, ScenarioEvent::Input(SimInput::Wheel(1)))
            .at(21, ScenarioEvent::Grow { target: RowRef::R(298), by_pt: 61.0, at: LocationSpec::Whole, by_user: false })
            .at_many(
                33,
                vec![
                    ScenarioEvent::Insets { top_pt: Some(139.0), bottom_pt: Some(589.0), curve: None },
                    ScenarioEvent::Delete(vec![RowRef::R(299)]),
                ],
            ),
        PositionConfiguration::new(),
        None,
        &DEFAULT_INVARIANTS,
    );
    assert!(run.result.samples.iter().any(|s| s.frame == 33 && s.departing.iter().any(|g| g.key == 1299)));
}

#[test]
fn testReadingUpdatesSeed4031ARowStillMovingFarAboveTakesTheShiftOfALaterUpdate() {
    run_checked(
        Scenario::new("readingUpdates 4031", ScenarioStart::Pinned, 160)
            .at(0, ScenarioEvent::Grow { target: RowRef::R(299), by_pt: 69.0, at: LocationSpec::Whole, by_user: false })
            .at(6, ScenarioEvent::Grow { target: RowRef::R(299), by_pt: 108.0, at: LocationSpec::End, by_user: false })
            .at(
                24,
                ScenarioEvent::Reflow {
                    rows: RowSelection::Rows(vec![RowRef::R(298), RowRef::R(296), RowRef::R(299), RowRef::R(297), RowRef::R(299), RowRef::R(298)]),
                    factor: 1.23,
                },
            )
            .at(40, ScenarioEvent::Delete(vec![RowRef::R(297)]))
            .at(61, ScenarioEvent::Insert { count: 2, height_pt: 80.0, at: InsertSpec::After(RowRef::R(299)) })
            .at(62, ScenarioEvent::Delete(vec![RowRef::R(298)]))
            .at(101, ScenarioEvent::Grow { target: RowRef::R(299), by_pt: 159.0, at: LocationSpec::Start, by_user: false })
            .at(111, ScenarioEvent::Insert { count: 2, height_pt: 186.0, at: InsertSpec::Before(RowRef::R(299)) })
            .at(114, ScenarioEvent::Grow { target: RowRef::R(299), by_pt: 56.0, at: LocationSpec::At(11.0), by_user: false })
            .at(117, ScenarioEvent::Grow { target: RowRef::R(299), by_pt: 69.0, at: LocationSpec::Start, by_user: true })
            .at(125, ScenarioEvent::Delete(vec![RowRef::R(299)])),
        PositionConfiguration::new(),
        None,
        &[InvariantId::Instant, InvariantId::Pin, InvariantId::Presence, InvariantId::Rest],
    );
}

#[test]
fn testStartAfterWindowUsesClampedFallbackOffsetInsteadOfOldPresentedOffset() {
    let lines = Lines::new(600, 0, 600, 0, 0, PixelScale::new(1));
    let mut engine = PositionEngine::new(lines, PositionConfiguration::new(), 128);
    let open = open_fixture(
        &mut engine,
        make_rows(1, 120, 100),
        OpeningPlacement::Newest,
        WindowEdges::new(false, true),
        Some(lines),
        TransactionAnimation::Structural,
        test_snapshot(10.0, 0, None, true),
    );
    let jump_id = engine.mint_intent_id();
    let jump = Jump::new(JumpTarget::Unloaded(HistoryRef(5000)), JumpPlacement::MinimalVisible, None, true, None, true);
    let _ = engine.apply(
        &PositionTransaction { intents: vec![Intent::new(jump_id, IntentKind::Jump(jump))], ..PositionTransaction::new() },
        test_snapshot(11.0, open.offset_px, None, true),
    );
    let resolved = engine.apply(
        &PositionTransaction {
            ops: vec![RowOp::ReplaceWindow(make_rows(5000, 20, 100))],
            window: Some(WindowEdges::new(false, false)),
            resolutions: vec![TargetResolution::Found(jump_id, RowKey(5015), None)],
            cause: TransactionCause::History,
            ..PositionTransaction::new()
        },
        test_snapshot(12.0, open.offset_px, None, true),
    );
    assert_eq!(resolved.offset_px, 1400);
    assert_eq!(resolved.navigation, NavigationCommand::None);
    assert_eq!(resolved.ended.first().map(|e| e.reason), Some(NavigationEndReason::NoMotion));
}

#[test]
fn testRevealDuringTrackingClearsTracking() {
    let lines = Lines::new(600, 0, 600, 0, 0, PixelScale::new(1));
    let mut engine = PositionEngine::new(lines, PositionConfiguration::new(), 64);
    let base_offset = open_fixture(
        &mut engine,
        make_rows(1, 50, 100),
        OpeningPlacement::Newest,
        WindowEdges::new(false, false),
        Some(lines),
        TransactionAnimation::Structural,
        test_snapshot(10.0, 0, None, true),
    )
    .offset_px;
    let s3 = test_snapshot(13.0, base_offset, None, true);
    let _ = engine.handle(PositionEvent::InputBegan(UserInputKind::Wheel), s3);
    let rid = engine.mint_intent_id();
    let reveal = engine.apply(
        &PositionTransaction {
            intents: vec![Intent::new(rid, IntentKind::Reveal { key: RowKey(5), animated: true })],
            ..PositionTransaction::new()
        },
        s3,
    );
    assert_ne!(reveal.navigation, NavigationCommand::None);
    assert_eq!(engine.handle(PositionEvent::Frame, test_snapshot(13.016, base_offset, None, true)).offset_px, reveal.offset_px);
}

#[test]
fn testNonAnimatedEdgeIntentsStayNonAnimatedAcrossWindowLoad() {
    let lines = Lines::new(600, 0, 600, 0, 0, PixelScale::new(1));
    let mut engine = PositionEngine::new(lines, PositionConfiguration::new(), 64);
    let mut decision = open_fixture(
        &mut engine,
        make_rows(100, 20, 100),
        OpeningPlacement::Newest,
        WindowEdges::new(false, false),
        Some(lines),
        TransactionAnimation::Structural,
        test_snapshot(10.0, 0, None, true),
    );
    let edges = [
        (IntentKind::ToOldest { animated: false }, 1i64, 1i64, WindowEdges::new(true, false)),
        (IntentKind::ToNewest(ToNewest::new(false, ToNewestReason::GoDown)), 200, 219, WindowEdges::new(false, true)),
    ];
    for (step, (kind, first, target, window)) in edges.into_iter().enumerate() {
        let id = engine.mint_intent_id();
        let snapshot = test_snapshot((11 + step) as f64, decision.offset_px, None, true);
        let _ = engine.apply(&PositionTransaction { intents: vec![Intent::new(id, kind)], ..PositionTransaction::new() }, snapshot);
        decision = engine.apply(
            &PositionTransaction {
                ops: vec![RowOp::ReplaceWindow(make_rows(first, 20, 100))],
                window: Some(window),
                resolutions: vec![TargetResolution::Found(id, RowKey(target), None)],
                ..PositionTransaction::new()
            },
            snapshot,
        );
        assert_eq!(decision.navigation, NavigationCommand::None);
        assert_eq!(decision.ended.first().map(|e| e.landed), Some(true));
    }
}
