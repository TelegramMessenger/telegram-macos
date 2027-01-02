mod replay;

use telegram_broadcast_timeline::{
    BitrateKey, Format, PART_DURATION_MS, Quality,
    player::{Event, Look, Order, Part, Player, Slow},
};

const FULL: BitrateKey = BitrateKey::Unified(Quality::Full);

struct Live {
    player: Player,
    look: Look,
    loads: Vec<(u64, Part)>,
    timers: Vec<(u64, f64)>,
}

impl Live {
    fn new(format: Format) -> Self {
        let look = Look { now: 100.0, answer: 0.1, ..Look::default() };
        Self { player: Player::new(format), look, loads: Vec::new(), timers: Vec::new() }
    }

    fn started(format: Format, reported_ms: i64) -> Self {
        let mut live = Self::new(format);
        assert_eq!(live.tell(Event::Start), [Order::AskEdge]);
        live.tell(Event::Edge { reported_ms: Some(reported_ms) });
        live
    }

    fn tell(&mut self, event: Event) -> Vec<Order> {
        let mut orders = vec![self.player.step(event, self.look)];
        while let Some(order) = orders.last().filter(|order| **order != Order::Rest) {
            match *order {
                Order::Load { id, part } => self.loads.push((id, part)),
                Order::Wait { id, seconds } => self.timers.push((id, seconds)),
                Order::Cancel { id } => {
                    self.loads.retain(|load| load.0 != id);
                    self.timers.retain(|timer| timer.0 != id);
                }
                _ => {}
            }
            assert!(orders.len() < 1000);
            orders.push(self.player.step(Event::Continue { quality: None }, self.look));
        }
        orders.pop();
        orders
    }

    fn channels(&mut self, channels: &[(Quality, Quality)]) -> Vec<Order> {
        for &(min, max) in channels {
            self.tell(Event::Channel { name: 0, min, max });
        }
        self.tell(Event::Channels)
    }

    fn take(&mut self, timestamp_ms: i64, is_sound: bool) -> u64 {
        let wanted = |part: &Part| part.timestamp_ms == timestamp_ms && (part.level == BitrateKey::Audio) == is_sound;
        let at = self.loads.iter().position(|(_, part)| wanted(part)).expect("a load");
        self.loads.remove(at).0
    }

    fn bring(&mut self, timestamp_ms: i64, is_sound: bool) -> Vec<Order> {
        let id = self.take(timestamp_ms, is_sound);
        if is_sound {
            self.tell(Event::Speaker { name: 0, channel: 7 });
        }
        self.tell(Event::Loaded { id, bytes: 1000, charged: 0.1, audio_duration_ms: Some(1000) })
    }

    fn asked(&self) -> Vec<i64> {
        self.loads.iter().map(|(_, part)| part.timestamp_ms).collect()
    }

    fn loaded(&mut self, charged: f64) -> Vec<Order> {
        let (id, _) = self.loads.remove(0);
        self.tell(Event::Loaded { id, bytes: 1000, charged, audio_duration_ms: Some(1000) })
    }

    fn fire(&mut self, seconds: f64) -> Vec<Order> {
        let at = self.timers.iter().position(|timer| (timer.1 - seconds).abs() < 1e-6).expect("a timer");
        let (id, _) = self.timers.remove(at);
        self.look.now += seconds;
        self.tell(Event::Timer { id })
    }
}

fn plays(orders: &[Order]) -> bool {
    orders.iter().any(|order| matches!(order, Order::Play { .. } | Order::Seek { .. }))
}

fn delivers(orders: &[Order]) -> usize {
    orders.iter().filter(|order| **order == Order::Deliver).count()
}

fn sampled(orders: &[Order]) -> Vec<(f64, bool)> {
    let sample = |order: &Order| match order {
        Order::Sample { seconds, was_idle, .. } => Some((*seconds, *was_idle)),
        _ => None,
    };
    orders.iter().filter_map(sample).collect()
}

fn answered(orders: &[Order]) -> Vec<f64> {
    orders.iter().filter_map(|order| if let Order::Answered { ms } = order { Some(*ms) } else { None }).collect()
}

