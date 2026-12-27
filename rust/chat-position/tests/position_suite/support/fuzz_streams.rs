use std::collections::BTreeMap;

use telegram_chat_position::*;

use super::rng::PositionFuzzRng;
use super::scenario::{InsertSpec, JumpSpec, LocationSpec, RowRef, RowSelection, Scenario, ScenarioEvent, ScenarioStart, SimInput};
use super::world::World;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FuzzProfile {
    ReadingUpdates,
    PinnedArrivals,
    NavigationStorm,
    InputAndLocks,
    PromptStream,
    LinesAndLayout,
    PartialWindow,
    Everything,
}

impl FuzzProfile {
    pub const ALL: [FuzzProfile; 8] = [
        FuzzProfile::ReadingUpdates,
        FuzzProfile::PinnedArrivals,
        FuzzProfile::NavigationStorm,
        FuzzProfile::InputAndLocks,
        FuzzProfile::PromptStream,
        FuzzProfile::LinesAndLayout,
        FuzzProfile::PartialWindow,
        FuzzProfile::Everything,
    ];

    pub fn raw_value(self) -> &'static str {
        match self {
            FuzzProfile::ReadingUpdates => "readingUpdates",
            FuzzProfile::PinnedArrivals => "pinnedArrivals",
            FuzzProfile::NavigationStorm => "navigationStorm",
            FuzzProfile::InputAndLocks => "inputAndLocks",
            FuzzProfile::PromptStream => "promptStream",
            FuzzProfile::LinesAndLayout => "linesAndLayout",
            FuzzProfile::PartialWindow => "partialWindow",
            FuzzProfile::Everything => "everything",
        }
    }

    pub fn from_raw(s: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|p| p.raw_value() == s)
    }

    fn index(self) -> u64 {
        Self::ALL.iter().position(|&p| p == self).unwrap_or(0) as u64
    }
}

