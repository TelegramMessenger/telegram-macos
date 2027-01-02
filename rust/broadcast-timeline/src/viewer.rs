use crate::{
    Format, Stream,
    player::{Event as Told, Look, Order as Asked, Player, end_of},
    steps::{Event, GO_ON, Order},
};
use std::collections::{BTreeMap, BTreeSet, VecDeque};

const PLAYED_MS: i64 = 1000;
const BEFORE_HOLE_MS: i64 = 1000;
const HOLE_REMEMBERED_MS: i64 = 2000;

#[derive(Clone, Copy, Debug)]
struct Film {
    id: u64,
    start_ms: i64,
    sound: f64,
}

pub struct Viewer {
    player: Player,
    stream: Stream,
    orders: VecDeque<Order>,
    answer: Option<Told>,
    report: Option<(i64, bool)>,
    seconds: Vec<i64>,
    reads: BTreeMap<i64, u64>,
    last_read: u64,
    films: Vec<Film>,
    holes: BTreeSet<i64>,
    is_joined: bool,
    has_position: bool,
    is_stopped: bool,
}

impl Default for Viewer {
    fn default() -> Self {
        Self {
            player: Player::new(Format::Unified),
            stream: Stream::default(),
            orders: VecDeque::new(),
            answer: None,
            report: None,
            seconds: Vec::new(),
            reads: BTreeMap::new(),
            last_read: 0,
            films: Vec::new(),
            holes: BTreeSet::new(),
            is_joined: false,
            has_position: false,
            is_stopped: false,
        }
    }
}

impl Viewer {
    pub fn step(&mut self, event: Event, look: Look) -> Order {
        let mut told = match event {
            Event::Player { event: event @ Told::Continue { .. }, .. } => self.answer.take().unwrap_or(event),
            Event::Read { id, is_film, sound } => {
                self.read(id, is_film, sound);
                GO_ON
            }
            _ if self.is_stopped => return Order::Rest,
            Event::Joined if std::mem::replace(&mut self.is_joined, true) => Told::Rejoined,
            Event::Joined => Told::Start,
            Event::Playback { seconds, is_playing } if self.has_position && seconds.is_finite() => {
                let position_ms = (seconds * 1000.0).round() as i64;
                self.report = Some((position_ms, is_playing));
                Told::Playback { position_ms, is_playing }
            }
            Event::Stop => {
                self.is_stopped = true;
                self.report = None;
                self.reads.clear();
                Told::Stop
            }
            Event::Player { event, .. } => match event {
                Told::Loaded { .. } => {
                    self.answer = Some(event);
                    return Order::Keep;
                }
                Told::Edge { .. }
                | Told::Timer { .. }
                | Told::NotReady { .. }
                | Told::Resync { .. }
                | Told::Rejoin { .. } => event,
                _ => return Order::Rest,
            },
            Event::Open | Event::Mode { .. } | Event::Rtc { .. } | Event::Playback { .. } => return Order::Rest,
        };
        loop {
            if told == GO_ON
                && let Some(order) = self.orders.pop_front()
            {
                return order;
            }
            let order = self.player.step(std::mem::replace(&mut told, GO_ON), look);
            if order != Asked::Rest {
                self.hear(order);
            } else if let Some((position_ms, is_playing)) = self.report.take() {
                self.pass(position_ms, is_playing);
            } else if self.is_stopped && !self.films.is_empty() {
                self.orders.extend(self.films.drain(..).map(|film| Order::Free { id: film.id }));
            } else if self.orders.is_empty() {
                return Order::Rest;
            }
        }
    }

    pub fn is_done(&self) -> bool {
        self.orders.is_empty()
            && self.answer.is_none()
            && self.report.is_none()
            && !(self.is_stopped && !self.films.is_empty())
            && self.player.is_done()
    }

    fn hear(&mut self, order: Asked) {
        let given = Order::Player { play: 0, order };
        match order {
            Asked::Part { part, .. } => self.seconds.push(part.timestamp_ms),
            Asked::Deliver => {
                self.last_read += 1;
                self.orders.push_back(Order::Read { id: self.last_read });
                self.reads.extend(self.seconds.drain(..).map(|second| (second, self.last_read)));
                return;
            }
            Asked::Discard => {
                self.orders.push_back(given);
                let gone = std::mem::take(&mut self.seconds);
                self.reads.retain(|second, _| !gone.contains(second));
                self.holes.retain(|second| !gone.contains(second));
                self.leave(|film| gone.contains(&film.start_ms));
                return;
            }
            Asked::Seek { .. } => self.has_position = true,
            _ => {}
        }
        self.orders.push_back(given);
    }

