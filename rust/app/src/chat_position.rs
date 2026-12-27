use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::sync::Mutex;
use telegram_chat_position::{
    AdapterRequest, Anchor, ChangeLocation, Decision, DecisionAnchor, EdgeClamp, FocusRect,
    HighlightCommand, HighlightKind, HighlightRequest, HighlightStart, HistoryOrder, HistoryRef,
    HoldKind, HoldRelease, InsertPoint, InstantReason, Intent, IntentId, IntentKind, IntentLedger,
    Jump, JumpPlacement, JumpTarget, Line, Lines, ModeKind, ModeSummary, Motion, MotionCurve,
    MotionPolicy, NavigationCommand, NavigationEnd, NavigationEndReason, NavigationRetarget,
    NavigationStart, NavigationStyle, Opening, OpeningPlacement, PageDirection, PinFollow,
    PinTarget, PixelScale, Placement, PlacementFrame, PositionConfiguration, PositionEngine,
    PositionEvent, PositionTime, PositionTransaction, PresentedPoint, RowFlags, RowGeometry,
    RowHit, RowKey, RowOp, RowSpec, ScreenAnchor, Snapshot, TargetResolution, TimerKind,
    TimerRequest, ToNewest, ToNewestReason, TransactionAnimation, TransactionCause, UserInputKind,
    WindowEdges, WindowTarget,
};

const MAX_ITEMS: usize = 1 << 22;

struct EngineBox {
    engine: PositionEngine,
    tx: PositionTransaction,
    overflow: Vec<u64>,
}

struct Reader<'a> {
    words: &'a [[u8; 8]],
    cursor: usize,
}

impl<'a> Reader<'a> {
    fn new(input: &'a [u8]) -> Option<Self> {
        let (words, []) = input.as_chunks::<8>() else {
            return None;
        };
        Some(Self { words, cursor: 0 })
    }

    fn u64(&mut self) -> Option<u64> {
        let word = *self.words.get(self.cursor)?;
        self.cursor += 1;
        Some(u64::from_ne_bytes(word))
    }

    fn i64(&mut self) -> Option<i64> {
        self.u64().map(|v| v as i64)
    }

    fn f64(&mut self) -> Option<f64> {
        self.u64().map(f64::from_bits)
    }

    fn count(&mut self, stride: usize) -> Option<usize> {
        let count = usize::try_from(self.u64()?).ok()?;
        let remaining = self.words.len().saturating_sub(self.cursor);
        let needed = count.checked_mul(stride)?;
        (count <= MAX_ITEMS && needed <= remaining).then_some(count)
    }

    fn is_empty(&self) -> bool {
        self.cursor == self.words.len()
    }

    fn lines(&mut self) -> Option<Lines> {
        let viewport_px = self.i64()?;
        let top_px = self.i64()?;
        let bottom_px = self.i64()?;
        let rest_gap_px = self.i64()?;
        let top_clearance_px = self.i64()?;
        let scale = PixelScale::try_from_factor(self.i64()?)?;
        Some(Lines::new(
            viewport_px,
            top_px,
            bottom_px,
            rest_gap_px,
            top_clearance_px,
            scale,
        ))
    }

    fn curve(&mut self) -> Option<MotionCurve> {
        match self.u64()? {
            0 => Some(MotionCurve::EaseOut {
                duration: self.f64()?,
            }),
            1 => Some(MotionCurve::Bezier {
                x1: self.f64()?,
                y1: self.f64()?,
                x2: self.f64()?,
                y2: self.f64()?,
                duration: self.f64()?,
            }),
            2 => Some(MotionCurve::Spring {
                mass: self.f64()?,
                stiffness: self.f64()?,
                damping: self.f64()?,
                duration: self.f64()?,
                delay: self.f64()?,
            }),
            _ => None,
        }
    }

    fn row_spec(&mut self) -> Option<RowSpec> {
        let key = RowKey::new(self.i64()?);
        let height_px = self.i64()?;
        let major = self.i64()?;
        let packed = self.u64()?;
        let minor = (packed as u32) as i32;
        let flags = RowFlags::from_raw((packed >> 32) as u8);
        let is_arrival = ((packed >> 40) & 1) != 0;
        Some(RowSpec::new(
            key,
            height_px,
            flags,
            HistoryOrder::new(major, minor),
            is_arrival,
        ))
    }

    fn row_specs(&mut self) -> Option<Vec<RowSpec>> {
        let count = self.count(4)?;
        let mut rows = Vec::with_capacity(count);
        for _ in 0..count {
            rows.push(self.row_spec()?);
        }
        Some(rows)
    }

    fn keys(&mut self) -> Option<Vec<RowKey>> {
        let count = self.count(1)?;
        let mut keys = Vec::with_capacity(count);
        for _ in 0..count {
            keys.push(RowKey::new(self.i64()?));
        }
        Some(keys)
    }

    fn location(&mut self) -> Option<ChangeLocation> {
        match self.u64()? {
            0 => Some(ChangeLocation::End),
            1 => Some(ChangeLocation::Start),
            2 => Some(ChangeLocation::At(self.i64()?)),
            3 => Some(ChangeLocation::Whole),
            4 => Some(ChangeLocation::Reflow),
            _ => None,
        }
    }

    fn insert_point(&mut self) -> Option<InsertPoint> {
        match self.u64()? {
            0 => Some(InsertPoint::Start),
            1 => Some(InsertPoint::End),
            2 => {
                let raw = self.i64()?;
                let index =
                    isize::try_from(raw).unwrap_or(if raw < 0 { isize::MIN } else { isize::MAX });
                Some(InsertPoint::Index(index))
            }
            3 => Some(InsertPoint::After(RowKey::new(self.i64()?))),
            4 => Some(InsertPoint::Before(RowKey::new(self.i64()?))),
            _ => None,
        }
    }

    fn focus_rect(&mut self) -> Option<FocusRect> {
        Some(FocusRect::new(self.i64()?, self.i64()?))
    }

    fn highlight_request(&mut self) -> Option<HighlightRequest> {
        let kind = match self.u64()? {
            0 => HighlightKind::Message,
            1 => HighlightKind::Quote,
            2 => HighlightKind::Inner,
            _ => return None,
        };
        Some(HighlightRequest::new(kind, self.u64()?))
    }

    fn snapshot(&mut self) -> Option<Snapshot> {
        let time = PositionTime::new(self.f64()?);
        let model_offset_px = self.i64()?;
        let presented_offset_px = self.i64()?;
        let flags = self.u64()?;
        let is_visible = (flags & 1) != 0;
        let top = if (flags & 2) != 0 {
            Some(PresentedPoint::new(
                RowKey::new(self.i64()?),
                self.i64()?,
                self.i64()?,
            ))
        } else {
            None
        };
        Some(Snapshot::new(
            time,
            model_offset_px,
            presented_offset_px,
            top,
            is_visible,
        ))
    }

