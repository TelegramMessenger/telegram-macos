#![forbid(unsafe_code)]

use telegram_chat_position::*;

struct Rng(u64);

impl Rng {
    fn new(seed: u64) -> Self {
        Self(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15).wrapping_add(0x1234_5678))
    }

    fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.0;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    fn usize_range(&mut self, lo: usize, hi_incl: usize) -> usize {
        let span = (hi_incl - lo + 1) as u64;
        lo + (self.next() % span) as usize
    }

    fn i64_range(&mut self, lo: i64, hi_incl: i64) -> i64 {
        let span = (hi_incl as i128 - lo as i128 + 1) as u64;
        lo + (self.next() % span) as i64
    }

    fn chance_pct(&mut self, pct: u64) -> bool {
        (self.next() % 100) < pct
    }
}

struct Hasher128 {
    h1: u64,
    h2: u64,
}

impl Hasher128 {
    fn new() -> Self {
        Self { h1: 0xcbf2_9ce4_8422_2325, h2: 0x9E37_79B9_7F4A_7C15 }
    }

    fn u64(&mut self, v: u64) {
        self.h1 = (self.h1 ^ v).wrapping_mul(0x100_0000_01b3);
        self.h2 = self.h2.rotate_left(13).wrapping_add(v ^ 0xBF58_476D_1CE4_E5B9).wrapping_mul(0x94D0_49BB_1331_11EB);
    }

    fn i64(&mut self, v: i64) {
        self.u64(v as u64);
    }

    fn u8(&mut self, v: u8) {
        self.u64(v as u64);
    }

    fn bool(&mut self, v: bool) {
        self.u64(if v { 1 } else { 0 });
    }

    fn f64(&mut self, v: f64) {
        self.u64(v.to_bits());
    }

    fn opt_hit(&mut self, h: Option<RowHit>) {
        match h {
            None => self.u8(0),
            Some(r) => {
                self.u8(1);
                self.i64(r.key().0);
                self.u64(r.index() as u64);
                self.i64(r.top_px());
                self.i64(r.height_px());
                self.u8(r.flags().0);
                self.i64(r.order().major);
                self.i64(r.order().minor as i64);
            }
        }
    }

    fn curve(&mut self, c: MotionCurve) {
        match c {
            MotionCurve::EaseOut { duration } => {
                self.u8(1);
                self.f64(duration);
            }
            MotionCurve::Bezier { x1, y1, x2, y2, duration } => {
                self.u8(2);
                self.f64(x1);
                self.f64(y1);
                self.f64(x2);
                self.f64(y2);
                self.f64(duration);
            }
            MotionCurve::Spring { mass, stiffness, damping, duration, delay } => {
                self.u8(3);
                self.f64(mass);
                self.f64(stiffness);
                self.f64(damping);
                self.f64(duration);
                self.f64(delay);
            }
        }
    }

    fn anchor(&mut self, a: Anchor) {
        self.i64(a.key.0);
        self.i64(a.point_px);
        self.u8(a.line as u8);
        self.i64(a.distance_px);
    }

    fn screen_anchor(&mut self, a: ScreenAnchor) {
        self.i64(a.key.0);
        self.u64(a.index as u64);
        self.i64(a.point_px);
        self.i64(a.screen_y_px);
    }

    fn placement(&mut self, p: Placement) {
        match p {
            Placement::NewestEdge => self.u8(1),
            Placement::OldestEdge => self.u8(2),
            Placement::Top { key, gap_px } => {
                self.u8(3);
                self.i64(key.0);
                self.i64(gap_px);
            }
            Placement::Bottom { key, gap_px } => {
                self.u8(4);
                self.i64(key.0);
                self.i64(gap_px);
            }
            Placement::Center(k) => {
                self.u8(5);
                self.i64(k.0);
            }
            Placement::Rect(k, r) => {
                self.u8(6);
                self.i64(k.0);
                self.i64(r.min_px);
                self.i64(r.max_px);
            }
            Placement::MinimalVisible(k) => {
                self.u8(7);
                self.i64(k.0);
            }
            Placement::Keep(k) => {
                self.u8(8);
                self.i64(k.0);
            }
        }
    }

    fn timer_kind(&mut self, k: TimerKind) {
        match k {
            TimerKind::HighlightEnd(id) => {
                self.u8(1);
                self.u64(id.0);
            }
            TimerKind::HighlightFadeEnd(id) => {
                self.u8(2);
                self.u64(id.0);
            }
            TimerKind::ShowProgress(id) => {
                self.u8(3);
                self.u64(id.0);
            }
            TimerKind::InputIdle(s) => {
                self.u8(4);
                self.u64(s);
            }
        }
    }

