#![forbid(unsafe_code)]
#![allow(non_snake_case)]

use std::collections::{HashMap, HashSet};

use telegram_chat_changes::*;

type Row = HistoryChangeRow<i64>;
type Event = HistoryChangeEvent<i64>;

fn incoming(id: i64, height: f64, group: Option<i64>, content: i64, attributes: i64) -> Row {
    Row {
        id,
        kind: HistoryRowKind::Message,
        direction: HistoryRowDirection::Incoming,
        delivery: HistoryRowDelivery::None,
        group_key: group,
        content_revision: content,
        attribute_revision: attributes,
        height,
        replaces: None,
    }
}

fn inc(id: i64) -> Row {
    incoming(id, 40.0, None, 0, 0)
}

fn outgoing(id: i64, delivery: HistoryRowDelivery, height: f64, replaces: Option<i64>) -> Row {
    Row {
        id,
        kind: HistoryRowKind::Message,
        direction: HistoryRowDirection::Outgoing,
        delivery,
        group_key: None,
        content_revision: 0,
        attribute_revision: 0,
        height,
        replaces,
    }
}

fn service(id: i64) -> Row {
    let mut r = Row::new(id);
    r.kind = HistoryRowKind::Service;
    r.height = 30.0;
    r
}

fn separator(id: i64) -> Row {
    let mut r = Row::new(id);
    r.kind = HistoryRowKind::Separator;
    r.height = 30.0;
    r
}

fn placeholder(id: i64) -> Row {
    let mut r = Row::new(id);
    r.kind = HistoryRowKind::Placeholder;
    r.direction = HistoryRowDirection::Incoming;
    r.height = 40.0;
    r
}

fn accessory(id: i64, height: f64) -> Row {
    let mut r = Row::new(id);
    r.kind = HistoryRowKind::Accessory;
    r.height = height;
    r
}

fn history(newest: i64, count: usize) -> Vec<Row> {
    (0..count).map(|i| inc(newest - i as i64)).collect()
}

fn cat(parts: &[&[Row]]) -> Vec<Row> {
    let mut out = Vec::new();
    for p in parts {
        out.extend_from_slice(p);
    }
    out
}

#[derive(Clone)]
struct ChatKind {
    name: &'static str,
    tail: Vec<Row>,
    trailing: Vec<Row>,
    engine_follows: bool,
    following: bool,
}

impl ChatKind {
    fn new(name: &'static str, tail: Vec<Row>) -> Self {
        Self { name, tail, trailing: vec![], engine_follows: true, following: true }
    }

    fn trailing(mut self, t: Vec<Row>) -> Self {
        self.trailing = t;
        self
    }

    fn engine_follows(mut self, f: bool) -> Self {
        self.engine_follows = f;
        self
    }

    fn following(mut self, f: bool) -> Self {
        self.following = f;
        self
    }
}

fn chat_kinds() -> Vec<ChatKind> {
    vec![
        ChatKind::new("private chat", history(100, 20)),
        ChatKind::new("group with avatars", (0..20).map(|i| incoming(100 - i as i64, if i % 3 == 0 { 60.0 } else { 40.0 }, None, 0, 0)).collect()),
        ChatKind::new("channel with a sponsored row", history(100, 20)).trailing(vec![accessory(-20, 120.0)]).engine_follows(false),
        ChatKind::new("channel the user has not joined", history(100, 20)).trailing(vec![accessory(-21, 48.0)]).engine_follows(false),
        ChatKind::new("forum topic", cat(&[&history(100, 20), &[accessory(-30, 40.0)]])),
        ChatKind::new("bot chat held on its prompt", cat(&[&[outgoing(100, HistoryRowDelivery::Sent, 40.0, None)], &history(99, 19)])).engine_follows(false),
        ChatKind::new("pinned and service messages last", cat(&[&[service(100), service(99)], &history(98, 18)])),
        ChatKind::new("opened at the unread separator and held at the bottom", cat(&[&history(100, 6), &[separator(-5)], &history(94, 10)])).engine_follows(false),
        ChatKind::new("pending media download last", cat(&[&[incoming(100, 220.0, None, 0, 1)], &history(99, 19)])),
        ChatKind::new("album last", cat(&[&[incoming(7000, 300.0, Some(7), 0, 0)], &history(99, 19)])),
        ChatKind::new("sticker last", cat(&[&[incoming(100, 160.0, None, 0, 0)], &history(99, 19)])),
        ChatKind::new("secret chat with a non-animated reload", history(100, 20)).engine_follows(false),
        ChatKind::new("short chat that fits the viewport", history(100, 3)).engine_follows(false),
    ]
}

