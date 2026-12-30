#![forbid(unsafe_code)]

use std::collections::{HashMap, HashSet};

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

fn eval_step(rng: &mut Rng, max_len: usize, allow_extreme: bool) -> String {
    let n_prev = rng.usize_range(0, max_len);
    let n_next = rng.usize_range(0, max_len);
    let mut prev = Vec::with_capacity(n_prev);
    let base_id = if allow_extreme && rng.chance_pct(15) {
        if rng.chance_pct(50) { i64::MIN + 100 } else { i64::MAX - 100 }
    } else {
        100
    };
    for i in 0..n_prev {
        let id =
            if rng.chance_pct(8) { base_id.wrapping_add(rng.i64_range(0, 4)) } else { base_id.wrapping_sub(i as i64) };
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
    let engine_follows = rng.chance_pct(40);
    let animates_changes = rng.chance_pct(70);
    let changes = HistoryChangeClassifier::classify(&prev, &next, &vp);
    let ctx = HistoryMotionContext::new(
        sup,
        engine_follows,
        animates_changes,
        composer_gap,
        |id: &i64| vis_after.contains(id),
        |id: &i64| heights.get(id).copied().unwrap_or(40.0),
    );
    let plan = HistoryMotionPlanner::plan(&changes, &vp, &ctx);
    let animated = next.len() % 2 == 0;
    let travel = 120.0;
    let motion = HistoryMotionPlanner::presentation(&changes, &vp, &ctx, &vis_after, travel, animated);
    assert_eq!((motion.slides, motion.resizes, motion.follows), (plan.slides, plan.resizes && animated, plan.follows));
    assert_eq!(motion.exit, plan.exit.intersection(&vis_after).copied().collect());
    assert_eq!(motion.enter.len(), plan.enter.len());
    for (id, enter) in &plan.enter {
        let actual = motion.enter[id];
        match (*enter, actual) {
            (HistoryEnter::Fade, HistoryEnter::Fade) => {}
            (HistoryEnter::Slide(value), HistoryEnter::Slide(offset))
            | (HistoryEnter::Rise(value), HistoryEnter::Rise(offset)) => {
                let clipped = if travel < value { travel } else { value };
                assert_eq!(offset.to_bits(), clipped.to_bits());
            }
            _ => panic!("unexpected enter for {id}: {enter:?} became {actual:?}"),
        }
    }
    let mut h = Hasher128::new();
    h.result(&changes, &plan);
    format!("{:016x}{:016x}", h.h1, h.h2)
}

#[test]
fn recorded_swift_changes_match() {
    let text = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/swift.txt")).expect("swift.txt");
    let mut lines = text.lines();
    let mut verified = 0usize;
    while let Some(header) = lines.next() {
        let parts: Vec<&str> = header.split_whitespace().collect();
        assert_eq!(parts[0], "MODE");
        assert_eq!(parts[1], "random");
        let first_seed: u64 = parts[2].parse().expect("seed");
        let num_seeds: u64 = parts[3].parse().expect("num_seeds");
        let steps: usize = parts[4].parse().expect("steps");
        let max_len: usize = parts[5].parse().expect("max_len");
        let extreme = parts[6] == "1";
        for seed in first_seed..(first_seed + num_seeds) {
            let mut rng = Rng::new(seed);
            for step in 0..steps {
                let expected = lines.next().expect("recorded line");
                let digest = eval_step(&mut rng, max_len, extreme);
                let actual = format!("{seed} {step} {digest}");
                assert_eq!(actual, expected, "seed {seed} step {step}");
                verified += 1;
            }
        }
    }
    assert_eq!(verified, 12_000);
}

#[test]
fn live_arrival_is_clipped_even_when_other_changes_do_not_animate() {
    let previous = [1, 2, 3].map(HistoryChangeRow::new);
    let mut next = vec![HistoryChangeRow::new(0)];
    next[0].direction = HistoryRowDirection::Incoming;
    next.extend_from_slice(&previous);
    let viewport = HistoryChangeViewport::new(HashSet::from([1, 2, 3]), None, true, true);
    let changes = HistoryChangeClassifier::classify(&previous, &next, &viewport);
    let ctx =
        HistoryMotionContext::new(HistoryMotionSuppression::None, false, false, 16.0, |_: &i32| true, |_: &i32| 40.0);
    let motion = HistoryMotionPlanner::presentation(&changes, &viewport, &ctx, &HashSet::new(), 12.0, true);
    assert!(changes.has_live_edge_arrivals());
    assert!(motion.slides && !motion.resizes && !motion.follows);
    assert_eq!(motion.enter, HashMap::from([(0, HistoryEnter::Slide(12.0))]));
    assert!(motion.exit.is_empty());
}
