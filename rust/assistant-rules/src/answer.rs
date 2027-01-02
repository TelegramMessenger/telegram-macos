use crate::{CardState, Edit, History, Key, Refusal, Speaker, characters, trimmed};
use std::collections::HashMap;
use std::hash::{BuildHasherDefault, Hasher};
use telegram_characters::is_same;

pub struct Answer {
    pub asked: Option<i32>,
    pub bubble: Option<i32>,
    pub card: Option<i32>,
    pub turn: Option<Key>,
    pub over: bool,
    started: f64,
    resumes: bool,
    speaker: Option<Speaker>,
    shown: String,
    words: String,
    queued: bool,
}

impl Answer {
    pub fn new(started: f64, speaker: Option<Speaker>, turn: Option<Key>, card: Option<i32>, shown: &str) -> Self {
        Self {
            asked: None,
            bubble: None,
            card,
            turn,
            over: false,
            started,
            resumes: card.is_some(),
            speaker,
            shown: shown.into(),
            words: String::new(),
            queued: false,
        }
    }

    pub fn begin(&mut self, history: History<'_>, placeholder: Option<i32>) -> Vec<Edit> {
        self.asked = history.asked();
        let mut resumed = history.records.iter().filter(|r| Some(r.id) == placeholder || Some(r.id) == self.card);
        if self.speaker.is_none() {
            self.speaker = resumed.clone().find_map(|r| r.agent).map(Speaker::new);
        }
        if let Some(id) = placeholder
            && resumed.any(|r| r.id == id)
        {
            self.bubble = Some(id);
            return vec![Edit::Write(String::new(), id)];
        }
        if self.card.is_some() && placeholder.is_none() {
            return vec![];
        }
        vec![self.open(history.next)]
    }

    fn open(&mut self, id: i32) -> Edit {
        self.bubble = Some(id);
        Edit::OpenBubble(id, self.speaker)
    }

    pub fn join(&mut self, turn: Key) -> Vec<Edit> {
        self.turn = Some(turn);
        [self.bubble, self.card].into_iter().flatten().map(|id| Edit::Link(id, turn)).collect()
    }

    fn link(&self, id: i32, edits: &mut Vec<Edit>) {
        if let Some(turn) = self.turn {
            edits.push(Edit::Link(id, turn))
        }
    }

    pub fn queue(&mut self) {
        self.queued = true
    }
    pub fn leave_queue(&mut self) -> bool {
        std::mem::take(&mut self.queued)
    }

    pub fn write(&mut self, delta: &str, h: History<'_>) -> Vec<Edit> {
        if let Some(id) = self.bubble {
            self.words.push_str(delta);
            return vec![Edit::Write(delta.into(), id)];
        }
        self.words = delta.into();
        let mut edits = Vec::new();
        let id = if let Some(card) = self.card
            && h.records.last().is_some_and(|r| r.id == card && r.widget)
        {
            self.bubble = Some(card);
            self.card = Some(h.next);
            edits.push(Edit::MoveCard(card, h.next));
            card
        } else {
            edits.push(self.open(h.next));
            h.next
        };
        self.link(h.next, &mut edits);
        edits.push(Edit::Write(delta.into(), id));
        edits
    }

    pub fn show(&mut self, steps: &str, next: i32) -> Vec<Edit> {
        if self.over {
            return vec![];
        }
        if let Some(card) = self.card {
            return vec![Edit::UpdateCard(card, steps.into())];
        }
        let mut edits = Vec::new();
        self.shown.push_str(&self.words);
        let words = std::mem::take(&mut self.words);
        let id = match self.bubble.take() {
            Some(id) if trimmed(&words).is_empty() => {
                edits.push(Edit::ShowCard(id, steps.into()));
                id
            }
            other => {
                if let Some(id) = other {
                    edits.push(Edit::CloseBubble(id, words));
                }
                edits.push(Edit::AddCard(next, steps.into(), self.speaker));
                next
            }
        };
        self.card = Some(id);
        self.link(id, &mut edits);
        edits
    }