    fn op(&mut self) -> Option<RowOp> {
        let tag = self.u64()?;
        match tag & 0xFF {
            0 => {
                let at = self.insert_point()?;
                let rows = self.row_specs()?;
                Some(RowOp::Insert { rows, at })
            }
            1 => Some(RowOp::Delete(self.keys()?)),
            2 => {
                let by_user = ((tag >> 8) & 1) != 0;
                let key = RowKey::new(self.i64()?);
                let height_px = self.i64()?;
                let location = self.location()?;
                Some(RowOp::Update {
                    key,
                    height_px,
                    location,
                    by_user,
                })
            }
            3 => Some(RowOp::Rename {
                key: RowKey::new(self.i64()?),
                to: RowKey::new(self.i64()?),
            }),
            4 => {
                let members = self.keys()?;
                let into = self.row_spec()?;
                let location = self.location()?;
                Some(RowOp::Regroup {
                    members,
                    into,
                    location,
                })
            }
            5 => Some(RowOp::ReplaceWindow(self.row_specs()?)),
            6 => {
                let key = RowKey::new(self.i64()?);
                let flags = u8::try_from(self.u64()?).ok()?;
                Some(RowOp::SetFlags(key, RowFlags::from_raw(flags)))
            }
            7 => {
                let has_order = ((tag >> 8) & 1) != 0;
                let key = RowKey::new(self.i64()?);
                let to = self.insert_point()?;
                let order = if has_order {
                    let major = self.i64()?;
                    let minor = i32::try_from(self.i64()?).ok()?;
                    Some(HistoryOrder::new(major, minor))
                } else {
                    None
                };
                Some(RowOp::Move { key, to, order })
            }
            _ => None,
        }
    }

    fn intent(&mut self) -> Option<Intent> {
        let id = IntentId::new(self.u64()?);
        let kind = match self.u64()? {
            0 => {
                let flags = self.u64()?;
                let placement = match flags & 0xFF {
                    0 => OpeningPlacement::Newest,
                    1 => OpeningPlacement::Unread {
                        divider: RowKey::new(self.i64()?),
                    },
                    2 => {
                        let key = RowKey::new(self.i64()?);
                        let distance_px = self.i64()?;
                        let major = self.i64()?;
                        let minor = i32::try_from(self.i64()?).ok()?;
                        OpeningPlacement::Saved {
                            key,
                            distance_px,
                            order: HistoryOrder::new(major, minor),
                        }
                    }
                    3 => {
                        let key = RowKey::new(self.i64()?);
                        let rect = if ((flags >> 8) & 1) != 0 {
                            Some(self.focus_rect()?)
                        } else {
                            None
                        };
                        OpeningPlacement::Focus(key, rect)
                    }
                    4 => OpeningPlacement::AnchorOnly(RowKey::new(self.i64()?)),
                    5 => OpeningPlacement::Oldest,
                    _ => return None,
                };
                let highlight = if ((flags >> 9) & 1) != 0 {
                    Some(self.highlight_request()?)
                } else {
                    None
                };
                IntentKind::Open(Opening::new(placement, highlight))
            }
            1 => {
                let flags = self.u64()?;
                let raw_target = self.u64()?;
                let target = if (flags & 1) != 0 {
                    JumpTarget::Unloaded(HistoryRef::new(raw_target))
                } else {
                    JumpTarget::Loaded(RowKey::new(raw_target as i64))
                };
                let placement = match (flags >> 8) & 0xFF {
                    0 => JumpPlacement::Center,
                    1 => JumpPlacement::Top {
                        gap_px: self.i64()?,
                    },
                    2 => JumpPlacement::MinimalVisible,
                    _ => return None,
                };
                let rect = if (flags & 2) != 0 {
                    Some(self.focus_rect()?)
                } else {
                    None
                };
                let animated = (flags & 4) != 0;
                let highlight = if (flags & 8) != 0 {
                    Some(self.highlight_request()?)
                } else {
                    None
                };
                let skips_when_fully_visible = (flags & 16) != 0;
                IntentKind::Jump(Jump::new(
                    target,
                    placement,
                    rect,
                    animated,
                    highlight,
                    skips_when_fully_visible,
                ))
            }
            2 => IntentKind::GoDown,
            3 => {
                let flags = self.u64()?;
                let animated = (flags & 1) != 0;
                let reason = match (flags >> 8) & 0xFF {
                    0 => ToNewestReason::GoDown,
                    1 => ToNewestReason::Send,
                    2 => ToNewestReason::Reselect,
                    3 => ToNewestReason::Other,
                    _ => return None,
                };
                IntentKind::ToNewest(ToNewest::new(animated, reason))
            }
            4 => IntentKind::ToOldest {
                animated: self.u64()? != 0,
            },
            5 => IntentKind::KeepInPlace(RowKey::new(self.i64()?)),
            6 => IntentKind::Reveal {
                key: RowKey::new(self.i64()?),
                animated: self.u64()? != 0,
            },
            7 => IntentKind::PromptHold {
                key: RowKey::new(self.i64()?),
                gap_px: self.i64()?,
            },
            8 => IntentKind::OwnSend(RowKey::new(self.i64()?)),
            9 => IntentKind::Reselect,
            _ => return None,
        };
        Some(Intent::new(id, kind))
    }

    fn resolution(&mut self) -> Option<TargetResolution> {
        let tag = self.u64()?;
        let id = IntentId::new(self.u64()?);
        match tag & 0xFF {
            0 => {
                let key = RowKey::new(self.i64()?);
                let rect = if ((tag >> 8) & 1) != 0 {
                    Some(self.focus_rect()?)
                } else {
                    None
                };
                Some(TargetResolution::Found(id, key, rect))
            }
            1 => Some(TargetResolution::QuoteMissing(id, RowKey::new(self.i64()?))),
            2 => Some(TargetResolution::Missing(id)),
            _ => None,
        }
    }

    fn transaction_into(&mut self, tx: &mut PositionTransaction) -> Option<()> {
        let header = self.u64()?;
        let ops_count = self.count(1)?;
        let intents_count = self.count(2)?;
        let resolutions_count = self.count(2)?;
        let cause = match header & 0xFF {
            0 => TransactionCause::History,
            1 => TransactionCause::Opening,
            2 => TransactionCause::Remainder,
            3 => TransactionCause::PageOlder,
            4 => TransactionCause::PageNewer,
            5 => TransactionCause::Theme,
            6 => TransactionCause::Width,
            7 => TransactionCause::Scale,
            8 => TransactionCause::Insets,
            9 => TransactionCause::Loading,
            10 => TransactionCause::Send,
            _ => return None,
        };
        let animation = match (header >> 8) & 3 {
            0 => TransactionAnimation::Structural,
            1 => TransactionAnimation::Instant,
            2 => TransactionAnimation::Curve(self.curve()?),
            _ => return None,
        };
        let window = if ((header >> 10) & 1) != 0 {
            Some(WindowEdges::new(
                ((header >> 11) & 1) != 0,
                ((header >> 12) & 1) != 0,
            ))
        } else {
            None
        };
        let lines = if ((header >> 13) & 1) != 0 {
            Some(self.lines()?)
        } else {
            None
        };
        let lines_curve = if ((header >> 14) & 1) != 0 {
            Some(self.curve()?)
        } else {
            None
        };
        tx.ops.clear();
        tx.ops.reserve(ops_count);
        for _ in 0..ops_count {
            tx.ops.push(self.op()?);
        }
        tx.intents.clear();
        tx.intents.reserve(intents_count);
        for _ in 0..intents_count {
            tx.intents.push(self.intent()?);
        }
        tx.resolutions.clear();
        tx.resolutions.reserve(resolutions_count);
        for _ in 0..resolutions_count {
            tx.resolutions.push(self.resolution()?);
        }
        tx.window = window;
        tx.lines = lines;
        tx.lines_curve = lines_curve;
        tx.animation = animation;
        tx.cause = cause;
        Some(())
    }

