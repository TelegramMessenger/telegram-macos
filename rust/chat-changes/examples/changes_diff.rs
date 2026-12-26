#![forbid(unsafe_code)]

use std::collections::{HashMap, HashSet};
use std::io::{self, BufRead, BufWriter, Write};

use telegram_chat_changes::*;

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

    #[inline]
    fn ids(&mut self, xs: &[i64]) {
        self.u64(xs.len() as u64);
        for &x in xs {
            self.i64(x);
        }
    }

    fn event(&mut self, e: &HistoryChangeEvent<i64>) {
        match e {
            HistoryChangeEvent::AppendedAtBottom(ids, dir) => {
                self.u8(1);
                self.ids(ids);
                self.u8(*dir as u8);
            }
            HistoryChangeEvent::OwnSendStarted(ids) => {
                self.u8(2);
                self.ids(ids);
            }
            HistoryChangeEvent::OwnSendCompleted(ids) => {
                self.u8(3);
                self.ids(ids);
            }
            HistoryChangeEvent::OwnSendFailed(ids) => {
                self.u8(4);
                self.ids(ids);
            }
            HistoryChangeEvent::InsertedAbove(ids) => {
                self.u8(5);
                self.ids(ids);
            }
            HistoryChangeEvent::InsertedBelow(ids) => {
                self.u8(6);
                self.ids(ids);
            }
            HistoryChangeEvent::Inserted(ids, loc) => {
                self.u8(7);
                self.ids(ids);
                self.u8(*loc as u8);
            }
            HistoryChangeEvent::Deleted(ids, loc) => {
                self.u8(8);
                self.ids(ids);
                self.u8(*loc as u8);
            }
            HistoryChangeEvent::Edited(id, loc) => {
                self.u8(9);
                self.i64(*id);
                self.u8(*loc as u8);
            }
            HistoryChangeEvent::Resized(id, loc) => {
                self.u8(10);
                self.i64(*id);
                self.u8(*loc as u8);
            }
            HistoryChangeEvent::AttributesChanged(id, loc) => {
                self.u8(11);
                self.i64(*id);
                self.u8(*loc as u8);
            }
            HistoryChangeEvent::Regrouped { removed, inserted, location } => {
                self.u8(12);
                self.ids(removed);
                self.ids(inserted);
                self.u8(*location as u8);
            }
            HistoryChangeEvent::DateHeaderChanged { removed, inserted } => {
                self.u8(13);
                self.ids(removed);
                self.ids(inserted);
            }
            HistoryChangeEvent::Replaced { old, new, location } => {
                self.u8(14);
                self.i64(*old);
                self.i64(*new);
                self.u8(*location as u8);
            }
            HistoryChangeEvent::Moved(ids) => {
                self.u8(15);
                self.ids(ids);
            }
            HistoryChangeEvent::WindowReplaced { removed, inserted } => {
                self.u8(16);
                self.u64(*removed as u64);
                self.u64(*inserted as u64);
            }
        }
    }

    fn result(&mut self, c: &HistoryChanges<i64>, p: &HistoryMotionPlan<i64>) {
        self.u64(c.common_count as u64);
        self.ids(&c.arrivals);
        self.u64(c.events.len() as u64);
        for e in &c.events {
            self.event(e);
        }
        self.bool(p.slides);
        self.bool(p.resizes);
        self.bool(p.follows);
        let mut enter: Vec<(i64, HistoryEnter)> = p.enter.iter().map(|(&k, &v)| (k, v)).collect();
        enter.sort_by_key(|x| x.0);
        self.u64(enter.len() as u64);
        for (k, v) in enter {
            self.i64(k);
            match v {
                HistoryEnter::Slide(d) => {
                    self.u8(1);
                    self.f64(d);
                }
                HistoryEnter::Rise(d) => {
                    self.u8(2);
                    self.f64(d);
                }
                HistoryEnter::Fade => self.u8(3),
            }
        }
        let mut exit: Vec<i64> = p.exit.iter().copied().collect();
        exit.sort();
        self.ids(&exit);
        let mut reshaped: Vec<i64> = p.reshaped.iter().copied().collect();
        reshaped.sort();
        self.ids(&reshaped);
        self.ids(&p.hidden_arrivals);
        self.u64(p.policies.len() as u64);
        for mp in &p.policies {
            self.event(&mp.event);
            self.u8(mp.style as u8);
        }
    }
}