    fn mode(&mut self, m: ModeSummary) {
        self.u8(m.kind as u8);
        match m.anchor {
            None => self.u8(0),
            Some(a) => {
                self.u8(1);
                self.anchor(a);
            }
        }
        match m.hold {
            None => self.u8(0),
            Some(h) => {
                self.u8(1);
                self.u8(h as u8);
            }
        }
        match m.pin {
            None => self.u8(0),
            Some(p) => {
                self.u8(1);
                self.i64(p.revealed_trailing_px);
            }
        }
        match m.navigating {
            None => self.u8(0),
            Some(id) => {
                self.u8(1);
                self.u64(id.0);
            }
        }
        match m.navigation_placement {
            None => self.u8(0),
            Some(pl) => {
                self.u8(1);
                self.placement(pl);
            }
        }
        self.bool(m.awaiting_window);
        match m.tracking {
            None => self.u8(0),
            Some(t) => {
                self.u8(1);
                self.u8(t as u8);
            }
        }
        self.i64(m.bottom_slack_px);
    }

    fn lines(&mut self, l: Lines) {
        self.i64(l.viewport_px);
        self.i64(l.top_px);
        self.i64(l.bottom_px);
        self.i64(l.rest_gap_px);
        self.i64(l.top_clearance_px);
        self.i64(l.scale.factor());
    }

    fn decision(&mut self, d: &Decision, e: &PositionEngine) {
        self.u64(d.sequence);
        self.i64(d.offset_px);
        match d.anchor {
            DecisionAnchor::None => self.u8(0),
            DecisionAnchor::Edge(p) => {
                self.u8(1);
                self.i64(p.revealed_trailing_px);
            }
            DecisionAnchor::Point(sa) => {
                self.u8(2);
                self.screen_anchor(sa);
            }
        }
        match d.motion {
            Motion::Instant => self.u8(0),
            Motion::Animated(c) => {
                self.u8(1);
                self.curve(c);
            }
        }
        match d.navigation {
            NavigationCommand::None => self.u8(0),
            NavigationCommand::Start(s) => {
                self.u8(1);
                self.u64(s.id.0);
                self.i64(s.target_offset_px);
                self.u8(s.style as u8);
                self.curve(s.curve);
                self.bool(s.toward_newest_edge);
            }
            NavigationCommand::Retarget(r) => {
                self.u8(2);
                self.u64(r.id.0);
                self.i64(r.target_offset_px);
                self.f64(r.minimum_remaining);
                self.bool(r.toward_newest_edge);
            }
            NavigationCommand::Cancel(id) => {
                self.u8(3);
                self.u64(id.0);
            }
        }
        self.u64(d.ended.len() as u64);
        for x in &d.ended {
            self.u64(x.id.0);
            self.bool(x.landed);
            self.u8(x.reason as u8);
        }
        self.u64(d.highlights.len() as u64);
        for c in &d.highlights {
            match *c {
                HighlightCommand::Start(s) => {
                    self.u8(1);
                    self.i64(s.key.0);
                    self.u64(s.id.0);
                    self.f64(s.started_at.seconds);
                    self.u8(s.request.kind as u8);
                    self.u64(s.request.payload);
                    self.f64(s.duration);
                }
                HighlightCommand::Moved { from, to, id } => {
                    self.u8(2);
                    self.i64(from.0);
                    self.i64(to.0);
                    self.u64(id.0);
                }
                HighlightCommand::FadeOut { key, id, from, duration } => {
                    self.u8(3);
                    self.i64(key.0);
                    self.u64(id.0);
                    self.f64(from.seconds);
                    self.f64(duration);
                }
                HighlightCommand::Clear { key, id } => {
                    self.u8(4);
                    self.i64(key.0);
                    self.u64(id.0);
                }
            }
        }
        self.u64(d.timers.len() as u64);
        for t in &d.timers {
            self.timer_kind(t.kind);
            self.f64(t.at.seconds);
        }
        self.u64(d.cancelled_timers.len() as u64);
        for &t in &d.cancelled_timers {
            self.timer_kind(t);
        }
        self.u64(d.requests.len() as u64);
        for r in &d.requests {
            match *r {
                AdapterRequest::LoadPage(dir) => {
                    self.u8(1);
                    self.u8(dir as u8);
                }
                AdapterRequest::LoadWindow { target, for_intent } => {
                    self.u8(2);
                    match target {
                        WindowTarget::Around(hr) => {
                            self.u8(1);
                            self.u64(hr.0);
                        }
                        WindowTarget::Newest => self.u8(2),
                        WindowTarget::Oldest => self.u8(3),
                    }
                    self.u64(for_intent.0);
                }
                AdapterRequest::CancelWindow(id) => {
                    self.u8(3);
                    self.u64(id.0);
                }
                AdapterRequest::Progress { id, visible } => {
                    self.u8(4);
                    self.u64(id.0);
                    self.bool(visible);
                }
                AdapterRequest::Toast(t) => {
                    self.u8(5);
                    self.u8(t as u8);
                }
                AdapterRequest::Flight { key, allowed } => {
                    self.u8(6);
                    self.i64(key.0);
                    self.bool(allowed);
                }
            }
        }
        self.mode(d.mode);
        self.i64(d.bottom_slack_px);
        self.bool(d.changes_geometry);
        self.u64(d.applied_intents.len() as u64);
        for id in &d.applied_intents {
            self.u64(id.0);
        }
        match d.hold_release {
            None => self.u8(0),
            Some(r) => {
                self.u8(1);
                self.u8(r as u8);
            }
        }
        match d.instant_reason {
            None => self.u8(0),
            Some(r) => {
                self.u8(1);
                self.u8(r as u8);
            }
        }
        match d.pin_follow {
            None => self.u8(0),
            Some(pf) => {
                self.u8(1);
                self.i64(pf.from_offset_px);
                self.screen_anchor(pf.held);
                self.curve(pf.curve);
            }
        }
        self.mode(e.summary());
        self.i64(e.offset_px());
        self.u64(e.row_count() as u64);
        self.lines(e.lines());
    }
}

