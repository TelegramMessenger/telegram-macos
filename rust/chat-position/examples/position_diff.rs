#![forbid(unsafe_code)]

use std::io::{self, BufRead, BufReader, BufWriter, Write};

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

    #[inline]
    fn u64(&mut self, v: u64) {
        self.h1 = (self.h1 ^ v).wrapping_mul(0x100_0000_01b3);
        self.h2 = self.h2.rotate_left(13).wrapping_add(v ^ 0xBF58_476D_1CE4_E5B9).wrapping_mul(0x94D0_49BB_1331_11EB);
    }

    #[inline]
    fn i64(&mut self, v: i64) {
        self.u64(v as u64);
    }

    #[inline]
    fn u8(&mut self, v: u8) {
        self.u64(v as u64);
    }

    #[inline]
    fn bool(&mut self, v: bool) {
        self.u64(if v { 1 } else { 0 });
    }

    #[inline]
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

fn hex_f64(v: f64) -> String {
    format!("{:016x}", v.to_bits())
}
fn parse_f64(s: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(s, 16).unwrap())
}
fn b01(b: bool) -> &'static str {
    if b { "1" } else { "0" }
}
fn enc_opt<T>(v: Option<T>, f: impl Fn(T) -> String) -> String {
    v.map_or_else(|| "_".to_string(), f)
}
fn enc_list<T>(xs: &[T], f: impl Fn(&T) -> String) -> String {
    format!("[{}]", xs.iter().map(f).collect::<Vec<_>>().join(","))
}
fn enc_hit(h: RowHit) -> String {
    format!(
        "RH({},{},{},{},{},{},{})",
        h.key().0,
        h.index(),
        h.top_px(),
        h.height_px(),
        h.flags().0,
        h.order().major,
        h.order().minor
    )
}
fn enc_lines(l: Lines) -> String {
    format!("L({},{},{},{},{},{})", l.viewport_px, l.top_px, l.bottom_px, l.rest_gap_px, l.top_clearance_px, l.scale.factor())
}
fn enc_curve(c: MotionCurve) -> String {
    match c {
        MotionCurve::EaseOut { duration } => format!("EO({})", hex_f64(duration)),
        MotionCurve::Bezier { x1, y1, x2, y2, duration } => {
            format!("BZ({},{},{},{},{})", hex_f64(x1), hex_f64(y1), hex_f64(x2), hex_f64(y2), hex_f64(duration))
        }
        MotionCurve::Spring { mass, stiffness, damping, duration, delay } => {
            format!("SP({},{},{},{},{})", hex_f64(mass), hex_f64(stiffness), hex_f64(damping), hex_f64(duration), hex_f64(delay))
        }
    }
}
fn enc_anchor(a: Anchor) -> String {
    format!("A({},{},{},{})", a.key.0, a.point_px, a.line as u8, a.distance_px)
}
fn enc_sa(a: ScreenAnchor) -> String {
    format!("SA({},{},{},{})", a.key.0, a.index, a.point_px, a.screen_y_px)
}
fn enc_fr(r: FocusRect) -> String {
    format!("FR({},{})", r.min_px, r.max_px)
}
fn enc_hr(h: HighlightRequest) -> String {
    format!("HR({},{})", h.kind as u8, h.payload)
}
fn enc_place(p: Placement) -> String {
    match p {
        Placement::NewestEdge => "PL_NE".to_string(),
        Placement::OldestEdge => "PL_OE".to_string(),
        Placement::Top { key, gap_px } => format!("PL_T({},{})", key.0, gap_px),
        Placement::Bottom { key, gap_px } => format!("PL_B({},{})", key.0, gap_px),
        Placement::Center(k) => format!("PL_C({})", k.0),
        Placement::Rect(k, r) => format!("PL_R({},{})", k.0, enc_fr(r)),
        Placement::MinimalVisible(k) => format!("PL_M({})", k.0),
        Placement::Keep(k) => format!("PL_K({})", k.0),
    }
}
fn enc_tk(k: &TimerKind) -> String {
    match *k {
        TimerKind::HighlightEnd(id) => format!("TK_HE({})", id.0),
        TimerKind::HighlightFadeEnd(id) => format!("TK_HF({})", id.0),
        TimerKind::ShowProgress(id) => format!("TK_SP({})", id.0),
        TimerKind::InputIdle(s) => format!("TK_II({s})"),
    }
}
fn enc_mode(m: ModeSummary) -> String {
    format!(
        "MS({},{},{},{},{},{},{},{},{})",
        m.kind as u8,
        enc_opt(m.anchor, enc_anchor),
        enc_opt(m.hold, |h| (h as u8).to_string()),
        enc_opt(m.pin, |p| p.revealed_trailing_px.to_string()),
        enc_opt(m.navigating, |id| id.0.to_string()),
        enc_opt(m.navigation_placement, enc_place),
        b01(m.awaiting_window),
        enc_opt(m.tracking, |t| (t as u8).to_string()),
        m.bottom_slack_px
    )
}
fn enc_decision(d: &Decision, e: &PositionEngine) -> String {
    let anc = match d.anchor {
        DecisionAnchor::None => "DA_N".to_string(),
        DecisionAnchor::Edge(p) => format!("DA_E({})", p.revealed_trailing_px),
        DecisionAnchor::Point(sa) => format!("DA_P({})", enc_sa(sa)),
    };
    let mot = match d.motion {
        Motion::Instant => "M_I".to_string(),
        Motion::Animated(c) => format!("M_A({})", enc_curve(c)),
    };
    let nav = match d.navigation {
        NavigationCommand::None => "NC_N".to_string(),
        NavigationCommand::Start(s) => format!("NC_S({},{},{},{},{})", s.id.0, s.target_offset_px, s.style as u8, enc_curve(s.curve), b01(s.toward_newest_edge)),
        NavigationCommand::Retarget(r) => format!("NC_R({},{},{},{})", r.id.0, r.target_offset_px, hex_f64(r.minimum_remaining), b01(r.toward_newest_edge)),
        NavigationCommand::Cancel(id) => format!("NC_C({})", id.0),
    };
    let end = enc_list(&d.ended, |x| format!("NE({},{},{})", x.id.0, b01(x.landed), x.reason as u8));
    let hl = enc_list(&d.highlights, |c| match *c {
        HighlightCommand::Start(s) => format!("HC_S({},{},{},{},{})", s.key.0, s.id.0, hex_f64(s.started_at.seconds), enc_hr(s.request), hex_f64(s.duration)),
        HighlightCommand::Moved { from, to, id } => format!("HC_M({},{},{})", from.0, to.0, id.0),
        HighlightCommand::FadeOut { key, id, from, duration } => format!("HC_F({},{},{},{})", key.0, id.0, hex_f64(from.seconds), hex_f64(duration)),
        HighlightCommand::Clear { key, id } => format!("HC_C({},{})", key.0, id.0),
    });
    let tmr = enc_list(&d.timers, |t| format!("TRQ({},{})", enc_tk(&t.kind), hex_f64(t.at.seconds)));
    let ctmr = enc_list(&d.cancelled_timers, enc_tk);
    let req = enc_list(&d.requests, |r| match *r {
        AdapterRequest::LoadPage(dir) => format!("AR_LP({})", dir as u8),
        AdapterRequest::LoadWindow { target, for_intent } => {
            let t = match target {
                WindowTarget::Around(r) => format!("WT_A({})", r.0),
                WindowTarget::Newest => "WT_N".to_string(),
                WindowTarget::Oldest => "WT_O".to_string(),
            };
            format!("AR_LW({},{})", t, for_intent.0)
        }
        AdapterRequest::CancelWindow(id) => format!("AR_CW({})", id.0),
        AdapterRequest::Progress { id, visible } => format!("AR_PR({},{})", id.0, b01(visible)),
        AdapterRequest::Toast(t) => format!("AR_TO({})", t as u8),
        AdapterRequest::Flight { key, allowed } => format!("AR_FL({},{})", key.0, b01(allowed)),
    });
    let app = enc_list(&d.applied_intents, |id| id.0.to_string());
    let pf = enc_opt(d.pin_follow, |p| format!("PF({},{},{})", p.from_offset_px, enc_sa(p.held), enc_curve(p.curve)));
    [
        format!("seq={}", d.sequence),
        format!("off={}", d.offset_px),
        format!("anc={anc}"),
        format!("mot={mot}"),
        format!("nav={nav}"),
        format!("end={end}"),
        format!("hl={hl}"),
        format!("tmr={tmr}"),
        format!("ctmr={ctmr}"),
        format!("req={req}"),
        format!("mode={}", enc_mode(d.mode)),
        format!("slk={}", d.bottom_slack_px),
        format!("chg={}", b01(d.changes_geometry)),
        format!("app={app}"),
        format!("hrel={}", enc_opt(d.hold_release, |r| (r as u8).to_string())),
        format!("ireas={}", enc_opt(d.instant_reason, |r| (r as u8).to_string())),
        format!("pf={pf}"),
        format!("esum={}", enc_mode(e.summary())),
        format!("eoff={}", e.offset_px()),
        format!("ecnt={}", e.row_count()),
        format!("el={}", enc_lines(e.lines())),
    ]
    .join(";")
}

