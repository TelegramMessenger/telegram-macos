use std::collections::{HashMap, HashSet};
use std::fmt::Write;
use telegram_event_streams::*;

fn unhex(word: &str) -> Option<String> {
    let byte = |at| u8::from_str_radix(&word[at..at + 2], 16).expect("hex");
    (word != "-").then(|| String::from_utf8((0..word.len()).step_by(2).map(byte).collect()).expect("text"))
}

fn real(word: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(word, 16).expect("number"))
}

fn flag(word: &str) -> Option<bool> {
    (word != "-").then_some(word == "1")
}

fn numbers(word: &str) -> Option<Vec<i64>> {
    (word != "-").then(|| word.split(':').map(|part| part.parse().expect("number")).collect())
}

fn peer(word: &str) -> Option<Peer> {
    numbers(word).map(|parts| Peer { namespace: parts[0] as i32, id: parts[1] })
}

fn message(word: &str) -> Option<Message> {
    let parts = numbers(word)?;
    let peer = Peer { namespace: parts[0] as i32, id: parts[1] };
    Some(Message { peer, namespace: parts[2] as i32, id: parts[3] as i32 })
}

fn kind(word: &str) -> Kind {
    Kind::ALL[word.parse::<usize>().expect("kind")]
}

#[derive(Clone)]
struct Payload {
    is_hidden: bool,
    tag: String,
    field: String,
    ids: Vec<Option<String>>,
    size: usize,
}

impl Payload {
    fn read(word: &str) -> Payload {
        let parts: Vec<&str> = word.split('/').collect();
        Payload {
            is_hidden: parts[0] == "1",
            tag: parts[1].to_string(),
            field: parts[2].to_string(),
            ids: parts[3].split('+').filter(|id| !id.is_empty()).map(unhex).collect(),
            size: parts[4].parse().expect("size"),
        }
    }

    fn join(&mut self, kind: Kind, mut next: Payload) {
        if joined_field(kind) == Some(&self.field) && self.field == next.field {
            let ids = joined_ids(
                self.ids.iter().flatten().map(String::as_str),
                next.ids.iter().flatten().map(String::as_str),
            );
            next.ids = ids.into_iter().map(|id| Some(id.to_string())).collect();
        }
        *self = next;
    }

    fn show(&self, sequence: u64, count: usize) -> String {
        let ids: Vec<&str> = self.ids.iter().map(|id| id.as_deref().unwrap_or("#")).collect();
        format!("{}/{}/{}#{sequence}x{count}", self.tag, self.field, ids.join("+"))
    }
}

pub struct Window {
    burst: u32,
    length: f64,
    start: f64,
    used: u32,
}

impl Rate for Window {
    fn new(limits: &Limits, now: f64) -> Window {
        Window { burst: limits.burst(), length: 1.0 / limits.events_per_second(), start: now, used: 0 }
    }

    fn delay(&mut self, now: f64) -> Option<f64> {
        if now - self.start >= self.length {
            (self.start, self.used) = (now, 0);
        }
        if self.used == self.burst {
            return Some(self.length);
        }
        self.used += 1;
        None
    }
}

struct App<'a> {
    hidden: &'a HashSet<Peer>,
    payload: Option<&'a Payload>,
}

impl Host for App<'_> {
    fn hides(&self, peer: Peer) -> bool {
        peer.namespace == 3 || self.hidden.contains(&peer)
    }

    fn hides_payload(&self) -> bool {
        self.payload.is_some_and(|payload| payload.is_hidden)
    }

    fn payload_size(&self, limit: usize) -> Option<usize> {
        Some(self.payload?.size).filter(|size| *size <= limit)
    }

    fn contains(&self, text: &str, query: &str) -> bool {
        text.contains(query)
    }
}

struct Session {
    bus: Bus<Window>,
    is_private: bool,
    hidden: HashSet<Peer>,
    waiting: HashMap<StreamId, Payload>,
}

impl Session {
    fn show(&mut self, is_private: bool, hidden: HashSet<Peer>, out: &mut String) {
        if self.is_private == is_private && self.hidden == hidden {
            return;
        }
        (self.is_private, self.hidden) = (is_private, hidden);
        let Some(suspension) = self.bus.visibility_changed(is_private) else { return };
        for stream in suspension.streams {
            if self.bus.is_current(stream, suspension.revision) {
                write!(out, " s{}", stream.0).expect("text");
            }
        }
    }