fn random_flags(rng: &mut Rng) -> RowFlags {
    match rng.usize_range(0, 19) {
        0 | 1 => RowFlags::NOT_ANCHORABLE,
        2 => RowFlags::DATE_HEADER,
        3 => RowFlags::DATE_HEADER.union(RowFlags::NOT_ANCHORABLE),
        4 => RowFlags::UNREAD_DIVIDER,
        5 | 6 => RowFlags::SPONSORED,
        _ => RowFlags::EMPTY,
    }
}

fn random_height(rng: &mut Rng) -> Px {
    let r = rng.usize_range(0, 99);
    if r < 6 {
        0
    } else if r < 8 {
        RowSpec::MAX_HEIGHT_PX
    } else if r < 14 {
        rng.i64_range(600, 4_000)
    } else {
        rng.i64_range(1, 600)
    }
}

fn verify_geo_seed<'a>(seed: u64, steps: usize, lines: &mut impl Iterator<Item = &'a str>) {
    let mut rng = Rng::new(seed);
    let mut geo = RowGeometry::with_capacity((seed as usize % 3) * 128);
    let mut keys: Vec<RowKey> = Vec::new();
    let mut next_key: i64 = 1;
    let mut scale = PixelScale::TWO;
    let init_n = rng.usize_range(0, 120);
    let mut init_rows = Vec::with_capacity(init_n);
    for i in 0..init_n {
        let k = RowKey(next_key);
        next_key += 1;
        keys.push(k);
        init_rows.push(RowSpec::new(k, random_height(&mut rng), random_flags(&mut rng), HistoryOrder::new((i as i64 + 1) * 1000, 0), false));
    }
    geo.replace_all(&init_rows);
    for step in 0..steps {
        let c = geo.count();
        let roll = rng.usize_range(0, 99);
        let shrinking = c > 600;
        let mut op_ret: i64 = 0;
        if c == 0 || (roll < 30 && !shrinking) {
            let at = rng.usize_range(0, c);
            let len = if rng.chance_pct(15) { rng.usize_range(9, 48) } else { rng.usize_range(1, 6) };
            let mut batch = Vec::with_capacity(len);
            for j in 0..len {
                let k = if c > 0 && rng.chance_pct(4) {
                    keys[rng.usize_range(0, c - 1)]
                } else {
                    let nk = RowKey(next_key);
                    next_key += 1;
                    nk
                };
                batch.push(RowSpec::new(k, random_height(&mut rng), random_flags(&mut rng), HistoryOrder::new(next_key * 1000 + j as i64, 0), rng.chance_pct(10)));
            }
            let mut inserted_keys = Vec::new();
            let added = geo.insert_with(&batch, at as isize, |r| inserted_keys.push(r.key));
            keys.splice(at..at, inserted_keys);
            op_ret = added as i64;
        } else if roll < 45 || (shrinking && roll < 65) {
            let idx = rng.usize_range(0, c - 1);
            let k = if rng.chance_pct(5) { RowKey(-1) } else { keys[idx] };
            if let Some(rem) = geo.remove(k) {
                keys.remove(idx);
                op_ret = rem.top_px();
            }
        } else if roll < 54 || (shrinking && roll < 82) {
            let lo = rng.usize_range(0, c - 1);
            let hi = (lo + rng.usize_range(1, 20)).min(c + 2);
            geo.remove_range((lo as isize)..(hi as isize));
            let clamped_hi = hi.min(keys.len());
            keys.drain(lo..clamped_hi);
        } else if roll < 72 {
            let k = keys[rng.usize_range(0, c - 1)];
            let h = random_height(&mut rng);
            if let Some((o, n)) = geo.replace_height(k, h) {
                op_ret = o ^ n;
            }
        } else if roll < 78 {
            let k = keys[rng.usize_range(0, c - 1)];
            geo.set_flags(k, random_flags(&mut rng));
        } else if roll < 84 {
            let idx = rng.usize_range(0, c - 1);
            let k = keys[idx];
            let nk = if rng.chance_pct(25) { keys[rng.usize_range(0, c - 1)] } else { let t = RowKey(next_key); next_key += 1; t };
            let ok = geo.rename(k, nk);
            if ok && k != nk {
                keys[idx] = nk;
            }
            op_ret = if ok { 1 } else { 0 };
        } else if roll < 94 {
            let from = rng.usize_range(0, c - 1);
            let k = keys[from];
            let to = rng.usize_range(0, c - 1);
            if let Some(hit) = geo.remove(k) {
                keys.remove(from);
                let ord = HistoryOrder::new(hit.order().major, hit.order().minor.wrapping_add(1));
                geo.insert(&[RowSpec::new(hit.key(), hit.height_px(), hit.flags(), ord, false)], to as isize);
                keys.insert(to, k);
            }
        } else if roll < 98 {
            let n = rng.usize_range(0, 80);
            let mut rows = Vec::with_capacity(n);
            keys.clear();
            for j in 0..n {
                let k = RowKey(next_key);
                next_key += 1;
                keys.push(k);
                rows.push(RowSpec::new(k, random_height(&mut rng), random_flags(&mut rng), HistoryOrder::new((j as i64 + 1) * 1000, 0), false));
            }
            geo.replace_all(&rows);
        } else {
            let next_f = [1i64, 2, 3, 4][rng.usize_range(0, 3)];
            let next_s = PixelScale::new(next_f);
            geo.rescale(scale, next_s);
            scale = next_s;
        }
        let nc = geo.count();
        let tot = geo.total_px();
        let f = geo.first();
        let l = geo.last();
        let qk = if nc > 0 { Some(keys[rng.usize_range(0, nc - 1)]) } else { None };
        let khit = qk.and_then(|k| geo.hit(k));
        let knext = khit.and_then(|h| geo.next(&h));
        let kprev = khit.and_then(|h| geo.previous(&h));
        let qy = if tot > 0 { rng.i64_range(-2, tot.min(1 << 40) + 2) } else { 0 };
        let at_y = geo.row_at(qy);
        let fra = geo.first_reading_anchor(qy, rng.usize_range(0, 8));
        let lpt = geo.last_pin_target(rng.usize_range(0, 8));
        let mut h = Hasher128::new();
        h.u64(nc as u64);
        h.i64(tot);
        h.i64(op_ret);
        h.opt_hit(f);
        h.opt_hit(l);
        h.opt_hit(khit);
        h.opt_hit(knext);
        h.opt_hit(kprev);
        h.opt_hit(at_y);
        h.opt_hit(fra);
        h.opt_hit(lpt);
        let expected = lines.next().expect("recorded geo line");
        let actual = format!("{seed} {step} {:016x}{:016x}", h.h1, h.h2);
        assert_eq!(actual, expected, "geo seed {seed} step {step}");
    }
}