fn enc_list<T>(xs: &[T], f: impl Fn(&T) -> String) -> String {
    format!("[{}]", xs.iter().map(f).collect::<Vec<_>>().join(","))
}

fn enc_event(e: &HistoryChangeEvent<i64>) -> String {
    match e {
        HistoryChangeEvent::AppendedAtBottom(ids, dir) => format!("AB({},{})", enc_list(ids, |x| x.to_string()), *dir as u8),
        HistoryChangeEvent::OwnSendStarted(ids) => format!("OSS({})", enc_list(ids, |x| x.to_string())),
        HistoryChangeEvent::OwnSendCompleted(ids) => format!("OSC({})", enc_list(ids, |x| x.to_string())),
        HistoryChangeEvent::OwnSendFailed(ids) => format!("OSF({})", enc_list(ids, |x| x.to_string())),
        HistoryChangeEvent::InsertedAbove(ids) => format!("IA({})", enc_list(ids, |x| x.to_string())),
        HistoryChangeEvent::InsertedBelow(ids) => format!("IB({})", enc_list(ids, |x| x.to_string())),
        HistoryChangeEvent::Inserted(ids, loc) => format!("IN({},{})", enc_list(ids, |x| x.to_string()), *loc as u8),
        HistoryChangeEvent::Deleted(ids, loc) => format!("DL({},{})", enc_list(ids, |x| x.to_string()), *loc as u8),
        HistoryChangeEvent::Edited(id, loc) => format!("ED({},{})", id, *loc as u8),
        HistoryChangeEvent::Resized(id, loc) => format!("RS({},{})", id, *loc as u8),
        HistoryChangeEvent::AttributesChanged(id, loc) => format!("AC({},{})", id, *loc as u8),
        HistoryChangeEvent::Regrouped { removed, inserted, location } => format!(
            "RG({},{},{})",
            enc_list(removed, |x| x.to_string()),
            enc_list(inserted, |x| x.to_string()),
            *location as u8
        ),
        HistoryChangeEvent::DateHeaderChanged { removed, inserted } => {
            format!("DH({},{})", enc_list(removed, |x| x.to_string()), enc_list(inserted, |x| x.to_string()))
        }
        HistoryChangeEvent::Replaced { old, new, location } => format!("RP({},{},{})", old, new, *location as u8),
        HistoryChangeEvent::Moved(ids) => format!("MV({})", enc_list(ids, |x| x.to_string())),
        HistoryChangeEvent::WindowReplaced { removed, inserted } => format!("WR({},{})", removed, inserted),
    }
}

fn dump_fields(c: &HistoryChanges<i64>, p: &HistoryMotionPlan<i64>) -> String {
    let mut enter: Vec<(i64, HistoryEnter)> = p.enter.iter().map(|(&k, &v)| (k, v)).collect();
    enter.sort_by_key(|x| x.0);
    let enter_s: Vec<String> = enter
        .into_iter()
        .map(|(k, v)| match v {
            HistoryEnter::Slide(d) => format!("{k}:S({:016x})", d.to_bits()),
            HistoryEnter::Rise(d) => format!("{k}:R({:016x})", d.to_bits()),
            HistoryEnter::Fade => format!("{k}:F"),
        })
        .collect();
    let mut exit: Vec<i64> = p.exit.iter().copied().collect();
    exit.sort();
    let mut reshaped: Vec<i64> = p.reshaped.iter().copied().collect();
    reshaped.sort();
    let pol: Vec<String> = p.policies.iter().map(|mp| format!("({},{})", enc_event(&mp.event), mp.style as u8)).collect();
    [
        format!("commonCount={}", c.common_count),
        format!("arrivals={}", enc_list(&c.arrivals, |x| x.to_string())),
        format!("events={}", enc_list(&c.events, enc_event)),
        format!("slides={}", if p.slides { 1 } else { 0 }),
        format!("resizes={}", if p.resizes { 1 } else { 0 }),
        format!("follows={}", if p.follows { 1 } else { 0 }),
        format!("enter=[{}]", enter_s.join(",")),
        format!("exit={}", enc_list(&exit, |x| x.to_string())),
        format!("reshaped={}", enc_list(&reshaped, |x| x.to_string())),
        format!("hiddenArrivals={}", enc_list(&p.hidden_arrivals, |x| x.to_string())),
        format!("policies=[{}]", pol.join(",")),
    ]
    .join(";")
}

