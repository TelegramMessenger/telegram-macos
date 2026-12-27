use crate::intent::{Intent, IntentId};

#[derive(Clone, Debug, Default)]
pub struct IntentLedger {
    high_water: u64,
    minted: u64,
}

impl IntentLedger {
    pub const fn new() -> Self {
        Self { high_water: 0, minted: 0 }
    }

    pub const fn with_state(high_water: u64, minted: u64) -> Self {
        Self { high_water, minted }
    }

    #[inline]
    pub const fn high_water(&self) -> u64 {
        self.high_water
    }

    #[inline]
    pub const fn minted(&self) -> u64 {
        self.minted
    }

    #[inline]
    pub fn mint_intent(&mut self) -> IntentId {
        let base = if self.minted > self.high_water { self.minted } else { self.high_water };
        self.minted = base.saturating_add(1);
        IntentId(self.minted)
    }

    pub fn admit(&mut self, intents: &[Intent]) -> Vec<Intent> {
        if intents.is_empty() {
            return Vec::new();
        }
        if intents.len() == 1 {
            let id = intents[0].id.0;
            if id <= self.high_water {
                return Vec::new();
            }
            self.high_water = id;
            return vec![intents[0]];
        }
        let mut sorted = intents.to_vec();
        sorted.sort_by_key(|i| i.id);
        let mut fresh: Vec<Intent> = Vec::with_capacity(sorted.len());
        for intent in sorted {
            if intent.id.0 <= self.high_water {
                continue;
            }
            if let Some(last) = fresh.last() {
                if last.id == intent.id {
                    continue;
                }
            }
            fresh.push(intent);
        }
        if let Some(last) = fresh.last() {
            self.high_water = last.id.0;
        }
        fresh
    }
}