fn verify_engine_seed<'a>(seed: u64, steps: usize, lines_iter: &mut impl Iterator<Item = &'a str>) {
    let mut rng = Rng::new(seed);
    let mut lines = Lines::new(1600, 120, 1440, 40, 80, PixelScale::TWO);
    let mut engine = PositionEngine::new(lines, PositionConfiguration::new(), 128);
    let mut keys: Vec<RowKey> = Vec::new();
    let mut next_key: i64 = 1;
    let mut time = 1000.0_f64;
    let mut last_timers: Vec<TimerRequest> = Vec::new();
    let mut awaiting_id: Option<IntentId> = None;
    let mut gliding_id: Option<IntentId> = None;
    let mut visible = true;

    let init_n = rng.usize_range(0, 60);
    let mut init_rows = Vec::with_capacity(init_n);
    for i in 0..init_n {
        let k = RowKey(next_key);
        next_key += 1;
        keys.push(k);
        init_rows.push(RowSpec::new(k, rng.i64_range(20, 300), random_flags(&mut rng), HistoryOrder::new((i as i64 + 1) * 60, 0), false));
    }
    let open_id = engine.mint_intent_id();
    let open_tx = PositionTransaction {
        ops: vec![RowOp::ReplaceWindow(init_rows)],
        window: Some(WindowEdges::new(rng.chance_pct(70), rng.chance_pct(80))),
        lines: Some(lines),
        intents: vec![Intent::new(open_id, IntentKind::Open(Opening::new(OpeningPlacement::Newest, None)))],
        cause: TransactionCause::Opening,
        ..PositionTransaction::new()
    };
    let d0 = engine.apply(&open_tx, Snapshot::new(PositionTime::new(time), 0, 0, None, true));
    last_timers.extend(d0.timers);

    for step in 0..steps {
        time += 1.0 / 120.0;
        let off = engine.offset_px();
        let pres = off + rng.i64_range(-200, 200);
        let top_pt = if !keys.is_empty() && rng.chance_pct(40) {
            let k = keys[rng.usize_range(0, keys.len() - 1)];
            Some(PresentedPoint::new(k, rng.i64_range(0, 60), rng.i64_range(0, 300)))
        } else {
            None
        };
        let snap = Snapshot::new(PositionTime::new(time), off, pres, top_pt, visible);

        let dec = if rng.chance_pct(35) {
            let ev = match rng.usize_range(0, 10) {
                0 => PositionEvent::InputBegan([UserInputKind::Trackpad, UserInputKind::Wheel, UserInputKind::Momentum][rng.usize_range(0, 2)]),
                1 | 2 => PositionEvent::InputStep { kind: UserInputKind::Wheel, settle_after: 0.1 },
                3 => PositionEvent::InputEnded(UserInputKind::Wheel),
                4 => PositionEvent::Frame,
                5 => PositionEvent::NavigationMotionEnded(gliding_id.unwrap_or(IntentId(1))),
                6 => last_timers.pop().map_or(PositionEvent::Frame, PositionEvent::Timer),
                7 => {
                    visible = !visible;
                    PositionEvent::Visibility(visible)
                }
                8 => PositionEvent::PageFailed(if rng.chance_pct(50) { PageDirection::Older } else { PageDirection::Newer }),
                9 => PositionEvent::MotionPolicy(if rng.chance_pct(50) { MotionPolicy::Reduced } else { MotionPolicy::Standard }),
                _ => PositionEvent::Frame,
            };
            engine.handle(ev, snap)
        } else {
            let mut tx = PositionTransaction::new();
            tx.cause = [
                TransactionCause::History,
                TransactionCause::Remainder,
                TransactionCause::PageOlder,
                TransactionCause::PageNewer,
                TransactionCause::Theme,
                TransactionCause::Width,
                TransactionCause::Insets,
                TransactionCause::Loading,
                TransactionCause::Send,
            ][rng.usize_range(0, 8)];
            tx.animation = match rng.usize_range(0, 4) {
                0 => TransactionAnimation::Instant,
                1 => TransactionAnimation::Curve(MotionCurve::EaseOut { duration: 0.25 }),
                _ => TransactionAnimation::Structural,
            };
            if rng.chance_pct(15) {
                let mut nl = lines;
                match rng.usize_range(0, 3) {
                    0 => {
                        let nf = [1i64, 2, 3][rng.usize_range(0, 2)];
                        let ns = PixelScale::new(nf);
                        nl = Lines::new(
                            lines.scale.rescale(lines.viewport_px, ns),
                            lines.scale.rescale(lines.top_px, ns),
                            lines.scale.rescale(lines.bottom_px, ns),
                            lines.scale.rescale(lines.rest_gap_px, ns),
                            lines.scale.rescale(lines.top_clearance_px, ns),
                            ns,
                        );
                        tx.cause = TransactionCause::Scale;
                    }
                    1 => {
                        nl.top_px = rng.i64_range(40, 260);
                        nl.bottom_px = rng.i64_range(900, 1500);
                    }
                    _ => {
                        let d = rng.i64_range(-200, 200);
                        nl.viewport_px = (nl.viewport_px + d).max(400);
                        nl.bottom_px = (nl.bottom_px + d).max(nl.top_px + 200);
                    }
                }
                tx.lines = Some(nl);
                if rng.chance_pct(50) {
                    tx.lines_curve = Some(MotionCurve::EaseOut { duration: 0.25 });
                }
            }
            if rng.chance_pct(10) {
                tx.window = Some(WindowEdges::new(rng.chance_pct(60), rng.chance_pct(70)));
            }
            let n_ops = rng.usize_range(0, 3);
            for _ in 0..n_ops {
                let c = keys.len();
                let op_kind = rng.usize_range(0, 7);
                if c == 0 || (op_kind == 0 && c < 200) {
                    let cnt = rng.usize_range(1, 4);
                    let mut rows = Vec::with_capacity(cnt);
                    for j in 0..cnt {
                        let k = RowKey(next_key);
                        next_key += 1;
                        rows.push(RowSpec::new(k, rng.i64_range(0, 400), random_flags(&mut rng), HistoryOrder::new(next_key * 60 + j as i64, 0), rng.chance_pct(40)));
                    }
                    let at = match rng.usize_range(0, 4) {
                        0 => InsertPoint::Start,
                        1 => InsertPoint::End,
                        2 => InsertPoint::Index(rng.i64_range(-2, c as i64 + 2) as isize),
                        3 if c > 0 => InsertPoint::After(keys[rng.usize_range(0, c - 1)]),
                        _ if c > 0 => InsertPoint::Before(keys[rng.usize_range(0, c - 1)]),
                        _ => InsertPoint::End,
                    };
                    tx.ops.push(RowOp::Insert { rows, at });
                } else if op_kind == 1 && c > 0 {
                    let cnt = rng.usize_range(1, 3.min(c));
                    let mut del = Vec::with_capacity(cnt);
                    let start = rng.usize_range(0, c - 1);
                    for j in 0..cnt {
                        if start + j < c {
                            del.push(keys[start + j]);
                        }
                    }
                    tx.ops.push(RowOp::Delete(del));
                } else if op_kind == 2 && c > 0 {
                    let k = keys[rng.usize_range(0, c - 1)];
                    let loc = match rng.usize_range(0, 4) {
                        0 => ChangeLocation::End,
                        1 => ChangeLocation::Start,
                        2 => ChangeLocation::At(rng.i64_range(-20, 200)),
                        3 => ChangeLocation::Whole,
                        _ => ChangeLocation::Reflow,
                    };
                    tx.ops.push(RowOp::Update {
                        key: k,
                        height_px: rng.i64_range(-10, 500),
                        location: loc,
                        order: None,
                        by_user: rng.chance_pct(30),
                    });
                } else if op_kind == 3 && c > 0 {
                    let k = keys[rng.usize_range(0, c - 1)];
                    let nk = RowKey(next_key);
                    next_key += 1;
                    tx.ops.push(RowOp::Rename { key: k, to: nk });
                } else if op_kind == 4 && c >= 2 {
                    let a = rng.usize_range(0, c - 2);
                    let nk = RowKey(next_key);
                    next_key += 1;
                    let spec = RowSpec::new(nk, rng.i64_range(40, 400), RowFlags::EMPTY, HistoryOrder::new(next_key * 60, 0), false);
                    tx.ops.push(RowOp::Regroup { members: vec![keys[a], keys[a + 1]], into: spec, location: ChangeLocation::Whole });
                } else if op_kind == 5 && c > 0 {
                    let k = keys[rng.usize_range(0, c - 1)];
                    tx.ops.push(RowOp::SetFlags(k, random_flags(&mut rng)));
                } else if op_kind == 6 && c > 0 {
                    let k = keys[rng.usize_range(0, c - 1)];
                    let to = if rng.chance_pct(50) { InsertPoint::Start } else { InsertPoint::End };
                    tx.ops.push(RowOp::Move { key: k, to, order: None });
                } else {
                    let rn = rng.usize_range(0, 30);
                    let mut rows = Vec::with_capacity(rn);
                    for j in 0..rn {
                        let k = if !keys.is_empty() && rng.chance_pct(40) {
                            keys[rng.usize_range(0, keys.len() - 1)]
                        } else {
                            let nk = RowKey(next_key);
                            next_key += 1;
                            nk
                        };
                        rows.push(RowSpec::new(k, rng.i64_range(0, 400), random_flags(&mut rng), HistoryOrder::new((j as i64 + 1) * 60, 0), rng.chance_pct(20)));
                    }
                    tx.ops.push(RowOp::ReplaceWindow(rows));
                }
            }
            if let Some(aid) = awaiting_id {
                if rng.chance_pct(40) {
                    let res = if !keys.is_empty() && rng.chance_pct(70) {
                        let k = keys[rng.usize_range(0, keys.len() - 1)];
                        if rng.chance_pct(20) {
                            TargetResolution::QuoteMissing(aid, k)
                        } else {
                            TargetResolution::Found(aid, k, if rng.chance_pct(30) { Some(FocusRect::new(20, 80)) } else { None })
                        }
                    } else {
                        TargetResolution::Missing(aid)
                    };
                    tx.resolutions.push(res);
                }
            }
            if rng.chance_pct(35) {
                let n_int = if rng.chance_pct(20) { 2 } else { 1 };
                for _ in 0..n_int {
                    let id = engine.mint_intent_id();
                    let k = if !keys.is_empty() { keys[rng.usize_range(0, keys.len() - 1)] } else { RowKey(999_999) };
                    let hl = if rng.chance_pct(50) { Some(HighlightRequest::new(HighlightKind::Message, 0)) } else { None };
                    let kind = match rng.usize_range(0, 9) {
                        0 => {
                            let target = if rng.chance_pct(75) { JumpTarget::Loaded(k) } else { JumpTarget::Unloaded(HistoryRef(rng.next() % 1000)) };
                            let place = match rng.usize_range(0, 2) {
                                0 => JumpPlacement::Center,
                                1 => JumpPlacement::Top { gap_px: rng.i64_range(0, 100) },
                                _ => JumpPlacement::MinimalVisible,
                            };
                            IntentKind::Jump(Jump::new(target, place, if rng.chance_pct(20) { Some(FocusRect::new(10, 90)) } else { None }, rng.chance_pct(75), hl, rng.chance_pct(60)))
                        }
                        1 => IntentKind::GoDown,
                        2 => IntentKind::ToNewest(ToNewest::new(rng.chance_pct(80), ToNewestReason::Other)),
                        3 => IntentKind::ToOldest { animated: rng.chance_pct(80) },
                        4 => IntentKind::KeepInPlace(k),
                        5 => IntentKind::Reveal { key: k, animated: rng.chance_pct(80) },
                        6 => IntentKind::PromptHold { key: k, gap_px: rng.i64_range(0, 40) },
                        7 => IntentKind::OwnSend(k),
                        8 => IntentKind::Reselect,
                        _ => {
                            let op = match rng.usize_range(0, 5) {
                                0 => OpeningPlacement::Newest,
                                1 => OpeningPlacement::Unread { divider: k },
                                2 => OpeningPlacement::Saved { key: k, distance_px: rng.i64_range(-40, 40), order: HistoryOrder::new(next_key * 30, 0) },
                                3 => OpeningPlacement::Focus(k, if rng.chance_pct(30) { Some(FocusRect::new(10, 50)) } else { None }),
                                4 => OpeningPlacement::AnchorOnly(k),
                                _ => OpeningPlacement::Oldest,
                            };
                            IntentKind::Open(Opening::new(op, hl))
                        }
                    };
                    tx.intents.push(Intent::new(id, kind));
                }
            }
            let d = engine.apply(&tx, snap);
            lines = engine.lines();
            if d.changes_geometry || !tx.ops.is_empty() {
                keys.clear();
                let mut h = engine.geometry().first();
                while let Some(cur) = h {
                    keys.push(cur.key());
                    h = engine.geometry().next(&cur);
                }
            }
            d
        };

        for tr in &dec.timers {
            if last_timers.len() < 16 {
                last_timers.push(*tr);
            }
        }
        awaiting_id = if dec.mode.awaiting_window { dec.mode.navigating } else { None };
        gliding_id = if !dec.mode.awaiting_window { dec.mode.navigating } else { None };

        let qy = rng.i64_range(-100, 1700);
        let qk = engine.key_at_screen_y(qy);
        let qfr = engine.first_row(lines.top_px..lines.bottom_px, |h| h.height_px() > 0);
        let mut h = Hasher128::new();
        h.decision(&dec, &engine);
        match qk {
            None => h.u8(0),
            Some(k) => {
                h.u8(1);
                h.i64(k.0);
            }
        }
        h.opt_hit(qfr);
        let expected = lines_iter.next().expect("recorded engine line");
        let actual = format!("{seed} {step} {:016x}{:016x}", h.h1, h.h2);
        assert_eq!(actual, expected, "engine seed {seed} step {step}");
    }
}