const KINDS: [HistoryRowKind; 6] = [
    HistoryRowKind::Message,
    HistoryRowKind::Service,
    HistoryRowKind::DateHeader,
    HistoryRowKind::Separator,
    HistoryRowKind::Placeholder,
    HistoryRowKind::Accessory,
];
const DIRS: [HistoryRowDirection; 3] =
    [HistoryRowDirection::Incoming, HistoryRowDirection::Outgoing, HistoryRowDirection::None];
const DELS: [HistoryRowDelivery; 4] =
    [HistoryRowDelivery::None, HistoryRowDelivery::Sending, HistoryRowDelivery::Sent, HistoryRowDelivery::Failed];
const SUPS: [HistoryMotionSuppression; 6] = [
    HistoryMotionSuppression::None,
    HistoryMotionSuppression::Opening,
    HistoryMotionSuppression::Hidden,
    HistoryMotionSuppression::ReducedMotion,
    HistoryMotionSuppression::Reflow,
    HistoryMotionSuppression::Navigation,
];

fn extreme_float(idx: usize) -> f64 {
    const VALS: [f64; 14] = [
        0.0,
        -0.0,
        0.5,
        -0.5,
        0.5000000000000001,
        -0.5000000000000001,
        40.0,
        -40.0,
        1e100,
        -1e100,
        f64::MAX,
        f64::NAN,
        f64::INFINITY,
        f64::NEG_INFINITY,
    ];
    VALS[idx % VALS.len()]
}

struct Case {
    prev: Vec<HistoryChangeRow<i64>>,
    next: Vec<HistoryChangeRow<i64>>,
    vp: HistoryChangeViewport<i64>,
    sup: HistoryMotionSuppression,
    engine_follows: bool,
    animates_changes: bool,
    composer_gap: f64,
    vis_after: HashSet<i64>,
    heights: HashMap<i64, f64>,
}

fn run_case(case: &Case) -> (HistoryChanges<i64>, HistoryMotionPlan<i64>) {
    let changes = HistoryChangeClassifier::classify(&case.prev, &case.next, &case.vp);
    let ctx = HistoryMotionContext::new(
        case.sup,
        case.engine_follows,
        case.animates_changes,
        case.composer_gap,
        |id: &i64| case.vis_after.contains(id),
        |id: &i64| case.heights.get(id).copied().unwrap_or(40.0),
    );
    let plan = HistoryMotionPlanner::plan(&changes, &case.vp, &ctx);
    (changes, plan)
}