    fn input_kind(&mut self) -> Option<UserInputKind> {
        match self.u64()? {
            0 => Some(UserInputKind::Trackpad),
            1 => Some(UserInputKind::Momentum),
            2 => Some(UserInputKind::Wheel),
            3 => Some(UserInputKind::Keyboard),
            4 => Some(UserInputKind::Scroller),
            5 => Some(UserInputKind::Accessibility),
            6 => Some(UserInputKind::SelectionAutoscroll),
            _ => None,
        }
    }

    fn timer_kind(&mut self) -> Option<TimerKind> {
        let tag = self.u64()?;
        let raw = self.u64()?;
        match tag {
            0 => Some(TimerKind::HighlightEnd(IntentId::new(raw))),
            1 => Some(TimerKind::HighlightFadeEnd(IntentId::new(raw))),
            2 => Some(TimerKind::ShowProgress(IntentId::new(raw))),
            3 => Some(TimerKind::InputIdle(raw)),
            _ => None,
        }
    }

    fn event(&mut self) -> Option<PositionEvent> {
        match self.u64()? {
            0 => Some(PositionEvent::InputBegan(self.input_kind()?)),
            1 => {
                let kind = self.input_kind()?;
                let settle_after = self.f64()?;
                Some(PositionEvent::InputStep { kind, settle_after })
            }
            2 => Some(PositionEvent::InputEnded(self.input_kind()?)),
            3 => Some(PositionEvent::Frame),
            4 => Some(PositionEvent::NavigationMotionEnded(IntentId::new(
                self.u64()?,
            ))),
            5 => {
                let kind = self.timer_kind()?;
                let at = PositionTime::new(self.f64()?);
                Some(PositionEvent::Timer(TimerRequest::new(kind, at)))
            }
            6 => Some(PositionEvent::Visibility(self.u64()? != 0)),
            7 => match self.u64()? {
                0 => Some(PositionEvent::PageFailed(PageDirection::Older)),
                1 => Some(PositionEvent::PageFailed(PageDirection::Newer)),
                _ => None,
            },
            8 => match self.u64()? {
                0 => Some(PositionEvent::MotionPolicy(MotionPolicy::Standard)),
                1 => Some(PositionEvent::MotionPolicy(MotionPolicy::Reduced)),
                _ => None,
            },
            _ => None,
        }
    }

    fn anchor(&mut self) -> Option<Anchor> {
        let key = RowKey::new(self.i64()?);
        let point_px = self.i64()?;
        let line = match self.u64()? {
            0 => Line::Top,
            1 => Line::Mid,
            2 => Line::Bottom,
            _ => return None,
        };
        let distance_px = self.i64()?;
        Some(Anchor::new(key, point_px, line, distance_px))
    }

    fn placement(&mut self) -> Option<Placement> {
        match self.u64()? {
            0 => Some(Placement::NewestEdge),
            1 => Some(Placement::OldestEdge),
            2 => Some(Placement::Top {
                key: RowKey::new(self.i64()?),
                gap_px: self.i64()?,
            }),
            3 => Some(Placement::Bottom {
                key: RowKey::new(self.i64()?),
                gap_px: self.i64()?,
            }),
            4 => Some(Placement::Center(RowKey::new(self.i64()?))),
            5 => Some(Placement::Rect(
                RowKey::new(self.i64()?),
                self.focus_rect()?,
            )),
            6 => Some(Placement::MinimalVisible(RowKey::new(self.i64()?))),
            7 => Some(Placement::Keep(RowKey::new(self.i64()?))),
            _ => None,
        }
    }

    fn placement_frame(&mut self) -> Option<PlacementFrame> {
        let lines = self.lines()?;
        let offset_px = self.i64()?;
        let bottom_slack_px = self.i64()?;
        let pin = PinTarget::new(self.i64()?);
        let scan_limit = usize::try_from(self.u64()?).ok()?;
        Some(PlacementFrame::new(
            lines,
            offset_px,
            bottom_slack_px,
            pin,
            scan_limit,
        ))
    }
}

fn push_curve(out: &mut Vec<u64>, curve: MotionCurve) {
    match curve {
        MotionCurve::EaseOut { duration } => {
            out.push(0);
            out.push(duration.to_bits());
        }
        MotionCurve::Bezier {
            x1,
            y1,
            x2,
            y2,
            duration,
        } => {
            out.push(1);
            out.push(x1.to_bits());
            out.push(y1.to_bits());
            out.push(x2.to_bits());
            out.push(y2.to_bits());
            out.push(duration.to_bits());
        }
        MotionCurve::Spring {
            mass,
            stiffness,
            damping,
            duration,
            delay,
        } => {
            out.push(2);
            out.push(mass.to_bits());
            out.push(stiffness.to_bits());
            out.push(damping.to_bits());
            out.push(duration.to_bits());
            out.push(delay.to_bits());
        }
    }
}

fn push_anchor(out: &mut Vec<u64>, anchor: Anchor) {
    out.push(anchor.key.raw() as u64);
    out.push(anchor.point_px as u64);
    out.push(anchor.line as u64);
    out.push(anchor.distance_px as u64);
}

fn push_screen_anchor(out: &mut Vec<u64>, anchor: ScreenAnchor) {
    out.push(anchor.key.raw() as u64);
    out.push(anchor.index as u64);
    out.push(anchor.point_px as u64);
    out.push(anchor.screen_y_px as u64);
}

fn push_placement(out: &mut Vec<u64>, placement: Placement) {
    match placement {
        Placement::NewestEdge => out.push(0),
        Placement::OldestEdge => out.push(1),
        Placement::Top { key, gap_px } => {
            out.push(2);
            out.push(key.raw() as u64);
            out.push(gap_px as u64);
        }
        Placement::Bottom { key, gap_px } => {
            out.push(3);
            out.push(key.raw() as u64);
            out.push(gap_px as u64);
        }
        Placement::Center(key) => {
            out.push(4);
            out.push(key.raw() as u64);
        }
        Placement::Rect(key, rect) => {
            out.push(5);
            out.push(key.raw() as u64);
            out.push(rect.min_px as u64);
            out.push(rect.max_px as u64);
        }
        Placement::MinimalVisible(key) => {
            out.push(6);
            out.push(key.raw() as u64);
        }
        Placement::Keep(key) => {
            out.push(7);
            out.push(key.raw() as u64);
        }
    }
}

