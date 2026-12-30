use telegram_chat_position::*;

use super::support::{open_fixture, test_snapshot};

struct PinEnv {
    lines: Lines,
    next_key: i64,
    time: f64,
}

impl PinEnv {
    fn new() -> Self {
        Self { lines: Lines::new(1600, 120, 1440, 0, 0, PixelScale::TWO), next_key: 0, time: 1000.0 }
    }

    fn spec(&mut self, height_px: Px, arrival: bool) -> RowSpec {
        self.next_key += 1;
        RowSpec::new(RowKey(self.next_key), height_px, RowFlags::EMPTY, HistoryOrder::new(self.next_key, 0), arrival)
    }

    fn snapshot(&mut self, engine: &PositionEngine, presented: Option<Px>, visible: bool) -> Snapshot {
        self.time += 1.0 / 60.0;
        test_snapshot(self.time, engine.offset_px(), presented, visible)
    }

    fn pinned_engine(&mut self, rows: usize, configuration: PositionConfiguration) -> PositionEngine {
        let mut engine = PositionEngine::new(self.lines, configuration, 512);
        let specs: Vec<RowSpec> = (0..rows).map(|_| self.spec(100, false)).collect();
        let snap = self.snapshot(&engine, None, true);
        let _ = open_fixture(&mut engine, specs, OpeningPlacement::Newest, WindowEdges::WHOLE, Some(self.lines), TransactionAnimation::Instant, snap);
        assert_eq!(engine.summary().kind, ModeKind::Pinned);
        engine
    }

    fn arrive(
        &mut self,
        engine: &mut PositionEngine,
        height_px: Px,
        removing_oldest: bool,
        animation: TransactionAnimation,
        cause: TransactionCause,
        presented: Option<Px>,
        visible: bool,
    ) -> Decision {
        let mut ops = if removing_oldest {
            vec![RowOp::Delete(vec![RowKey(self.next_key - engine.row_count() as i64 + 1)])]
        } else {
            Vec::new()
        };
        ops.push(RowOp::Insert { rows: vec![self.spec(height_px, true)], at: InsertPoint::End });
        let snap = self.snapshot(engine, presented, visible);
        let tx = PositionTransaction { ops, animation, cause, ..PositionTransaction::new() };
        engine.apply(&tx, snap)
    }

    fn assert_held_on_screen(follow: PinFollow, engine: &PositionEngine) {
        assert_eq!(Some(follow.held.row_top_screen_y_px()), engine.top_px(follow.held.key).map(|y| y - follow.from_offset_px));
    }
}

#[test]
fn testAnimatedSlidingAndRapidArrivalsFollowCorrectly() {
    let mut env = PinEnv::new();
    let mut engine = env.pinned_engine(60, PositionConfiguration::new());
    let start = engine.offset_px();
    let first = env.arrive(&mut engine, 80, false, TransactionAnimation::Structural, TransactionCause::History, None, true);
    let f1 = first.pin_follow.unwrap();
    assert_eq!(first.mode.kind, ModeKind::Pinned);
    assert_eq!(first.offset_px, start + 80);
    assert_eq!(f1.from_offset_px, start);
    assert_eq!(f1.curve, MotionCurve::ROWS);
    PinEnv::assert_held_on_screen(f1, &engine);

    let second = env.arrive(&mut engine, 120, false, TransactionAnimation::Structural, TransactionCause::History, Some(start + 30), true);
    let f2 = second.pin_follow.unwrap();
    assert_eq!(f2.from_offset_px, first.offset_px);
    assert_eq!(second.offset_px, first.offset_px + 120);
    PinEnv::assert_held_on_screen(f2, &engine);

    let before_slide = engine.offset_px();
    let slid = env.arrive(&mut engine, 60, true, TransactionAnimation::Structural, TransactionCause::History, None, true);
    let f3 = slid.pin_follow.unwrap();
    assert_eq!(f3.from_offset_px, before_slide - 100);
    assert_eq!(slid.offset_px, before_slide - 40);
    PinEnv::assert_held_on_screen(f3, &engine);
}