fn arrival(row: Row, kind: &ChatKind, visible: bool) -> (HistoryChanges<i64>, HistoryMotionPlan<i64>) {
    let previous = cat(&[&kind.trailing, &kind.tail]);
    let next = cat(&[&kind.trailing, &[row.clone()], &kind.tail]);
    let viewport = HistoryChangeViewport::new(previous.iter().take(8).map(|r| r.id).collect(), None, kind.following, true);
    let changes = HistoryChangeClassifier::classify(&previous, &next, &viewport);
    let visible_after: HashSet<i64> = if visible { [row.id].into_iter().collect() } else { HashSet::new() };
    let context = HistoryMotionContext::new(
        HistoryMotionSuppression::None,
        kind.engine_follows,
        true,
        12.0,
        |id: &i64| visible_after.contains(id),
        |_: &i64| 40.0,
    );
    (changes.clone(), HistoryMotionPlanner::plan(&changes, &viewport, &context))
}

#[test]
fn testArrivalsAcrossEveryChatKind() {
    for kind in chat_kinds() {
        let (in_changes, in_plan) = arrival(inc(5000), &kind, true);
        assert_eq!(in_changes.events, vec![Event::AppendedAtBottom(vec![5000], HistoryRowDirection::Incoming)], "{}", kind.name);
        let in_style = in_plan.policies.iter().find(|p| p.event == Event::AppendedAtBottom(vec![5000], HistoryRowDirection::Incoming)).map(|p| p.style);
        if kind.engine_follows {
            assert_eq!(in_style, Some(HistoryMotionStyle::Follow), "{}", kind.name);
            assert!(in_plan.follows, "{}", kind.name);
            assert_eq!(in_plan.enter.get(&5000), Some(&HistoryEnter::Fade), "{}", kind.name);
        } else {
            assert_eq!(in_style, Some(HistoryMotionStyle::SlideFromBelow), "{}", kind.name);
            assert_eq!(in_plan.enter.get(&5000), Some(&HistoryEnter::Slide(40.0)), "{}", kind.name);
            assert!(in_plan.slides, "{}", kind.name);
        }
        assert!(in_plan.exit.is_empty(), "{}", kind.name);

        let (out_changes, out_plan) = arrival(outgoing(6000, HistoryRowDelivery::Sending, 40.0, None), &kind, true);
        assert_eq!(out_changes.events, vec![Event::OwnSendStarted(vec![6000])], "{}", kind.name);
        let out_style = out_plan.policies.iter().find(|p| p.event == Event::OwnSendStarted(vec![6000])).map(|p| p.style);
        if kind.engine_follows {
            assert_eq!(out_style, Some(HistoryMotionStyle::Follow), "{}", kind.name);
        } else {
            assert_eq!(out_style, Some(HistoryMotionStyle::RiseFromComposer), "{}", kind.name);
            assert_eq!(out_plan.enter.get(&6000), Some(&HistoryEnter::Rise(52.0)), "{}", kind.name);
        }

        let mut reading = kind.clone();
        reading.following = false;
        reading.engine_follows = false;
        let (_, hidden_plan) = arrival(inc(5000), &reading, false);
        assert_eq!(
            hidden_plan.policies.iter().find(|p| p.event == Event::AppendedAtBottom(vec![5000], HistoryRowDirection::Incoming)).map(|p| p.style),
            Some(HistoryMotionStyle::Counter),
            "{}",
            kind.name
        );
        assert_eq!(hidden_plan.hidden_arrivals, vec![5000], "{}", kind.name);
        assert!(!(hidden_plan.slides || hidden_plan.resizes || !hidden_plan.enter.is_empty() || !hidden_plan.exit.is_empty()), "{}", kind.name);
    }

    let previous = history(100, 20);
    let viewport = HistoryChangeViewport::new(previous.iter().take(8).map(|r| r.id).collect(), None, false, true);
    let changes = HistoryChangeClassifier::classify(&previous, &cat(&[&[inc(5000)], &previous]), &viewport);
    let follow_plan = HistoryMotionPlanner::plan(
        &changes,
        &viewport,
        &HistoryMotionContext::new(HistoryMotionSuppression::None, true, true, 12.0, |_: &i64| false, |_: &i64| 40.0),
    );
    assert_eq!(follow_plan.policies.first().map(|p| p.style), Some(HistoryMotionStyle::Follow));
    assert!(follow_plan.follows);
    assert_eq!(follow_plan.enter.get(&5000), Some(&HistoryEnter::Fade));
    assert!(follow_plan.hidden_arrivals.is_empty());

    let (_, fade_plan) = arrival(inc(5000), &ChatKind::new("slightly above", history(100, 4)).engine_follows(false).following(false), true);
    assert_eq!(fade_plan.policies.first().map(|p| p.style), Some(HistoryMotionStyle::FadeIn));
    assert_eq!(fade_plan.enter.get(&5000), Some(&HistoryEnter::Fade));
    assert!(fade_plan.slides);
}