    fn subscribe(&mut self, words: &[&str]) -> String {
        let filter = Filter {
            selection: Selection::named(&unhex(words[3]).expect("filter")),
            peer: peer(words[4]),
            message: message(words[5]),
            incoming_only: flag(words[6]) == Some(true),
            has_media: flag(words[7]),
            min_length: numbers(words[9]).map_or(0, |length| length[0].max(0) as usize),
            folder: unhex(words[10]),
            call_scope: unhex(words[11]),
            ..Filter::default()
        };
        let filter = filter.with_query(&unhex(words[8]).unwrap_or_default());
        let count = |at: usize| words[at].parse::<usize>().expect("limit");
        let limits = Limits::new(count(12), count(13), count(14) as u32, real(words[15]), real(words[16]), count(17));
        let app = App { hidden: &self.hidden, payload: None };
        let plugin = unhex(words[1]).expect("plugin");
        match self.bus.subscribe(&plugin, kind(words[2]), filter, limits.expect("limits"), real(words[18]), &app) {
            Subscribed::TooManyStreams => " full".to_string(),
            Subscribed::Hidden => " hidden".to_string(),
            Subscribed::Open { stream, is_suspended } => {
                format!(" o{}{}", stream.0, if is_suspended { "s" } else { "" })
            }
        }
    }

    fn react(&mut self, word: &str, out: &mut String) {
        let (action, value) = word.split_at(1);
        match action {
            "u" => {
                self.bus.unsubscribe(StreamId(value.parse().expect("stream")));
            }
            "v" => self.show(value == "1", self.hidden.clone(), out),
            _ => {}
        }
    }

    fn publish(&mut self, words: &[&str], out: &mut String) {
        let (chat_kind, text, folder, call_scope) =
            (unhex(words[8]), unhex(words[9]), unhex(words[10]), unhex(words[11]));
        let event = Event {
            peer: peer(words[2]),
            message: message(words[3]),
            is_incoming: words[4] == "1",
            is_mention: words[5] == "1",
            is_reply: words[6] == "1",
            has_media: words[7] == "1",
            chat_kind: chat_kind.as_deref(),
            text: text.as_deref(),
            folder: folder.as_deref(),
            call_scope: call_scope.as_deref(),
            ..Event::new(kind(words[1]))
        };
        let payload = Payload::read(words[12]);
        let only = numbers(words[13]).map(|stream| StreamId(stream[0] as u64));
        let app = App { hidden: &self.hidden, payload: Some(&payload) };
        let publication = self.bus.publish(&event, only, real(words[14]), &app);
        for waiting in publication.waiting {
            let Waiting { stream, generation, delay } = waiting;
            write!(out, " w{}:{generation}:{:x}", stream.0, delay.to_bits()).expect("text");
            self.waiting.insert(stream, payload.clone());
        }
        for stream in publication.joined {
            self.waiting.get_mut(&stream).expect("waiting").join(event.kind, payload.clone());
        }
        let mut reaction = Some(words[15]);
        for stream in publication.ready {
            if let Some(sequence) = self.bus.deliver(stream, publication.revision) {
                write!(out, " e{}:{}", stream.0, payload.show(sequence, 1)).expect("text");
                if let Some(word) = reaction.take() {
                    self.react(word, out);
                }
            }
        }
    }

    fn run(&mut self, words: &[&str], out: &mut String) {
        match words[0] {
            "S" => out.push_str(&self.subscribe(words)),
            "P" => self.publish(words, out),
            "U" => self.react(&format!("u{}", words[1]), out),
            "R" => self.bus.remove_quota(&unhex(words[1]).expect("plugin")),
            "V" => self.show(words[1] == "1", words[2].split_terminator('+').filter_map(peer).collect(), out),
            "F" => {
                let stream = StreamId(words[1].parse().expect("stream"));
                let generation = numbers(words[2]).map(|generation| generation[0] as u64);
                if let Flush::Ready { sequence, count } = self.bus.flush(stream, generation, real(words[3])) {
                    write!(out, " e{}:{}", stream.0, self.waiting[&stream].show(sequence, count)).expect("text");
                }
            }
            other => panic!("{other}"),
        }
    }
}

pub fn answer(line: &str) -> String {
    let words: Vec<&str> = line.split(' ').collect();
    match words[0] {
        "K" => {
            let name = unhex(words[1]).expect("name");
            Kind::from_source_name(&name)
                .map_or("-".to_string(), |kind| format!("{} {}", kind.source_name(), kind.permission()))
        }
        _ => {
            let is_private = words[0] == "1";
            let mut session =
                Session { bus: Bus::new(is_private), is_private, hidden: HashSet::new(), waiting: HashMap::new() };
            let mut out = String::new();
            for step in &words[1..] {
                session.run(&step.split(',').collect::<Vec<_>>(), &mut out);
                out.push(';');
            }
            let count = session.bus.counters();
            let counters = [
                count.published,
                count.delivered,
                count.coalesced,
                count.dropped_hidden,
                count.dropped_rate_limit,
                count.dropped_budget,
                count.dropped_memory_cap,
                session.bus.active_streams() as u64,
            ];
            write!(out, " {counters:?}").expect("text");
            out
        }
    }
}
