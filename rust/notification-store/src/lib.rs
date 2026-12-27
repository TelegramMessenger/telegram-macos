#![forbid(unsafe_code)]

mod call;
mod delivery;
mod signals;

pub use call::{Action, Call, Capabilities, Hint, Reply, Request};
use std::collections::{BTreeMap, BTreeSet};

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct Key {
    pub account: Option<i64>,
    pub identifier: u64,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Refusal {
    TicketOverflow,
    ConflictingBanner,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Command {
    Notify { ticket: u64, replaces: u32, call: Call },
    Close(u32),
}

#[derive(Debug, PartialEq, Eq)]
pub enum Response {
    Opened,
    Dismissed,
    Replied(String),
}

impl Response {
    fn action(&self) -> Action {
        match self {
            Self::Opened => Action::Open,
            Self::Dismissed => Action::Dismiss,
            Self::Replied(_) => Action::Reply,
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Event {
    Delivered(u64),
    Response(u64, Response),
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Update {
    pub commands: Vec<Command>,
    pub events: Vec<Event>,
    pub superseded: Vec<u64>,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Cancelled {
    pub tickets: Vec<u64>,
    pub banners: BTreeMap<u64, u32>,
}

#[derive(Clone, Copy)]
struct Record {
    ticket: u64,
    id: u32,
    replacement_closed: bool,
    actions: [bool; 3],
}

impl Record {
    fn live_replacement(&self) -> u32 {
        if self.replacement_closed { 0 } else { self.id }
    }

    fn offers(&self, action: Action) -> bool {
        self.actions[action as usize]
    }
}

struct EarlyResponse {
    id: u32,
    through: u64,
    response: Response,
}

#[derive(Default)]
pub struct Store {
    pending: BTreeMap<Key, Record>,
    delivered: BTreeMap<Key, Record>,
    delivered_by_id: BTreeMap<u32, Key>,
    tickets: BTreeMap<u64, Key>,
    earlier: BTreeMap<Key, Vec<Record>>,
    edits: BTreeMap<u64, Record>,
    deferred: BTreeMap<u64, u32>,
    closed_early: BTreeMap<u32, u64>,
    responses: Vec<EarlyResponse>,
    last_ticket: u64,
}

fn ordered(records: &BTreeMap<Key, Record>) -> Vec<u64> {
    let mut tickets: Vec<_> = records.values().map(|r| r.ticket).collect();
    tickets.sort_unstable();
    tickets
}

impl Store {
    pub fn pending(&self) -> Vec<u64> {
        ordered(&self.pending)
    }

    pub fn delivered(&self) -> Vec<u64> {
        ordered(&self.delivered)
    }

    fn key(&self, id: u32) -> Option<Key> {
        self.delivered_by_id.get(&id).copied()
    }

    fn insert_delivered(&mut self, key: Key, record: Record) {
        if let Some(old) = self.delivered.insert(key, record) {
            if old.id == record.id {
                return;
            }
            self.delivered_by_id.remove(&old.id);
        }
        self.delivered_by_id.insert(record.id, key);
    }

    fn drop_delivered(&mut self, key: Key) {
        if let Some(old) = self.delivered.remove(&key) {
            self.delivered_by_id.remove(&old.id);
        }
    }

    pub fn post(&mut self, key: Key, call: Call) -> Result<Update, Refusal> {
        let ticket = self.last_ticket.checked_add(1).ok_or(Refusal::TicketOverflow)?;
        let mut actions = [false; 3];
        for (action, _) in &call.actions {
            actions[*action as usize] = true;
        }
        let delivered = self.delivered.get(&key).map(|r| r.id);
        let replaces = delivered.or_else(|| self.pending.get(&key).map(Record::live_replacement)).unwrap_or_default();
        let record = Record { ticket, id: replaces, replacement_closed: false, actions };
        if let Some(previous) = self.pending.insert(key, record) {
            if previous.id == 0 {
                self.earlier.entry(key).or_default().push(previous);
            } else if Some(previous.live_replacement()) == delivered {
                self.edits.insert(previous.ticket, previous);
            }
        }
        self.last_ticket = ticket;
        self.tickets.insert(ticket, key);
        self.discard_obsolete_signals();
        Ok(Update { commands: vec![Command::Notify { ticket, replaces, call }], ..Update::default() })
    }

    pub fn cancel_pending(&mut self, identifiers: &[u64]) -> Cancelled {
        let ids: BTreeSet<_> = identifiers.iter().copied().collect();
        let tickets: Vec<_> =
            self.tickets.iter().filter_map(|(&t, k)| ids.contains(&k.identifier).then_some(t)).collect();
        for t in &tickets {
            self.edits.remove(t);
        }
        let mut banners = BTreeMap::new();
        self.pending.retain(|key, pending| {
            if !ids.contains(&key.identifier) {
                return true;
            }
            if let Some(id) = self.earlier.remove(key).and_then(|v| v.first().map(|r| r.id)).filter(|&id| id != 0) {
                self.responses.retain(|r| r.id != id);
                if self.closed_early.remove(&id).is_none() {
                    banners.insert(pending.ticket, id);
                }
            } else if pending.live_replacement() != 0 && !self.delivered.contains_key(key) {
                self.deferred.insert(pending.ticket, pending.id);
            }
            false
        });
        self.discard_obsolete_signals();
        Cancelled { tickets, banners }
    }

    pub fn remove_pending(&mut self, identifiers: &[u64]) -> Vec<u64> {
        let cancelled = self.cancel_pending(identifiers);
        self.deferred.extend(cancelled.banners);
        cancelled.tickets
    }

    pub fn remove_delivered(&mut self, identifiers: &[u64]) -> Update {
        let ids: BTreeSet<_> = identifiers.iter().copied().collect();
        let mut removed = Vec::new();
        self.delivered.retain(|k, r| {
            if !ids.contains(&k.identifier) {
                return true;
            }
            self.delivered_by_id.remove(&r.id);
            if self.pending.get(k).is_none_or(|p| p.id != r.id) {
                removed.push((r.ticket, r.id));
            }
            false
        });
        removed.sort_unstable();
        Update { commands: removed.into_iter().map(|(_, id)| Command::Close(id)).collect(), ..Update::default() }
    }

    pub fn server_lost(&mut self) -> Vec<u64> {
        let unsent = self.pending();
        *self = Self { last_ticket: self.last_ticket, ..Self::default() };
        unsent
    }
}

#[test]
fn ticket_exhaustion_preserves_the_store() {
    let mut store = Store { last_ticket: u64::MAX - 1, ..Store::default() };
    let key = Key { account: None, identifier: 0 };
    let call = || Call::new(Request::default(), Capabilities::default());
    store.post(key, call()).unwrap();
    assert_eq!(store.post(key, call()), Err(Refusal::TicketOverflow));
    assert_eq!(store.pending(), [u64::MAX]);
}
