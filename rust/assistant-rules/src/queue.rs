use crate::{Refusal, characters};

pub type Key = u64;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Change<'a> {
    pub revision: Key,
    pub text: Option<&'a str>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Native<'a> {
    pub after: Key,
    pub turn: Option<Key>,
    pub change: Option<Change<'a>>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Delivery<'a> {
    pub token: Key,
    pub order: i32,
    pub plan: bool,
    pub file: bool,
    pub attempted: bool,
    pub native: Option<Native<'a>>,
}

#[derive(Debug)]
pub struct Record<'a> {
    pub id: i32,
    pub text: &'a str,
    pub delivery: Option<Delivery<'a>>,
}

pub fn first<'a>(records: &'a [Record<'_>]) -> Option<&'a Delivery<'a>> {
    records.iter().filter_map(|r| r.delivery.as_ref()).min_by_key(|d| d.order)
}

pub fn next_order(records: &[Record<'_>]) -> Result<i32, Refusal> {
    records
        .iter()
        .filter_map(|r| r.delivery.map(|d| d.order))
        .max()
        .unwrap_or(0)
        .checked_add(1)
        .ok_or(Refusal::OrderOverflow)
}

pub fn queued<'a>(records: &'a [Record<'_>]) -> Vec<(&'a Record<'a>, &'a Delivery<'a>)> {
    let mut rows: Vec<_> = records.iter().filter_map(|r| Some((r, r.delivery.as_ref()?))).collect();
    rows.sort_by_key(|(r, d)| (d.order, r.id));
    rows
}

pub fn next_native_offer(records: &[Record<'_>], after: Key) -> Option<(i32, Key)> {
    let rows = records.iter().enumerate().filter_map(|(index, record)| {
        let delivery = record.delivery.as_ref()?;
        Some(((delivery.order, record.id, index), record, delivery))
    });
    let (key, r, d) = rows
        .clone()
        .filter(|(_, _, d)| d.native.and_then(|n| n.turn).is_none())
        .min_by_key(|row| row.0)?;
    if d.file || d.plan || characters(r.text).next() == Some("/") || (d.attempted && d.native.is_none()) {
        return None;
    }
    let previous = match d.native {
        Some(native) => native.after,
        None => rows
            .filter(|row| row.0 < key)
            .filter_map(|(key, _, d)| Some((key, d.native?.turn?)))
            .max_by_key(|row| row.0)
            .map_or(after, |(_, turn)| turn),
    };
    Some((r.id, previous))
}

#[derive(Debug, PartialEq, Eq)]
pub enum Update<'a> {
    Remove,
    Change(Option<&'a str>),
    Resolve { text: Option<&'a str>, clear: bool },
    Offer(Key),
    Accept(Key),
    ClearDelivery,
    ClearNative,
}

pub trait QueueStore {
    fn records(&self) -> &[Record<'_>];
    fn persistent(&self) -> bool;
    fn unsaved(&self) -> bool;
    fn update(&mut self, id: i32, update: Update<'_>);
    fn flush(&mut self);
    fn begin_delivery(&mut self, token: Key) -> Vec<i32>;
}

pub fn enqueue<S: QueueStore>(
    store: &mut S,
    count: usize,
    mut append: impl FnMut(&mut S, usize, i32) -> i32,
) -> Result<Vec<i32>, Refusal> {
    let order = next_order(store.records())?;
    let ids: Vec<_> = (0..count).map(|i| append(store, i, order)).collect();
    store.flush();
    if store.persistent() && store.unsaved() {
        for id in ids {
            store.update(id, Update::Remove);
        }
        return Ok(Vec::new());
    }
    Ok(ids)
}

fn delivery<'a>(store: &'a impl QueueStore, id: i32) -> Option<Delivery<'a>> {
    store.records().iter().find(|r| r.id == id)?.delivery
}

pub fn change_native(store: &mut impl QueueStore, id: i32, text: Option<&str>) -> bool {
    if delivery(store, id).and_then(|d| d.native).is_none() {
        return false;
    }
    store.update(id, Update::Change(text));
    store.flush();
    true
}

pub fn resolve_change(store: &mut impl QueueStore, id: i32, change: Change<'_>, applied: bool) {
    if applied && change.text.is_none() {
        store.update(id, Update::Remove);
    } else {
        let current = delivery(store, id).and_then(|d| d.native?.change);
        let clear = current.is_some_and(|c| c.revision == change.revision);
        store.update(id, Update::Resolve { text: change.text.filter(|_| applied), clear });
    }
    store.flush();
}

pub fn offer(store: &mut impl QueueStore, id: i32, after: Key) -> bool {
    if delivery(store, id).and_then(|d| d.native).is_none() {
        store.update(id, Update::Offer(after));
    }
    store.flush();
    !store.unsaved()
}

pub fn accept(store: &mut impl QueueStore, token: Key, turn: Key) {
    if let Some(r) = store.records().iter().find(|r| r.delivery.is_some_and(|d| d.token == token))
        && r.delivery.and_then(|d| d.native?.turn) != Some(turn)
    {
        store.update(r.id, Update::Accept(turn));
        store.flush();
    }
}

pub fn return_to_local(store: &mut impl QueueStore, id: i32) {
    if let Some(change) = delivery(store, id).and_then(|d| d.native?.change) {
        let text = change.text.map(str::to_owned);
        let revision = change.revision;
        resolve_change(store, id, Change { revision, text: text.as_deref() }, true);
    }
    store.update(id, Update::ClearNative);
    store.flush();
}