#[test]
fn testInPlaceAlbumBatchResizeAndMixedSuppression() {
    let base = history(100, 12);
    let viewport = HistoryChangeViewport::new([101, 100].into_iter().collect(), None, true, true);
    let context = HistoryMotionContext::new(HistoryMotionSuppression::None, false, true, 12.0, |id: &i64| *id == 101 || *id == 100, |_: &i64| 60.0);
    let plain = inc(101);
    let album = incoming(101, 60.0, Some(7), 0, 0);
    for (old, new) in [(plain.clone(), album.clone()), (album.clone(), plain), (album, incoming(101, 40.0, Some(8), 0, 0))] {
        let changes = HistoryChangeClassifier::classify(&cat(&[&[old], &base]), &cat(&[&[new], &base]), &viewport);
        assert_eq!(changes.events, vec![Event::Regrouped { removed: vec![], inserted: vec![101], location: HistoryChangeLocation::Visible }]);
        let plan = HistoryMotionPlanner::plan(&changes, &viewport, &context);
        assert!(plan.enter.is_empty() && plan.exit.is_empty() && plan.resizes && plan.slides);
        assert_eq!(plan.reshaped, [101].into_iter().collect());
    }

    let before: HashSet<i64> = (0..20).collect();
    let after: HashSet<i64> = (12..32).collect();
    let resize_vp = HistoryChangeViewport::new(before.clone(), None, false, true);
    let resize_ctx = HistoryMotionContext::new(HistoryMotionSuppression::None, false, true, 12.0, |id: &i64| after.contains(id), |_: &i64| 40.0);
    for count in [1i64, 2, 12, 20, 32, 400] {
        let ids: Vec<i64> = (0..count).collect();
        let mut events: Vec<Event> = ids
            .iter()
            .map(|&id| Event::Resized(id, if before.contains(&id) { HistoryChangeLocation::Visible } else { HistoryChangeLocation::Below }))
            .collect();
        events.push(Event::Edited(0, HistoryChangeLocation::Visible));
        let changes = HistoryChanges { events: events.clone(), arrivals: vec![], common_count: 0 };
        let plan = HistoryMotionPlanner::plan(&changes, &resize_vp, &resize_ctx);
        let expected_reshaped: HashSet<i64> = before.union(&after).copied().filter(|id| ids.contains(id)).collect();
        assert_eq!(plan.reshaped, expected_reshaped);
        let policy_events: Vec<Event> = plan.policies.iter().map(|p| p.event.clone()).collect();
        assert_eq!(policy_events, events);
        assert!(plan.resizes && plan.enter.is_empty() && plan.exit.is_empty());
    }

    let events: Vec<Event> = vec![
        Event::AttributesChanged(1, HistoryChangeLocation::Visible),
        Event::Edited(2, HistoryChangeLocation::Visible),
        Event::Resized(3, HistoryChangeLocation::Above),
        Event::Edited(4, HistoryChangeLocation::Above),
        Event::Moved(vec![5, 6]),
        Event::Replaced { old: 7, new: 8, location: HistoryChangeLocation::Visible },
        Event::Regrouped { removed: vec![9], inserted: vec![10, 11], location: HistoryChangeLocation::Visible },
        Event::AppendedAtBottom(vec![12], HistoryRowDirection::Incoming),
    ];
    let changes = HistoryChanges { events, arrivals: vec![], common_count: 0 };
    let mixed_vp = HistoryChangeViewport::new([1, 2, 5, 7, 9].into_iter().collect(), None, false, true);
    let visible: HashSet<i64> = [1, 2, 3, 6, 8, 10].into_iter().collect();
    let mut mixed_ctx = HistoryMotionContext::new(HistoryMotionSuppression::None, false, true, 12.0, |id: &i64| visible.contains(id), |_: &i64| 40.0);
    let plan = HistoryMotionPlanner::plan(&changes, &mixed_vp, &mixed_ctx);
    let styles: Vec<HistoryMotionStyle> = plan.policies.iter().map(|p| p.style).collect();
    assert_eq!(
        styles,
        vec![
            HistoryMotionStyle::None,
            HistoryMotionStyle::ResizeInPlace,
            HistoryMotionStyle::ResizeInPlace,
            HistoryMotionStyle::None,
            HistoryMotionStyle::ResizeInPlace,
            HistoryMotionStyle::Crossfade,
            HistoryMotionStyle::Crossfade,
            HistoryMotionStyle::Counter,
        ]
    );
    assert_eq!(plan.reshaped, [2, 3, 5, 6].into_iter().collect());
    let expected_enter: HashMap<i64, HistoryEnter> = [(8, HistoryEnter::Fade), (10, HistoryEnter::Fade)].into_iter().collect();
    assert_eq!(plan.enter, expected_enter);
    assert_eq!(plan.exit, [7, 9].into_iter().collect());
    assert_eq!(plan.hidden_arrivals, vec![12]);

    mixed_ctx.suppression = HistoryMotionSuppression::Navigation;
    let quiet = HistoryMotionPlanner::plan(&changes, &mixed_vp, &mixed_ctx);
    let quiet_styles: Vec<HistoryMotionStyle> = quiet.policies.iter().map(|p| p.style).collect();
    assert_eq!(
        quiet_styles,
        vec![
            HistoryMotionStyle::None,
            HistoryMotionStyle::None,
            HistoryMotionStyle::None,
            HistoryMotionStyle::None,
            HistoryMotionStyle::None,
            HistoryMotionStyle::None,
            HistoryMotionStyle::None,
            HistoryMotionStyle::Counter,
        ]
    );
    assert!(!(quiet.slides || quiet.resizes || !quiet.enter.is_empty() || !quiet.exit.is_empty() || !quiet.reshaped.is_empty()));
    assert_eq!(quiet.hidden_arrivals, vec![12]);
}