fn split_args(s: &str) -> Vec<&str> {
    if s.is_empty() {
        return Vec::new();
    }
    let mut out = Vec::new();
    let mut depth = 0usize;
    let mut start = 0usize;
    for (i, b) in s.bytes().enumerate() {
        match b {
            b'(' | b'[' => depth += 1,
            b')' | b']' => depth -= 1,
            b',' if depth == 0 => {
                out.push(&s[start..i]);
                start = i + 1;
            }
            _ => {}
        }
    }
    out.push(&s[start..]);
    out
}
fn unwrap_call<'a>(s: &'a str, prefix: &str) -> Vec<&'a str> {
    let inner = s.strip_prefix(prefix).unwrap().strip_suffix(')').unwrap();
    split_args(inner)
}
fn parse_list<T>(s: &str, f: impl Fn(&str) -> T) -> Vec<T> {
    let inner = s.strip_prefix('[').unwrap().strip_suffix(']').unwrap();
    if inner.is_empty() {
        return Vec::new();
    }
    split_args(inner).into_iter().map(f).collect()
}
fn parse_opt<T>(s: &str, f: impl Fn(&str) -> T) -> Option<T> {
    if s == "_" { None } else { Some(f(s)) }
}
fn parse_lines(s: &str) -> Lines {
    let p = unwrap_call(s, "L(");
    Lines::new(p[0].parse().unwrap(), p[1].parse().unwrap(), p[2].parse().unwrap(), p[3].parse().unwrap(), p[4].parse().unwrap(), PixelScale::new(p[5].parse().unwrap()))
}
fn parse_curve(s: &str) -> MotionCurve {
    if s.starts_with("EO(") {
        MotionCurve::EaseOut { duration: parse_f64(unwrap_call(s, "EO(")[0]) }
    } else if s.starts_with("BZ(") {
        let p = unwrap_call(s, "BZ(");
        MotionCurve::Bezier { x1: parse_f64(p[0]), y1: parse_f64(p[1]), x2: parse_f64(p[2]), y2: parse_f64(p[3]), duration: parse_f64(p[4]) }
    } else {
        let p = unwrap_call(s, "SP(");
        MotionCurve::Spring { mass: parse_f64(p[0]), stiffness: parse_f64(p[1]), damping: parse_f64(p[2]), duration: parse_f64(p[3]), delay: parse_f64(p[4]) }
    }
}
fn parse_motion_policy(s: &str) -> MotionPolicy {
    if s == "1" { MotionPolicy::Reduced } else { MotionPolicy::Standard }
}
fn parse_config(s: &str) -> PositionConfiguration {
    let p = unwrap_call(s, "CFG(");
    PositionConfiguration {
        navigation_curve: parse_curve(p[0]),
        row_curve: parse_curve(p[1]),
        settle_curve: parse_curve(p[2]),
        motion: parse_motion_policy(p[3]),
        resume_minimum: parse_f64(p[4]),
        highlight_duration: parse_f64(p[5]),
        supersede_fade: parse_f64(p[6]),
        interrupted_visible_points: parse_f64(p[7]),
        page_ahead_viewports: p[8].parse().unwrap(),
        progress_delay: parse_f64(p[9]),
        anchor_scan_limit: p[10].parse().unwrap(),
        records_first_key: p[11] == "1",
    }
}
fn parse_spec(s: &str) -> RowSpec {
    let p = unwrap_call(s, "RS(");
    RowSpec::new(RowKey(p[0].parse().unwrap()), p[1].parse().unwrap(), RowFlags(p[2].parse().unwrap()), HistoryOrder::new(p[3].parse().unwrap(), p[4].parse().unwrap()), p[5] == "1")
}
fn parse_focus_rect(s: &str) -> FocusRect {
    let p = unwrap_call(s, "FR(");
    FocusRect::new(p[0].parse().unwrap(), p[1].parse().unwrap())
}
fn parse_hr(s: &str) -> HighlightRequest {
    let p = unwrap_call(s, "HR(");
    let kind = match p[0].parse::<u8>().unwrap() { 0 => HighlightKind::Message, 1 => HighlightKind::Quote, _ => HighlightKind::Inner };
    HighlightRequest::new(kind, p[1].parse().unwrap())
}
fn parse_we(s: &str) -> WindowEdges {
    let p = unwrap_call(s, "WE(");
    WindowEdges::new(p[0] == "1", p[1] == "1")
}
fn parse_ip(s: &str) -> InsertPoint {
    if s == "IP_S" { InsertPoint::Start }
    else if s == "IP_E" { InsertPoint::End }
    else if s.starts_with("IP_I(") { InsertPoint::Index(unwrap_call(s, "IP_I(")[0].parse().unwrap()) }
    else if s.starts_with("IP_A(") { InsertPoint::After(RowKey(unwrap_call(s, "IP_A(")[0].parse().unwrap())) }
    else { InsertPoint::Before(RowKey(unwrap_call(s, "IP_B(")[0].parse().unwrap())) }
}
fn parse_cl(s: &str) -> ChangeLocation {
    if s == "CL_E" { ChangeLocation::End }
    else if s == "CL_S" { ChangeLocation::Start }
    else if s == "CL_W" { ChangeLocation::Whole }
    else if s == "CL_R" { ChangeLocation::Reflow }
    else { ChangeLocation::At(unwrap_call(s, "CL_A(")[0].parse().unwrap()) }
}
fn parse_op(s: &str) -> RowOp {
    if s.starts_with("OP_INS(") {
        let p = unwrap_call(s, "OP_INS(");
        RowOp::Insert { rows: parse_list(p[0], parse_spec), at: parse_ip(p[1]) }
    } else if s.starts_with("OP_DEL(") {
        let p = unwrap_call(s, "OP_DEL(");
        RowOp::Delete(parse_list(p[0], |k| RowKey(k.parse().unwrap())))
    } else if s.starts_with("OP_UPD(") {
        let p = unwrap_call(s, "OP_UPD(");
        RowOp::Update { key: RowKey(p[0].parse().unwrap()), height_px: p[1].parse().unwrap(), location: parse_cl(p[2]), by_user: p[3] == "1" }
    } else if s.starts_with("OP_REN(") {
        let p = unwrap_call(s, "OP_REN(");
        RowOp::Rename { key: RowKey(p[0].parse().unwrap()), to: RowKey(p[1].parse().unwrap()) }
    } else if s.starts_with("OP_REG(") {
        let p = unwrap_call(s, "OP_REG(");
        RowOp::Regroup { members: parse_list(p[0], |k| RowKey(k.parse().unwrap())), into: parse_spec(p[1]), location: parse_cl(p[2]) }
    } else if s.starts_with("OP_REP(") {
        let p = unwrap_call(s, "OP_REP(");
        RowOp::ReplaceWindow(parse_list(p[0], parse_spec))
    } else if s.starts_with("OP_FLG(") {
        let p = unwrap_call(s, "OP_FLG(");
        RowOp::SetFlags(RowKey(p[0].parse().unwrap()), RowFlags(p[1].parse().unwrap()))
    } else {
        let p = unwrap_call(s, "OP_MOV(");
        let ord = parse_opt(p[2], |o| { let q = unwrap_call(o, "HO("); HistoryOrder::new(q[0].parse().unwrap(), q[1].parse().unwrap()) });
        RowOp::Move { key: RowKey(p[0].parse().unwrap()), to: parse_ip(p[1]), order: ord }
    }
}
fn parse_open_place(s: &str) -> OpeningPlacement {
    if s == "OP_NEW" { OpeningPlacement::Newest }
    else if s == "OP_OLD" { OpeningPlacement::Oldest }
    else if s.starts_with("OP_UNR(") { OpeningPlacement::Unread { divider: RowKey(unwrap_call(s, "OP_UNR(")[0].parse().unwrap()) } }
    else if s.starts_with("OP_SAV(") {
        let p = unwrap_call(s, "OP_SAV(");
        OpeningPlacement::Saved { key: RowKey(p[0].parse().unwrap()), distance_px: p[1].parse().unwrap(), order: HistoryOrder::new(p[2].parse().unwrap(), p[3].parse().unwrap()) }
    } else if s.starts_with("OP_FOC(") {
        let p = unwrap_call(s, "OP_FOC(");
        OpeningPlacement::Focus(RowKey(p[0].parse().unwrap()), parse_opt(p[1], parse_focus_rect))
    } else { OpeningPlacement::AnchorOnly(RowKey(unwrap_call(s, "OP_ANC(")[0].parse().unwrap())) }
}
fn parse_intent(s: &str) -> Intent {
    let p = unwrap_call(s, "I(");
    let id = IntentId(p[0].parse().unwrap());
    let ks = p[1];
    let kind = if ks == "K_GD" { IntentKind::GoDown }
    else if ks == "K_RES" { IntentKind::Reselect }
    else if ks.starts_with("K_OPEN(") {
        let q = unwrap_call(ks, "K_OPEN(");
        IntentKind::Open(Opening::new(parse_open_place(q[0]), parse_opt(q[1], parse_hr)))
    } else if ks.starts_with("K_JUMP(") {
        let q = unwrap_call(ks, "K_JUMP(");
        let jt = if q[0].starts_with("JT_L(") { JumpTarget::Loaded(RowKey(unwrap_call(q[0], "JT_L(")[0].parse().unwrap())) } else { JumpTarget::Unloaded(HistoryRef(unwrap_call(q[0], "JT_U(")[0].parse().unwrap())) };
        let jp = if q[1] == "JP_C" { JumpPlacement::Center } else if q[1] == "JP_M" { JumpPlacement::MinimalVisible } else { JumpPlacement::Top { gap_px: unwrap_call(q[1], "JP_T(")[0].parse().unwrap() } };
        IntentKind::Jump(Jump::new(jt, jp, parse_opt(q[2], parse_focus_rect), q[3] == "1", parse_opt(q[4], parse_hr), q[5] == "1"))
    } else if ks.starts_with("K_TN(") {
        let q = unwrap_call(ks, "K_TN(");
        let reason = match q[1].parse::<u8>().unwrap() { 0 => ToNewestReason::GoDown, 1 => ToNewestReason::Send, 2 => ToNewestReason::Reselect, _ => ToNewestReason::Other };
        IntentKind::ToNewest(ToNewest::new(q[0] == "1", reason))
    } else if ks.starts_with("K_TO(") { IntentKind::ToOldest { animated: unwrap_call(ks, "K_TO(")[0] == "1" } }
    else if ks.starts_with("K_KIP(") { IntentKind::KeepInPlace(RowKey(unwrap_call(ks, "K_KIP(")[0].parse().unwrap())) }
    else if ks.starts_with("K_REV(") { let q = unwrap_call(ks, "K_REV("); IntentKind::Reveal { key: RowKey(q[0].parse().unwrap()), animated: q[1] == "1" } }
    else if ks.starts_with("K_PH(") { let q = unwrap_call(ks, "K_PH("); IntentKind::PromptHold { key: RowKey(q[0].parse().unwrap()), gap_px: q[1].parse().unwrap() } }
    else { IntentKind::OwnSend(RowKey(unwrap_call(ks, "K_OS(")[0].parse().unwrap())) };
    Intent::new(id, kind)
}
fn parse_res(s: &str) -> TargetResolution {
    if s.starts_with("TR_F(") {
        let p = unwrap_call(s, "TR_F(");
        TargetResolution::Found(IntentId(p[0].parse().unwrap()), RowKey(p[1].parse().unwrap()), parse_opt(p[2], parse_focus_rect))
    } else if s.starts_with("TR_Q(") {
        let p = unwrap_call(s, "TR_Q(");
        TargetResolution::QuoteMissing(IntentId(p[0].parse().unwrap()), RowKey(p[1].parse().unwrap()))
    } else {
        TargetResolution::Missing(IntentId(unwrap_call(s, "TR_M(")[0].parse().unwrap()))
    }
}
fn parse_tx(s: &str) -> PositionTransaction {
    let p = unwrap_call(s, "TX(");
    let anim = if p[6] == "TA_S" { TransactionAnimation::Structural } else if p[6] == "TA_I" { TransactionAnimation::Instant } else { TransactionAnimation::Curve(parse_curve(unwrap_call(p[6], "TA_C(")[0])) };
    let cause = match p[7].parse::<u8>().unwrap() {
        0 => TransactionCause::History, 1 => TransactionCause::Opening, 2 => TransactionCause::Remainder,
        3 => TransactionCause::PageOlder, 4 => TransactionCause::PageNewer, 5 => TransactionCause::Theme,
        6 => TransactionCause::Width, 7 => TransactionCause::Scale, 8 => TransactionCause::Insets,
        9 => TransactionCause::Loading, _ => TransactionCause::Send,
    };
    PositionTransaction {
        ops: parse_list(p[0], parse_op),
        window: parse_opt(p[1], parse_we),
        lines: parse_opt(p[2], parse_lines),
        lines_curve: parse_opt(p[3], parse_curve),
        intents: parse_list(p[4], parse_intent),
        resolutions: parse_list(p[5], parse_res),
        animation: anim,
        cause,
    }
}
fn parse_snap(s: &str) -> Snapshot {
    let p = unwrap_call(s, "S(");
    let top = parse_opt(p[3], |x| {
        let q = unwrap_call(x, "PP(");
        PresentedPoint::new(RowKey(q[0].parse().unwrap()), q[1].parse().unwrap(), q[2].parse().unwrap())
    });
    Snapshot::new(PositionTime::new(parse_f64(p[0])), p[1].parse().unwrap(), p[2].parse().unwrap(), top, p[4] == "1")
}
fn parse_input_kind(s: &str) -> UserInputKind {
    match s.parse::<u8>().unwrap() {
        0 => UserInputKind::Trackpad, 1 => UserInputKind::Momentum, 2 => UserInputKind::Wheel,
        3 => UserInputKind::Keyboard, 4 => UserInputKind::Scroller, 5 => UserInputKind::Accessibility,
        _ => UserInputKind::SelectionAutoscroll,
    }
}
fn parse_timer_kind(s: &str) -> TimerKind {
    if s.starts_with("TK_HE(") { TimerKind::HighlightEnd(IntentId(unwrap_call(s, "TK_HE(")[0].parse().unwrap())) }
    else if s.starts_with("TK_HF(") { TimerKind::HighlightFadeEnd(IntentId(unwrap_call(s, "TK_HF(")[0].parse().unwrap())) }
    else if s.starts_with("TK_SP(") { TimerKind::ShowProgress(IntentId(unwrap_call(s, "TK_SP(")[0].parse().unwrap())) }
    else { TimerKind::InputIdle(unwrap_call(s, "TK_II(")[0].parse().unwrap()) }
}
fn parse_event(s: &str) -> PositionEvent {
    if s == "EV_FR" { PositionEvent::Frame }
    else if s.starts_with("EV_IB(") { PositionEvent::InputBegan(parse_input_kind(unwrap_call(s, "EV_IB(")[0])) }
    else if s.starts_with("EV_IS(") {
        let p = unwrap_call(s, "EV_IS(");
        PositionEvent::InputStep { kind: parse_input_kind(p[0]), settle_after: parse_f64(p[1]) }
    } else if s.starts_with("EV_IE(") { PositionEvent::InputEnded(parse_input_kind(unwrap_call(s, "EV_IE(")[0])) }
    else if s.starts_with("EV_NE(") { PositionEvent::NavigationMotionEnded(IntentId(unwrap_call(s, "EV_NE(")[0].parse().unwrap())) }
    else if s.starts_with("EV_TM(") {
        let p = unwrap_call(unwrap_call(s, "EV_TM(")[0], "TRQ(");
        PositionEvent::Timer(TimerRequest::new(parse_timer_kind(p[0]), PositionTime::new(parse_f64(p[1]))))
    } else if s.starts_with("EV_VS(") { PositionEvent::Visibility(unwrap_call(s, "EV_VS(")[0] == "1") }
    else if s.starts_with("EV_PF(") { PositionEvent::PageFailed(if unwrap_call(s, "EV_PF(")[0] == "0" { PageDirection::Older } else { PageDirection::Newer }) }
    else { PositionEvent::MotionPolicy(parse_motion_policy(unwrap_call(s, "EV_MP(")[0])) }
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

fn run_random_geo_seed(seed: u64, steps: usize, dump_step: Option<usize>, out: &mut BufWriter<io::StdoutLock<'_>>) {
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
            let rem = geo.remove(k);
            if rem.is_some() {
                keys.remove(idx);
                op_ret = rem.unwrap().top_px();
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
        if dump_step == Some(step) {
            writeln!(
                out,
                "count={nc};total={tot};ret={op_ret};first={};last={};hit={};next={};prev={};atY={};fra={};lpt={}",
                enc_opt(f, enc_hit),
                enc_opt(l, enc_hit),
                enc_opt(khit, enc_hit),
                enc_opt(knext, enc_hit),
                enc_opt(kprev, enc_hit),
                enc_opt(at_y, enc_hit),
                enc_opt(fra, enc_hit),
                enc_opt(lpt, enc_hit)
            )
            .unwrap();
            return;
        }
        if dump_step.is_none() {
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
            writeln!(out, "{seed} {step} {:016x}{:016x}", h.h1, h.h2).unwrap();
        }
    }
}

fn run_random_engine_seed(seed: u64, steps: usize, dump_step: Option<usize>, out: &mut BufWriter<io::StdoutLock<'_>>) {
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
                5 => {
                    let id = gliding_id.unwrap_or(IntentId(1));
                    PositionEvent::NavigationMotionEnded(id)
                }
                6 => {
                    if let Some(tr) = last_timers.pop() {
                        PositionEvent::Timer(tr)
                    } else {
                        PositionEvent::Frame
                    }
                }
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
                    tx.ops.push(RowOp::Update { key: k, height_px: rng.i64_range(-10, 500), location: loc, by_user: rng.chance_pct(30) });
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

        if dump_step == Some(step) {
            writeln!(
                out,
                "{};qk={};qfr={}",
                enc_decision(&dec, &engine),
                enc_opt(qk, |k| k.0.to_string()),
                enc_opt(qfr, enc_hit)
            )
            .unwrap();
            return;
        }
        if dump_step.is_none() {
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
            writeln!(out, "{seed} {step} {:016x}{:016x}", h.h1, h.h2).unwrap();
        }
    }
}