    pub fn drop_card(&mut self) -> Vec<Edit> {
        self.card.take().map(Edit::Remove).into_iter().collect()
    }

    fn end(&mut self, state: CardState, steps: Option<&str>, next: i32) -> Vec<Edit> {
        let mut edits = Vec::new();
        if let Some(steps) = steps {
            edits = self.show(steps, next)
        } else if self.resumes
            && let Some(id) = self.card
        {
            edits.push(Edit::SettleCard(id, state))
        }
        self.over = true;
        if state != CardState::Done
            && let Some(id) = self.bubble
        {
            edits.push(Edit::keep(&self.words, id))
        }
        edits
    }

    pub fn finish(&mut self, reply: &str, steps: Option<&str>, next: i32) -> Vec<Edit> {
        let mut edits = self.end(CardState::Done, steps, next);
        let mut rest = reply;
        for shown in characters(&self.shown) {
            let Some(first) = characters(rest).next().filter(|c| is_same(c, shown)) else {
                rest = reply;
                break;
            };
            rest = &rest[first.len()..];
        }
        let text = trimmed(rest);
        if text.is_empty() {
            edits.extend(self.card.map(Edit::KeepCard));
            edits.extend(self.bubble.map(Edit::Remove));
        } else {
            edits.push(Edit::Answer(text.into(), self.bubble, self.speaker, self.asked));
        }
        if !trimmed(reply).is_empty() {
            edits.push(Edit::Announce)
        }
        edits
    }

    pub fn stop(&mut self, steps: Option<&str>, next: i32, now: f64, after: Option<i32>) -> Result<Vec<Edit>, Refusal> {
        let stopped = if steps.is_none() && !self.resumes {
            Some(Edit::stopped(next, self.started, now, after, self.speaker)?)
        } else {
            None
        };
        let mut edits = self.end(CardState::Stopped, steps, next);
        edits.extend(stopped);
        Ok(edits)
    }

    pub fn fail(&mut self, steps: Option<&str>, next: i32) -> Vec<Edit> {
        self.end(CardState::Failed, steps, next)
    }

    pub fn suspend(&mut self, next: i32) -> Vec<Edit> {
        self.over = true;
        let mut edits = Vec::new();
        if let Some(id) = self.bubble {
            if self.words.is_empty() {
                self.link(id, &mut edits);
                return edits;
            }
            edits.push(Edit::CloseBubble(id, self.words.clone()));
        }
        edits.push(self.open(next));
        self.link(next, &mut edits);
        edits
    }

    pub fn abandon(&mut self) {
        self.over = true;
    }
}

/// Multiplicative hasher for the small integer fields of a speaker, in place of the SipHash default.
#[derive(Default)]
struct Fields(u64);

impl Fields {
    fn add(&mut self, word: u64) {
        self.0 = (self.0.rotate_left(5) ^ word).wrapping_mul(0x517c_c1b7_2722_0a95);
    }
}

impl Hasher for Fields {
    fn finish(&self) -> u64 {
        self.0.rotate_left(26)
    }
    fn write(&mut self, bytes: &[u8]) {
        for &byte in bytes {
            self.add(u64::from(byte));
        }
    }
    fn write_u8(&mut self, value: u8) {
        self.add(u64::from(value));
    }
    fn write_u64(&mut self, value: u64) {
        self.add(value);
    }
    fn write_i64(&mut self, value: i64) {
        self.add(value as u64);
    }
    fn write_isize(&mut self, value: isize) {
        self.add(value as u64);
    }
    fn write_usize(&mut self, value: usize) {
        self.add(value as u64);
    }
}

type Quick<K, V> = HashMap<K, V, BuildHasherDefault<Fields>>;