struct PlanScenario {
    name: &'static str,
    previous: Vec<Row>,
    next: Vec<Row>,
    visible: Vec<i64>,
    visible_after: Vec<i64>,
    following: bool,
    contains_newest: bool,
    engine_follows: bool,
    suppression: HistoryMotionSuppression,
    animates_changes: bool,
    slides: bool,
    resizes: bool,
    follows: bool,
    enter: Vec<(i64, HistoryEnter)>,
    exit: Vec<i64>,
    hidden: Vec<i64>,
}

impl PlanScenario {
    fn new(name: &'static str, previous: Vec<Row>, next: Vec<Row>, slides: bool) -> Self {
        Self {
            name,
            previous,
            next,
            visible: vec![100, 99, 98, 97],
            visible_after: vec![100, 99, 98, 97],
            following: true,
            contains_newest: true,
            engine_follows: false,
            suppression: HistoryMotionSuppression::None,
            animates_changes: true,
            slides,
            resizes: false,
            follows: false,
            enter: vec![],
            exit: vec![],
            hidden: vec![],
        }
    }

    fn visible(mut self, v: Vec<i64>) -> Self {
        self.visible = v;
        self
    }
    fn visible_after(mut self, v: Vec<i64>) -> Self {
        self.visible_after = v;
        self
    }
    fn following(mut self, f: bool) -> Self {
        self.following = f;
        self
    }
    fn contains_newest(mut self, c: bool) -> Self {
        self.contains_newest = c;
        self
    }
    fn engine_follows(mut self, f: bool) -> Self {
        self.engine_follows = f;
        self
    }
    fn suppression(mut self, s: HistoryMotionSuppression) -> Self {
        self.suppression = s;
        self
    }
    fn animates_changes(mut self, a: bool) -> Self {
        self.animates_changes = a;
        self
    }
    fn resizes(mut self, r: bool) -> Self {
        self.resizes = r;
        self
    }
    fn follows(mut self, f: bool) -> Self {
        self.follows = f;
        self
    }
    fn enter(mut self, e: Vec<(i64, HistoryEnter)>) -> Self {
        self.enter = e;
        self
    }
    fn exit(mut self, e: Vec<i64>) -> Self {
        self.exit = e;
        self
    }
    fn hidden(mut self, h: Vec<i64>) -> Self {
        self.hidden = h;
        self
    }
}

