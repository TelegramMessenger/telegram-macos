use std::collections::HashMap;

/// The offset of each tab of the feed while the person goes from one to another.
#[derive(Clone, Debug)]
pub struct Tabs {
    is_pending: bool,
    pending: Option<i64>,
    shown: Option<i64>,
    offsets: HashMap<i64, f64>,
    used_saved: bool,
}

impl Default for Tabs {
    fn default() -> Self {
        Self { is_pending: true, pending: None, shown: None, offsets: HashMap::new(), used_saved: false }
    }
}

impl Tabs {
    pub fn is_pending(&self) -> bool {
        self.is_pending
    }

    pub fn expect(&mut self) {
        self.is_pending = true;
    }

    pub fn forget(&mut self) {
        self.is_pending = true;
        self.pending = None;
    }

    pub fn will_switch(&mut self, tab: i64, offset: Option<f64>) {
        if !self.is_pending
            && let Some(shown) = self.shown
            && shown != tab
            && let Some(offset) = offset
        {
            self.offsets.insert(shown, offset);
        }
        if self.pending != Some(tab) {
            self.used_saved = false;
        }
        self.pending = Some(tab);
        self.is_pending = true;
    }

    pub fn waits(&self, tab: i64) -> bool {
        self.pending.is_some_and(|pending| pending != tab)
    }

    pub fn saved_offset(&mut self, tab: i64) -> Option<f64> {
        if self.pending.is_none() || self.used_saved {
            return None;
        }
        self.used_saved = true;
        Some(self.offsets.get(&tab).copied().unwrap_or(0.0))
    }

    pub fn placed(&mut self, tab: i64) {
        self.is_pending = false;
        self.used_saved = false;
        self.pending = None;
        self.shown = Some(tab);
    }
}