fn run_extreme(out: &mut BufWriter<io::StdoutLock<'_>>) {
    let floats: [f64; 18] = [
        0.0,
        -0.0,
        0.0001,
        -0.0001,
        0.24,
        -0.24,
        0.25,
        -0.25,
        0.5,
        -0.5,
        2.5,
        -2.5,
        10.25,
        -10.75,
        1e19,
        -1e19,
        f64::MAX,
        f64::MIN,
    ];
    let non_finite: [f64; 3] = [f64::NAN, f64::INFINITY, f64::NEG_INFINITY];
    let factors: [i64; 9] = [i64::MIN, -5, 0, 1, 2, 3, 7, 64, i64::MAX];
    let mut step = 0usize;
    for &f in &factors {
        let s = PixelScale::new(f);
        writeln!(out, "extreme {step} fac={};eps={}", s.factor(), s.epsilon_px()).unwrap();
        step += 1;
        for &x in floats.iter().chain(non_finite.iter()) {
            let bs = PixelScale::from_backing_scale(x);
            writeln!(
                out,
                "extreme {step} bs={};px={};hpx={}",
                bs.factor(),
                s.px(x),
                s.height_px(x)
            )
            .unwrap();
            step += 1;
        }
    }
    let scale_pairs: [i64; 5] = [1, 2, 3, 16, 64];
    let px_vals: [Px; 10] = [0, 1, -1, 3, -3, 5, -5, 333, 1 << 40, -(1 << 40)];
    for &a in &scale_pairs {
        let sa = PixelScale::new(a);
        for &b in &scale_pairs {
            let sb = PixelScale::new(b);
            for &v in &px_vals {
                writeln!(out, "extreme {step} resc={};pt={}", sa.rescale(v, sb), hex_f64(sa.points(v))).unwrap();
                step += 1;
            }
        }
    }
    let locs = [ChangeLocation::End, ChangeLocation::Start, ChangeLocation::At(-50), ChangeLocation::At(0), ChangeLocation::At(40), ChangeLocation::Whole, ChangeLocation::Reflow];
    for loc in locs {
        for &old_h in &[0i64, 1, 3, 100, 1 << 24] {
            for &new_h in &[-10i64, 0, 1, 2, 60, 150, 1 << 24] {
                for &pt in &[-20i64, 0, 1, 33, 40, 80, 100, 1 << 23] {
                    writeln!(out, "extreme {step} map={}", loc.map(pt, old_h, new_h)).unwrap();
                    step += 1;
                }
            }
        }
    }
    let lines = Lines::new(1600, 120, 1440, 40, 80, PixelScale::TWO);
    let mut cfg = PositionConfiguration::new();
    cfg.interrupted_visible_points = f64::NAN;
    let mut engine = PositionEngine::new(lines, cfg, 16);
    let rows = vec![
        RowSpec::new(RowKey(1), 0, RowFlags::EMPTY, HistoryOrder::new(1, 0), false),
        RowSpec::new(RowKey(2), RowSpec::MAX_HEIGHT_PX, RowFlags::EMPTY, HistoryOrder::new(2, 0), true),
        RowSpec::new(RowKey(3), -50, RowFlags::SPONSORED, HistoryOrder::new(3, 0), false),
    ];
    let id1 = engine.mint_intent_id();
    let tx = PositionTransaction {
        ops: vec![RowOp::ReplaceWindow(rows)],
        intents: vec![Intent::new(id1, IntentKind::Open(Opening::new(OpeningPlacement::Newest, Some(HighlightRequest::new(HighlightKind::Message, 7)))))],
        cause: TransactionCause::Opening,
        ..PositionTransaction::new()
    };
    for &t in &[0.0, -0.0, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
        let d = engine.apply(&tx, Snapshot::new(PositionTime::new(t), 0, 0, None, true));
        writeln!(out, "extreme {step} {}", enc_decision(&d, &engine)).unwrap();
        step += 1;
        let d2 = engine.handle(PositionEvent::InputStep { kind: UserInputKind::Wheel, settle_after: t }, Snapshot::new(PositionTime::new(t), d.offset_px, d.offset_px, None, true));
        writeln!(out, "extreme {step} {}", enc_decision(&d2, &engine)).unwrap();
        step += 1;
    }
}