#[test]
fn testNonFollowingCausesMutationsAndStatesSuppressPinFollow() {
    let mut env = PinEnv::new();
    let mut engine = env.pinned_engine(60, PositionConfiguration::new());
    assert_eq!(env.arrive(&mut engine, 80, false, TransactionAnimation::Instant, TransactionCause::History, None, true).pin_follow, None);
    for cause in [TransactionCause::Opening, TransactionCause::Remainder, TransactionCause::PageNewer, TransactionCause::Width] {
        assert_eq!(env.arrive(&mut engine, 80, false, TransactionAnimation::Structural, cause, None, true).pin_follow, None);
    }
    let s1 = env.spec(100, false);
    let snap = env.snapshot(&engine, None, true);
    assert_eq!(engine.apply(&PositionTransaction { ops: vec![RowOp::Insert { rows: vec![s1], at: InsertPoint::Start }], ..PositionTransaction::new() }, snap).pin_follow, None);
    let snap = env.snapshot(&engine, None, true);
    assert_eq!(
        engine
            .apply(
                &PositionTransaction {
                    ops: vec![RowOp::Update {
                        key: RowKey(env.next_key - 1),
                        height_px: 300,
                        location: ChangeLocation::End,
                        order: None,
                        by_user: false
                    }],
                    ..PositionTransaction::new()
                },
                snap
            )
            .pin_follow,
        None
    );
    let s2 = env.spec(80, false);
    let snap = env.snapshot(&engine, None, true);
    assert_eq!(engine.apply(&PositionTransaction { ops: vec![RowOp::Insert { rows: vec![s2], at: InsertPoint::End }], ..PositionTransaction::new() }, snap).pin_follow, None);
    let mut rep: Vec<RowSpec> = (0..40).map(|_| env.spec(100, false)).collect();
    rep.push(env.spec(80, true));
    let snap = env.snapshot(&engine, None, true);
    assert_eq!(engine.apply(&PositionTransaction { ops: vec![RowOp::ReplaceWindow(rep)], ..PositionTransaction::new() }, snap).pin_follow, None);
    assert_eq!(env.arrive(&mut engine, 2000, false, TransactionAnimation::Structural, TransactionCause::History, None, true).pin_follow, None);
    assert_eq!(env.arrive(&mut engine, 80, false, TransactionAnimation::Structural, TransactionCause::History, None, false).pin_follow, None);
    let deleted = env.spec(80, true);
    let extra = env.spec(80, false);
    let snap = env.snapshot(&engine, None, true);
    assert_eq!(
        engine
            .apply(
                &PositionTransaction {
                    ops: vec![
                        RowOp::Insert { rows: vec![deleted], at: InsertPoint::End },
                        RowOp::Delete(vec![deleted.key]),
                        RowOp::Insert { rows: vec![extra], at: InsertPoint::End },
                    ],
                    ..PositionTransaction::new()
                },
                snap,
            )
            .pin_follow,
        None
    );

    let mut reduced = PositionConfiguration::new();
    reduced.motion = MotionPolicy::Reduced;
    let mut red_engine = env.pinned_engine(60, reduced);
    assert_eq!(env.arrive(&mut red_engine, 80, false, TransactionAnimation::Structural, TransactionCause::History, None, true).pin_follow, None);
    let mut short = env.pinned_engine(3, PositionConfiguration::new());
    let short_decision = env.arrive(&mut short, 80, false, TransactionAnimation::Structural, TransactionCause::History, None, true);
    assert_eq!(short_decision.pin_follow, None);
    assert_eq!(short_decision.mode.kind, ModeKind::Pinned);
}

