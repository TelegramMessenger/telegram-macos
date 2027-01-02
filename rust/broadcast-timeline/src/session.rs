use crate::{
    Changes, Format, Handoff, Mode, NetworkState,
    player::{Event as Told, Look, Order as Asked, Player},
};

const TICK: u64 = 0;
const GO_ON: Told = Told::Continue { quality: None };

#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    Open,
    Mode { mode: Mode, keeps: bool },
    Rtc { is_connected: bool },
    Stop,
    Player { play: u32, event: Told },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Order {
    Rest,
    Keep,
    Playing { is_playing: bool },
    State(NetworkState),
    Clear,
    Player { play: u32, order: Asked },
}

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
                    self.play += 1;
                    self.is_rejoining = false;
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