fn slow(orders: &[Order]) -> Vec<Slow> {
    orders.iter().filter_map(|order| if let Order::Slow(slow) = order { Some(*slow) } else { None }).collect()
}

#[test]
fn orders_recorded_from_the_swift_of_the_app() {
    let (count, different) = replay::replay(include_str!("player.txt"));
    assert!(different.is_empty(), "{different:#?}");
    assert!(count >= 60);
}

#[test]
fn a_part_lasts_one_second() {
    assert_eq!(PART_DURATION_MS, 1000);
    let mut live = Live::started(Format::Listener, 100_000);
    assert_eq!(live.asked(), [97_000, 98_000]);
    live.loaded(0.1);
    let orders = live.loaded(0.1);
    assert!(orders.contains(&Order::Play { timestamp_ms: 98_000, host_time: 101.0, offset_ms: 0 }), "{orders:?}");
}

#[test]
fn a_part_is_asked_only_when_it_is_whole() {
    for (edge_ms, asked, wait) in
        [(100_000, vec![99_000], 1.0), (99_999, vec![], 0.001), (100_001, vec![99_000], 0.999)]
    {
        let mut live = Live::started(Format::Listener, edge_ms);
        while live.loads.first().is_some_and(|(_, part)| part.timestamp_ms < 99_000) {
            live.loaded(0.1);
        }
        assert_eq!(live.asked(), asked, "{edge_ms}");
        assert!(live.timers.iter().any(|(_, seconds)| (seconds - wait).abs() < 1e-9), "{edge_ms}: {:?}", live.timers);
    }
}

#[test]
fn a_rejoin_past_thirty_seconds_starts_again_at_the_edge() {
    for (away, first) in [(28.0, 98_000), (28.001, 125_000)] {
        let mut live = Live::started(Format::Listener, 100_000);
        live.loaded(0.1);
        let (id, _) = live.loads.remove(0);
        assert_eq!(live.tell(Event::Rejoin { id }).last(), Some(&Order::Rejoin));
        live.look.now += away;
        live.tell(Event::Rejoined);
        assert_eq!(live.asked()[0], first, "{away}");
    }
}

#[test]
fn a_stall_adds_at_most_one_part_of_delay() {
    let stalls = [(0, 197_000), (1, 196_000), (2, 196_000), (5, 196_000)];
    for (stalls, first, reported_ms) in
        stalls.into_iter().flat_map(|(stalls, first)| [(stalls, first, 199_000), (stalls, first, 199_999)])
    {
        let mut live = Live::started(Format::Unified, 99_000);
        live.loaded(0.1);
        live.loaded(0.1);
        for _ in 0..stalls {
            live.tell(Event::Playback { position_ms: 98_500, is_playing: true });
            live.tell(Event::Playback { position_ms: 98_500, is_playing: false });
        }
        let (id, _) = live.loads.remove(0);
        assert_eq!(live.tell(Event::Resync { id, server_time: 0.0 }), [Order::AskEdge]);
        live.tell(Event::Edge { reported_ms: Some(reported_ms) });
        assert_eq!(live.asked()[0], first, "{stalls}, {reported_ms}");
    }
}

#[test]
fn two_seconds_load_at_once() {
    let mut live = Live::started(Format::Unified, 199_000);
    assert_eq!(live.asked(), [197_000, 198_000]);
    live.loaded(0.1);
    assert_eq!(live.asked(), [198_000, 199_000]);
}

#[test]
fn loading_stops_thirty_seconds_ahead() {
    let mut live = Live::started(Format::Unified, 99_000);
    while let Some((_, part)) = live.loads.first().copied() {
        live.loaded(0.1);
        live.look.now += 1.0;
        live.tell(Event::Playback { position_ms: 97_000, is_playing: true });
        assert!(part.timestamp_ms < 127_000);
    }
    live.tell(Event::Playback { position_ms: 97_001, is_playing: true });
    assert_eq!(live.asked(), [127_000]);
    live.loaded(0.1);
    live.tell(Event::Playback { position_ms: 98_000, is_playing: true });
    assert_eq!(live.asked(), []);
}