fn push_timer_kind(out: &mut Vec<u64>, kind: TimerKind) {
    match kind {
        TimerKind::HighlightEnd(id) => {
            out.push(0);
            out.push(id.raw());
        }
        TimerKind::HighlightFadeEnd(id) => {
            out.push(1);
            out.push(id.raw());
        }
        TimerKind::ShowProgress(id) => {
            out.push(2);
            out.push(id.raw());
        }
        TimerKind::InputIdle(serial) => {
            out.push(3);
            out.push(serial);
        }
    }
}

fn encode_decision(
    out: &mut Vec<u64>,
    engine: &PositionEngine,
    decision: &Decision,
    include_lines: bool,
) {
    out.clear();
    let mode: ModeSummary = decision.mode;
    let hold_release = match decision.hold_release {
        None => 0u64,
        Some(HoldRelease::UserInput) => 1,
        Some(HoldRelease::NewerIntent) => 2,
        Some(HoldRelease::HeldRowDeleted) => 3,
        Some(HoldRelease::PromptSlackExhausted) => 4,
        Some(HoldRelease::YieldAtNewestEdge) => 5,
    };
    let instant_reason = match decision.instant_reason {
        None => 0u64,
        Some(InstantReason::OpeningFrameZero) => 1,
        Some(InstantReason::InstantPlacement) => 2,
        Some(InstantReason::Reflow) => 3,
        Some(InstantReason::ViewportHeight) => 4,
        Some(InstantReason::Scale) => 5,
        Some(InstantReason::Hidden) => 6,
        Some(InstantReason::ReducedMotion) => 7,
    };
    let anchor_tag = match decision.anchor {
        DecisionAnchor::None => 0u64,
        DecisionAnchor::Edge(_) => 1,
        DecisionAnchor::Point(_) => 2,
    };
    let motion_animated = matches!(decision.motion, Motion::Animated(_));
    let nav_tag = match decision.navigation {
        NavigationCommand::None => 0u64,
        NavigationCommand::Start(_) => 1,
        NavigationCommand::Retarget(_) => 2,
        NavigationCommand::Cancel(_) => 3,
    };
    let mode_kind = match mode.kind {
        ModeKind::Empty => 0u64,
        ModeKind::Pinned => 1,
        ModeKind::Held => 2,
        ModeKind::Reading => 3,
    };
    let mode_hold = match mode.hold {
        None => 0u64,
        Some(HoldKind::OpeningUnread) => 1,
        Some(HoldKind::OpeningSaved) => 2,
        Some(HoldKind::OpeningFocus) => 3,
        Some(HoldKind::OpeningAnchorOnly) => 4,
        Some(HoldKind::OpeningOldest) => 5,
        Some(HoldKind::Jump) => 6,
        Some(HoldKind::Prompt) => 7,
    };
    let mode_tracking = mode.tracking.map_or(0u64, |kind| (kind as u64) + 1);
    let has_lists = !decision.ended.is_empty()
        || !decision.highlights.is_empty()
        || !decision.timers.is_empty()
        || !decision.cancelled_timers.is_empty()
        || !decision.requests.is_empty()
        || !decision.applied_intents.is_empty();
    let policy_bit = u64::from(engine.configuration().motion == MotionPolicy::Reduced);

    let flags = u64::from(decision.changes_geometry)
        | (hold_release << 1)
        | (instant_reason << 4)
        | (anchor_tag << 8)
        | (u64::from(motion_animated) << 10)
        | (nav_tag << 11)
        | (u64::from(decision.pin_follow.is_some()) << 13)
        | (mode_kind << 14)
        | (u64::from(mode.anchor.is_some()) << 16)
        | (mode_hold << 17)
        | (u64::from(mode.pin.is_some()) << 21)
        | (u64::from(mode.navigating.is_some()) << 22)
        | (u64::from(mode.navigation_placement.is_some()) << 23)
        | (u64::from(mode.awaiting_window) << 24)
        | (mode_tracking << 25)
        | (u64::from(has_lists) << 29)
        | (policy_bit << 30)
        | (u64::from(include_lines) << 31);

    out.push(engine.row_count() as u64);
    out.push(decision.sequence);
    out.push(decision.offset_px as u64);
    out.push(decision.bottom_slack_px as u64);
    out.push(flags);

    if include_lines {
        let lines = engine.lines();
        out.push(lines.viewport_px as u64);
        out.push(lines.top_px as u64);
        out.push(lines.bottom_px as u64);
        out.push(lines.rest_gap_px as u64);
        out.push(lines.top_clearance_px as u64);
        out.push(lines.scale.factor() as u64);
    }

    match decision.anchor {
        DecisionAnchor::None => {}
        DecisionAnchor::Edge(pin) => out.push(pin.revealed_trailing_px as u64),
        DecisionAnchor::Point(anchor) => push_screen_anchor(out, anchor),
    }

    if let Motion::Animated(curve) = decision.motion {
        push_curve(out, curve);
    }

    match decision.navigation {
        NavigationCommand::None => {}
        NavigationCommand::Start(NavigationStart {
            id,
            target_offset_px,
            style,
            curve,
            toward_newest_edge,
        }) => {
            out.push(id.raw());
            out.push(target_offset_px as u64);
            let style_raw = match style {
                NavigationStyle::Auto => 0u64,
                NavigationStyle::Carousel => 1,
            };
            out.push(style_raw | (u64::from(toward_newest_edge) << 8));
            push_curve(out, curve);
        }
        NavigationCommand::Retarget(NavigationRetarget {
            id,
            target_offset_px,
            minimum_remaining,
            toward_newest_edge,
        }) => {
            out.push(id.raw());
            out.push(target_offset_px as u64);
            out.push(minimum_remaining.to_bits());
            out.push(u64::from(toward_newest_edge));
        }
        NavigationCommand::Cancel(id) => out.push(id.raw()),
    }

    if let Some(PinFollow {
        from_offset_px,
        held,
        curve,
    }) = decision.pin_follow
    {
        out.push(from_offset_px as u64);
        push_screen_anchor(out, held);
        push_curve(out, curve);
    }

    if let Some(anchor) = mode.anchor {
        push_anchor(out, anchor);
    }
    if let Some(pin) = mode.pin {
        out.push(pin.revealed_trailing_px as u64);
    }
    if let Some(id) = mode.navigating {
        out.push(id.raw());
    }
    if let Some(placement) = mode.navigation_placement {
        push_placement(out, placement);
    }

    if has_lists {
        out.push(decision.ended.len() as u64);
        out.push(decision.highlights.len() as u64);
        out.push(decision.timers.len() as u64);
        out.push(decision.cancelled_timers.len() as u64);
        out.push(decision.requests.len() as u64);
        out.push(decision.applied_intents.len() as u64);

        for &NavigationEnd { id, landed, reason } in &decision.ended {
            out.push(id.raw());
            let reason_code = match reason {
                NavigationEndReason::Landed => 0u64,
                NavigationEndReason::NoMotion => 1,
                NavigationEndReason::UserInput => 2,
                NavigationEndReason::Superseded => 3,
                NavigationEndReason::TargetDeleted => 4,
                NavigationEndReason::Missing => 5,
                NavigationEndReason::Cancelled => 6,
                NavigationEndReason::Dropped => 7,
            };
            out.push(u64::from(landed) | (reason_code << 8));
        }

        for &command in &decision.highlights {
            match command {
                HighlightCommand::Start(HighlightStart {
                    key,
                    id,
                    started_at,
                    request,
                    duration,
                }) => {
                    out.push(0);
                    out.push(key.raw() as u64);
                    out.push(id.raw());
                    out.push(started_at.seconds.to_bits());
                    out.push(request.kind as u64);
                    out.push(request.payload);
                    out.push(duration.to_bits());
                }
                HighlightCommand::Moved { from, to, id } => {
                    out.push(1);
                    out.push(from.raw() as u64);
                    out.push(to.raw() as u64);
                    out.push(id.raw());
                }
                HighlightCommand::FadeOut {
                    key,
                    id,
                    from,
                    duration,
                } => {
                    out.push(2);
                    out.push(key.raw() as u64);
                    out.push(id.raw());
                    out.push(from.seconds.to_bits());
                    out.push(duration.to_bits());
                }
                HighlightCommand::Clear { key, id } => {
                    out.push(3);
                    out.push(key.raw() as u64);
                    out.push(id.raw());
                }
            }
        }

        for &TimerRequest { kind, at } in &decision.timers {
            push_timer_kind(out, kind);
            out.push(at.seconds.to_bits());
        }

        for &kind in &decision.cancelled_timers {
            push_timer_kind(out, kind);
        }

        for &request in &decision.requests {
            match request {
                AdapterRequest::LoadPage(dir) => {
                    out.push(0);
                    out.push(dir as u64);
                }
                AdapterRequest::LoadWindow { target, for_intent } => {
                    out.push(1);
                    match target {
                        WindowTarget::Around(r) => {
                            out.push(0);
                            out.push(r.raw());
                        }
                        WindowTarget::Newest => out.push(1),
                        WindowTarget::Oldest => out.push(2),
                    }
                    out.push(for_intent.raw());
                }
                AdapterRequest::CancelWindow(id) => {
                    out.push(2);
                    out.push(id.raw());
                }
                AdapterRequest::Progress { id, visible } => {
                    out.push(3);
                    out.push(id.raw());
                    out.push(u64::from(visible));
                }
                AdapterRequest::Toast(kind) => {
                    out.push(4);
                    out.push(kind as u64);
                }
                AdapterRequest::Flight { key, allowed } => {
                    out.push(5);
                    out.push(key.raw() as u64);
                    out.push(u64::from(allowed));
                }
            }
        }

        for &id in &decision.applied_intents {
            out.push(id.raw());
        }
    }
}

