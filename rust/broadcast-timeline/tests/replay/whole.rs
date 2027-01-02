use super::{QUALITIES, bits, int, list, quality, text};
use std::collections::BTreeMap;
use telegram_broadcast_timeline::{
    Mode, NetworkState, Quality,
    player::{EDGE, Event as Told, Look, Order as Asked, Part, Slow},
    session::Session,
    steps::{Event, Order},
    viewer::Viewer,
};
use telegram_hls_playback::{Line, Load, Picture, player::Links};

const SAME_SPEED: f64 = 1e-9;

fn mode(word: &str) -> Mode {
    match word {
        "none" => Mode::None,
        "rtc" => Mode::Rtc,
        "broadcast" => Mode::Broadcast,
        _ => panic!("{word}"),
    }
}

fn switch(is_on: bool) -> u8 {
    is_on.into()
}

enum Side {
    Listener(Session),
    Viewer(Viewer),
}

fn told(event: Told) -> Event {
    Event::Player { play: 0, event }
}

struct Thing {
    play: u32,
    id: u64,
    key: String,
    answers: usize,
    is_cancelled: bool,
}

struct Answer<'a> {
    number: usize,
    event: Told,
    speakers: Vec<(&'a str, i32)>,
    piece: Option<String>,
}

pub struct Replay<'a> {
    lines: Vec<&'a str>,
    at: usize,
    side: Side,
    look: Look,
    links: Links,
    shared: Line,
    line: Line,
    loads: BTreeMap<u64, Load>,
    networks: Vec<&'a str>,
    network: usize,
    names: Vec<&'a str>,
    channels: &'a str,
    things: Vec<Thing>,
    requests: BTreeMap<(u32, u64), usize>,
    timers: BTreeMap<(u32, u64), usize>,
    held: BTreeMap<String, String>,
    brought: Option<(String, String)>,
    parts: Vec<(Option<usize>, Part)>,
    reads: BTreeMap<usize, u64>,
    films: Vec<(u64, String)>,
    shown: Vec<u64>,
    freed: Vec<u64>,
    is_joined: bool,
    is_stopped: bool,
}

impl<'a> Replay<'a> {
    pub fn run(lines: Vec<&'a str>) -> Result<(), String> {
        let is_listener = lines[0].starts_with("= listener");
        let links = Links::default();
        let mut replay = Self {
            lines,
            at: 1,
            side: if is_listener { Side::Listener(Session::default()) } else { Side::Viewer(Viewer::default()) },
            look: Look::default(),
            shared: Line::new(links.clone()),
            line: Line::new(links.clone()),
            links,
            loads: BTreeMap::new(),
            networks: vec!["unknown"],
            network: 0,
            names: Vec::new(),
            channels: "-",
            things: Vec::new(),
            requests: BTreeMap::new(),
            timers: BTreeMap::new(),
            held: BTreeMap::new(),
            brought: None,
            parts: Vec::new(),
            reads: BTreeMap::new(),
            films: Vec::new(),
            shown: Vec::new(),
            freed: Vec::new(),
            is_joined: false,
            is_stopped: false,
        };
        while replay.at < replay.lines.len() {
            replay.event()?;
            if !replay.lines.get(replay.at).is_some_and(|line| line.starts_with("> play")) {
                replay.free()?;
            }
        }
        replay.free()
    }

    fn free(&mut self) -> Result<(), String> {
        for id in std::mem::take(&mut self.freed) {
            self.says(&format!("free {}", self.read_number(id)))?;
        }
        Ok(())
    }

    fn name(&mut self, name: &'a str) -> Result<usize, String> {
        if let Some(known) = self.names.iter().position(|known| *known == name) {
            return Ok(known);
        }
        let place = self.names.iter().filter(|known| **known < name).count();
        self.names.push(name);
        self.tell(told(Told::Name { place }))?;
        Ok(self.names.len() - 1)
    }

    fn read(&mut self, line: &'a str) -> Result<(&'a str, Vec<&'a str>), String> {
        let words: Vec<&str> = line.split(' ').collect();
        let [">" | ">>", kind, network, estimate, now, rest @ ..] = &words[..] else {
            return Err(format!("line {}: nothing was ordered, the Swift has {line}", self.at));
        };
        if *kind == "network" {
            self.network = self.networks.iter().position(|known| *known == rest[0]).unwrap_or_else(|| {
                self.networks.push(rest[0]);
                self.networks.len() - 1
            });
            self.shared.set_network(rest[0]);
        }
        let ours = self.shared.estimate();
        let is_same = match (ours, *estimate) {
            (None, "-") => true,
            (Some(ours), known) if known != "-" => (ours / bits(known) - 1.0).abs() < SAME_SPEED,
            _ => false,
        };
        if !is_same || network.parse() != Ok(self.network) {
            return Err(format!(
                "line {}: the speed is {ours:?} on network {}, the Swift has {line}",
                self.at, self.network
            ));
        }
        (self.look.now, self.look.network) = (bits(now), self.network as u64);
        Ok((kind, rest.to_vec()))
    }