#[test]
fn a_listener_starts_with_one_second() {
    for (edge_ms, seconds) in [(100_000, 1), (100_001, 2), (100_999, 2)] {
        let mut live = Live::started(Format::Listener, edge_ms);
        let played = (1..4).find(|_| plays(&live.loaded(0.1)));
        assert_eq!(played, Some(seconds), "{edge_ms}");
    }
}

#[test]
fn a_listener_goes_on_with_two_seconds() {
    let mut live = Live::started(Format::Listener, 100_000);
    live.loaded(0.1);
    live.fire(1.0);
    assert!(!plays(&live.loaded(0.1)));
    assert!(plays(&live.loaded(0.1)));
}

#[test]
fn a_stream_starts_with_two_seconds() {
    for (reported_ms, seconds) in [(99_000, 2), (99_001, 3), (98_999, 3)] {
        let mut live = Live::started(Format::Unified, reported_ms);
        live.look.now += 10.0;
        let played = (1..5).find(|_| plays(&live.loaded(0.1)));
        assert_eq!(played, Some(seconds), "{reported_ms}");
    }
}

#[test]
fn a_stream_goes_on_with_two_seconds() {
    for (position_ms, given) in [(99_000, 2), (99_001, 0)] {
        let mut live = Live::started(Format::Unified, 99_000);
        live.look.now += 10.0;
        live.loaded(0.1);
        live.loaded(0.1);
        live.tell(Event::Playback { position_ms: 98_900, is_playing: true });
        live.tell(Event::Playback { position_ms, is_playing: false });
        assert_eq!(delivers(&live.loaded(0.1)), 0, "{position_ms}");
        assert_eq!(delivers(&live.loaded(0.1)), given, "{position_ms}");
    }
}

#[test]
fn a_part_that_is_not_ready_is_asked_again_after_a_tenth() {
    let mut live = Live::started(Format::Unified, 99_000);
    for _ in 0..1000 {
        let (id, part) = live.loads.remove(0);
        let mut orders = live.tell(Event::NotReady { id });
        orders.retain(|order| !matches!(order, Order::Answered { .. }));
        assert_eq!(orders, [Order::Wait { id, seconds: 0.1 }]);
        assert_eq!(live.fire(0.1), [Order::Load { id, part }]);
        live.loads.rotate_right(1);
    }
}

#[test]
fn a_missing_edge_is_asked_again_after_a_second() {
    let mut live = Live::new(Format::Listener);
    live.tell(Event::Start);
    for reported_ms in [None, Some(0), Some(3000)].into_iter().cycle().take(1000) {
        assert!(matches!(live.tell(Event::Edge { reported_ms })[..], [Order::Wait { seconds: 1.0, .. }]));
        assert_eq!(live.fire(1.0), [Order::AskEdge]);
    }
    live.tell(Event::Edge { reported_ms: Some(3001) });
    assert_eq!(live.asked(), [0, 1000]);
}

#[test]
fn a_slow_load_is_looked_at_every_tenth() {
    let mut live = Live::started(Format::Unified, 99_000);
    live.look.estimate = Some(1_000_000.0);
    live.tell(Event::Playback { position_ms: 97_000, is_playing: true });
    for tenth in 1..20 {
        let looks = slow(&live.fire(0.1));
        assert_eq!(looks.len(), 1);
        assert!((looks[0].elapsed_ms - 100.0 * f64::from(tenth)).abs() < 1e-6, "{looks:?}");
        assert_eq!((looks[0].quality, looks[0].min, looks[0].max), (Quality::Full, Quality::Medium, Quality::Full));
    }
}

#[test]
fn a_lower_quality_takes_the_place_of_a_slow_load() {
    let mut live = Live::started(Format::Unified, 99_000);
    live.look.estimate = Some(1_000_000.0);
    live.tell(Event::Playback { position_ms: 97_000, is_playing: true });
    let (id, part) = live.loads[0];
    let (timer, _) = live.timers.remove(0);
    assert!(matches!(live.player.step(Event::Timer { id: timer }, live.look), Order::Slow(_)));
    let orders = live.tell(Event::Continue { quality: Some(Quality::Medium) });
    let medium = Part { level: BitrateKey::Unified(Quality::Medium), ..part };
    assert_eq!(part.level, FULL);
    assert_eq!(orders[0], Order::Cancel { id });
    assert!(matches!(orders[1], Order::Load { part, .. } if part == medium), "{orders:?}");
}

