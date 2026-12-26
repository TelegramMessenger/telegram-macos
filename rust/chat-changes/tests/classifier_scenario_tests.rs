#![forbid(unsafe_code)]
#![allow(non_snake_case)]

use std::collections::HashSet;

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

fn date_header(id: i64) -> Row {
    let mut r = Row::new(id);
    r.kind = HistoryRowKind::DateHeader;
    r.height = 30.0;
    r
}

fn separator(id: i64) -> Row {
    let mut r = Row::new(id);
    r.kind = HistoryRowKind::Separator;
    r.height = 30.0;
    r
}

fn placeholder(id: i64, height: f64) -> Row {
    let mut r = Row::new(id);
    r.kind = HistoryRowKind::Placeholder;
    r.direction = HistoryRowDirection::Incoming;
    r.height = height;
    r
}

fn accessory(id: i64) -> Row {
    let mut r = Row::new(id);
    r.kind = HistoryRowKind::Accessory;
    r.height = 40.0;
    r
}

fn history(newest: i64, count: usize) -> Vec<Row> {
    (0..count).map(|i| inc(newest - i as i64)).collect()
}

fn classify(previous: &[Row], next: &[Row], visible: &[i64], following: bool, contains_newest: bool) -> HistoryChanges<i64> {
    let vp = HistoryChangeViewport::new(visible.iter().copied().collect(), None, following, contains_newest);
    HistoryChangeClassifier::classify(previous, next, &vp)
}

fn cat(parts: &[&[Row]]) -> Vec<Row> {
    let mut out = Vec::new();
    for p in parts {
        out.extend_from_slice(p);
    }
    out
}

struct Scenario {
    name: &'static str,
    previous: Vec<Row>,
    next: Vec<Row>,
    visible: Vec<i64>,
    contains_newest: bool,
    expected: Vec<Event>,
    arrivals: Option<Vec<i64>>,
}

impl Scenario {
    fn new(name: &'static str, previous: Vec<Row>, next: Vec<Row>, expected: Vec<Event>) -> Self {
        Self { name, previous, next, visible: vec![100, 99, 98, 97], contains_newest: true, expected, arrivals: None }
    }

    fn visible(mut self, v: Vec<i64>) -> Self {
        self.visible = v;
        self
    }

    fn contains_newest(mut self, c: bool) -> Self {
        self.contains_newest = c;
        self
    }

    fn arrivals(mut self, a: Vec<i64>) -> Self {
        self.arrivals = Some(a);
        self
    }
}