fn run_large(out: &mut BufWriter<io::StdoutLock<'_>>) {
    let sizes: [usize; 7] = [0, 1, 200, 1_000, 10_000, 50_000, 100_000];
    let lines = Lines::new(1600, 120, 1440, 40, 80, PixelScale::TWO);
    for &n in &sizes {
        let mut engine = PositionEngine::new(lines, PositionConfiguration::new(), n.max(16));
        let mut rows = Vec::with_capacity(n);
        for i in 0..n {
            rows.push(RowSpec::new(RowKey(i as i64 + 1), 60 + ((i as i64 * 37) % 400), RowFlags::EMPTY, HistoryOrder::new(i as i64 + 1, 0), false));
        }
        let open_id = engine.mint_intent_id();
        let open_tx = PositionTransaction {
            ops: vec![RowOp::ReplaceWindow(rows)],
            window: Some(WindowEdges::new(false, true)),
            lines: Some(lines),
            intents: vec![Intent::new(open_id, IntentKind::Open(Opening::new(OpeningPlacement::Newest, None)))],
            cause: TransactionCause::Opening,
            ..PositionTransaction::new()
        };
        let d1 = engine.apply(&open_tx, Snapshot::new(PositionTime::new(1000.0), 0, 0, None, true));
        writeln!(out, "large_{n}_open {}", enc_decision(&d1, &engine)).unwrap();

        let mut page = Vec::with_capacity(50);
        for i in 0..50i64 {
            page.push(RowSpec::new(RowKey(-1000 - i), 80 + (i % 5) * 20, RowFlags::EMPTY, HistoryOrder::new(-1000 - i, 0), false));
        }
        let ins_tx = PositionTransaction {
            ops: vec![RowOp::Insert { rows: page, at: InsertPoint::Start }],
            cause: TransactionCause::PageOlder,
            ..PositionTransaction::new()
        };
        let d2 = engine.apply(&ins_tx, Snapshot::new(PositionTime::new(1001.0), d1.offset_px, d1.offset_px, None, true));
        writeln!(out, "large_{n}_ins50 {}", enc_decision(&d2, &engine)).unwrap();

        let target_key = if n > 0 { RowKey((n / 2) as i64 + 1) } else { RowKey(-1000) };
        let upd_tx = PositionTransaction {
            ops: vec![RowOp::Update { key: target_key, height_px: 312, location: ChangeLocation::End, by_user: false }],
            ..PositionTransaction::new()
        };
        let d3 = engine.apply(&upd_tx, Snapshot::new(PositionTime::new(1002.0), d2.offset_px, d2.offset_px, None, true));
        writeln!(out, "large_{n}_upd {}", enc_decision(&d3, &engine)).unwrap();

        let d4 = engine.handle(
            PositionEvent::InputStep { kind: UserInputKind::Wheel, settle_after: 0.1 },
            Snapshot::new(PositionTime::new(1003.0), d3.offset_px - 48, d3.offset_px - 48, None, true),
        );
        writeln!(out, "large_{n}_scroll {}", enc_decision(&d4, &engine)).unwrap();

        let jid = engine.mint_intent_id();
        let jump_tx = PositionTransaction {
            intents: vec![Intent::new(jid, IntentKind::Jump(Jump::new(JumpTarget::Loaded(target_key), JumpPlacement::Center, None, true, Some(HighlightRequest::new(HighlightKind::Message, 0)), true)))],
            ..PositionTransaction::new()
        };
        let d5 = engine.apply(&jump_tx, Snapshot::new(PositionTime::new(1004.0), d4.offset_px, d4.offset_px, None, true));
        writeln!(out, "large_{n}_jump {}", enc_decision(&d5, &engine)).unwrap();
    }
}