fn gen_random_case(rng: &mut Rng, max_len: usize, allow_extreme: bool) -> Case {
    let n_prev = rng.usize_range(0, max_len);
    let n_next = rng.usize_range(0, max_len);
    let mut prev = Vec::with_capacity(n_prev);
    let base_id = if allow_extreme && rng.chance_pct(15) {
        if rng.chance_pct(50) { i64::MIN + 100 } else { i64::MAX - 100 }
    } else {
        100
    };
    for i in 0..n_prev {
        let id = if rng.chance_pct(8) {
            base_id.wrapping_add(rng.i64_range(0, 4))
        } else {
            base_id.wrapping_sub(i as i64)
        };
        let height = if allow_extreme && rng.chance_pct(25) {
            extreme_float(rng.next() as usize)
        } else {
            rng.i64_range(0, 200) as f64
        };
        let group_key = if rng.chance_pct(22) { Some(rng.i64_range(1, 12)) } else { None };
        prev.push(HistoryChangeRow {
            id,
            kind: KINDS[(rng.next() as usize) % KINDS.len()],
            direction: DIRS[(rng.next() as usize) % DIRS.len()],
            delivery: DELS[(rng.next() as usize) % DELS.len()],
            group_key,
            content_revision: rng.i64_range(0, 3),
            attribute_revision: rng.i64_range(0, 3),
            height,
            replaces: None,
        });
    }
    let mut next = Vec::with_capacity(n_next);
    for i in 0..n_next {
        let use_old = !prev.is_empty() && rng.chance_pct(60);
        let mut row = if use_old {
            prev[(rng.next() as usize) % prev.len()].clone()
        } else {
            HistoryChangeRow {
                id: base_id.wrapping_add(200 + i as i64),
                kind: KINDS[(rng.next() as usize) % KINDS.len()],
                direction: DIRS[(rng.next() as usize) % DIRS.len()],
                delivery: DELS[(rng.next() as usize) % DELS.len()],
                group_key: if rng.chance_pct(22) { Some(rng.i64_range(1, 12)) } else { None },
                content_revision: 0,
                attribute_revision: 0,
                height: if allow_extreme && rng.chance_pct(25) {
                    extreme_float(rng.next() as usize)
                } else {
                    rng.i64_range(0, 200) as f64
                },
                replaces: None,
            }
        };
        if rng.chance_pct(20) {
            row.height = if allow_extreme && rng.chance_pct(30) {
                extreme_float(rng.next() as usize)
            } else {
                row.height + (rng.i64_range(-2, 2) as f64) * 0.5
            };
        }
        if rng.chance_pct(15) {
            row.content_revision = row.content_revision.wrapping_add(1);
        }
        if rng.chance_pct(15) {
            row.attribute_revision = row.attribute_revision.wrapping_add(1);
        }
        if rng.chance_pct(15) {
            row.delivery = DELS[(rng.next() as usize) % DELS.len()];
        }
        if rng.chance_pct(12) {
            row.group_key = if rng.chance_pct(50) { None } else { Some(rng.i64_range(1, 12)) };
        }
        if !use_old && !prev.is_empty() && rng.chance_pct(20) {
            row.replaces = Some(prev[(rng.next() as usize) % prev.len()].id);
        }
        next.push(row);
    }
    let mut visible = HashSet::new();
    let mut vis_after = HashSet::new();
    let mut heights = HashMap::new();
    let mut anchor = None;
    for r in prev.iter().chain(next.iter()) {
        if rng.chance_pct(25) {
            visible.insert(r.id);
        }
        if rng.chance_pct(30) {
            vis_after.insert(r.id);
        }
        if anchor.is_none() && rng.chance_pct(10) {
            anchor = Some(r.id);
        }
        let h = if allow_extreme && rng.chance_pct(20) {
            extreme_float(rng.next() as usize)
        } else {
            rng.i64_range(10, 120) as f64
        };
        heights.insert(r.id, h);
    }
    let vp = HistoryChangeViewport::new(visible, anchor, rng.chance_pct(50), rng.chance_pct(70));
    let sup = SUPS[(rng.next() as usize) % SUPS.len()];
    let composer_gap = if allow_extreme && rng.chance_pct(20) {
        extreme_float(rng.next() as usize)
    } else {
        rng.i64_range(0, 24) as f64
    };
    Case {
        prev,
        next,
        vp,
        sup,
        engine_follows: rng.chance_pct(40),
        animates_changes: rng.chance_pct(70),
        composer_gap,
        vis_after,
        heights,
    }
}