fn build_scenarios() -> Vec<Scenario> {
    let base = history(100, 12);
    let mut cases = Vec::new();
    cases.push(Scenario::new("incoming at the bottom", base.clone(), cat(&[&[inc(101)], &base]), vec![Event::AppendedAtBottom(vec![101], HistoryRowDirection::Incoming)]).arrivals(vec![101]));
    cases.push(Scenario::new("two incoming in one update", base.clone(), cat(&[&[inc(102), inc(101)], &base]), vec![Event::AppendedAtBottom(vec![102, 101], HistoryRowDirection::Incoming)]).arrivals(vec![102, 101]));
    cases.push(Scenario::new("own send local echo", base.clone(), cat(&[&[outgoing(5001, HistoryRowDelivery::Sending, 40.0, None)], &base]), vec![Event::OwnSendStarted(vec![5001])]).arrivals(vec![5001]));
    cases.push(Scenario::new("outgoing from another device", base.clone(), cat(&[&[outgoing(101, HistoryRowDelivery::Sent, 40.0, None)], &base]), vec![Event::AppendedAtBottom(vec![101], HistoryRowDirection::Outgoing)]).arrivals(vec![101]));
    cases.push(Scenario::new("own send completes in place", cat(&[&[outgoing(5001, HistoryRowDelivery::Sending, 40.0, None)], &base]), cat(&[&[outgoing(5001, HistoryRowDelivery::Sent, 40.0, None)], &base]), vec![Event::OwnSendCompleted(vec![5001])]).arrivals(vec![]));
    cases.push(Scenario::new("own send fails", cat(&[&[outgoing(5001, HistoryRowDelivery::Sending, 40.0, None)], &base]), cat(&[&[outgoing(5001, HistoryRowDelivery::Failed, 40.0, None)], &base]), vec![Event::OwnSendFailed(vec![5001])]).arrivals(vec![]));
    cases.push(Scenario::new("local id swaps to the server id", cat(&[&[outgoing(5001, HistoryRowDelivery::Sending, 40.0, None)], &base]), cat(&[&[outgoing(101, HistoryRowDelivery::Sent, 40.0, Some(5001))], &base]), vec![Event::OwnSendCompleted(vec![101])]).arrivals(vec![]));
    cases.push(Scenario::new("local id swap that also grows", cat(&[&[outgoing(5001, HistoryRowDelivery::Sending, 40.0, None)], &base]), cat(&[&[outgoing(101, HistoryRowDelivery::Sent, 60.0, Some(5001))], &base]), vec![Event::OwnSendCompleted(vec![101]), Event::Resized(101, HistoryChangeLocation::Below)]).arrivals(vec![]));
    cases.push(Scenario::new("send while an incoming arrives", base.clone(), cat(&[&[inc(102), outgoing(5001, HistoryRowDelivery::Sending, 40.0, None)], &base]), vec![Event::OwnSendStarted(vec![5001]), Event::AppendedAtBottom(vec![102], HistoryRowDirection::Incoming)]).arrivals(vec![5001, 102]));
    cases.push(Scenario::new("send completes while an incoming arrives", cat(&[&[outgoing(5001, HistoryRowDelivery::Sending, 40.0, None)], &base]), cat(&[&[inc(102), outgoing(101, HistoryRowDelivery::Sent, 40.0, Some(5001))], &base]), vec![Event::AppendedAtBottom(vec![102], HistoryRowDirection::Incoming), Event::OwnSendCompleted(vec![101])]).arrivals(vec![102]));
    let without_98: Vec<Row> = base.iter().filter(|r| r.id != 98).cloned().collect();
    cases.push(Scenario::new("delete on screen plus insert at the bottom", base.clone(), cat(&[&[inc(101)], &without_98]), vec![Event::AppendedAtBottom(vec![101], HistoryRowDirection::Incoming), Event::Deleted(vec![98], HistoryChangeLocation::Visible)]).arrivals(vec![101]));
    cases.push(Scenario::new("delete above the viewport", base.clone(), base.iter().filter(|r| r.id != 92).cloned().collect(), vec![Event::Deleted(vec![92], HistoryChangeLocation::Above)]));
    cases.push(Scenario::new("delete below the viewport", base.clone(), base.iter().filter(|r| r.id != 100).cloned().collect(), vec![Event::Deleted(vec![100], HistoryChangeLocation::Below)]).visible(vec![97, 96, 95]));
    let h88 = history(88, 3);
    cases.push(Scenario::new("older page while following", base.clone(), cat(&[&[inc(101)], &base, &h88]), vec![Event::AppendedAtBottom(vec![101], HistoryRowDirection::Incoming), Event::InsertedAbove(vec![88, 87, 86])]).arrivals(vec![101]));
    let h103 = history(103, 3);
    cases.push(Scenario::new("newer page when the window lacks the newest", base.clone(), cat(&[&h103, &base]), vec![Event::InsertedBelow(vec![103, 102, 101])]).contains_newest(false).arrivals(vec![]));
    cases.push(Scenario::new("late message in the middle on screen", base.clone(), cat(&[&base[0..2], &[inc(1099)], &base[2..]]), vec![Event::Inserted(vec![1099], HistoryChangeLocation::Visible)]));
    cases.push(Scenario::new("late message in the middle above", base.clone(), cat(&[&base[0..8], &[inc(1093)], &base[8..]]), vec![Event::Inserted(vec![1093], HistoryChangeLocation::Above)]));
    cases.push(Scenario::new("edit that grows", base.clone(), cat(&[&[incoming(100, 80.0, None, 1, 0)], &base[1..]]), vec![Event::Edited(100, HistoryChangeLocation::Visible)]));
    cases.push(Scenario::new("resize without an edit", base.clone(), cat(&[&[incoming(100, 70.0, None, 0, 0)], &base[1..]]), vec![Event::Resized(100, HistoryChangeLocation::Visible)]));
    cases.push(Scenario::new("reaction without a height change", base.clone(), cat(&[&[incoming(100, 40.0, None, 0, 3)], &base[1..]]), vec![Event::AttributesChanged(100, HistoryChangeLocation::Visible)]));
    cases.push(Scenario::new("views off screen", base.clone(), cat(&[&base[0..9], &[incoming(91, 40.0, None, 0, 9)], &base[10..]]), vec![Event::AttributesChanged(91, HistoryChangeLocation::Above)]));
    cases.push(Scenario::new("placeholder turns real", cat(&[&[placeholder(9001, 40.0)], &base]), cat(&[&[inc(101)], &base]), vec![Event::Replaced { old: 9001, new: 101, location: HistoryChangeLocation::Below }]).arrivals(vec![]));
    cases.push(Scenario::new("live draft turns into the final message", cat(&[&[placeholder(9001, 40.0)], &base]), cat(&[&[incoming(101, 52.0, None, 0, 0)], &base]), vec![Event::Replaced { old: 9001, new: 101, location: HistoryChangeLocation::Visible }]).visible(vec![9001, 100, 99, 98]).arrivals(vec![]));
    cases.push(Scenario::new("new day header with the arrival", cat(&[&[date_header(-1)], &base]), cat(&[&[inc(101), date_header(-2), date_header(-1)], &base]), vec![Event::AppendedAtBottom(vec![101], HistoryRowDirection::Incoming), Event::DateHeaderChanged { removed: vec![], inserted: vec![-2] }]).arrivals(vec![101]));
    cases.push(Scenario::new("date header replaced", cat(&[&[inc(101), date_header(-1)], &base]), cat(&[&[inc(101), date_header(-2)], &base]), vec![Event::DateHeaderChanged { removed: vec![-1], inserted: vec![-2] }]).visible(vec![101, -1, 100]));
    cases.push(Scenario::new("arrival above trailing accessory rows", cat(&[&[accessory(-10), accessory(-11)], &base]), cat(&[&[accessory(-10), accessory(-11), inc(101)], &base]), vec![Event::AppendedAtBottom(vec![101], HistoryRowDirection::Incoming)]).arrivals(vec![101]));
    cases.push(Scenario::new("unread separator at the live edge is not an arrival", base.clone(), cat(&[&[separator(-5)], &base]), vec![Event::Inserted(vec![-5], HistoryChangeLocation::Visible)]).arrivals(vec![]));
    cases.push(Scenario::new("real messages still arrive alongside an unread separator", base.clone(), cat(&[&[inc(102), outgoing(101, HistoryRowDelivery::Sending, 40.0, None), separator(-5)], &base]), vec![Event::OwnSendStarted(vec![101]), Event::AppendedAtBottom(vec![102], HistoryRowDirection::Incoming), Event::Inserted(vec![-5], HistoryChangeLocation::Visible)]).arrivals(vec![101, 102]));
    cases.push(Scenario::new("arrival after a service row", cat(&[&[service(100)], &base[1..]]), cat(&[&[inc(101), service(100)], &base[1..]]), vec![Event::AppendedAtBottom(vec![101], HistoryRowDirection::Incoming)]).arrivals(vec![101]));
    cases.push(Scenario::new("album splits into messages", cat(&[&[incoming(7000, 200.0, Some(7), 0, 0)], &base]), cat(&[&[incoming(7002, 100.0, Some(7), 0, 0), incoming(7001, 100.0, Some(7), 0, 0)], &base]), vec![Event::Regrouped { removed: vec![7000], inserted: vec![7002, 7001], location: HistoryChangeLocation::Visible }]).visible(vec![7000, 100, 99]).arrivals(vec![]));
    cases.push(Scenario::new(
        "interleaved albums retain group and member order around a draft",
        cat(&[&[incoming(710, 40.0, Some(7), 0, 0), placeholder(900, 40.0), incoming(810, 40.0, Some(8), 0, 0), incoming(712, 40.0, Some(7), 0, 0), incoming(812, 40.0, Some(8), 0, 0)], &base]),
        cat(&[&[incoming(811, 40.0, Some(8), 0, 0), incoming(713, 40.0, Some(7), 0, 0), incoming(714, 40.0, Some(7), 0, 0), incoming(815, 40.0, Some(8), 0, 0), incoming(816, 40.0, Some(8), 0, 0)], &base]),
        vec![Event::Replaced { old: 900, new: 811, location: HistoryChangeLocation::Below }, Event::Regrouped { removed: vec![710, 810, 712, 812], inserted: vec![713, 714, 815, 816], location: HistoryChangeLocation::Below }],
    ).arrivals(vec![]));
    cases.push(Scenario::new(
        "a draft can consume an album's only replacement",
        cat(&[&[placeholder(900, 40.0), incoming(710, 40.0, Some(7), 0, 0), incoming(711, 40.0, Some(7), 0, 0), incoming(810, 40.0, Some(8), 0, 0)], &base]),
        cat(&[&[incoming(712, 40.0, Some(7), 0, 0), incoming(811, 40.0, Some(8), 0, 0)], &base]),
        vec![Event::Replaced { old: 900, new: 712, location: HistoryChangeLocation::Below }, Event::Regrouped { removed: vec![810], inserted: vec![811], location: HistoryChangeLocation::Below }, Event::Deleted(vec![710, 711], HistoryChangeLocation::Below)],
    ).arrivals(vec![]));
    let idx_prev: Vec<Row> = (0..36i64).map(|i| incoming(700 + i, 40.0, Some(i), 0, 0)).collect();
    let idx_next: Vec<Row> = (0..72i64).rev().map(|i| incoming(800 + i, 40.0, Some(i % 36), 0, 0)).collect();
    let idx_ins: Vec<i64> = (0..36i64).flat_map(|i| [836 + i, 800 + i]).collect();
    cases.push(Scenario::new("indexed albums keep first-old-key and next-member order", cat(&[&idx_prev, &base]), cat(&[&idx_next, &base]), vec![Event::Regrouped { removed: (700..736).collect(), inserted: idx_ins, location: HistoryChangeLocation::Below }]).arrivals(vec![]));
    let idx2_prev_head: Vec<Row> = (0..8i64).map(|i| incoming(700 + i, 40.0, Some(i), 0, 0)).collect();
    let idx2_next_body: Vec<Row> = (0..64i64).map(|i| incoming(800 + i, 40.0, Some(i / 8), 0, 0)).collect();
    let mut idx2_exp_ins: Vec<i64> = (800..864).collect();
    idx2_exp_ins.push(881);
    cases.push(Scenario::new(
        "indexed albums skip a row a draft took and delete an album with no replacement",
        cat(&[&idx2_prev_head, &[placeholder(900, 40.0), incoming(708, 40.0, Some(8), 0, 0), incoming(709, 40.0, Some(9), 0, 0)], &base]),
        cat(&[&[incoming(880, 40.0, Some(8), 0, 0), incoming(881, 40.0, Some(8), 0, 0)], &idx2_next_body, &base]),
        vec![Event::Replaced { old: 900, new: 880, location: HistoryChangeLocation::Below }, Event::Regrouped { removed: (700..=708).collect(), inserted: idx2_exp_ins, location: HistoryChangeLocation::Below }, Event::Deleted(vec![709], HistoryChangeLocation::Below)],
    ).arrivals(vec![]));
    cases.push(Scenario::new("album gains a member in place", cat(&[&[incoming(7000, 200.0, Some(7), 0, 0)], &base]), cat(&[&[incoming(7000, 300.0, Some(7), 1, 0)], &base]), vec![Event::Edited(7000, HistoryChangeLocation::Visible)]).visible(vec![7000, 100, 99]));
    cases.push(Scenario::new("a sent message moves past a newer one", cat(&[&[outgoing(101, HistoryRowDelivery::Sent, 40.0, None), inc(102)], &base]), cat(&[&[inc(102), outgoing(101, HistoryRowDelivery::Sent, 40.0, None)], &base]), vec![Event::Moved(vec![101])]).visible(vec![101, 102, 100]));
    cases.push(Scenario::new("unread separator removed on screen", cat(&[&[inc(101), separator(-5)], &base]), cat(&[&[inc(101)], &base]), vec![Event::Deleted(vec![-5], HistoryChangeLocation::Visible)]).visible(vec![101, -5, 100]));
    cases.push(Scenario::new("window replaced by a jump", base.clone(), history(500, 10), vec![Event::WindowReplaced { removed: 12, inserted: 10 }]));
    cases.push(Scenario::new("opening from empty", vec![], base.clone(), vec![Event::WindowReplaced { removed: 0, inserted: 12 }]));
    cases.push(Scenario::new("nothing changed", base.clone(), base.clone(), vec![]));
    let acc_list: Vec<Row> = (0..6i64).map(|i| accessory(100 - i)).collect();
    cases.push(Scenario::new("a list of accessory rows still has edges", acc_list.clone(), cat(&[&[accessory(101)], &acc_list, &[accessory(10)]]), vec![Event::AppendedAtBottom(vec![101], HistoryRowDirection::Incoming), Event::InsertedAbove(vec![10])]).visible(vec![100, 99]).arrivals(vec![101]));
    cases
}