    fn event(&mut self) -> Result<(), String> {
        self.at += 1;
        let line = self.lines[self.at - 1];
        let (kind, rest) = self.read(line)?;
        let event = match kind {
            "open" => Event::Open,
            "mode" => Event::Mode { mode: mode(rest[0]), keeps: rest[1] == "1" },
            "rtc" => Event::Rtc { is_connected: rest[0] == "1" },
            "stop" if matches!(self.side, Side::Viewer(_)) => return self.stop_viewer(),
            "stop" => Event::Stop,
            "close" => {
                self.freed.append(&mut self.shown);
                return Ok(());
            }
            "join" => {
                if !self.is_stopped && !std::mem::replace(&mut self.is_joined, true) {
                    self.says("state 1")?;
                }
                Event::Joined
            }
            "play" => Event::Playback { seconds: bits(rest[0]), is_playing: rest[1] == "1" },
            "read" => {
                let id = self.reads[&rest[0].parse().expect("a number")];
                Event::Read { id, is_film: rest[1] == "1", sound: (rest[2] != "-").then(|| bits(rest[2])) }
            }
            "network" => {
                self.line.set_network(rest[0]);
                return Ok(());
            }
            "channels" => {
                self.channels = rest[0];
                return self.tell_channels();
            }
            _ => {
                let answer = self.answer(kind, &rest);
                let thing = &self.things[answer.number];
                let table = if kind == "timer" { &mut self.timers } else { &mut self.requests };
                if thing.is_cancelled && matches!(self.side, Side::Viewer(_)) {
                    return Ok(());
                }
                table.remove(&(thing.play, thing.id));
                return self.take(answer);
            }
        };
        self.tell(event)?;
        if kind == "stop" && !self.held.is_empty() {
            return Err(format!("line {}: {:?} are held after the stop", self.at, self.held));
        }
        Ok(())
    }

    fn tell_channels(&mut self) -> Result<(), String> {
        for channel in list(self.channels) {
            let name = self.name(channel[0])?;
            let (min, max) = (quality(channel[1]).expect("a level"), quality(channel[2]).expect("a level"));
            self.tell(told(Told::Channel { name, min, max }))?;
        }
        self.tell(told(Told::Channels))
    }

    fn stop_viewer(&mut self) -> Result<(), String> {
        self.tell(Event::Stop)?;
        if !std::mem::replace(&mut self.is_stopped, true) {
            self.says("pause")?;
            self.says("reset")?;
        }
        Ok(())
    }

    fn read_number(&self, id: u64) -> usize {
        self.reads.iter().find(|(_, read)| **read == id).map_or(0, |(number, _)| *number)
    }