#[test]
fn sound_is_never_given_up() {
    let mut live = Live::new(Format::Listener);
    live.tell(Event::Name { place: 0 });
    live.channels(&[(Quality::Thumbnail, Quality::Full)]);
    live.tell(Event::Start);
    live.tell(Event::Edge { reported_ms: Some(100_000) });
    live.look.estimate = Some(1.0);
    live.loaded(0.1);
    for _ in 0..50 {
        live.look.now += 1.0;
        let (id, _) = *live.timers.iter().find(|(_, seconds)| *seconds == 0.1).expect("the watch");
        live.timers.retain(|timer| timer.0 != id);
        assert_eq!(slow(&live.tell(Event::Timer { id })), []);
    }
}

#[test]
fn a_stream_never_asks_for_a_thumbnail() {
    for (estimate, level) in [(None, Quality::Full), (Some(1.0), Quality::Medium), (Some(1e9), Quality::Full)] {
        let mut live = Live::new(Format::Unified);
        live.look.estimate = estimate;
        live.tell(Event::Start);
        live.tell(Event::Edge { reported_ms: Some(99_000) });
        assert!(live.loads.iter().all(|(_, part)| part.level == BitrateKey::Unified(level)), "{:?}", live.loads);
    }
}

#[test]
fn a_sample_is_what_its_parts_paid() {
    for (charged, was_idle) in [(0.0, true), (0.151, true), (1.0, false)] {
        let mut live = Live::started(Format::Unified, 99_000);
        let first = live.loaded(charged);
        let second = live.loaded(charged);
        assert_eq!(sampled(if was_idle { &first } else { &second }), [(charged, was_idle)]);
    }
}

#[test]
fn an_answer_without_a_part_is_an_answer_time() {
    let mut live = Live::started(Format::Unified, 99_000);
    live.look.now += 0.006;
    let (id, _) = live.loads.remove(0);
    let orders = live.tell(Event::NotReady { id });
    let [Order::Answered { ms }, Order::Wait { .. }] = orders[..] else { panic!("{orders:?}") };
    assert!((ms - 6.0).abs() < 1e-6, "{ms}");
    let (other, _) = live.loads.remove(0);
    assert_eq!(answered(&live.tell(Event::NotReady { id: other })), []);
}

#[test]
fn a_part_told_between_orders_waits_for_them() {
    let mut live = Live::started(Format::Listener, 100_000);
    let first = live.take(97_000, true);
    let event = Event::Loaded { id: first, bytes: 10, charged: 0.1, audio_duration_ms: Some(1000) };
    let order = live.player.step(event, live.look);
    assert!(matches!(order, Order::Sample { .. }));
    for told in [Event::Name { place: 0 }, Event::Speaker { name: 0, channel: 7 }] {
        assert_eq!(live.player.step(told, live.look), Order::Rest);
    }
    let rest = live.tell(Event::Continue { quality: None });
    assert_eq!(delivers(&rest), 1);
    assert!(plays(&rest));
}

#[test]
fn a_choice_may_cost_one_second_at_most() {
    for (estimate, quality) in [(3_859_650.0, Quality::Full), (3_859_640.0, Quality::Medium)] {
        let mut live = Live::new(Format::Unified);
        live.look.estimate = Some(estimate);
        live.tell(Event::Start);
        live.tell(Event::Edge { reported_ms: Some(99_000) });
        assert_eq!(live.loads[0].1.level, BitrateKey::Unified(quality), "{estimate}");
    }
}

