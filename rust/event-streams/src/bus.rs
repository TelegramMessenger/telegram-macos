use crate::Kind;
use crate::filter::{Event, Filter, Message, Peer};
use crate::quota::{Decision, Limits, Quota, Rate};
use std::collections::{BTreeMap, HashMap};
use telegram_characters::canonical;

const SECRET_CHATS: i32 = 3;
const SECRET_MESSAGES: i32 = 2;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct StreamId(pub u64);

pub trait Host {
    fn hides(&self, peer: Peer) -> bool;
    fn hides_payload(&self) -> bool;
    fn payload_size(&self, limit: usize) -> Option<usize>;
    fn contains(&self, text: &str, query: &str) -> bool;
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Counters {
    pub published: u64,
    pub delivered: u64,
    pub coalesced: u64,
    pub dropped_hidden: u64,
    pub dropped_rate_limit: u64,
    pub dropped_budget: u64,
    pub dropped_memory_cap: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Subscribed {
    TooManyStreams,
    Hidden,
    Open { stream: StreamId, is_suspended: bool },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Suspension {
    pub revision: u64,
    pub streams: Vec<StreamId>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Waiting {
    pub stream: StreamId,
    pub generation: u64,
    pub delay: f64,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Publication {
    pub revision: u64,
    pub ready: Vec<StreamId>,
    pub waiting: Vec<Waiting>,
    pub joined: Vec<StreamId>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Flush {
    NothingWaits,
    Dropped,
    Ready { sequence: u64, count: usize },
}

struct Stream {
    plugin: String,
    kind: Kind,
    filter: Filter,
    limits: Limits,
    next_sequence: u64,
    waiting: usize,
    generation: u64,
}

impl Stream {
    fn take_sequence(&mut self) -> u64 {
        self.next_sequence += 1;
        self.next_sequence - 1
    }
}

pub struct Bus<R> {
    is_private: bool,
    revision: u64,
    last_stream: u64,
    streams: BTreeMap<StreamId, Stream>,
    quotas: HashMap<String, Quota<R>>,
    counters: Counters,
}

impl<R: Rate> Bus<R> {
    pub fn new(is_private: bool) -> Bus<R> {
        Bus {
            is_private,
            revision: 0,
            last_stream: 0,
            streams: BTreeMap::new(),
            quotas: HashMap::new(),
            counters: Counters::default(),
        }
    }

    pub fn counters(&self) -> Counters {
        self.counters
    }

    pub fn active_streams(&self) -> usize {
        self.streams.len()
    }

    pub fn visibility_changed(&mut self, is_private: bool) -> Option<Suspension> {
        let was_private = std::mem::replace(&mut self.is_private, is_private);
        self.revision += 1;
        for stream in self.streams.values_mut() {
            stream.waiting = 0;
        }
        (is_private && !was_private)
            .then(|| Suspension { revision: self.revision, streams: self.streams.keys().copied().collect() })
    }

    pub fn is_current(&self, stream: StreamId, revision: u64) -> bool {
        self.revision == revision && self.streams.contains_key(&stream)
    }

    pub fn subscribe(
        &mut self,
        plugin: &str,
        kind: Kind,
        filter: Filter,
        limits: Limits,
        now: f64,
        host: &impl Host,
    ) -> Subscribed {
        let plugin = canonical(plugin).into_owned();
        let quota = self.quotas.entry(plugin.clone()).or_insert_with(|| Quota::new(limits, now));
        if quota.is_full() {
            self.counters.dropped_budget += 1;
            return Subscribed::TooManyStreams;
        }
        let peers = [filter.peer, filter.message.map(|message| message.peer)];
        if peers.into_iter().flatten().any(|peer| host.hides(peer)) {
            self.counters.dropped_hidden += 1;
            return Subscribed::Hidden;
        }
        quota.active_streams += 1;
        self.last_stream += 1;
        let stream = StreamId(self.last_stream);
        self.streams
            .insert(stream, Stream { plugin, kind, filter, limits, next_sequence: 1, waiting: 0, generation: 0 });
        Subscribed::Open { stream, is_suspended: self.is_private }
    }

    pub fn unsubscribe(&mut self, stream: StreamId) -> bool {
        let Some(stream) = self.streams.remove(&stream) else { return false };
        if let Some(quota) = self.quotas.get_mut(&stream.plugin) {
            quota.active_streams -= 1;
        }
        true
    }

    pub fn remove_quota(&mut self, plugin: &str) {
        let plugin = canonical(plugin);
        if self.quotas.get(&*plugin).is_some_and(|quota| quota.active_streams == 0) {
            self.quotas.remove(&*plugin);
        }
    }

    fn is_hidden(&self, event: &Event, host: &impl Host) -> bool {
        let hides_peer = |peer: Peer| peer.namespace == SECRET_CHATS || host.hides(peer);
        let hides_message = |message: Message| message.namespace == SECRET_MESSAGES || hides_peer(message.peer);
        self.is_private
            || event.peer.is_some_and(hides_peer)
            || event.message.is_some_and(hides_message)
            || host.hides_payload()
    }

    pub fn publish(&mut self, event: &Event, only: Option<StreamId>, now: f64, host: &impl Host) -> Publication {
        self.counters.published += 1;
        let mut publication = Publication { revision: self.revision, ..Publication::default() };
        if self.is_hidden(event, host) {
            self.counters.dropped_hidden += 1;
            return publication;
        }
        let first = only.unwrap_or(StreamId(0));
        let last = only.unwrap_or(StreamId(u64::MAX));
        let mut targets: Vec<(StreamId, &mut Stream)> = self
            .streams
            .range_mut(first..=last)
            .filter(|(_, stream)| {
                stream.kind == event.kind && stream.filter.matches(event, |text, query| host.contains(text, query))
            })
            .map(|(id, stream)| (*id, stream))
            .collect();
        let Some(limit) = targets.iter().map(|(_, stream)| stream.limits.max_payload_bytes()).max() else {
            return publication;
        };
        let Some(size) = host.payload_size(limit) else {
            self.counters.dropped_memory_cap += targets.len() as u64;
            return publication;
        };
        for (id, stream) in &mut targets {
            if size > stream.limits.max_payload_bytes() {
                self.counters.dropped_memory_cap += 1;
                continue;
            }
            if stream.waiting > 0 {
                stream.waiting = stream.limits.max_events_per_minute().min(stream.waiting + 1);
                self.counters.coalesced += 1;
                publication.joined.push(*id);
                continue;
            }
            let Some(quota) = self.quotas.get_mut(&stream.plugin) else { continue };
            match quota.consume(now) {
                Decision::Allowed => publication.ready.push(*id),
                Decision::MinuteIsFull => self.counters.dropped_budget += 1,
                Decision::RetryAfter(delay) => {
                    self.counters.dropped_rate_limit += 1;
                    stream.waiting = 1;
                    stream.generation += 1;
                    let delay = stream.limits.wait(delay);
                    publication.waiting.push(Waiting { stream: *id, generation: stream.generation, delay });
                }
            }
        }
        publication
    }

    pub fn deliver(&mut self, stream: StreamId, revision: u64) -> Option<u64> {
        if revision != self.revision {
            return None;
        }
        let sequence = self.streams.get_mut(&stream)?.take_sequence();
        self.counters.delivered += 1;
        Some(sequence)
    }

    pub fn flush(&mut self, stream: StreamId, generation: Option<u64>, now: f64) -> Flush {
        let Some(stream) = self.streams.get_mut(&stream) else { return Flush::NothingWaits };
        if stream.waiting == 0 || generation.is_some_and(|generation| generation != stream.generation) {
            return Flush::NothingWaits;
        }
        let count = std::mem::take(&mut stream.waiting);
        let Some(quota) = self.quotas.get_mut(&stream.plugin) else {
            return Flush::Dropped;
        };
        match quota.consume(now) {
            Decision::Allowed => {
                self.counters.delivered += 1;
                Flush::Ready { sequence: stream.take_sequence(), count }
            }
            Decision::MinuteIsFull => {
                self.counters.dropped_budget += 1;
                Flush::Dropped
            }
            Decision::RetryAfter(_) => {
                self.counters.dropped_rate_limit += 1;
                Flush::Dropped
            }
        }
    }
}