    fn read(&mut self, id: u64, is_film: bool, sound: Option<f64>) {
        let Some(start_ms) = self.reads.iter().find(|(_, read)| **read == id).map(|(second, _)| *second) else {
            self.orders.extend(is_film.then_some(Order::Free { id }));
            return;
        };
        self.reads.remove(&start_ms);
        if !is_film {
            self.holes.insert(start_ms);
            return;
        }
        self.holes.remove(&start_ms);
        let film = Film { id, start_ms, sound: self.stream.offset(start_ms, sound) };
        let place = self.films.partition_point(|film| film.start_ms < start_ms);
        let old = self.films.get(place).filter(|film| film.start_ms == start_ms).map(|film| film.id);
        self.films.splice(place..place + usize::from(old.is_some()), [film]);
        self.show();
        self.orders.extend(old.map(|id| Order::Free { id }));
    }

    fn pass(&mut self, position_ms: i64, is_playing: bool) {
        self.leave(|film| end_of(film.start_ms) < position_ms.saturating_sub(PLAYED_MS));
        self.holes.retain(|hole| end_of(*hole) > position_ms.saturating_sub(HOLE_REMEMBERED_MS));
        let is_near = |hole: &&i64| (hole.saturating_sub(BEFORE_HOLE_MS)..end_of(**hole)).contains(&position_ms);
        if !is_playing
            && let Some(hole) = self.holes.iter().find(is_near)
            && let Some(film) = self.films.iter().find(|film| film.start_ms >= end_of(*hole))
        {
            let position_ms = film.start_ms;
            self.holes.retain(|hole| *hole >= position_ms);
            self.orders.push_back(Order::Player { play: 0, order: Asked::Seek { position_ms } });
        }
    }

    fn leave(&mut self, is_gone: impl Fn(&Film) -> bool) {
        let (gone, left): (Vec<_>, Vec<_>) = self.films.iter().partition(|film| is_gone(film));
        if !gone.is_empty() {
            self.films = left;
            self.show();
            self.orders.extend(gone.into_iter().map(|film| Order::Free { id: film.id }));
        }
    }

