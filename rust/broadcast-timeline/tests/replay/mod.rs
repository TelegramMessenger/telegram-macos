mod whole;

use telegram_broadcast_timeline::{
    Format, Quality,
    player::{EDGE, Event, Look, Order, Part, Player},
};
use telegram_hls_playback::{Line, player::Links};

const QUALITIES: [Quality; 3] = [Quality::Thumbnail, Quality::Medium, Quality::Full];

fn bits(word: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(word, 16).expect("bits"))
}

fn int(word: &str) -> i64 {
    word.parse().expect("a number")
}

fn quality(word: &str) -> Option<Quality> {
    QUALITIES.get(word.parse::<usize>().ok()?).copied()
}

fn list(word: &str) -> impl Iterator<Item = Vec<&str>> {
    word.split(',').filter(|item| *item != "-").map(|item| item.split(':').collect())
}

fn text(part: &Part) -> String {
    format!("{}:{}:{}", part.timestamp_ms, part.level.index(), part.channel)
}

pub struct Replay<'a> {
    lines: Vec<&'a str>,
    at: usize,
    player: Player,
    look: Look,
    line: Line,
    names: Vec<&'a str>,
    numbers: Vec<(String, u64)>,
    parts: Vec<(Option<usize>, Part)>,
}

impl<'a> Replay<'a> {
    pub fn run(lines: Vec<&'a str>) -> Result<(), String> {
        let format = if lines[0] == "= listener" { Format::Listener } else { Format::Unified };
        let mut replay = Self {
            lines,
            at: 1,
            player: Player::new(format),
            look: Look::default(),
            line: Line::new(Links::default()),
            names: Vec::new(),
            numbers: Vec::new(),
            parts: Vec::new(),
        };
        while replay.at < replay.lines.len() {
            replay.event()?;
        }
        Ok(())
    }

