use crate::{
    Changes, Format, Handoff, Mode, NetworkState,
    player::{Event as Told, Look, Order as Asked, Player},
    steps::{Event, GO_ON, Order},
};

const TICK: u64 = 0;

#[derive(Clone, Copy, Debug, PartialEq)]
enum Work {
    Tick { seconds: f64 },
    CancelTick,
    Playing { is_playing: bool },
    Start,
    Stop,
    Clear,
    State,
}

pub struct Session {
    handoff: Handoff,
    state: NetworkState,
    is_tick_set: bool,
    is_rejoining: bool,
    play: u32,
    player: Player,
    works: Vec<Work>,
    answer: Option<Told>,
    names: Vec<Told>,
    channels: Vec<Told>,
    next_channels: Vec<Told>,
    speakers: Vec<Told>,
}

impl Default for Session {
    fn default() -> Self {
        Self {
            handoff: Handoff::new(),
            state: NetworkState::default(),
            is_tick_set: false,
            is_rejoining: false,
            play: 0,
            player: Player::new(Format::Listener),
            works: Vec::new(),
            answer: None,
            names: Vec::new(),
            channels: Vec::new(),
            next_channels: Vec::new(),
            speakers: Vec::new(),
        }
    }
}

impl Session {
    pub fn step(&mut self, event: Event, look: Look) -> Order {
        let mut told = GO_ON;
        match event {
            Event::Open => self.works.push(Work::Tick { seconds: 0.0 }),
            Event::Mode { mode, keeps } => {
                if self.is_rejoining && mode == Mode::None && !keeps {
                    return Order::Rest;
                }
                if std::mem::take(&mut self.is_rejoining) && mode == Mode::Broadcast {
                    told = Told::Rejoined;
                } else {
                    let changes = self.handoff.set_mode(mode, keeps);
                    self.follow(changes, look);
                }
            }
            Event::Rtc { is_connected } => {
                let changes = self.handoff.set_rtc_connected(is_connected);
                self.follow(changes, look);
            }
            Event::Stop => self.stop(look),
            Event::Joined | Event::Playback { .. } | Event::Read { .. } => return Order::Rest,
            Event::Player { play, event } => match event {
                Told::Continue { .. } => told = self.answer.take().unwrap_or(event),
                Told::Name { .. } | Told::Channel { .. } => {
                    self.player.step(event.clone(), look);
                    let known =
                        if matches!(event, Told::Name { .. }) { &mut self.names } else { &mut self.next_channels };
                    known.push(event);
                    return Order::Rest;
                }
                Told::Speaker { .. } => {
                    self.speakers.push(event);
                    return Order::Rest;
                }
                Told::Channels => {
                    self.channels = std::mem::take(&mut self.next_channels);
                    told = event;
                }
                Told::Timer { id: TICK } => self.tick(look),
                Told::Start | Told::Stop | Told::Rejoined | Told::Playback { .. } => return Order::Rest,
                _ if play != self.play => {
                    self.speakers.clear();
                    return Order::Rest;
                }
                Told::Loaded { .. } => {
                    for speaker in self.speakers.drain(..) {
                        self.player.step(speaker, look);
                    }
                    self.answer = Some(event);
                    return Order::Keep;
                }
                Told::Edge { .. }
                | Told::Timer { .. }
                | Told::NotReady { .. }
                | Told::Resync { .. }
                | Told::Rejoin { .. } => {
                    told = event;
                }
            },
        }
        loop {
            let order = self.player.step(std::mem::replace(&mut told, GO_ON), look);
            if order != Asked::Rest {
                self.is_rejoining |= order == Asked::Rejoin;
                return Order::Player { play: self.play, order };
            }
            let Some(work) = self.works.pop() else { return Order::Rest };
            match work {
                Work::Tick { seconds } => {
                    self.is_tick_set = true;
                    return Order::Player { play: 0, order: Asked::Wait { id: TICK, seconds } };
                }
                Work::CancelTick => return Order::Player { play: 0, order: Asked::Cancel { id: TICK } },
                Work::Playing { is_playing } => return Order::Playing { is_playing },
                Work::Start => told = Told::Start,
                Work::Stop => told = Told::Stop,
                Work::Clear => {
                    self.play = self.play.wrapping_add(1);
                    self.is_rejoining = false;
                    self.names.clear();
                    self.channels.clear();
                    return Order::Clear;
                }
                Work::State => {
                    let state = self.handoff.network_state();
                    if std::mem::replace(&mut self.state, state) != state {
                        return Order::State(state);
                    }
                }
            }
        }
    }

    pub fn is_done(&self) -> bool {
        self.works.is_empty() && self.answer.is_none() && self.player.is_done()
    }

    fn follow(&mut self, changes: Changes, look: Look) {
        if changes.state.is_some() {
            self.works.push(Work::State);
        }
        let Some(is_playing) = changes.playing else { return };
        if is_playing {
            self.player = Player::new(Format::Listener);
            for event in self.names.iter().chain(&self.channels).chain([&Told::Channels]) {
                self.player.step(event.clone(), look);
            }
            self.works.push(Work::Start);
        } else {
            self.works.extend([Work::Clear, Work::Stop]);
        }
        self.works.push(Work::Playing { is_playing });
    }

    fn tick(&mut self, look: Look) {
        if std::mem::take(&mut self.is_tick_set) {
            self.works.push(Work::Tick { seconds: Handoff::STATUS_TICK_SECONDS });
            let changes = self.handoff.tick();
            self.follow(changes, look);
        }
    }

    fn stop(&mut self, look: Look) {
        self.works.retain(|work| !matches!(work, Work::Tick { .. } | Work::State));
        let changes = self.handoff.stop();
        self.follow(changes, look);
        if std::mem::take(&mut self.is_tick_set) {
            self.works.push(Work::CancelTick);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn after_the_last_number_the_plays_are_counted_from_the_start() {
        let mut session = Session { play: u32::MAX, ..Session::default() };
        let mut asks = |event| {
            let first = session.step(event, Look::default());
            std::iter::successors(Some(first), |_| {
                Some(session.step(Event::Player { play: 0, event: GO_ON }, Look::default()))
            })
            .take_while(|order| *order != Order::Rest)
            .any(|order| order == Order::Player { play: 0, order: Asked::AskEdge })
        };
        assert!(!asks(Event::Mode { mode: Mode::Broadcast, keeps: false }));
        assert!(!asks(Event::Mode { mode: Mode::None, keeps: false }));
        assert!(asks(Event::Mode { mode: Mode::Broadcast, keeps: false }));
    }
}