fn run_replay(out: &mut BufWriter<io::StdoutLock<'_>>) {
    let stdin = io::stdin();
    let mut engine = PositionEngine::new(Lines::new(1600, 120, 1440, 40, 80, PixelScale::TWO), PositionConfiguration::new(), 512);
    for line in BufReader::new(stdin.lock()).lines() {
        let line = line.unwrap();
        if line.starts_with("SESSION ") {
            writeln!(out, "{line}").unwrap();
        } else if let Some(rest) = line.strip_prefix("INIT ") {
            let p: Vec<&str> = rest.splitn(3, ' ').collect();
            engine = PositionEngine::new(parse_lines(p[0]), parse_config(p[1]), p[2].parse().unwrap());
        } else if line == "MINT" {
            writeln!(out, "MINT {}", engine.mint_intent_id().0).unwrap();
        } else if let Some(rest) = line.strip_prefix("APPLY ") {
            let (tx_s, snap_s) = rest.split_once(" | ").unwrap();
            let d = engine.apply(&parse_tx(tx_s), parse_snap(snap_s));
            writeln!(out, "{}", enc_decision(&d, &engine)).unwrap();
        } else if let Some(rest) = line.strip_prefix("HANDLE ") {
            let (ev_s, snap_s) = rest.split_once(" | ").unwrap();
            let d = engine.handle(parse_event(ev_s), parse_snap(snap_s));
            writeln!(out, "{}", enc_decision(&d, &engine)).unwrap();
        }
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let mode = args.get(1).map(String::as_str).unwrap_or("extreme");
    let stdout = io::stdout();
    let mut out = BufWriter::with_capacity(1 << 20, stdout.lock());
    match mode {
        "extreme" => run_extreme(&mut out),
        "large" => run_large(&mut out),
        "replay" => run_replay(&mut out),
        "random_geo" => {
            let first: u64 = args[2].parse().unwrap();
            let count: u64 = args[3].parse().unwrap();
            let steps: usize = args[4].parse().unwrap();
            for seed in first..(first + count) {
                run_random_geo_seed(seed, steps, None, &mut out);
            }
        }
        "dump_geo" => {
            let seed: u64 = args[2].parse().unwrap();
            let target: usize = args[3].parse().unwrap();
            run_random_geo_seed(seed, target + 1, Some(target), &mut out);
        }
        "random_engine" => {
            let first: u64 = args[2].parse().unwrap();
            let count: u64 = args[3].parse().unwrap();
            let steps: usize = args[4].parse().unwrap();
            for seed in first..(first + count) {
                run_random_engine_seed(seed, steps, None, &mut out);
            }
        }
        "dump_engine" => {
            let seed: u64 = args[2].parse().unwrap();
            let target: usize = args[3].parse().unwrap();
            run_random_engine_seed(seed, target + 1, Some(target), &mut out);
        }
        _ => panic!("unknown mode {mode}"),
    }
    out.flush().unwrap();
}