fn write_words(dst: &mut [u8], words: &[u64]) -> bool {
    let (chunks, []) = dst.as_chunks_mut::<8>() else {
        return false;
    };
    if chunks.len() != words.len() {
        return false;
    }
    for (place, &word) in chunks.iter_mut().zip(words) {
        *place = word.to_ne_bytes();
    }
    true
}

fn flush_overflow(overflow: &mut Vec<u64>, output: &mut [u8]) -> bool {
    let (chunks, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    let Some((first, rest)) = chunks.split_first_mut() else {
        return false;
    };
    let count = overflow.len();
    *first = (count as u64).to_ne_bytes();
    if count <= rest.len() {
        for (place, &word) in rest.iter_mut().zip(overflow.iter()) {
            *place = word.to_ne_bytes();
        }
        overflow.clear();
    }
    true
}

fn write_hit(chunks: &mut [[u8; 8]], hit: Option<RowHit>) -> bool {
    if chunks.len() != 7 {
        return false;
    }
    let Some(hit) = hit else {
        chunks[0] = 0u64.to_ne_bytes();
        return true;
    };
    let packed = (hit.order().minor as u32 as u64) | ((hit.flags().raw_value() as u64) << 32);
    let words = [
        1u64,
        hit.key().raw() as u64,
        hit.index() as u64,
        hit.top_px() as u64,
        hit.height_px() as u64,
        hit.order().major as u64,
        packed,
    ];
    for (place, word) in chunks.iter_mut().zip(words) {
        *place = word.to_ne_bytes();
    }
    true
}

fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let mut reader = Reader::new(input)?;
            let lines = reader.lines()?;
            let navigation_curve = reader.curve()?;
            let row_curve = reader.curve()?;
            let settle_curve = reader.curve()?;
            let flags = reader.u64()?;
            let motion = match flags & 1 {
                0 => MotionPolicy::Standard,
                _ => MotionPolicy::Reduced,
            };
            let records_first_key = ((flags >> 1) & 1) != 0;
            let resume_minimum = reader.f64()?;
            let highlight_duration = reader.f64()?;
            let supersede_fade = reader.f64()?;
            let interrupted_visible_points = reader.f64()?;
            let page_ahead_viewports = reader.i64()?;
            let progress_delay = reader.f64()?;
            let anchor_scan_limit = usize::try_from(reader.u64()?).ok()?;
            let expected_rows = usize::try_from(reader.u64()?).ok()?;
            if !reader.is_empty() || expected_rows > MAX_ITEMS {
                return None;
            }
            let configuration = PositionConfiguration {
                navigation_curve,
                row_curve,
                settle_curve,
                motion,
                resume_minimum,
                highlight_duration,
                supersede_fade,
                interrupted_visible_points,
                page_ahead_viewports,
                progress_delay,
                anchor_scan_limit,
                records_first_key,
            };
            Some(Mutex::new(EngineBox {
                engine: PositionEngine::new(lines, configuration, expected_rows),
                tx: PositionTransaction::new(),
                overflow: Vec::with_capacity(64),
            }))
        },
    )
}

fn apply(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(mut reader) = Reader::new(input) else {
        return false;
    };
    let Some(snapshot) = reader.snapshot() else {
        return false;
    };
    let Some(kept) = find::<Mutex<EngineBox>>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    if reader.transaction_into(&mut state.tx).is_none() || !reader.is_empty() {
        return false;
    }
    let EngineBox {
        engine,
        tx,
        overflow,
    } = &mut *state;
    let include_lines = tx.lines.is_some();
    let decision = engine.apply(tx, snapshot);
    encode_decision(overflow, engine, &decision, include_lines);
    flush_overflow(overflow, output)
}

fn handle(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(mut reader) = Reader::new(input) else {
        return false;
    };
    let Some(snapshot) = reader.snapshot() else {
        return false;
    };
    let Some(event) = reader.event() else {
        return false;
    };
    if !reader.is_empty() {
        return false;
    }
    let Some(kept) = find::<Mutex<EngineBox>>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    let decision = state.engine.handle(event, snapshot);
    let EngineBox {
        engine,
        tx: _,
        overflow,
    } = &mut *state;
    encode_decision(overflow, engine, &decision, false);
    flush_overflow(overflow, output)
}