#[test]
fn testScenariosClassifyDeterministicallyAndReportEachDiffOnce() {
    for scenario in build_scenarios() {
        let changes = classify(&scenario.previous, &scenario.next, &scenario.visible, true, scenario.contains_newest);
        assert_eq!(changes.events, scenario.expected, "{}", scenario.name);
        if let Some(arrivals) = &scenario.arrivals {
            assert_eq!(&changes.arrivals, arrivals, "{}", scenario.name);
        }
        assert_eq!(classify(&scenario.previous, &scenario.next, &scenario.visible, true, scenario.contains_newest).events, changes.events, "{}", scenario.name);
        if matches!(changes.events.first(), Some(Event::WindowReplaced { .. })) {
            continue;
        }
        let next_ids: HashSet<i64> = scenario.next.iter().map(|r| r.id).collect();
        let mut reported: Vec<i64> = Vec::new();
        for event in &changes.events {
            match event {
                Event::AppendedAtBottom(ids, _)
                | Event::OwnSendStarted(ids)
                | Event::InsertedAbove(ids)
                | Event::InsertedBelow(ids)
                | Event::Inserted(ids, _)
                | Event::Deleted(ids, _) => reported.extend_from_slice(ids),
                Event::DateHeaderChanged { removed, inserted } | Event::Regrouped { removed, inserted, .. } => {
                    reported.extend_from_slice(removed);
                    reported.extend_from_slice(inserted);
                }
                Event::Replaced { old, new, .. } => {
                    reported.push(*old);
                    reported.push(*new);
                }
                Event::OwnSendCompleted(ids) => {
                    for &id in ids {
                        if let Some(old) = scenario.next.iter().find(|r| r.id == id).and_then(|r| r.replaces) {
                            if !next_ids.contains(&old) {
                                reported.push(old);
                                reported.push(id);
                            }
                        }
                    }
                }
                _ => {}
            }
        }
        let prev_ids: HashSet<i64> = scenario.previous.iter().map(|r| r.id).collect();
        let sym_diff: HashSet<i64> = prev_ids.symmetric_difference(&next_ids).copied().collect();
        let rep_set: HashSet<i64> = reported.iter().copied().collect();
        assert_eq!(rep_set, sym_diff, "{}", scenario.name);
        assert_eq!(reported.len(), rep_set.len(), "{}", scenario.name);
    }
}

