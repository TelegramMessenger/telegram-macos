use crate::row::HistoryRowDirection;

#[repr(u8)]
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum HistoryChangeLocation {
    Visible = 0,
    Above = 1,
    Below = 2,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub enum HistoryChangeEvent<ID> {
    AppendedAtBottom(Vec<ID>, HistoryRowDirection),
    OwnSendStarted(Vec<ID>),
    OwnSendCompleted(Vec<ID>),
    OwnSendFailed(Vec<ID>),
    InsertedAbove(Vec<ID>),
    InsertedBelow(Vec<ID>),
    Inserted(Vec<ID>, HistoryChangeLocation),
    Deleted(Vec<ID>, HistoryChangeLocation),
    Edited(ID, HistoryChangeLocation),
    Resized(ID, HistoryChangeLocation),
    AttributesChanged(ID, HistoryChangeLocation),
    Regrouped { removed: Vec<ID>, inserted: Vec<ID>, location: HistoryChangeLocation },
    DateHeaderChanged { removed: Vec<ID>, inserted: Vec<ID> },
    Replaced { old: ID, new: ID, location: HistoryChangeLocation },
    Moved(Vec<ID>),
    WindowReplaced { removed: usize, inserted: usize },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HistoryChanges<ID> {
    pub events: Vec<HistoryChangeEvent<ID>>,
    pub arrivals: Vec<ID>,
    pub common_count: usize,
}

impl<ID> Default for HistoryChanges<ID> {
    fn default() -> Self {
        Self::new()
    }
}

impl<ID> HistoryChanges<ID> {
    #[inline]
    pub const fn new() -> Self {
        Self { events: Vec::new(), arrivals: Vec::new(), common_count: 0 }
    }

    #[inline]
    pub fn has_live_edge_arrivals(&self) -> bool {
        !self.arrivals.is_empty()
    }
}