pub fn scenario(profile: FuzzProfile, seed: u64, frames: usize) -> Scenario {
    let mut rng = PositionFuzzRng::new(seed.wrapping_mul(7919).wrapping_add(profile.index()));
    let mut world = World::w300(None, None);
    if profile == FuzzProfile::PartialWindow || (profile == FuzzProfile::Everything && rng.chance(0.3)) {
        let low = rng.usize_closed(40..=160);
        let len = rng.usize_closed(60..=120);
        world.loaded = low..(low + len).min(300);
    }
    if rng.chance(0.25) {
        let t = rng.int_closed(40..=260) as f64;
        world.viewport.top_pt = t.min(world.viewport.bottom_pt - 200.0);
    }
    let (start, mut center) = match profile {
        FuzzProfile::PinnedArrivals | FuzzProfile::PromptStream => (ScenarioStart::Pinned, 299usize),
        _ => {
            let r_row = rng.usize_range(world.loaded.clone());
            let r_off = rng.int_closed(0..=80) as f64;
            let h_row = rng.usize_range(world.loaded.clone());
            let choices = [
                ScenarioStart::Pinned,
                ScenarioStart::Reading(r_row, r_off),
                ScenarioStart::Held(h_row, JumpPlacement::Center),
            ];
            let picked = rng.pick(&choices);
            let c = match picked {
                ScenarioStart::Pinned => world.loaded.end - 1,
                ScenarioStart::Reading(row, _) | ScenarioStart::Held(row, _) => row,
                ScenarioStart::Open(_) => 150,
            };
            (picked, c)
        }
    };
    let mut sc = Scenario::new(format!("fuzz {} {seed}", profile.raw_value()), start, frames).with_world(world.clone());
    let mut minted: i64 = 800_000;
    let mut renamed: i64 = 700_000;
    let mut skipping_legacy_unlock = false;
    let mut hidden = false;
    let active_frames = frames - 60;
    let weights: &[(usize, usize)] = match profile {
        FuzzProfile::ReadingUpdates => &[(0, 10), (1, 4), (2, 3), (3, 1), (8, 1), (13, 1), (14, 1), (15, 1)],
        FuzzProfile::PinnedArrivals => &[(0, 6), (3, 8), (1, 2), (2, 2), (7, 2), (10, 1)],
        FuzzProfile::NavigationStorm => &[(4, 6), (0, 8), (1, 3), (2, 3), (3, 2), (5, 2), (6, 1), (7, 2), (13, 1)],
        FuzzProfile::InputAndLocks => &[(7, 8), (8, 4), (9, 3), (0, 6), (3, 3), (4, 2), (2, 1)],
        FuzzProfile::PromptStream => &[(11, 2), (12, 12), (3, 2), (7, 2), (10, 2), (16, 1), (14, 1), (0, 2)],
        FuzzProfile::LinesAndLayout => &[(10, 6), (15, 3), (0, 6), (3, 3), (4, 2), (7, 2), (16, 2)],
        FuzzProfile::PartialWindow => &[(4, 4), (17, 4), (7, 6), (0, 4), (5, 2), (3, 1)],
        FuzzProfile::Everything => &[
            (0, 6), (1, 3), (2, 3), (3, 3), (4, 3), (5, 1), (6, 1), (7, 4), (8, 2), (9, 2), (10, 2), (11, 1), (12, 3),
            (13, 1), (14, 1), (15, 1), (16, 1), (17, 1),
        ],
    };
    let total: usize = weights.iter().map(|w| w.1).sum();
    let mut streaming: Option<i64> = None;
    let count = rng.usize_closed(20..=60);
    for _ in 0..count {
        let frame = rng.usize_range(0..active_frames);
        let mut roll = rng.usize_range(0..total);
        let mut kind = weights[0].0;
        for &(cand, w) in weights {
            if roll < w {
                kind = cand;
                break;
            }
            roll -= w;
        }
        let near = |rng: &mut PositionFuzzRng, center: usize, spread: isize| -> RowRef {
            let delta = rng.int_closed(-spread..=spread);
            let idx = ((center as isize) + delta)
                .max(world.loaded.start as isize)
                .min((world.loaded.end - 1) as isize) as usize;
            RowRef::R(idx)
        };
        let mut events: Vec<ScenarioEvent> = Vec::new();
        match kind {
            0 => {
                let target = near(&mut rng, center, 6);
                let by_pt = rng.int_closed(-30..=160) as f64;
                let loc = match rng.usize_range(0..4) {
                    0 => LocationSpec::End,
                    1 => LocationSpec::Start,
                    2 => LocationSpec::At(rng.int_closed(0..=60) as f64),
                    _ => LocationSpec::Whole,
                };
                let by_user = rng.chance(0.2);
                events.push(ScenarioEvent::Grow { target, by_pt, at: loc, by_user });
            }
            1 => {
                let c = rng.usize_closed(1..=3);
                let h = rng.int_closed(20..=220) as f64;
                let at = if rng.chance(0.5) { InsertSpec::After(near(&mut rng, center, 6)) } else { InsertSpec::Before(near(&mut rng, center, 6)) };
                events.push(ScenarioEvent::Insert { count: c, height_pt: h, at });
                minted += 3;
            }
            2 => events.push(ScenarioEvent::Delete(vec![near(&mut rng, center, 6)])),
            3 => {
                minted += 1;
                events.push(ScenarioEvent::Incoming { height_pt: rng.int_closed(30..=260) as f64 });
            }
            4 => {
                center = rng.usize_range(world.loaded.clone());
                let placement = rng.pick(&[JumpPlacement::Center, JumpPlacement::Top { gap_px: 0 }, JumpPlacement::MinimalVisible]);
                let animated = rng.chance(0.8);
                let highlight = if rng.chance(0.6) { Some(HighlightKind::Message) } else { None };
                let skips = rng.chance(0.7);
                events.push(ScenarioEvent::Jump(
                    RowRef::R(center),
                    JumpSpec { placement, rect: None, animated, highlight, skips_when_fully_visible: skips },
                ));
            }
            5 => {
                let choices = [0usize, 1, 2];
                let ev = match rng.pick(&choices) {
                    0 => ScenarioEvent::ToNewest,
                    1 => ScenarioEvent::GoDown,
                    _ => ScenarioEvent::Reselect,
                };
                events.push(ev);
                center = world.loaded.end - 1;
            }
            6 => {
                events.push(ScenarioEvent::ToOldest);
                center = world.loaded.start;
            }
            7 => events.push(ScenarioEvent::Input(SimInput::Wheel(rng.int_closed(-12..=12)))),
            8 => {
                if !skipping_legacy_unlock {
                    for _ in 0..3 {
                        let _ = rng.next();
                    }
                }
                skipping_legacy_unlock = !skipping_legacy_unlock;
            }
            9 => {
                let target = near(&mut rng, center, 2);
                let by_pt = rng.int_closed(20..=200) as f64;
                let at_y = rng.int_closed(0..=40) as f64;
                events.push(ScenarioEvent::Grow { target, by_pt, at: LocationSpec::At(at_y), by_user: true });
            }
            10 => {
                let top_pt = if rng.chance(0.5) { Some(rng.int_closed(40..=200) as f64) } else { None };
                let bottom_pt = if rng.chance(0.6) { Some(rng.int_closed(560..=720) as f64) } else { None };
                let curve = if rng.chance(0.5) {
                    Some(MotionCurve::EaseOut { duration: (rng.int_closed(10..=35) as f64) / 100.0 })
                } else {
                    None
                };
                events.push(ScenarioEvent::Insets { top_pt, bottom_pt, curve });
            }
            11 => {
                minted += 1;
                let prompt = minted;
                minted += 1;
                streaming = Some(minted);
                events.push(ScenarioEvent::Incoming { height_pt: rng.int_closed(40..=120) as f64 });
                let gap = rng.pick(&[0i64, 0, 8]) as f64;
                events.push(ScenarioEvent::PromptHold(RowRef::Key(prompt), gap));
                let f2 = active_frames.min(frame + rng.usize_closed(2..=6));
                let h2 = rng.int_closed(20..=60) as f64;
                sc = sc.at(f2, ScenarioEvent::Incoming { height_pt: h2 });
            }
            12 => {
                if let Some(reply) = streaming {
                    let length = rng.usize_closed(5..=40);
                    let step = rng.usize_closed(1..=2);
                    let end = active_frames.min(frame + length);
                    let mut f = frame;
                    while f < end {
                        let by_pt = rng.int_closed(4..=24) as f64;
                        sc = sc.at(f, ScenarioEvent::Grow { target: RowRef::Key(reply), by_pt, at: LocationSpec::End, by_user: false });
                        f += step;
                    }
                } else {
                    events.push(ScenarioEvent::Grow {
                        target: RowRef::Newest,
                        by_pt: rng.int_closed(4..=24) as f64,
                        at: LocationSpec::End,
                        by_user: false,
                    });
                }
            }
            13 => events.push(ScenarioEvent::KeepInPlace(near(&mut rng, center, 2))),
            14 => {
                renamed += 1;
                events.push(ScenarioEvent::Rename { target: near(&mut rng, center, 3), to_key: renamed });
            }
            15 => {
                let rs: Vec<RowRef> = (0..6).map(|_| near(&mut rng, center, 4)).collect();
                let factor = (rng.int_closed(80..=125) as f64) / 100.0;
                events.push(ScenarioEvent::Reflow { rows: RowSelection::Rows(rs), factor });
            }
            16 => {
                events.push(if hidden { ScenarioEvent::Show } else { ScenarioEvent::Hide });
                hidden = !hidden;
            }
            _ => {
                let target = rng.usize_range(0..300);
                if !world.loaded.contains(&target) {
                    let animated = rng.chance(0.8);
                    let highlight = if rng.chance(0.5) { Some(HighlightKind::Message) } else { None };
                    events.push(ScenarioEvent::JumpUnloaded(
                        target as isize,
                        JumpSpec { animated, highlight, ..JumpSpec::default() },
                    ));
                } else {
                    center = target;
                    events.push(ScenarioEvent::Jump(RowRef::R(target), JumpSpec::default()));
                }
            }
        }
        for ev in events {
            sc = sc.at(frame, ev);
        }
    }
    if hidden {
        sc = sc.at(active_frames, ScenarioEvent::Show);
    }
    sc.run_frames(frames)
}