    fn next(&mut self) -> Option<&'a str> {
        self.at += 1;
        self.lines.get(self.at - 1).copied()
    }

    fn name(&mut self, name: &'a str) -> usize {
        self.names.iter().position(|known| *known == name).unwrap_or_else(|| {
            let place = self.names.iter().filter(|known| **known < name).count();
            self.names.push(name);
            self.tell(Event::Name { place });
            self.names.len() - 1
        })
    }

    fn tell(&mut self, event: Event) {
        assert_eq!(self.player.step(event, self.look), Order::Rest);
    }

    fn event(&mut self) -> Result<(), String> {
        let line = self.next().unwrap_or_default();
        let words: Vec<&str> = line.split(' ').collect();
        let [">" | ">>", kind, network, estimate, now, rest @ ..] = &words[..] else {
            return Err(format!("line {}: nothing was ordered, the Swift has {line}", self.at));
        };
        let estimate = (*estimate != "-").then(|| bits(estimate));
        self.look = Look {
            now: bits(now),
            network: network.parse().expect("a network"),
            estimate,
            answer: self.line.first_byte(),
        };
        let id = || self.numbers.iter().rfind(|(number, _)| number == rest[0]).expect("an order").1;
        let event = match *kind {
            "start" => Event::Start,
            "stop" => Event::Stop,
            "rejoined" => Event::Rejoined,
            "play" => Event::Playback { position_ms: int(rest[0]), is_playing: rest[1] == "1" },
            "edge" => Event::Edge { reported_ms: rest[0].parse().ok() },
            "timer" => Event::Timer { id: id() },
            "notready" => Event::NotReady { id: id() },
            "resync" => Event::Resync { id: id(), server_time: bits(rest[1]) },
            "rejoin" => Event::Rejoin { id: id() },
            "channels" => {
                for channel in list(rest[0]) {
                    let name = self.name(channel[0]);
                    let (min, max) = (quality(channel[1]).expect("a level"), quality(channel[2]).expect("a level"));
                    self.tell(Event::Channel { name, min, max });
                }
                Event::Channels
            }
            "data" => {
                let id = id();
                for speaker in list(rest[3]) {
                    let name = self.name(speaker[0]);
                    self.tell(Event::Speaker { name, channel: speaker[1].parse().expect("a channel") });
                }
                let charge = self.lines.get(self.at).and_then(|line| line.strip_prefix("charge "));
                self.at += usize::from(charge.is_some());
                let (bytes, audio_duration_ms) = (int(rest[1]), rest[2].parse().ok());
                Event::Loaded { id, bytes, charged: charge.map_or(0.0, bits), audio_duration_ms }
            }
            _ => panic!("{line}"),
        };
        let mut order = self.player.step(event, self.look);
        while order != Order::Rest {
            let quality = self.order(order)?;
            while self.lines.get(self.at).is_some_and(|line| line.starts_with(">>")) {
                self.event()?;
            }
            order = self.player.step(Event::Continue { quality }, self.look);
        }
        Ok(())
    }

    fn order(&mut self, order: Order) -> Result<Option<Quality>, String> {
        if let Order::Part { part, name } = order {
            self.parts.push((name, part));
            return Ok(None);
        }
        if let Order::Answered { ms } = order {
            self.line.answered(ms);
            self.look.answer = self.line.first_byte();
            return Ok(None);
        }
        let line = self.next().unwrap_or_default();
        let (wanted, answer) = line.split_once(" => ").unwrap_or((line, ""));
        let number = wanted.split(' ').nth(2).unwrap_or_default();
        let id = match order {
            Order::AskEdge => Some(EDGE),
            Order::Load { id, .. } | Order::Wait { id, .. } => Some(id),
            _ => None,
        };
        let ours = match order {
            Order::AskEdge => format!("edge {number}"),
            Order::Load { part, .. } => format!("load {number} {}", text(&part)),
            Order::Wait { seconds, .. } => format!("wait {number} {:x}", seconds.to_bits()),
            Order::Cancel { id } => {
                let number = self.numbers.iter().rfind(|(_, known)| *known == id).map(|(number, _)| number.as_str());
                format!("cancel {}", number.unwrap_or("unknown"))
            }
            Order::Deliver => {
                let parts = std::mem::take(&mut self.parts);
                let mut videos: Vec<_> =
                    parts[1..].iter().filter_map(|(name, part)| Some((self.names[(*name)?], part))).collect();
                videos.sort_by_key(|(name, _)| *name);
                let videos: Vec<_> = videos.iter().map(|(name, part)| format!("{name}:{}", text(part))).collect();
                let videos = if videos.is_empty() { "-".to_owned() } else { videos.join(",") };
                format!("deliver {} {videos}", text(&parts[0].1))
            }
            Order::Discard => {
                let parts: Vec<_> = std::mem::take(&mut self.parts).iter().map(|(_, part)| text(part)).collect();
                format!("discard {}", parts.join(","))
            }
            Order::Play { timestamp_ms, host_time, offset_ms } => {
                format!("play {timestamp_ms} {:x} {offset_ms}", host_time.to_bits())
            }
            Order::Seek { position_ms } => format!("seek {position_ms}"),
            Order::Rejoin => "ask-rejoin".to_owned(),
            Order::Sample { bytes, seconds, was_idle } => {
                let paid = seconds * 1000.0;
                let waited = if was_idle { paid.min(self.line.first_byte() * 1000.0) } else { 0.0 };
                let duration_ms = (paid - waited).max(50.0);
                let is_same = (bits(number) - duration_ms).abs() < 1e-6;
                let number = if is_same { number.to_owned() } else { format!("{:x}", duration_ms.to_bits()) };
                format!("sample {number} {bytes} 500000")
            }
            Order::Slow(slow) => {
                let level = |quality: Quality| quality as usize;
                let rates: Vec<_> = slow.rates.iter().map(|rate| format!("{}", rate.round() as i64)).collect();
                format!(
                    "slow {} {} {} {} {:x} {:x} {:x} {} {}",
                    level(slow.quality),
                    level(slow.min),
                    level(slow.max),
                    slow.last.map_or(3, level),
                    slow.elapsed_ms.to_bits(),
                    slow.buffered.to_bits(),
                    self.look.answer.to_bits(),
                    rates.join(","),
                    (slow.rates[level(slow.quality)] / 8.0) as i64
                )
            }
            Order::Rest | Order::Part { .. } | Order::Answered { .. } => String::new(),
        };
        if wanted.strip_prefix("< ") != Some(&ours) {
            return Err(format!("line {}: ordered {ours}, the Swift has {line}", self.at));
        }
        if let Some(id) = id {
            self.numbers.push((number.to_owned(), id));
        }
        let answer: Vec<&str> = answer.split(' ').collect();
        if let Some(estimate) = answer.last().filter(|estimate| !matches!(**estimate, "" | "-")) {
            self.look.estimate = Some(bits(estimate));
        }
        Ok(if matches!(order, Order::Slow(_)) { quality(answer[0]) } else { None })
    }
}
pub fn replay(text: &str) -> (usize, Vec<String>) {
    let (mut count, mut different) = (0, Vec::new());
    for recording in text.split("= ").skip(1) {
        let recording = format!("= {recording}");
        count += 1;
        let lines: Vec<&str> = recording.lines().collect();
        let name = lines[0].split_once(": ").map(|(_, name)| name);
        let result = if name.is_some() { whole::Replay::run(lines) } else { Replay::run(lines) };
        if let Err(place) = result {
            different.push(format!("recording {} {count}, {place}", name.unwrap_or_default()));
        }
    }
    (count, different)
}
