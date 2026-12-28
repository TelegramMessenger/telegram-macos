use crate::anchor::top_row;
use crate::{Rows, Scroll, holds, larger};

const TOUCHED_WAIT: f64 = 3.0;

/// Changes that wait while the list is not shown.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Parked {
    pub count: usize,
    landing: Option<Scroll>,
    anchor: Option<(u64, f64)>,
}

impl Parked {
    pub fn add(&mut self, scroll: Scroll, rows: &Rows, document_offset: f64, top_inset: f64) {
        if self.count == 0
            && scroll.keeps_position()
            && holds(Scroll::Keep, document_offset + top_inset)
            && rows.is_placed()
            && let Some((index, screen_top)) = top_row(rows, document_offset, top_inset)
        {
            self.anchor = Some((rows.ids[index], screen_top));
        }
        if !scroll.keeps_position() {
            self.landing = Some(scroll);
            self.anchor = None;
        }
        self.count += 1;
    }

    /// Count, scroll and anchor (id, offset); the state starts over.
    pub fn take(&mut self) -> (usize, Scroll, Option<(u64, f64)>) {
        let taken = std::mem::take(self);
        (taken.count, taken.landing.unwrap_or(Scroll::Keep), taken.anchor)
    }
}

/// Changes that wait while the person touches the list.
#[derive(Clone, Debug)]
pub struct Waiting<Change> {
    updates: Vec<Change>,
    since: f64,
}

impl<Change> Default for Waiting<Change> {
    fn default() -> Self {
        Self { updates: Vec::new(), since: 0.0 }
    }
}

impl<Change> Waiting<Change> {
    pub fn len(&self) -> usize {
        self.updates.len()
    }

    pub fn is_empty(&self) -> bool {
        self.updates.is_empty()
    }

    pub fn holds(&self, scroll: Scroll, moves: impl FnOnce() -> bool, touches: impl FnOnce() -> bool) -> bool {
        scroll.keeps_position() && (!self.updates.is_empty() || (moves() && touches()))
    }

    pub fn add(&mut self, update: Change, now: f64) {
        if self.updates.is_empty() {
            self.since = now;
        }
        self.updates.push(update);
    }

    pub fn is_touched(&self, scrolled_at: Option<f64>, now: f64) -> bool {
        now - larger(scrolled_at.unwrap_or(0.0), self.since) < TOUCHED_WAIT
    }

    pub fn take(&mut self) -> Vec<Change> {
        std::mem::take(&mut self.updates)
    }
}