#[test]
fn testReadingTrackingGlidingAndDuplicateBatchesDoNotFollow() {
    let mut env = PinEnv::new();
    let mut engine = env.pinned_engine(60, PositionConfiguration::new());
    let reading = engine.offset_px() - 1500;
    let _ = engine.handle(PositionEvent::InputBegan(UserInputKind::Trackpad), test_snapshot(env.time, reading, None, true));
    assert_eq!(env.arrive(&mut engine, 80, false, TransactionAnimation::Structural, TransactionCause::History, None, true).pin_follow, None);
    let snap = env.snapshot(&engine, None, true);
    let _ = engine.handle(PositionEvent::InputEnded(UserInputKind::Trackpad), snap);
    assert_eq!(engine.summary().kind, ModeKind::Reading);
    let held = engine.offset_px();
    let while_reading = env.arrive(&mut engine, 80, false, TransactionAnimation::Structural, TransactionCause::History, None, true);
    assert_eq!(while_reading.pin_follow, None);
    assert_eq!(while_reading.offset_px, held);

    let to_newest = Intent::new(engine.mint_intent_id(), IntentKind::ToNewest(ToNewest::new(true, ToNewestReason::Other)));
    let snap = env.snapshot(&engine, None, true);
    let glide = engine.apply(&PositionTransaction { intents: vec![to_newest], ..PositionTransaction::new() }, snap);
    assert!(matches!(glide.navigation, NavigationCommand::Start(_)), "did not glide");
    assert_eq!(env.arrive(&mut engine, 80, false, TransactionAnimation::Structural, TransactionCause::History, Some(reading + 200), true).pin_follow, None);

    let mut dup = env.pinned_engine(60, PositionConfiguration::new());
    let jid = dup.mint_intent_id();
    let snap = env.snapshot(&dup, None, true);
    let before = dup.apply(
        &PositionTransaction {
            intents: vec![Intent::new(jid, IntentKind::Jump(Jump::new(JumpTarget::Loaded(RowKey(env.next_key - 40)), JumpPlacement::Center, None, false, None, true)))],
            ..PositionTransaction::new()
        },
        snap,
    );
    let arrival = env.spec(80, true);
    let older = env.spec(70, false);
    let mut duplicate = older;
    duplicate.is_arrival = true;
    let batch = vec![arrival, arrival, older, duplicate];
    let snap = env.snapshot(&dup, None, true);
    assert_eq!(dup.apply(&PositionTransaction { ops: vec![RowOp::Insert { rows: batch.clone(), at: InsertPoint::End }], ..PositionTransaction::new() }, snap).offset_px, before.offset_px);
    assert_eq!(dup.row_count(), 62);
    let snap = env.snapshot(&dup, None, true);
    assert_eq!(dup.apply(&PositionTransaction { ops: vec![RowOp::Insert { rows: batch, at: InsertPoint::End }], ..PositionTransaction::new() }, snap).offset_px, before.offset_px);
}

#[test]
fn testAnArrivalThatOverflowsThePromptHoldFollowsAsItPins() {
    let mut env = PinEnv::new();
    let mut engine = env.pinned_engine(60, PositionConfiguration::new());
    let prompt = env.spec(100, false);
    let hold = Intent::new(engine.mint_intent_id(), IntentKind::PromptHold { key: prompt.key, gap_px: 20 });
    let snap = env.snapshot(&engine, None, true);
    let lift = engine.apply(
        &PositionTransaction { ops: vec![RowOp::Insert { rows: vec![prompt], at: InsertPoint::End }], intents: vec![hold], ..PositionTransaction::new() },
        snap,
    );
    assert_eq!(lift.pin_follow, None);
    let NavigationCommand::Start(start) = lift.navigation else { panic!("prompt did not lift") };
    let snap = env.snapshot(&engine, None, true);
    let _ = engine.handle(PositionEvent::NavigationMotionEnded(start.id), snap);
    assert_eq!(engine.summary().hold, Some(HoldKind::Prompt));
    let slack = engine.summary().bottom_slack_px;
    let fits = env.arrive(&mut engine, slack / 2, false, TransactionAnimation::Structural, TransactionCause::History, None, true);
    assert_eq!(fits.pin_follow, None);
    assert_eq!(engine.summary().hold, Some(HoldKind::Prompt));
    let before = engine.offset_px();
    let rem_slack = engine.summary().bottom_slack_px;
    let overflow = env.arrive(&mut engine, rem_slack + 200, false, TransactionAnimation::Structural, TransactionCause::History, None, true);
    let follow = overflow.pin_follow.unwrap();
    assert_eq!(overflow.mode.kind, ModeKind::Pinned);
    assert_eq!(follow.from_offset_px, before);
    assert_eq!(overflow.offset_px, before + 200);
    PinEnv::assert_held_on_screen(follow, &engine);
}