fn take(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.is_empty() {
        return false;
    }
    let Some(kept) = find::<Mutex<EngineBox>>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    if !write_words(output, &state.overflow) {
        return false;
    }
    state.overflow.clear();
    true
}

fn engine_query(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(mut reader) = Reader::new(input) else {
        return false;
    };
    let Some(op) = reader.u64() else {
        return false;
    };
    let Some(kept) = find::<Mutex<EngineBox>>(id) else {
        return false;
    };
    let Ok(mut state) = kept.lock() else {
        return false;
    };
    match op {
        0 => {
            if !reader.is_empty() {
                return false;
            }
            let minted = state.engine.mint_intent_id().raw();
            write_words(output, &[minted])
        }
        1 => {
            let Some(key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            match state.engine.top_px(RowKey::new(key)) {
                Some(top) => write_words(output, &[1, top as u64]),
                None => write_words(output, &[0, 0]),
            }
        }
        2 => {
            let Some(y) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            match state.engine.key_at_screen_y(y) {
                Some(key) => write_words(output, &[1, key.raw() as u64]),
                None => write_words(output, &[0, 0]),
            }
        }
        3 => {
            let Some(lower) = reader.i64() else {
                return false;
            };
            let Some(upper) = reader.i64() else {
                return false;
            };
            let Some(has_cursor) = reader.u64() else {
                return false;
            };
            let Some(cursor_key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            let (chunks, []) = output.as_chunks_mut::<8>() else {
                return false;
            };
            let Some((first, rest)) = chunks.split_first_mut() else {
                return false;
            };
            let max_hits = rest.len() / 6;
            if max_hits == 0 || lower >= upper {
                *first = 0u64.to_ne_bytes();
                return true;
            }
            let offset = state.engine.offset_px() as i128;
            let clamp = |v: i128| v.clamp(i64::MIN as i128, i64::MAX as i128) as i64;
            let start = clamp((lower as i128) + offset).max(0);
            let end = clamp((upper as i128) + offset);
            let geometry = state.engine.geometry();
            let mut hit = if has_cursor == 0 {
                geometry.row_at(start)
            } else {
                let probe = RowHit::new(
                    RowKey::new(cursor_key),
                    0,
                    0,
                    0,
                    RowFlags::EMPTY,
                    HistoryOrder::default(),
                );
                geometry.next(&probe)
            };
            let mut count = 0usize;
            while count < max_hits {
                let Some(current) = hit else {
                    break;
                };
                if current.top_px() >= end {
                    break;
                }
                let packed = (current.order().minor as u32 as u64)
                    | ((current.flags().raw_value() as u64) << 32);
                let base = count * 6;
                let words = [
                    current.key().raw() as u64,
                    current.index() as u64,
                    current.top_px() as u64,
                    current.height_px() as u64,
                    current.order().major as u64,
                    packed,
                ];
                for (place, word) in rest[base..base + 6].iter_mut().zip(words) {
                    *place = word.to_ne_bytes();
                }
                count += 1;
                hit = geometry.next(&current);
            }
            *first = (count as u64).to_ne_bytes();
            true
        }
        _ => false,
    }
}

fn geometry(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            let mut reader = Reader::new(input)?;
            match reader.u64()? {
                0 => {
                    let capacity = usize::try_from(reader.u64()?).ok()?;
                    if !reader.is_empty() || capacity > MAX_ITEMS {
                        return None;
                    }
                    Some(Mutex::new(RowGeometry::with_capacity(capacity)))
                }
                1 => {
                    if !reader.is_empty() {
                        return None;
                    }
                    let kept = find::<Mutex<RowGeometry>>(id)?;
                    let cloned = kept.lock().ok()?.clone();
                    Some(Mutex::new(cloned))
                }
                2 => {
                    if !reader.is_empty() {
                        return None;
                    }
                    let kept = find::<Mutex<EngineBox>>(id)?;
                    let cloned = kept.lock().ok()?.engine.geometry().clone();
                    Some(Mutex::new(cloned))
                }
                _ => None,
            }
        },
    )
}