fn gen_large_case(size: usize, seed: u64) -> Case {
    let mut rng = Rng::new(seed);
    let mut prev = Vec::with_capacity(size);
    for i in 0..size {
        let mut r = HistoryChangeRow::new((size as i64) - (i as i64));
        r.direction = HistoryRowDirection::Incoming;
        r.height = 40.0 + (i % 5) as f64 * 10.0;
        if i % 37 == 0 {
            r.kind = HistoryRowKind::DateHeader;
        }
        prev.push(r);
    }
    let mut next = Vec::with_capacity(size + 5);
    let mut a1 = HistoryChangeRow::new(size as i64 + 2);
    a1.direction = HistoryRowDirection::Incoming;
    a1.height = 55.0;
    let mut a2 = HistoryChangeRow::new(size as i64 + 1);
    a2.direction = HistoryRowDirection::Outgoing;
    a2.delivery = HistoryRowDelivery::Sending;
    a2.height = 42.0;
    next.push(a1);
    next.push(a2);
    for (i, r) in prev.iter().enumerate() {
        if i == 10 || (size > 100 && i == size / 2) {
            continue;
        }
        let mut nr = r.clone();
        if i == 5 {
            nr.content_revision += 1;
            nr.height += 20.0;
        } else if i == 15 {
            nr.height += 2.0;
        } else if i == 25 {
            nr.attribute_revision += 1;
        }
        next.push(nr);
    }
    let mut visible = HashSet::new();
    let mut vis_after = HashSet::new();
    let mut heights = HashMap::new();
    for i in 0..size.min(20) {
        visible.insert(prev[i].id);
        vis_after.insert(prev[i].id);
        heights.insert(prev[i].id, prev[i].height);
    }
    vis_after.insert(size as i64 + 2);
    vis_after.insert(size as i64 + 1);
    heights.insert(size as i64 + 2, 55.0);
    heights.insert(size as i64 + 1, 42.0);
    let vp = HistoryChangeViewport::new(visible, None, rng.chance_pct(50), true);
    Case {
        prev,
        next,
        vp,
        sup: HistoryMotionSuppression::None,
        engine_follows: rng.chance_pct(50),
        animates_changes: true,
        composer_gap: 12.0,
        vis_after,
        heights,
    }
}

fn gen_indexed_album_case(seed: u64) -> Case {
    let mut rng = Rng::new(seed);
    let mut prev = Vec::new();
    for i in 0..36i64 {
        let mut r = HistoryChangeRow::new(700 + i);
        r.direction = HistoryRowDirection::Incoming;
        r.group_key = Some(i);
        r.height = 40.0;
        prev.push(r);
    }
    for i in 0..12i64 {
        let mut r = HistoryChangeRow::new(100 - i);
        r.direction = HistoryRowDirection::Incoming;
        r.height = 40.0;
        prev.push(r);
    }
    let mut next = Vec::new();
    for i in (0..72i64).rev() {
        let mut r = HistoryChangeRow::new(800 + i);
        r.direction = HistoryRowDirection::Incoming;
        r.group_key = Some(i % 36);
        r.height = 40.0;
        next.push(r);
    }
    for i in 0..12i64 {
        let mut r = HistoryChangeRow::new(100 - i);
        r.direction = HistoryRowDirection::Incoming;
        r.height = 40.0;
        next.push(r);
    }
    let vis: HashSet<i64> = [100, 99, 98, 97].into_iter().collect();
    let vp = HistoryChangeViewport::new(vis.clone(), None, true, true);
    Case {
        prev,
        next,
        vp,
        sup: SUPS[(rng.next() as usize) % SUPS.len()],
        engine_follows: false,
        animates_changes: true,
        composer_gap: 12.0,
        vis_after: vis,
        heights: HashMap::new(),
    }
}

fn parse_f64_hex(s: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(s, 16).unwrap())
}

fn parse_rows(s: &str) -> Vec<HistoryChangeRow<i64>> {
    if s.is_empty() {
        return Vec::new();
    }
    s.split(' ')
        .map(|tok| {
            let p: Vec<&str> = tok.split(',').collect();
            HistoryChangeRow {
                id: p[0].parse().unwrap(),
                kind: KINDS[p[1].parse::<usize>().unwrap()],
                direction: DIRS[p[2].parse::<usize>().unwrap()],
                delivery: DELS[p[3].parse::<usize>().unwrap()],
                group_key: if p[4] == "_" { None } else { Some(p[4].parse().unwrap()) },
                content_revision: p[5].parse().unwrap(),
                attribute_revision: p[6].parse().unwrap(),
                height: parse_f64_hex(p[7]),
                replaces: if p[8] == "_" { None } else { Some(p[8].parse().unwrap()) },
            }
        })
        .collect()
}