#[test]
fn testEveryPlanScenario() {
    let base = history(100, 12);
    let without_98: Vec<Row> = base.iter().filter(|r| r.id != 98).cloned().collect();
    let scenarios = vec![
        PlanScenario::new("reactions only never move rows", base.clone(), cat(&[&[incoming(100, 40.0, None, 0, 4)], &base[1..]]), false),
        PlanScenario::new("an off-screen delete never moves rows", base.clone(), base.iter().filter(|r| r.id != 92).cloned().collect(), false),
        PlanScenario::new("an off-screen edit never moves rows", base.clone(), cat(&[&base[0..9], &[incoming(91, 90.0, None, 2, 0)], &base[10..]]), false),
        PlanScenario::new("an older page never moves rows", base.clone(), cat(&[&base, &history(88, 20)]), false),
        PlanScenario::new("a newer page never moves rows", base.clone(), cat(&[&history(110, 10), &base]), false).following(false).contains_newest(false),
        PlanScenario::new("a delete on screen collapses", base.clone(), without_98.clone(), true).visible_after(vec![100, 99, 97, 96]).exit(vec![98]),
        PlanScenario::new("an edit on screen resizes in place", base.clone(), cat(&[&[incoming(100, 90.0, None, 1, 0)], &base[1..]]), true).resizes(true),
        PlanScenario::new("an edit in a non-animated update stays still", base.clone(), cat(&[&[incoming(100, 90.0, None, 1, 0)], &base[1..]]), false).animates_changes(false),
        PlanScenario::new("a delete in a non-animated update stays still", base.clone(), without_98.clone(), false).animates_changes(false),
        PlanScenario::new("an arrival in a non-animated reload still slides in", base.clone(), cat(&[&[inc(101)], &base]), true).visible_after(vec![101, 100, 99]).animates_changes(false).enter(vec![(101, HistoryEnter::Slide(40.0))]),
        PlanScenario::new("a message slides in without using the unread separator's height", base.clone(), cat(&[&[inc(101), separator(-5)], &base]), true).visible_after(vec![101, -5, 100]).enter(vec![(101, HistoryEnter::Slide(40.0)), (-5, HistoryEnter::Fade)]),
        PlanScenario::new("a reply jump keeps rows still and counts the arrival", base.clone(), cat(&[&[inc(101)], &base]), false).visible_after(vec![50, 49]).suppression(HistoryMotionSuppression::Navigation).hidden(vec![101]),
        PlanScenario::new("opening keeps rows still", base.clone(), cat(&[&[inc(101)], &base]), false).visible_after(vec![101, 100]).suppression(HistoryMotionSuppression::Opening),
        PlanScenario::new("a hidden window keeps rows still", base.clone(), cat(&[&[inc(101)], &base]), false).visible_after(vec![101, 100]).suppression(HistoryMotionSuppression::Hidden),
        PlanScenario::new("send while an incoming arrives follows once", base.clone(), cat(&[&[inc(102), outgoing(5001, HistoryRowDelivery::Sending, 40.0, None)], &base]), true).visible_after(vec![102, 5001, 100]).engine_follows(true).follows(true).enter(vec![(102, HistoryEnter::Fade), (5001, HistoryEnter::Fade)]),
        PlanScenario::new("send while an incoming arrives without a follow", base.clone(), cat(&[&[inc(102), outgoing(5001, HistoryRowDelivery::Sending, 40.0, None)], &base]), true).visible_after(vec![102, 5001, 100]).enter(vec![(5001, HistoryEnter::Rise(52.0)), (102, HistoryEnter::Slide(40.0))]),
        PlanScenario::new("delete plus arrival", base.clone(), cat(&[&[inc(101)], &without_98]), true).visible_after(vec![101, 100, 99, 97]).engine_follows(true).follows(true).enter(vec![(101, HistoryEnter::Fade)]).exit(vec![98]),
        PlanScenario::new("page load while following", base.clone(), cat(&[&[inc(101)], &base, &history(88, 10)]), true).visible_after(vec![101, 100, 99]).engine_follows(true).follows(true).enter(vec![(101, HistoryEnter::Fade)]),
        PlanScenario::new("local to server swap stays in place", cat(&[&[outgoing(5001, HistoryRowDelivery::Sending, 40.0, None)], &base]), cat(&[&[outgoing(101, HistoryRowDelivery::Sent, 40.0, Some(5001))], &base]), false).visible(vec![5001, 100, 99]).visible_after(vec![101, 100, 99]),
        PlanScenario::new("a placeholder crossfades into the real row", cat(&[&[placeholder(9001)], &base]), cat(&[&[inc(101)], &base]), true).visible(vec![9001, 100, 99]).visible_after(vec![101, 100, 99]).resizes(true).enter(vec![(101, HistoryEnter::Fade)]).exit(vec![9001]),
        PlanScenario::new("an album split crossfades", cat(&[&[incoming(7000, 200.0, Some(7), 0, 0)], &base]), cat(&[&[incoming(7002, 100.0, Some(7), 0, 0), incoming(7001, 100.0, Some(7), 0, 0)], &base]), true).visible(vec![7000, 100]).visible_after(vec![7002, 7001, 100]).resizes(true).enter(vec![(7002, HistoryEnter::Fade), (7001, HistoryEnter::Fade)]).exit(vec![7000]),
    ];

    for s in scenarios {
        let viewport = HistoryChangeViewport::new(s.visible.iter().copied().collect(), None, s.following, s.contains_newest);
        let changes = HistoryChangeClassifier::classify(&s.previous, &s.next, &viewport);
        let va: HashSet<i64> = s.visible_after.iter().copied().collect();
        let context = HistoryMotionContext::new(s.suppression, s.engine_follows, s.animates_changes, 12.0, |id: &i64| va.contains(id), |_: &i64| 40.0);
        let plan = HistoryMotionPlanner::plan(&changes, &viewport, &context);
        assert_eq!(plan.slides, s.slides, "{}", s.name);
        assert_eq!(plan.resizes, s.resizes, "{}", s.name);
        assert_eq!(plan.follows, s.follows, "{}", s.name);
        let expected_enter: HashMap<i64, HistoryEnter> = s.enter.into_iter().collect();
        assert_eq!(plan.enter, expected_enter, "{}", s.name);
        let expected_exit: HashSet<i64> = s.exit.into_iter().collect();
        assert_eq!(plan.exit, expected_exit, "{}", s.name);
        assert_eq!(plan.hidden_arrivals, s.hidden, "{}", s.name);
        assert_eq!(plan.policies.len(), changes.events.len(), "{}", s.name);
    }
}