    fn answer(&mut self, kind: &str, rest: &[&'a str]) -> Answer<'a> {
        let number = rest[0].parse::<usize>().expect("a number") - 1;
        let thing = &mut self.things[number];
        thing.answers += 1;
        let (id, mut speakers, mut piece) = (thing.id, Vec::new(), None);
        let event = match kind {
            "timer" => Told::Timer { id },
            "edge" => Told::Edge { reported_ms: rest[1].parse().ok() },
            "notready" => Told::NotReady { id },
            "resync" => Told::Resync { id, server_time: bits(rest[1]) },
            "rejoin" => Told::Rejoin { id },
            "unread" => Told::Loaded { id, bytes: int(rest[1]), charged: 0.0, audio_duration_ms: None },
            "data" => {
                let speaker = |speaker: Vec<&'a str>| (speaker[0], speaker[1].parse().expect("a channel"));
                speakers = list(rest.get(3).unwrap_or(&"-")).map(speaker).collect();
                piece = Some(match thing.answers {
                    1 => rest[0].to_owned(),
                    answers => format!("{}.{answers}", rest[0]),
                });
                Told::Loaded {
                    id,
                    bytes: int(rest[1]),
                    charged: 0.0,
                    audio_duration_ms: rest.get(2).and_then(|length| length.parse().ok()),
                }
            }
            _ => panic!("{kind}"),
        };
        Answer { number, event, speakers, piece }
    }

    fn take(&mut self, answer: Answer<'a>) -> Result<(), String> {
        for (name, channel) in answer.speakers {
            let name = self.name(name)?;
            self.tell(told(Told::Speaker { name, channel }))?;
        }
        let Thing { play, key, .. } = &self.things[answer.number];
        self.brought = answer.piece.map(|piece| (key.clone(), piece));
        self.tell(Event::Player { play: *play, event: answer.event })
    }

    fn tell(&mut self, event: Event) -> Result<(), String> {
        let mut order = self.step(event);
        while order != Order::Rest {
            let is_last = match &self.side {
                Side::Listener(session) => session.is_done(),
                Side::Viewer(viewer) => viewer.is_done(),
            };
            self.carry(order)?;
            order = self.step(told(Told::Continue { quality: None }));
            if is_last && order != Order::Rest {
                return Err(format!("line {}: {order:?} after the last order", self.at));
            }
        }
        Ok(())
    }

    fn step(&mut self, mut event: Event) -> Order {
        let now = self.look.now;
        match &mut event {
            Event::Player { play, event: Told::Loaded { id, charged, .. } } => {
                let load = self.loads.remove(&key(*play, *id));
                *charged = load.map_or(0.0, |load| self.line.end(load, now));
            }
            Event::Player { play, event: Told::NotReady { id } | Told::Resync { id, .. } | Told::Rejoin { id } } => {
                self.forget(key(*play, *id));
            }
            _ => {}
        }
        loop {
            (self.look.estimate, self.look.answer) = (self.line.estimate(), self.line.first_byte());
            let order = match &mut self.side {
                Side::Listener(session) => session.step(event, self.look),
                Side::Viewer(viewer) => viewer.step(event, self.look),
            };
            let mut quality = None;
            match order {
                Order::Player { order: Asked::Answered { ms }, .. } => self.line.answered(ms),
                Order::Player { order: Asked::Sample { bytes, seconds, was_idle }, .. } => {
                    self.line.sample(bytes, seconds, was_idle, now);
                }
                Order::Player { order: Asked::Slow(slow), .. } => quality = self.lower(&slow),
                _ => {
                    if let Order::Player { play, order: Asked::Load { id, .. } | Asked::Cancel { id } } = order {
                        self.forget(key(play, id));
                    }
                    if let Order::Player { play, order: Asked::Load { id, .. } } = order {
                        self.loads.insert(key(play, id), self.line.begin(now));
                    }
                    return order;
                }
            }
            event = told(Told::Continue { quality });
        }
    }

    fn forget(&mut self, key: u64) {
        if let Some(load) = self.loads.remove(&key) {
            self.line.cancel(load, self.look.now);
        }
    }

    fn lower(&self, slow: &Slow) -> Option<Quality> {
        let level = slow.quality as usize;
        let picture = Picture {
            level,
            bottom: slow.min as usize,
            top: slow.max as usize,
            last_level: slow.last.map(|last| last as usize),
            bandwidths: slow.rates.map(|rate| rate.round() as i64),
            bytes: (slow.rates[level] / 8.0) as i64,
            elapsed_ms: slow.elapsed_ms,
            starvation: slow.buffered,
        };
        QUALITIES.get(self.line.give_up(&picture, self.look.now)?).copied()
    }

    fn says(&mut self, ours: &str) -> Result<(), String> {
        self.at += 1;
        let line = self.lines.get(self.at - 1).copied().unwrap_or("nothing");
        if line.strip_prefix("< ") == Some(ours) {
            return Ok(());
        }
        Err(format!("line {}: ordered {ours}, the Swift has {line}", self.at))
    }

    fn finds(&mut self, timestamp_ms: i64, video: &str) {
        let same_second = format!("< video {timestamp_ms} ");
        let videos = self.lines[self.at..].iter().take_while(|line| line.starts_with(&same_second));
        let place = videos.map(|line| &line[2..]).position(|line| line == video);
        self.lines[self.at..=self.at + place.unwrap_or_default()].rotate_right(1);
    }

    fn is_inside(&self) -> bool {
        self.lines.get(self.at).is_some_and(|line| line.starts_with(">>"))
    }

    fn asks(&mut self, play: u32, id: u64, key: String) -> usize {
        self.things.push(Thing { play, id, key, answers: 0, is_cancelled: false });
        self.things.len()
    }

    fn request(&mut self, play: u32, id: u64) -> Result<(), String> {
        let mut early = None;
        while self.is_inside() {
            self.at += 1;
            let line = self.lines[self.at - 1];
            let (kind, rest) = self.read(line)?;
            early = Some(self.answer(kind, &rest));
        }
        match early {
            Some(answer) => {
                self.requests.remove(&(play, id));
                self.take(answer)
            }
            None => {
                self.requests.insert((play, id), self.things.len() - 1);
                Ok(())
            }
        }
    }

    fn cancel(&mut self, number: Option<usize>) -> Result<(), String> {
        match number {
            Some(number) => {
                self.things[number].is_cancelled = true;
                if self.things[number].answers == 0 { self.says(&format!("cancel {}", number + 1)) } else { Ok(()) }
            }
            None => Ok(()),
        }
    }

    fn carry(&mut self, order: Order) -> Result<(), String> {
        let (play, order) = match order {
            Order::Player { play, order } => (play, order),
            Order::Keep => {
                self.held.extend(self.brought.take());
                return Ok(());
            }
            Order::Clear => {
                self.held.clear();
                self.loads.clear();
                self.names.clear();
                return self.tell_channels();
            }
            Order::Read { id } => {
                let (_, part) = self.parts.remove(0);
                let piece = self.held.remove(&text(&part)).expect("a part");
                let number = self.asks(0, id, String::new());
                self.reads.insert(number, id);
                return self.says(&format!("read {number} {piece}"));
            }
            Order::Film { id, start_ms, end_ms, sound } => {
                let times = [start_ms as f64 / 1000.0, end_ms as f64 / 1000.0, sound]
                    .map(|time| format!("{:x}", time.to_bits()));
                self.films.push((id, times.join(" ")));
                return Ok(());
            }
            Order::Show => {
                let films = std::mem::take(&mut self.films);
                self.shown = films.iter().map(|(id, _)| *id).collect();
                let words: Vec<_> =
                    films.iter().map(|(id, times)| format!("{} {times}", self.read_number(*id))).collect();
                let words = if words.is_empty() { "-".to_owned() } else { words.join(" ") };
                return self.says(&format!("films {words}"));
            }
            Order::Free { id } => {
                self.freed.push(id);
                return Ok(());
            }
            Order::Playing { is_playing } => {
                if is_playing {
                    self.line = Line::new(self.links.clone());
                    self.line.set_network(self.networks[self.network]);
                }
                return self.says(&format!("playing {}", switch(is_playing)));
            }
            Order::State(NetworkState { is_connected, is_transitioning_from_broadcast_to_rtc, mode }) => {
                let mode = format!("{mode:?}").to_lowercase();
                let is_transitioning = switch(is_transitioning_from_broadcast_to_rtc);
                self.says(&format!("state {} {is_transitioning} {mode}", switch(is_connected)))?;
                while self.is_inside() {
                    self.event()?;
                }
                return Ok(());
            }
            Order::Rest => return Ok(()),
        };
        match order {
            Asked::AskEdge => {
                let number = self.asks(play, EDGE, String::new());
                self.says(&format!("edge {number}"))?;
                self.request(play, EDGE)
            }
            Asked::Load { id, part } => {
                let number = self.asks(play, id, text(&part));
                self.says(&format!("load {number} {}", text(&part)))?;
                self.request(play, id)
            }
            Asked::Wait { id, seconds } => {
                let number = self.asks(play, id, String::new());
                self.timers.insert((play, id), number - 1);
                self.says(&format!("wait {number} {:x}", seconds.max(0.0).to_bits()))
            }
            Asked::Cancel { id } => {
                let (request, timer) = (self.requests.remove(&(play, id)), self.timers.remove(&(play, id)));
                self.cancel(request)?;
                self.cancel(timer)
            }
            Asked::Part { part, name } => {
                self.parts.push((name, part));
                Ok(())
            }
            Asked::Deliver => {
                let parts = std::mem::take(&mut self.parts);
                let (sound, videos) = parts.split_first().expect("a sound");
                let timestamp_ms = sound.1.timestamp_ms;
                if let Some(piece) = self.held.remove(&text(&sound.1)) {
                    self.says(&format!("audio {timestamp_ms} {piece}"))?;
                }
                let videos: Vec<_> =
                    videos.iter().map(|(name, part)| (self.names[name.expect("a name")], text(part))).collect();
                for (name, key) in &videos {
                    if let Some(piece) = self.held.get(key) {
                        let video = format!("video {timestamp_ms} {name} {piece}");
                        self.finds(timestamp_ms, &video);
                        self.says(&video)?;
                    }
                }
                self.held.retain(|known, _| videos.iter().all(|(_, key)| key != known));
                Ok(())
            }
            Asked::Discard => {
                for (_, part) in std::mem::take(&mut self.parts) {
                    self.held.remove(&text(&part));
                }
                Ok(())
            }
            Asked::Play { timestamp_ms, host_time, offset_ms } => {
                self.says(&format!("play {timestamp_ms} {:x} {offset_ms}", host_time.to_bits()))
            }
            Asked::Rejoin => {
                self.says("ask-rejoin")?;
                while self.is_inside() {
                    self.event()?;
                }
                Ok(())
            }
            Asked::Seek { position_ms } => self.says(&format!("seek {:x}", (position_ms as f64 / 1000.0).to_bits())),
            Asked::Rest | Asked::Answered { .. } | Asked::Sample { .. } | Asked::Slow(_) => {
                Err(format!("line {}: ordered {order:?}", self.at))
            }
        }
    }
}

fn key(play: u32, id: u64) -> u64 {
    u64::from(play) << 32 | id
}