#[test]
fn testDirectMatchesDeliveryTransitionsAndSpecializedEdgeCases() {
    let priority = classify(
        &[inc(4), outgoing(3, HistoryRowDelivery::Sending, 40.0, None), outgoing(2, HistoryRowDelivery::Sending, 40.0, None), inc(1)],
        &[outgoing(5, HistoryRowDelivery::Sent, 40.0, Some(3)), outgoing(3, HistoryRowDelivery::Sent, 40.0, Some(2)), outgoing(6, HistoryRowDelivery::Failed, 40.0, Some(2)), inc(1)],
        &[4, 3],
        true,
        true,
    );
    assert_eq!(priority.common_count, 3);
    assert_eq!(
        priority.events,
        vec![
            Event::AppendedAtBottom(vec![5], HistoryRowDirection::Outgoing),
            Event::OwnSendCompleted(vec![3]),
            Event::OwnSendFailed(vec![6]),
            Event::Deleted(vec![4], HistoryChangeLocation::Visible),
        ]
    );

    let repeated = classify(
        &[inc(2), incoming(2, 50.0, None, 0, 0), inc(1)],
        &[incoming(2, 50.0, None, 0, 0), inc(2), inc(1)],
        &[2],
        true,
        true,
    );
    assert_eq!(repeated.common_count, 2);
    assert_eq!(repeated.events, vec![Event::Inserted(vec![2], HistoryChangeLocation::Visible), Event::Deleted(vec![2], HistoryChangeLocation::Visible)]);

    let delivery_cases: [(HistoryRowDelivery, Option<Event>, Option<Event>); 4] = [
        (HistoryRowDelivery::None, None, Some(Event::OwnSendCompleted(vec![3]))),
        (HistoryRowDelivery::Sending, None, Some(Event::Replaced { old: 2, new: 3, location: HistoryChangeLocation::Visible })),
        (HistoryRowDelivery::Sent, Some(Event::OwnSendCompleted(vec![2])), Some(Event::OwnSendCompleted(vec![3]))),
        (HistoryRowDelivery::Failed, Some(Event::OwnSendFailed(vec![2])), Some(Event::OwnSendFailed(vec![3]))),
    ];
    for (delivery, same_id, replacement) in delivery_cases {
        for (row, expected) in [(outgoing(2, delivery, 40.0, None), same_id), (outgoing(3, delivery, 40.0, Some(2)), replacement)] {
            let result = classify(&[outgoing(2, HistoryRowDelivery::Sending, 40.0, None), inc(1)], &[row, inc(1)], &[2, 1], true, true);
            assert_eq!(result.events, expected.map_or_else(Vec::new, |e| vec![e]));
            assert_eq!(result.common_count, 2);
            assert!(result.arrivals.is_empty());
        }
    }

    let base = history(100, 12);
    let mut all_attrs = base.clone();
    for r in &mut all_attrs {
        r.attribute_revision = 1;
    }
    assert_eq!(
        HistoryChangeClassifier::classify(&base, &all_attrs, &HistoryChangeViewport::new([96, 94].into_iter().collect(), None, false, true)).events,
        vec![
            Event::AttributesChanged(100, HistoryChangeLocation::Below),
            Event::AttributesChanged(99, HistoryChangeLocation::Below),
            Event::AttributesChanged(98, HistoryChangeLocation::Below),
            Event::AttributesChanged(97, HistoryChangeLocation::Below),
            Event::AttributesChanged(96, HistoryChangeLocation::Visible),
            Event::AttributesChanged(95, HistoryChangeLocation::Visible),
            Event::AttributesChanged(94, HistoryChangeLocation::Visible),
            Event::AttributesChanged(93, HistoryChangeLocation::Above),
            Event::AttributesChanged(92, HistoryChangeLocation::Above),
            Event::AttributesChanged(91, HistoryChangeLocation::Above),
            Event::AttributesChanged(90, HistoryChangeLocation::Above),
            Event::AttributesChanged(89, HistoryChangeLocation::Above),
        ]
    );
    let anchor_next = cat(&[&[incoming(100, 40.0, None, 0, 1)], &base[1..9], &[incoming(91, 40.0, None, 0, 1)], &base[10..]]);
    assert_eq!(
        HistoryChangeClassifier::classify(&base, &anchor_next, &HistoryChangeViewport::new(HashSet::new(), Some(95), false, true)).events,
        vec![Event::AttributesChanged(100, HistoryChangeLocation::Below), Event::AttributesChanged(91, HistoryChangeLocation::Above)]
    );
    assert_eq!(
        HistoryChangeClassifier::classify(
            &[incoming(50, 40.0, None, 0, 0), incoming(49, 40.0, None, 0, 0), incoming(50, 60.0, None, 0, 0), incoming(48, 40.0, None, 0, 0)],
            &[incoming(49, 40.0, None, 0, 0), incoming(50, 60.0, None, 0, 0), incoming(48, 40.0, None, 0, 0)],
            &HistoryChangeViewport::new([50].into_iter().collect(), None, false, true),
        )
        .events,
        vec![Event::Deleted(vec![50], HistoryChangeLocation::Visible)]
    );
    let mixed = HistoryChangeClassifier::classify(
        &[accessory(-1), inc(10), inc(9), accessory(-2)],
        &[accessory(-1), inc(11), inc(10), inc(9), inc(8), accessory(-2)],
        &HistoryChangeViewport::new([10, 9].into_iter().collect(), None, true, true),
    );
    assert_eq!(mixed.events, vec![Event::AppendedAtBottom(vec![11], HistoryRowDirection::Incoming), Event::InsertedAbove(vec![8])]);
    assert_eq!(mixed.arrivals, vec![11]);
    let grouped = HistoryChangeClassifier::classify(
        &[placeholder(900, 40.0), incoming(700, 40.0, Some(7), 0, 0), incoming(701, 40.0, Some(7), 0, 0), inc(10)],
        &[inc(901), date_header(-1), incoming(702, 40.0, Some(7), 0, 0), inc(10)],
        &HistoryChangeViewport::new([700, 10].into_iter().collect(), None, false, true),
    );
    assert_eq!(
        grouped.events,
        vec![
            Event::Replaced { old: 900, new: 901, location: HistoryChangeLocation::Below },
            Event::Regrouped { removed: vec![700, 701], inserted: vec![702], location: HistoryChangeLocation::Visible },
            Event::DateHeaderChanged { removed: vec![], inserted: vec![-1] },
        ]
    );
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
enum StableId {
    Message(usize),
}

#[test]
fn testLargeHistoryAndAnyHashableIds() {
    let count = 1_000usize;
    let previous: Vec<HistoryChangeRow<StableId>> = (0..count)
        .map(|i| {
            let mut r = HistoryChangeRow::new(StableId::Message(i));
            r.direction = HistoryRowDirection::Incoming;
            r.height = 40.0;
            r
        })
        .collect();
    let viewport = HistoryChangeViewport::new(previous.iter().take(20).map(|r| r.id).collect(), None, true, true);
    let mut edited = previous.clone();
    edited[10].content_revision = 1;
    edited[count - 1].height = 42.0;
    let mut arrival = HistoryChangeRow::new(StableId::Message(count));
    arrival.direction = HistoryRowDirection::Incoming;
    arrival.height = 40.0;
    let mut with_arrival = Vec::with_capacity(count + 1);
    with_arrival.push(arrival.clone());
    with_arrival.extend_from_slice(&previous);
    let cases: Vec<(Vec<HistoryChangeRow<StableId>>, Vec<HistoryChangeEvent<StableId>>)> = vec![
        (edited, vec![HistoryChangeEvent::Edited(StableId::Message(10), HistoryChangeLocation::Visible), HistoryChangeEvent::Resized(StableId::Message(count - 1), HistoryChangeLocation::Above)]),
        (with_arrival, vec![HistoryChangeEvent::AppendedAtBottom(vec![StableId::Message(count)], HistoryRowDirection::Incoming)]),
        (vec![], vec![HistoryChangeEvent::WindowReplaced { removed: count, inserted: 0 }]),
    ];
    for (next, expected) in cases {
        let result = HistoryChangeClassifier::classify(&previous, &next, &viewport);
        assert_eq!(result.events, expected);
        assert_eq!(result.common_count, if next.is_empty() { 0 } else { count });
        assert_eq!(result.arrivals, if next.len() > count { vec![arrival.id] } else { vec![] });
    }

    let big_prev = history(20_000, 10_000);
    let mut big_next = cat(&[&[inc(20_001), outgoing(90_000, HistoryRowDelivery::Sending, 40.0, None)], &big_prev]);
    big_next.retain(|r| r.id != 19_500 && r.id != 15_000);
    let id100 = big_next[100].id;
    big_next[100] = incoming(id100, 80.0, None, 1, 0);
    let id4000 = big_next[4_000].id;
    big_next[4_000] = incoming(id4000, 40.0, None, 0, 2);
    let big_visible: HashSet<i64> = big_prev[0..20].iter().map(|r| r.id).collect();
    let big_viewport = HistoryChangeViewport::new(big_visible.clone(), None, true, true);
    let changes = HistoryChangeClassifier::classify(&big_prev, &big_next, &big_viewport);
    assert_eq!(changes.arrivals, vec![90_000, 20_001]);
    assert!(changes.events.contains(&Event::Deleted(vec![19_500, 15_000], HistoryChangeLocation::Above)));
    assert!(changes.events.contains(&Event::Edited(id100, HistoryChangeLocation::Above)));

    let filtered: Vec<Row> = big_prev.iter().filter(|r| r.id != 19_990).cloned().collect();
    let plan_changes = HistoryChangeClassifier::classify(&big_prev, &cat(&[&[inc(20_001)], &filtered]), &big_viewport);
    let ctx = HistoryMotionContext::new(
        HistoryMotionSuppression::None,
        true,
        true,
        12.0,
        |id: &i64| big_visible.contains(id) || *id == 20_001,
        |_: &i64| 40.0,
    );
    let plan = HistoryMotionPlanner::plan(&plan_changes, &big_viewport, &ctx);
    assert!(plan.follows);
    assert_eq!(plan.exit, [19_990].into_iter().collect());
}