#[test]
fn a_part_that_comes_after_the_stop_changes_nothing() {
    for format in [Format::Listener, Format::Unified] {
        let mut live = Live::started(format, 100_000);
        let loads = live.loads.clone();
        let orders = live.tell(Event::Stop);
        for (id, _) in &loads {
            assert!(orders.contains(&Order::Cancel { id: *id }), "{orders:?}");
        }
        for (id, _) in loads {
            assert_eq!(live.tell(Event::Loaded { id, bytes: 10, charged: 0.1, audio_duration_ms: Some(1000) }), []);
        }
        for event in [Event::Start, Event::Stop, Event::Rejoined, Event::Channels, Event::Edge { reported_ms: Some(1) }]
        {
            assert_eq!(live.tell(event), []);
        }
    }
}

#[test]
fn the_stop_throws_away_every_part_that_did_not_play() {
    let mut live = Live::started(Format::Listener, 100_000);
    live.loaded(0.1);
    live.loaded(0.1);
    let orders = live.tell(Event::Stop);
    let sound =
        |timestamp_ms| Order::Part { part: Part { timestamp_ms, level: BitrateKey::Audio, channel: 0 }, name: None };
    assert_eq!(orders[orders.len() - 3..], [sound(97_000), sound(98_000), Order::Discard]);
}

#[test]
fn a_choice_without_a_wait_comes_first() {
    for (estimate, quality) in [(3_859_650.0, Quality::Full), (3_859_640.0, Quality::Medium)] {
        let mut live = Live::started(Format::Unified, 99_000);
        live.look.estimate = Some(estimate);
        let (id, _) = live.loads.remove(0);
        live.tell(Event::Loaded { id, bytes: 412_500, charged: 0.1, audio_duration_ms: None });
        let part = Part { timestamp_ms: 99_000, level: BitrateKey::Unified(quality), channel: 0 };
        assert_eq!(live.loads[1].1, part, "{estimate}");
    }
}

#[test]
fn a_stream_asks_for_nothing_until_it_knows_the_edge_again() {
    let mut live = Live::started(Format::Unified, 99_000);
    let (id, _) = live.loads.remove(0);
    assert_eq!(live.tell(Event::Resync { id, server_time: 0.0 }).last(), Some(&Order::AskEdge));
    live.tell(Event::Playback { position_ms: 97_000, is_playing: true });
    assert_eq!(live.asked(), []);
    live.tell(Event::Edge { reported_ms: Some(99_000) });
    assert_eq!(live.asked(), [97_000, 98_000]);
}

#[test]
fn a_better_part_is_no_sample_of_another_network() {
    for (network, samples) in [(0, 1), (1, 0)] {
        let mut live = Live::new(Format::Listener);
        live.tell(Event::Name { place: 0 });
        live.channels(&[(Quality::Thumbnail, Quality::Medium)]);
        live.tell(Event::Start);
        live.tell(Event::Edge { reported_ms: Some(100_000) });
        for (timestamp_ms, is_sound) in [(97_000, true), (98_000, true), (99_000, true), (99_000, false)] {
            live.bring(timestamp_ms, is_sound);
        }
        live.channels(&[(Quality::Thumbnail, Quality::Full)]);
        let part = Part { timestamp_ms: 99_000, level: BitrateKey::Video(Quality::Full), channel: 7 };
        assert_eq!(live.loads.iter().map(|(_, part)| *part).collect::<Vec<_>>(), [part]);
        live.look.network = network;
        let orders = live.bring(99_000, false);
        assert_eq!(sampled(&orders).len(), samples, "{network}");
        assert_eq!(delivers(&orders), 1);
    }
}

#[test]
fn a_stream_does_not_mind_a_channel() {
    let orders = [false, true].map(|is_named| {
        let mut live = Live::started(Format::Unified, 99_000);
        live.look.estimate = Some(1_000_000.0);
        live.tell(Event::Playback { position_ms: 97_000, is_playing: true });
        if is_named {
            live.tell(Event::Name { place: 0 });
            live.channels(&[(Quality::Thumbnail, Quality::Thumbnail)]);
            live.channels(&[(Quality::Thumbnail, Quality::Full)]);
            live.channels(&[]);
        }
        let mut orders = live.fire(0.1);
        assert_eq!(slow(&orders).len(), 1);
        orders.extend(live.loaded(0.1));
        orders
    });
    assert_eq!(orders[0], orders[1]);
}