#[test]
fn recorded_swift_position_matches() {
    let text = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/swift.txt")).expect("swift.txt");
    let mut lines = text.lines();
    let mut verified = 0usize;
    while let Some(header) = lines.next() {
        let parts: Vec<&str> = header.split_whitespace().collect();
        assert_eq!(parts[0], "MODE");
        let mode = parts[1];
        let first_seed: u64 = parts[2].parse().expect("seed");
        let num_seeds: u64 = parts[3].parse().expect("num_seeds");
        let steps: usize = parts[4].parse().expect("steps");
        for seed in first_seed..(first_seed + num_seeds) {
            match mode {
                "random_geo" => verify_geo_seed(seed, steps, &mut lines),
                "random_engine" => verify_engine_seed(seed, steps, &mut lines),
                other => panic!("unexpected mode {other}"),
            }
            verified += steps;
        }
    }
    assert_eq!(verified, 10_000);
}

#[test]
fn extreme_overflow_inputs_never_panic() {
    let extremes: [i64; 7] = [i64::MIN, i64::MIN + 1, -1, 0, 1, i64::MAX - 1, i64::MAX];
    for &a in &extremes {
        let s = PixelScale::new(a);
        for &b in &extremes {
            let s2 = PixelScale::new(b);
            let _ = s.rescale(a, s2);
            let _ = s.points(a);
            let _ = s.epsilon_px();
            for loc in [ChangeLocation::End, ChangeLocation::Start, ChangeLocation::At(a), ChangeLocation::Whole, ChangeLocation::Reflow] {
                let _ = loc.map(a, b, a);
            }
        }
        for &f in &[0.0, -0.0, f64::NAN, f64::INFINITY, f64::NEG_INFINITY, f64::MAX, f64::MIN] {
            let _ = PixelScale::from_backing_scale(f);
            let _ = s.px(f);
            let _ = s.height_px(f);
        }
    }
    let lines = Lines::new(i64::MAX, i64::MIN, i64::MAX, i64::MAX, i64::MIN, PixelScale::new(i64::MAX));
    let mut cfg = PositionConfiguration::new();
    cfg.interrupted_visible_points = f64::INFINITY;
    cfg.page_ahead_viewports = i64::MAX;
    cfg.anchor_scan_limit = usize::MAX;
    let mut engine = PositionEngine::new(lines, cfg, 0);
    let rows = vec![
        RowSpec::new(RowKey(i64::MIN), i64::MAX, RowFlags::EMPTY, HistoryOrder::new(i64::MIN, i32::MIN), true),
        RowSpec::new(RowKey(i64::MAX), i64::MIN, RowFlags::SPONSORED, HistoryOrder::new(i64::MAX, i32::MAX), true),
        RowSpec::new(RowKey(0), RowSpec::MAX_HEIGHT_PX, RowFlags::DATE_HEADER, HistoryOrder::new(0, 0), false),
    ];
    let id = engine.mint_intent_id();
    let tx = PositionTransaction {
        ops: vec![
            RowOp::ReplaceWindow(rows),
            RowOp::Update {
                key: RowKey(i64::MIN),
                height_px: i64::MAX,
                location: ChangeLocation::At(i64::MIN),
                order: None,
                by_user: true,
            },
            RowOp::Update {
                key: RowKey(0),
                height_px: i64::MIN,
                location: ChangeLocation::Start,
                order: None,
                by_user: false,
            },
            RowOp::Move { key: RowKey(i64::MAX), to: InsertPoint::Index(isize::MIN), order: None },
            RowOp::Move { key: RowKey(0), to: InsertPoint::Index(isize::MAX), order: None },
        ],
        lines: Some(lines),
        intents: vec![
            Intent::new(id, IntentKind::Open(Opening::new(OpeningPlacement::Focus(RowKey(i64::MIN), Some(FocusRect::new(i64::MIN, i64::MAX))), Some(HighlightRequest::new(HighlightKind::Message, u64::MAX))))),
            Intent::new(IntentId(u64::MAX), IntentKind::PromptHold { key: RowKey(i64::MAX), gap_px: i64::MAX }),
        ],
        cause: TransactionCause::Opening,
        ..PositionTransaction::new()
    };
    let snap = Snapshot::new(PositionTime::new(f64::NAN), i64::MIN, i64::MAX, Some(PresentedPoint::new(RowKey(i64::MIN), i64::MIN, i64::MAX)), true);
    let _ = engine.apply(&tx, snap);
    let _ = engine.handle(PositionEvent::InputStep { kind: UserInputKind::Wheel, settle_after: f64::INFINITY }, snap);
    let _ = engine.key_at_screen_y(i64::MIN);
    let _ = engine.key_at_screen_y(i64::MAX);
    let _ = engine.first_row(i64::MIN..i64::MAX, |_| true);
    let _ = engine.first_row(i64::MAX..i64::MIN, |_| true);
    let _ = engine.top_px(RowKey(i64::MIN));
}