    fn show(&mut self) {
        let film = |film: &Film| Order::Film {
            id: film.id,
            start_ms: film.start_ms,
            end_ms: end_of(film.start_ms),
            sound: film.sound,
        };
        self.orders.extend(self.films.iter().map(film));
        self.orders.push_back(Order::Show);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{BitrateKey, Quality, player::Part};

    struct Given {
        viewer: Viewer,
        last: u64,
    }

    impl Given {
        fn new() -> Self {
            Self { viewer: Viewer { has_position: true, ..Viewer::default() }, last: 0 }
        }

        fn hears(&mut self, event: Event) -> Vec<Order> {
            let mut order = self.viewer.step(event, Look::default());
            let mut orders = Vec::new();
            while order != Order::Rest {
                orders.push(order);
                order = self.viewer.step(Event::Player { play: 0, event: GO_ON }, Look::default());
            }
            orders
        }

        fn give(&mut self, second: i64) -> u64 {
            let part = Part { timestamp_ms: second, level: BitrateKey::Unified(Quality::Full), channel: 0 };
            self.viewer.hear(Asked::Part { part, name: None });
            self.viewer.hear(Asked::Deliver);
            self.last += 1;
            let orders = self.hears(Event::Player { play: 0, event: GO_ON });
            assert_eq!(orders.last(), Some(&Order::Read { id: self.last }));
            self.last
        }

        fn film(&mut self, id: u64, sound: f64) -> (Vec<(u64, f64)>, Vec<u64>) {
            seen(&self.hears(Event::Read { id, is_film: true, sound: Some(sound) }))
        }

        fn bad(&mut self, second: i64) {
            let id = self.give(second);
            assert_eq!(self.hears(Event::Read { id, is_film: false, sound: None }), []);
        }

        fn waits(&mut self, seconds: f64) -> Option<i64> {
            let orders = self.hears(Event::Playback { seconds, is_playing: false });
            orders.iter().find_map(|order| match order {
                Order::Player { order: Asked::Seek { position_ms }, .. } => Some(*position_ms),
                _ => None,
            })
        }
    }

    fn seen(orders: &[Order]) -> (Vec<(u64, f64)>, Vec<u64>) {
        let film = |order: &Order| match order {
            Order::Film { id, sound, .. } => Some((*id, *sound)),
            _ => None,
        };
        let free = |order: &Order| match order {
            Order::Free { id } => Some(*id),
            _ => None,
        };
        (orders.iter().filter_map(film).collect(), orders.iter().filter_map(free).collect())
    }

    #[test]
    fn a_second_read_again_takes_the_place_of_its_film() {
        let mut given = Given::new();
        let (first, next) = (given.give(97_000), given.give(98_000));
        assert_eq!(given.film(first, 1.0), (vec![(first, 97.0)], vec![]));
        assert_eq!(given.film(next, 1.0), (vec![(first, 97.0), (next, 98.0)], vec![]));
        let again = given.give(97_000);
        assert_eq!(given.film(again, 1.0), (vec![(again, 97.0), (next, 98.0)], vec![first]));
    }

    #[test]
    fn only_the_last_reading_of_a_second_is_shown() {
        for last_comes_first in [false, true] {
            let mut given = Given::new();
            let (old, last) = (given.give(97_000), given.give(97_000));
            let shown = (vec![(last, 97.0)], vec![]);
            if last_comes_first {
                assert_eq!(given.film(last, 1.0), shown);
            }
            assert_eq!(given.film(old, 1.0), (vec![], vec![old]));
            if !last_comes_first {
                assert_eq!(given.film(last, 1.0), shown);
            }
        }
    }

    #[test]
    fn a_second_that_breaks_keeps_its_film_and_one_that_is_mended_is_no_hole() {
        let mut given = Given::new();
        for second in [97_000, 98_000] {
            let id = given.give(second);
            given.film(id, 1.0);
        }
        given.bad(97_000);
        assert_eq!(given.viewer.films.len(), 2);
        let id = given.give(97_000);
        given.film(id, 1.0);
        assert_eq!(given.waits(97.0), None);
        given.bad(97_000);
        assert_eq!(given.waits(97.0), Some(98_000));
    }

    #[test]
    fn films_stand_in_the_order_of_their_seconds_and_follow_the_sound_before() {
        let mut given = Given::new();
        let (first, second, third) = (given.give(96_000), given.give(97_000), given.give(98_000));
        assert_eq!(given.film(third, 1.0).0, [(third, 98.0)]);
        assert_eq!(given.film(first, 1.02).0, [(first, 96.0), (third, 98.0)]);
        assert_eq!(given.film(second, 1.0).0, [(first, 96.0), (second, 97.02), (third, 98.0)]);
        let mut given = Given::new();
        let (five, six, four) = (given.give(5_000), given.give(6_000), given.give(4_000));
        assert_eq!(given.film(five, 1.02).0, [(five, 5.0)]);
        assert_eq!(given.film(six, 1.0).0, [(five, 5.0), (six, 6.02)]);
        assert_eq!(given.film(four, 1.0).0, [(four, 4.0), (five, 5.0), (six, 6.02)]);
    }

    #[test]
    fn a_film_leaves_when_it_is_over_for_more_than_a_second() {
        let mut given = Given::new();
        let (first, second) = (given.give(1_000), given.give(1_000));
        assert_eq!(given.film(first, 1.0), (vec![], vec![first]));
        assert_eq!(given.film(second, 1.0), (vec![(second, 1.0)], vec![]));
        let report = |seconds| Event::Playback { seconds, is_playing: true };
        assert_eq!(given.hears(report(3.0)), []);
        assert_eq!(given.hears(report(3.001)), [Order::Show, Order::Free { id: second }]);
        assert_eq!(given.hears(Event::Stop), []);
    }

    #[test]
    fn a_jump_needs_a_film_a_whole_second_behind_the_first_hole() {
        let mut given = Given::new();
        for second in [97_000, 98_000, 99_000] {
            let id = given.give(second);
            given.film(id, 1.0);
        }
        given.bad(99_000);
        assert_eq!(given.waits(99.0), None);
        given.bad(98_000);
        given.bad(97_000);
        assert_eq!(given.waits(97.0), Some(98_000));
        for (second, place) in [(97_999, None), (98_000, Some(98_000))] {
            let mut given = Given::new();
            let id = given.give(second);
            given.film(id, 1.0);
            given.bad(97_000);
            assert_eq!(given.waits(97.0), place);
        }
    }

    #[test]
    fn a_reading_ends_with_its_answer_and_with_the_stop() {
        let mut given = Given::new();
        given.bad(97_000);
        assert_eq!(given.film(1, 1.0), (vec![], vec![1]));
        let id = given.give(98_000);
        given.hears(Event::Stop);
        assert_eq!(given.film(id, 1.0), (vec![], vec![id]));
    }

    #[test]
    fn the_last_milliseconds_do_not_overflow() {
        for second in [i64::MAX, i64::MAX - 807, i64::MIN, i64::MIN + 808] {
            let mut given = Given::new();
            let id = given.give(second);
            given.film(id, 1.0);
            given.bad(second);
            for seconds in [second as f64 / 1000.0, 1e300, -1e300, f64::MAX, 0.0] {
                given.waits(seconds);
            }
            assert!(given.hears(Event::Stop).iter().all(|order| matches!(order, Order::Free { .. })));
        }
    }
}