pub fn shrink(scenario: &Scenario, mut failing: impl FnMut(&Scenario) -> bool) -> Scenario {
    let mut current = scenario.clone();
    let mut events: Vec<(usize, ScenarioEvent)> = current
        .events
        .iter()
        .flat_map(|(&frame, list)| list.iter().cloned().map(move |e| (frame, e)))
        .collect();
    let mut granularity = 2usize;
    while events.len() >= 2 {
        let chunk = (events.len() / granularity).max(1);
        let mut reduced = false;
        let mut start = 0usize;
        while start < events.len() {
            let mut candidate = events.clone();
            candidate.drain(start..(start + chunk).min(events.len()));
            let mut trial = current.clone();
            let mut grouped: BTreeMap<usize, Vec<ScenarioEvent>> = BTreeMap::new();
            for (f, e) in &candidate {
                grouped.entry(*f).or_default().push(e.clone());
            }
            trial.events = grouped;
            if failing(&trial) {
                events = candidate;
                current = trial;
                reduced = true;
            } else {
                start += chunk;
            }
        }
        if !reduced {
            if chunk == 1 {
                break;
            }
            granularity = (granularity * 2).min(events.len());
        }
    }
    current
}

pub fn describe(scenario: &Scenario) -> String {
    let mut lines = vec![
        format!("start: {:?}", scenario.start),
        format!("loaded: {:?} top: {}", scenario.world.loaded, scenario.world.viewport.top_pt),
    ];
    for (&frame, list) in &scenario.events {
        let joined: Vec<String> = list.iter().map(|e| format!("{e:?}")).collect();
        lines.push(format!(".at({frame}, {})", joined.join(", ")));
    }
    lines.join("\n")
}