fn geom_query(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(mut reader) = Reader::new(input) else {
        return false;
    };
    let Some(op) = reader.u64() else {
        return false;
    };
    if op == 20 {
        let Some(location) = reader.location() else {
            return false;
        };
        let (Some(point), Some(old_h), Some(new_h)) = (reader.i64(), reader.i64(), reader.i64())
        else {
            return false;
        };
        if !reader.is_empty() {
            return false;
        }
        return write_words(output, &[location.map(point, old_h, new_h) as u64]);
    }
    if op == 21 {
        let Some(location) = reader.location() else {
            return false;
        };
        let (Some(member_off), Some(point), Some(run_h), Some(new_h)) =
            (reader.i64(), reader.i64(), reader.i64(), reader.i64())
        else {
            return false;
        };
        if !reader.is_empty() {
            return false;
        }
        return write_words(
            output,
            &[location.map_into_regroup(member_off, point, run_h, new_h) as u64],
        );
    }
    let Some(kept) = find::<Mutex<RowGeometry>>(id) else {
        return false;
    };
    let Ok(geometry) = kept.lock() else {
        return false;
    };
    let (chunks, []) = output.as_chunks_mut::<8>() else {
        return false;
    };
    match op {
        0 => {
            if !reader.is_empty() {
                return false;
            }
            write_words(
                output,
                &[geometry.count() as u64, geometry.total_px() as u64],
            )
        }
        1 => {
            let Some(key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            write_words(output, &[u64::from(geometry.contains(RowKey::new(key)))])
        }
        2 => {
            let Some(key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            write_hit(chunks, geometry.hit(RowKey::new(key)))
        }
        3 => {
            let Some(key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            match geometry.top_px(RowKey::new(key)) {
                Some(v) => write_words(output, &[1, v as u64]),
                None => write_words(output, &[0, 0]),
            }
        }
        4 => {
            let Some(key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            match geometry.height_px(RowKey::new(key)) {
                Some(v) => write_words(output, &[1, v as u64]),
                None => write_words(output, &[0, 0]),
            }
        }
        5 => {
            let Some(key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            match geometry.order(RowKey::new(key)) {
                Some(order) => {
                    write_words(output, &[1, order.major as u64, order.minor as i64 as u64])
                }
                None => write_words(output, &[0, 0, 0]),
            }
        }
        6 => {
            let Some(key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            match geometry.index(RowKey::new(key)) {
                Some(i) => write_words(output, &[1, i as u64]),
                None => write_words(output, &[0, 0]),
            }
        }
        7 => {
            let Some(y) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            write_hit(chunks, geometry.row_at(y))
        }
        8 => {
            if !reader.is_empty() {
                return false;
            }
            write_hit(chunks, geometry.first())
        }
        9 => {
            if !reader.is_empty() {
                return false;
            }
            write_hit(chunks, geometry.last())
        }
        10 => {
            let Some(key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            let probe = RowHit::new(
                RowKey::new(key),
                0,
                0,
                0,
                RowFlags::EMPTY,
                HistoryOrder::default(),
            );
            write_hit(chunks, geometry.next(&probe))
        }
        11 => {
            let Some(key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            let probe = RowHit::new(
                RowKey::new(key),
                0,
                0,
                0,
                RowFlags::EMPTY,
                HistoryOrder::default(),
            );
            write_hit(chunks, geometry.previous(&probe))
        }
        12 => {
            let (Some(y), Some(limit_raw)) = (reader.i64(), reader.i64()) else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            let limit = usize::try_from(limit_raw).unwrap_or(0);
            write_hit(chunks, geometry.first_reading_anchor(y, limit))
        }
        13 => {
            let Some(limit_raw) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            let limit = usize::try_from(limit_raw).unwrap_or(0);
            write_hit(chunks, geometry.last_pin_target(limit))
        }
        14 => {
            let (Some(major), Some(minor_raw)) = (reader.i64(), reader.i64()) else {
                return false;
            };
            let Ok(minor) = i32::try_from(minor_raw) else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            write_hit(
                chunks,
                geometry.lower_bound(HistoryOrder::new(major, minor)),
            )
        }
        15 => {
            let Some(frame) = reader.placement_frame() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            let range = geometry.scroll_range(frame);
            write_words(output, &[*range.start() as u64, *range.end() as u64])
        }
        16 => {
            let Some(frame) = reader.placement_frame() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            write_words(output, &[geometry.pin_offset(frame) as u64])
        }
        17 => {
            let (Some(anchor), Some(lines)) = (reader.anchor(), reader.lines()) else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            match geometry.solve(anchor, lines) {
                Some(offset) => write_words(output, &[1, offset as u64]),
                None => write_words(output, &[0, 0]),
            }
        }
        18 => {
            let (Some(anchor), Some(offset), Some(lines)) =
                (reader.anchor(), reader.i64(), reader.lines())
            else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            let rebased = geometry.rebase(anchor, offset, lines);
            write_words(
                output,
                &[
                    rebased.key.raw() as u64,
                    rebased.point_px as u64,
                    rebased.line as u64,
                    rebased.distance_px as u64,
                ],
            )
        }
        19 => {
            let (Some(placement), Some(frame)) = (reader.placement(), reader.placement_frame())
            else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            match geometry.place(placement, frame) {
                None => write_words(output, &[0, 0, 0, 0, 0, 0, 0, 0]),
                Some(result) => {
                    let (has_landing, key, point, line, dist) = match result.landing {
                        None => (0u64, 0u64, 0u64, 0u64, 0u64),
                        Some(a) => (
                            1,
                            a.key.raw() as u64,
                            a.point_px as u64,
                            a.line as u64,
                            a.distance_px as u64,
                        ),
                    };
                    let clamp = match result.clamp {
                        None => 0u64,
                        Some(EdgeClamp::Newest) => 1,
                        Some(EdgeClamp::Oldest) => 2,
                    };
                    write_words(
                        output,
                        &[
                            1,
                            result.offset_px as u64,
                            has_landing,
                            key,
                            point,
                            line,
                            dist,
                            clamp,
                        ],
                    )
                }
            }
        }
        _ => false,
    }
}

fn geom_mutate(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(mut reader) = Reader::new(input) else {
        return false;
    };
    let Some(op) = reader.u64() else {
        return false;
    };
    let Some(kept) = find::<Mutex<RowGeometry>>(id) else {
        return false;
    };
    let Ok(mut geometry) = kept.lock() else {
        return false;
    };
    match op {
        0 => {
            let Some(raw_at) = reader.i64() else {
                return false;
            };
            let Some(rows) = reader.row_specs() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            let at =
                isize::try_from(raw_at).unwrap_or(if raw_at < 0 { isize::MIN } else { isize::MAX });
            let (chunks, []) = output.as_chunks_mut::<8>() else {
                return false;
            };
            if chunks.len() == 1 {
                let inserted = geometry.insert(&rows, at);
                chunks[0] = (inserted as u64).to_ne_bytes();
                return true;
            }
            if chunks.len() != 1 + rows.len() {
                return false;
            }
            let mut accepted = Vec::with_capacity(rows.len());
            let inserted =
                geometry.insert_with(&rows, at, |spec| accepted.push(spec.key.raw() as u64));
            chunks[0] = (inserted as u64).to_ne_bytes();
            for (place, key) in chunks[1..1 + accepted.len()].iter_mut().zip(accepted) {
                *place = key.to_ne_bytes();
            }
            true
        }
        1 => {
            let Some(key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            let (chunks, []) = output.as_chunks_mut::<8>() else {
                return false;
            };
            write_hit(chunks, geometry.remove(RowKey::new(key)))
        }
        2 => {
            let Some(key) = reader.i64() else {
                return false;
            };
            if !reader.is_empty() || !output.is_empty() {
                return false;
            }
            geometry.remove_single(RowKey::new(key));
            true
        }
        3 => {
            let (Some(lower_raw), Some(upper_raw)) = (reader.i64(), reader.i64()) else {
                return false;
            };
            if !reader.is_empty() || !output.is_empty() {
                return false;
            }
            let clamp_isize =
                |v: i64| isize::try_from(v).unwrap_or(if v < 0 { isize::MIN } else { isize::MAX });
            geometry.remove_range(clamp_isize(lower_raw)..clamp_isize(upper_raw));
            true
        }
        4 => {
            let (Some(key), Some(height)) = (reader.i64(), reader.i64()) else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            match geometry.replace_height(RowKey::new(key), height) {
                Some((old, new)) => write_words(output, &[1, old as u64, new as u64]),
                None => write_words(output, &[0, 0, 0]),
            }
        }
        5 => {
            let (Some(key), Some(flags_raw)) = (reader.i64(), reader.u64()) else {
                return false;
            };
            let Ok(flags) = u8::try_from(flags_raw) else {
                return false;
            };
            if !reader.is_empty() || !output.is_empty() {
                return false;
            }
            geometry.set_flags(RowKey::new(key), RowFlags::from_raw(flags));
            true
        }
        6 => {
            let (Some(key), Some(to)) = (reader.i64(), reader.i64()) else {
                return false;
            };
            if !reader.is_empty() {
                return false;
            }
            write_words(
                output,
                &[u64::from(
                    geometry.rename(RowKey::new(key), RowKey::new(to)),
                )],
            )
        }
        7 => {
            let Some(rows) = reader.row_specs() else {
                return false;
            };
            if !reader.is_empty() || !output.is_empty() {
                return false;
            }
            geometry.replace_all(&rows);
            true
        }
        8 => {
            let (Some(from_raw), Some(to_raw)) = (reader.i64(), reader.i64()) else {
                return false;
            };
            let (Some(from), Some(to)) = (
                PixelScale::try_from_factor(from_raw),
                PixelScale::try_from_factor(to_raw),
            ) else {
                return false;
            };
            if !reader.is_empty() || !output.is_empty() {
                return false;
            }
            geometry.rescale(from, to);
            true
        }
        _ => false,
    }
}

fn ledger(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(mut reader) = Reader::new(input) else {
        return false;
    };
    let (Some(high_water), Some(minted), Some(op)) = (reader.u64(), reader.u64(), reader.u64())
    else {
        return false;
    };
    let mut ledger = IntentLedger::with_state(high_water, minted);
    match op {
        0 => {
            if !reader.is_empty() {
                return false;
            }
            let id = ledger.mint_intent().raw();
            write_words(output, &[ledger.high_water(), ledger.minted(), id])
        }
        1 => {
            let Some(count) = reader.count(1) else {
                return false;
            };
            let mut intents = Vec::with_capacity(count);
            for index in 0..count {
                let Some(raw) = reader.u64() else {
                    return false;
                };
                intents.push(Intent::new(
                    IntentId::new(raw),
                    IntentKind::KeepInPlace(RowKey::new(index as i64)),
                ));
            }
            if !reader.is_empty() {
                return false;
            }
            let (chunks, []) = output.as_chunks_mut::<8>() else {
                return false;
            };
            if chunks.len() != 3 + count {
                return false;
            }
            let admitted = ledger.admit(&intents);
            chunks[0] = ledger.high_water().to_ne_bytes();
            chunks[1] = ledger.minted().to_ne_bytes();
            chunks[2] = (admitted.len() as u64).to_ne_bytes();
            for (place, intent) in chunks[3..3 + admitted.len()].iter_mut().zip(admitted) {
                let IntentKind::KeepInPlace(key) = intent.kind else {
                    return false;
                };
                *place = (key.raw() as u64).to_ne_bytes();
            }
            true
        }
        _ => false,
    }
}

loom_bridge::border! {
    answer telegram_chat_position_open = open;
    answer telegram_chat_position_geometry = geometry;
}

loom_bridge::border! {
    fill telegram_chat_position_apply = apply;
    fill telegram_chat_position_handle = handle;
    fill telegram_chat_position_take = take;
    fill telegram_chat_position_engine_query = engine_query;
    fill telegram_chat_position_geom_query = geom_query;
    fill telegram_chat_position_geom_mutate = geom_mutate;
    fill telegram_chat_position_ledger = ledger;
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bytes(words: &[u64]) -> Vec<u8> {
        words.iter().flat_map(|w| w.to_ne_bytes()).collect()
    }

    fn kept(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok()?;
        text.ends_with("state: 0 }").then_some(id)
    }

    fn open_words(scale: i64) -> Vec<u64> {
        let mut w = vec![1400, 80, 1320, 20, 40, scale as u64];
        push_curve(&mut w, MotionCurve::NAVIGATION);
        push_curve(&mut w, MotionCurve::ROWS);
        push_curve(&mut w, MotionCurve::EaseOut { duration: 0.2 });
        w.extend_from_slice(&[
            2,
            0.15f64.to_bits(),
            1.0f64.to_bits(),
            0.15f64.to_bits(),
            10.0f64.to_bits(),
            2,
            0.05f64.to_bits(),
            64,
            512,
        ]);
        w
    }

    #[test]
    fn bad_lengths_scales_and_handles_are_refused() {
        assert!(kept(open(0, &[])).is_none());
        assert!(kept(open(0, &bytes(&open_words(0)))).is_none());
        assert!(kept(open(0, &bytes(&open_words(65)))).is_none());
        let valid = bytes(&open_words(2));
        assert!(kept(open(0, &valid[..valid.len() - 1])).is_none());
        let id = kept(open(0, &valid)).unwrap();

        let mut out = vec![0u8; 512];
        assert!(!apply(
            u64::MAX,
            &bytes(&[0, 0, 0, 0, 0, 0, 0, 0]),
            &mut out
        ));
        assert!(!apply(id, &bytes(&[0, 0, 0, 0, 0, 0, 0, 0])[..7], &mut out));
        assert!(!handle(id, &bytes(&[0, 0, 0, 0, 99]), &mut out));
        assert!(!handle(id, &bytes(&[0, 0, 0, 0, 3]), &mut []));
        assert!(!engine_query(id, &bytes(&[99]), &mut out[..16]));
        assert!(!take(id, &[1], &mut []));

        let mut small = vec![0u8; 8];
        assert!(handle(id, &bytes(&[0, 0, 0, 0, 3]), &mut small));
        let needed = u64::from_ne_bytes(small[..8].try_into().unwrap()) as usize;
        assert!(needed >= 5);
        assert!(!take(id, &[], &mut vec![0u8; (needed - 1) * 8]));
        assert!(take(id, &[], &mut vec![0u8; needed * 8]));
        assert!(!take(id, &[], &mut vec![0u8; needed * 8]));

        assert!(kept(geometry(0, &bytes(&[0, MAX_ITEMS as u64 + 1]))).is_none());
        assert!(kept(geometry(u64::MAX, &bytes(&[1]))).is_none());
        let gid = kept(geometry(0, &bytes(&[0, 16]))).unwrap();
        assert!(!geom_query(gid, &bytes(&[99]), &mut out[..8]));
        assert!(!geom_mutate(gid, &bytes(&[99]), &mut []));
        assert!(!geom_mutate(gid, &bytes(&[0, 0, 100]), &mut out[..8]));
    }

    #[test]
    fn engine_and_geometry_round_trip_and_overflow_works() {
        let id = kept(open(0, &bytes(&open_words(2)))).unwrap();
        let mut minted = vec![0u8; 8];
        assert!(engine_query(id, &bytes(&[0]), &mut minted));
        assert_eq!(u64::from_ne_bytes(minted[..8].try_into().unwrap()), 1);

        let mut tx = vec![
            1000.0f64.to_bits(),
            0,
            0,
            1,
            1 | (1 << 10) | (1 << 11) | (1 << 12),
            1,
            1,
            0,
            5,
            2,
            10,
            100,
            10,
            0,
            20,
            120,
            20,
            0,
            1,
            0,
            0,
        ];
        let mut out = vec![0u8; 512];
        assert!(apply(id, &bytes(&tx), &mut out));
        let words: Vec<u64> = out
            .chunks_exact(8)
            .map(|c| u64::from_ne_bytes(c.try_into().unwrap()))
            .collect();
        assert!(words[0] > 0 && (words[0] as usize) < 64);
        assert_eq!(words[1], 2);

        tx.clear();
        let mut top = vec![0u8; 16];
        assert!(engine_query(id, &bytes(&[1, 20]), &mut top));
        assert_eq!(u64::from_ne_bytes(top[..8].try_into().unwrap()), 1);
        assert_eq!(u64::from_ne_bytes(top[8..16].try_into().unwrap()), 100);

        let gid = kept(geometry(id, &bytes(&[2]))).unwrap();
        let mut count = vec![0u8; 16];
        assert!(geom_query(gid, &bytes(&[0]), &mut count));
        assert_eq!(u64::from_ne_bytes(count[..8].try_into().unwrap()), 2);
        assert_eq!(u64::from_ne_bytes(count[8..16].try_into().unwrap()), 220);
    }
}
