use crate::{Delivery, Key, QueueStore, Record, Update, change_native, first, next_native_offer};
use std::collections::BTreeSet;

#[derive(Default)]
pub struct Outbox {
    active: Option<Key>,
    held: Option<Key>,
    reported: Option<Key>,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Step {
    Wait,
    Change(i32, Key, Key),
    Offer(i32, Key),
    Check(Key),
    Deliver,
}

pub struct Turn {
    pub id: Key,
    pub client: Option<Key>,
    pub queued: bool,
    pub message: bool,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Recovery {
    Restart,
    Queued(Key),
    Delivered(Key),
    Adopt(usize),
    Offer(i32, Key),
    Deliver,
}

pub fn recover(records: &[Record<'_>], head: &Delivery<'_>, listed: &[Turn]) -> Recovery {
    if first(records).map(|d| d.token) != Some(head.token) {
        return Recovery::Restart;
    }
    if let Some((i, t)) = listed.iter().enumerate().find(|(_, t)| t.client == Some(head.token)) {
        return if t.queued && head.native.is_some() {
            Recovery::Queued(t.id)
        } else if t.message {
            Recovery::Delivered(t.id)
        } else {
            Recovery::Adopt(i)
        };
    }
    if let Some(r) = records.iter().find(|r| r.delivery.is_some_and(|d| d.token == head.token))
        && let Some(n) = r.delivery.and_then(|d| d.native)
    {
        return Recovery::Offer(r.id, n.after);
    }
    Recovery::Deliver
}

#[derive(Debug, PartialEq, Eq)]
pub enum Failure {
    Unrelated,
    Final,
    Retry,
}

impl Outbox {
    pub fn active(&self) -> Option<Key> {
        self.active
    }

    pub fn step(
        &self,
        records: &[Record<'_>],
        available: bool,
        compacting: bool,
        answering: bool,
        checks_turns: bool,
        parent: impl FnOnce() -> Option<Key>,
    ) -> Step {
        if self.active.is_some() || !available {
            return Step::Wait;
        }
        let Some(head) = first(records) else { return Step::Wait };
        let changed = records
            .iter()
            .filter_map(|r| {
                let d = r.delivery?;
                let n = d.native?;
                Some((d.order, r.id, n, n.change?.revision))
            })
            .min_by_key(|&(order, id, ..)| (order, id));
        if let Some((_, id, n, revision)) = changed {
            return match n.turn {
                Some(turn) => Step::Change(id, turn, revision),
                None => Step::Offer(id, n.after),
            };
        }
        if compacting {
            return Step::Wait;
        }
        if answering {
            return parent()
                .and_then(|p| next_native_offer(records, p))
                .map_or(Step::Wait, |(id, after)| Step::Offer(id, after));
        }
        if self.held == Some(head.token) {
            Step::Wait
        } else if head.attempted && checks_turns {
            Step::Check(head.token)
        } else {
            Step::Deliver
        }
    }

    pub fn claim(&mut self, records: &[Record<'_>], token: Key) -> bool {
        if self.active.is_some() || first(records).map(|d| d.token) != Some(token) {
            return false;
        }
        self.active = Some(token);
        true
    }

    pub fn begin(&mut self, store: &mut impl QueueStore, online: bool, compacting: bool, pending: i64) -> Vec<i32> {
        if online
            && !compacting
            && pending == 0
            && self.active.is_none()
            && let Some(head) = first(store.records())
        {
            let token = head.token;
            self.active = Some(token);
            let records = store.begin_delivery(token);
            if !store.unsaved() {
                return records;
            }
            self.release(token);
        }
        Vec::new()
    }

    pub fn finish(&mut self, store: &mut impl QueueStore, token: Key) {
        if self.reported == Some(token) {
            self.reported = None
        }
        let ids: Vec<_> =
            store.records().iter().filter(|r| r.delivery.is_some_and(|d| d.token == token)).map(|r| r.id).collect();
        for id in ids {
            store.update(id, Update::ClearDelivery);
        }
        store.flush();
        self.release(token);
    }

    pub fn removable(&self, store: &mut impl QueueStore, ids: &mut BTreeSet<i32>) {
        if let Some(token) = self.active {
            for r in store.records() {
                if r.delivery.is_some_and(|d| d.token == token) {
                    ids.remove(&r.id);
                }
            }
        }
        ids.retain(|&id| !change_native(store, id, None));
    }

    pub fn edit(&self, store: &mut impl QueueStore, id: i32, text: &str) -> bool {
        let Some(d) = store.records().iter().find(|r| r.id == id).and_then(|r| r.delivery) else { return false };
        if self.active != Some(d.token) && (!text.is_empty() || d.file) && !change_native(store, id, Some(text)) {
            store.update(id, Update::Resolve { text: Some(text), clear: false });
            store.flush();
        }
        true
    }

    pub fn release(&mut self, token: Key) {
        if self.active == Some(token) {
            self.active = None;
        }
    }

    pub fn fail(&mut self, token: Option<Key>, can_reconnect: bool, available: bool) -> Failure {
        if token.is_none() || token != self.active {
            return Failure::Unrelated;
        }
        if !can_reconnect && available {
            return Failure::Final;
        }
        self.active = None;
        Failure::Retry
    }

    pub fn hold_files(&mut self, token: Key) -> bool {
        self.release(token);
        self.held = Some(token);
        self.reported.replace(token) != Some(token)
    }

    pub fn resume_files(&mut self, token: Key) -> bool {
        if self.held != Some(token) {
            return false;
        }
        self.held = None;
        true
    }

    pub fn reconnected(&mut self) {
        self.held = None;
    }
}