#[test]
fn a_second_behind_a_replaced_part_is_not_looked_at() {
    let mut live = Live::new(Format::Listener);
    live.tell(Event::Name { place: 0 });
    live.channels(&[(Quality::Thumbnail, Quality::Full); 2]);
    live.tell(Event::Start);
    live.tell(Event::Edge { reported_ms: Some(100_000) });
    live.bring(97_000, true);
    live.bring(98_000, true);
    live.look.now += 4.0;
    live.fire(1.0);
    live.bring(100_000, true);
    live.bring(100_000, false);
    live.bring(100_000, false);
    live.bring(101_000, true);
    live.bring(101_000, false);
    let id = live.take(101_000, false);
    live.tell(Event::NotReady { id });
    live.tell(Event::Timer { id });
    assert!(live.asked().contains(&102_000));
    live.look.estimate = Some(1_000_000.0);
    let (watch, _) = *live.timers.iter().find(|(id, seconds)| *id < 6 && *seconds == 0.1).expect("the watch");
    live.look.now += 2.0;
    let (mut asked, mut order) = (0, live.player.step(Event::Timer { id: watch }, live.look));
    while order != Order::Rest {
        let is_slow = matches!(order, Order::Slow(_));
        asked += usize::from(is_slow);
        order = live.player.step(Event::Continue { quality: is_slow.then_some(Quality::Thumbnail) }, live.look);
    }
    assert_eq!(asked, 2);
}

fn named_twice(qualities: [Quality; 2], estimate: Option<f64>) -> (Live, u64, Part) {
    let mut live = Live::new(Format::Listener);
    live.look.estimate = estimate;
    live.tell(Event::Name { place: 0 });
    live.channels(&qualities.map(|max| (Quality::Thumbnail, max)));
    live.tell(Event::Start);
    live.tell(Event::Edge { reported_ms: Some(100_000) });
    live.tell(Event::Speaker { name: 0, channel: 7 });
    live.loaded(0.1);
    let videos: Vec<_> = live.loads.iter().filter(|(_, part)| part.channel == 7).copied().collect();
    assert_eq!(videos.len(), 2);
    assert_eq!(videos[0], videos[1]);
    (live, videos[0].0, videos[0].1)
}

#[test]
fn a_channel_named_twice_is_loaded_twice() {
    for (qualities, estimate, quality) in [
        ([Quality::Full, Quality::Full], None, Quality::Full),
        ([Quality::Full, Quality::Medium], None, Quality::Medium),
        ([Quality::Medium, Quality::Full], None, Quality::Full),
        ([Quality::Full, Quality::Medium], Some(1e9), Quality::Full),
    ] {
        let (_, _, part) = named_twice(qualities, estimate);
        assert_eq!(part, Part { timestamp_ms: 99_000, level: BitrateKey::Video(quality), channel: 7 });
    }
}

#[test]
fn each_answer_to_a_part_asked_twice_counts() {
    let (mut live, id, part) = named_twice([Quality::Full; 2], None);
    for _ in 0..2 {
        assert_eq!(live.tell(Event::NotReady { id }), [Order::Wait { id, seconds: 0.1 }]);
    }
    for _ in 0..2 {
        assert_eq!(live.tell(Event::Timer { id }), [Order::Load { id, part }]);
    }
    let orders = live.tell(Event::Stop);
    assert_eq!(orders.iter().filter(|order| **order == Order::Cancel { id }).count(), 1);
}

#[test]
fn a_second_answer_is_no_answer_time() {
    let (mut live, id, _) = named_twice([Quality::Full; 2], None);
    for _ in 0..2 {
        live.tell(Event::Speaker { name: 0, channel: 7 });
        live.loaded(0.1);
    }
    live.tell(Event::NotReady { id });
    live.look.now += 0.1;
    live.tell(Event::Timer { id });
    let answers = [0.2, 0.5].map(|away| {
        live.look.now += away;
        answered(&live.tell(Event::NotReady { id }))
    });
    let [[ms], []] = [&answers[0][..], &answers[1][..]] else { panic!("{answers:?}") };
    assert!((ms - 200.0).abs() < 1e-6, "{ms}");
}