pub struct GroupAnswer {
    pub asked: Option<i32>,
    pub replies: Vec<String>,
    pub over: bool,
    started: f64,
    turns: Quick<i64, Speaker>,
    bubbles: Quick<Speaker, (i32, String)>,
}

impl GroupAnswer {
    pub fn new(started: f64, history: History<'_>) -> Self {
        Self {
            asked: history.asked(),
            replies: vec![],
            over: false,
            started,
            turns: Quick::default(),
            bubbles: Quick::default(),
        }
    }

    fn open(&mut self, s: Speaker, next: i32) -> Vec<Edit> {
        if let std::collections::hash_map::Entry::Vacant(entry) = self.bubbles.entry(s) {
            entry.insert((next, String::new()));
            vec![Edit::OpenBubble(next, Some(s))]
        } else {
            vec![]
        }
    }

    pub fn start(&mut self, s: Speaker, next: i32) -> Vec<Edit> {
        self.turns.insert(s.agent, s);
        self.open(s, next)
    }

    pub fn write(&mut self, words: &str, agent: i64, next: i32) -> Vec<Edit> {
        let s = self.turns.get(&agent).copied().unwrap_or(Speaker::new(agent));
        let mut edits = self.start(s, next);
        if let Some((id, text)) = self.bubbles.get_mut(&s) {
            text.push_str(words);
            edits.push(Edit::Write(words.into(), *id));
        }
        edits
    }

    fn turn(&self, s: Speaker) -> Speaker {
        if self.bubbles.contains_key(&s) { s } else { self.turns.get(&s.agent).copied().unwrap_or(s) }
    }

    fn leave(&mut self, s: Speaker) -> Option<(i32, String)> {
        if self.turns.get(&s.agent) == Some(&s) {
            self.turns.remove(&s.agent);
        }
        self.bubbles.remove(&s)
    }

    pub fn reply(&mut self, text: &str, s: Speaker, next: i32) -> Vec<Edit> {
        let turn = self.turn(s);
        let mut edits = self.open(turn, next);
        if let Some((id, _)) = self.leave(turn) {
            let text = trimmed(text);
            if text.is_empty() {
                edits.push(Edit::Remove(id))
            } else {
                self.replies.push(text.into());
                edits.push(Edit::Reply(text.into(), id, s));
            }
        }
        edits
    }

    pub fn pass(&mut self, s: Speaker) -> Vec<Edit> {
        self.leave(self.turn(s)).map(|(id, _)| Edit::Remove(id)).into_iter().collect()
    }

    fn close(&mut self, agent: i64) -> Option<Edit> {
        let (id, words) = self.leave(*self.turns.get(&agent)?)?;
        Some(Edit::keep(&words, id))
    }

    pub fn fail(&mut self, agent: i64, error: &str) -> Vec<Edit> {
        self.close(agent).into_iter().chain([Edit::AddError(error.into(), Speaker::new(agent))]).collect()
    }

    pub fn stop(&mut self, agent: Option<i64>, next: i32, now: f64) -> Result<Vec<Edit>, Refusal> {
        if agent.is_some_and(|a| !self.turns.contains_key(&a)) {
            return Ok(vec![]);
        }
        let stopped = Edit::stopped(next, self.started, now, None, agent.map(Speaker::new))?;
        let mut edits = match agent {
            Some(a) => self.close(a).into_iter().collect(),
            None => self.finish(),
        };
        edits.push(stopped);
        Ok(edits)
    }

    pub fn finish(&mut self) -> Vec<Edit> {
        let mut bubbles: Vec<_> = self.bubbles.drain().map(|(_, b)| b).collect();
        self.abandon();
        bubbles.sort_by_key(|b| b.0);
        bubbles.into_iter().map(|(id, words)| Edit::keep(&words, id)).collect()
    }

    pub fn abandon(&mut self) {
        self.over = true;
        self.turns.clear();
        self.bubbles.clear();
    }
}
