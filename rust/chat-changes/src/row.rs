use std::collections::HashSet;
use std::hash::Hash;

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum HistoryRowKind {
    Message = 0,
    Service = 1,
    DateHeader = 2,
    Separator = 3,
    Placeholder = 4,
    Accessory = 5,
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum HistoryRowDirection {
    Incoming = 0,
    Outgoing = 1,
    None = 2,
}

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum HistoryRowDelivery {
    None = 0,
    Sending = 1,
    Sent = 2,
    Failed = 3,
}

#[derive(Clone, Debug, PartialEq)]
pub struct HistoryChangeRow<ID> {
    pub id: ID,
    pub kind: HistoryRowKind,
    pub direction: HistoryRowDirection,
    pub delivery: HistoryRowDelivery,
    pub group_key: Option<i64>,
    pub content_revision: i64,
    pub attribute_revision: i64,
    pub height: f64,
    pub replaces: Option<ID>,
}

impl<ID> HistoryChangeRow<ID> {
    #[inline]
    pub const fn new(id: ID) -> Self {
        Self {
            id,
            kind: HistoryRowKind::Message,
            direction: HistoryRowDirection::None,
            delivery: HistoryRowDelivery::None,
            group_key: None,
            content_revision: 0,
            attribute_revision: 0,
            height: 0.0,
            replaces: None,
        }
    }

    #[inline(always)]
    pub(crate) const fn is_content(&self) -> bool {
        !matches!(self.kind, HistoryRowKind::Accessory)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HistoryChangeViewport<ID: Hash + Eq> {
    pub visible: HashSet<ID>,
    pub anchor: Option<ID>,
    pub following: bool,
    pub contains_newest: bool,
}

impl<ID: Hash + Eq> Default for HistoryChangeViewport<ID> {
    fn default() -> Self {
        Self::new(HashSet::new(), None, false, true)
    }
}

impl<ID: Hash + Eq> HistoryChangeViewport<ID> {
    #[inline]
    pub fn new(visible: HashSet<ID>, anchor: Option<ID>, following: bool, contains_newest: bool) -> Self {
        Self { visible, anchor, following, contains_newest }
    }
}