fn parse_i64_set(s: &str) -> HashSet<i64> {
    if s.is_empty() {
        return HashSet::new();
    }
    s.split(',').map(|x| x.parse().unwrap()).collect()
}

fn parse_heights(s: &str) -> HashMap<i64, f64> {
    let mut m = HashMap::new();
    if s.is_empty() {
        return m;
    }
    for tok in s.split(',') {
        let mut it = tok.split(':');
        let k: i64 = it.next().unwrap().parse().unwrap();
        let v = parse_f64_hex(it.next().unwrap());
        m.insert(k, v);
    }
    m
}

fn run_replay(out: &mut BufWriter<io::StdoutLock<'_>>) {
    let stdin = io::stdin();
    for line in stdin.lock().lines() {
        let line = line.unwrap();
        if line.is_empty() {
            continue;
        }
        let p: Vec<&str> = line.split('|').collect();
        let name = p[0];
        let prev = parse_rows(p[1]);
        let next = parse_rows(p[2]);
        let visible = parse_i64_set(p[3]);
        let anchor = if p[4] == "_" { None } else { Some(p[4].parse().unwrap()) };
        let following = p[5] == "1";
        let contains_newest = p[6] == "1";
        let sup = SUPS[p[7].parse::<usize>().unwrap()];
        let engine_follows = p[8] == "1";
        let animates_changes = p[9] == "1";
        let composer_gap = parse_f64_hex(p[10]);
        let vis_after = parse_i64_set(p[11]);
        let heights = parse_heights(p[12]);
        let case = Case {
            prev,
            next,
            vp: HistoryChangeViewport::new(visible, anchor, following, contains_newest),
            sup,
            engine_follows,
            animates_changes,
            composer_gap,
            vis_after,
            heights,
        };
        let (c, pl) = run_case(&case);
        writeln!(out, "{name} {}", dump_fields(&c, &pl)).unwrap();
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let mode = args.get(1).map(String::as_str).unwrap_or("run");
    let stdout = io::stdout();
    let mut out = BufWriter::with_capacity(1 << 20, stdout.lock());

    match mode {
        "replay" => run_replay(&mut out),
        "random" => {
            let first_seed: u64 = args[2].parse().unwrap();
            let num_seeds: u64 = args[3].parse().unwrap();
            let steps: usize = args[4].parse().unwrap();
            let max_len: usize = args[5].parse().unwrap();
            let extreme = args.get(6).is_some_and(|s| s == "1");
            for seed in first_seed..(first_seed + num_seeds) {
                let mut rng = Rng::new(seed);
                for step in 0..steps {
                    let case = gen_random_case(&mut rng, max_len, extreme);
                    let (c, p) = run_case(&case);
                    let mut h = Hasher128::new();
                    h.result(&c, &p);
                    writeln!(out, "{seed} {step} {:016x}{:016x}", h.h1, h.h2).unwrap();
                }
            }
        }
        "dump_random" => {
            let seed: u64 = args[2].parse().unwrap();
            let target_step: usize = args[3].parse().unwrap();
            let max_len: usize = args[4].parse().unwrap();
            let extreme = args.get(5).is_some_and(|s| s == "1");
            let mut rng = Rng::new(seed);
            for step in 0..=target_step {
                let case = gen_random_case(&mut rng, max_len, extreme);
                if step == target_step {
                    let (c, p) = run_case(&case);
                    writeln!(out, "{}", dump_fields(&c, &p)).unwrap();
                }
            }
        }
        "large" => {
            let sizes: [usize; 7] = [0, 1, 200, 1_000, 10_000, 50_000, 100_000];
            for (idx, &size) in sizes.iter().enumerate() {
                let case = gen_large_case(size, 7000 + idx as u64);
                let (c, p) = run_case(&case);
                writeln!(out, "large_{size} {}", dump_fields(&c, &p)).unwrap();
            }
            for seed in 1..=10u64 {
                let case = gen_indexed_album_case(seed);
                let (c, p) = run_case(&case);
                writeln!(out, "album_{seed} {}", dump_fields(&c, &p)).unwrap();
            }
        }
        _ => panic!("unknown mode {mode}"),
    }
    out.flush().unwrap();
}
