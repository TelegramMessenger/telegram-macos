use telegram_characters::{cluster_end, is_same, joins_the_last};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Speaker {
    pub agent: i64,
    pub round: Option<i64>,
    pub summary: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CardState {
    Done,
    Failed,
    Stopped,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum HistoryEdit {
    OpenBubble(i32, Option<Speaker>),
    Write(String, i32),
    CloseBubble(i32, String),
    Answer(String, Option<i32>, Option<Speaker>, Option<i32>),
    AddCard(i32, String, Option<Speaker>),
    ShowCard(i32, String),
    UpdateCard(i32, String),
    MoveCard(i32, i32),
    SettleCard(i32, CardState),
    KeepCard(i32),
    AddStopped(i32, i32, i32, Option<i32>, Option<Speaker>),
    Announce,
    Link(i32, String),
    Remove(i32),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Record {
    pub id: i32,
    pub outgoing: bool,
    pub has_widget: bool,
    pub agent: Option<i64>,
}

#[derive(Clone, Debug)]
pub struct Answer {
    asked: Option<i32>,
    bubble: Option<i32>,
    card: Option<i32>,
    turn: Option<String>,
    is_over: bool,
    started: i32,
    resumes_card: bool,
    speaker: Option<Speaker>,
    shown: String,
    words: String,
    is_queued: bool,
}

fn trimmed(text: &str) -> &str {
    text.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}')
}

fn after<'a>(text: &'a str, prefix: &str) -> Option<&'a str> {
    if prefix.is_empty() {
        return None;
    }
    if let Some(rest) = text.strip_prefix(prefix) {
        let Some(next) = rest.chars().next() else { return Some(rest) };
        let (start, last) = prefix.char_indices().next_back()?;
        if (next.is_ascii() || !joins_the_last(last))
            && cluster_end(&text[..prefix.len() + next.len_utf8()], start) == prefix.len()
        {
            return Some(rest);
        }
    }
    let (mut at, mut from) = (0, 0);
    while from < prefix.len() {
        if at >= text.len() {
            return None;
        }
        let (end, to) = (cluster_end(text, at), cluster_end(prefix, from));
        if !is_same(&text[at..end], &prefix[from..to]) {
            return None;
        }
        (at, from) = (end, to);
    }
    Some(&text[at..])
}

impl Answer {
    pub fn new(started: i32, speaker: Option<Speaker>, turn: Option<String>, card: Option<i32>, shown: String) -> Self {
        Self {
            asked: None,
            bubble: None,
            card,
            turn,
            is_over: false,
            started,
            resumes_card: card.is_some(),
            speaker,
            shown,
            words: String::new(),
            is_queued: false,
        }
    }

    pub fn asked(&self) -> Option<i32> {
        self.asked
    }

    pub fn bubble(&self) -> Option<i32> {
        self.bubble
    }

    pub fn card(&self) -> Option<i32> {
        self.card
    }

    pub fn turn(&self) -> Option<&str> {
        self.turn.as_deref()
    }

    pub fn is_over(&self) -> bool {
        self.is_over
    }

    pub fn begin(&mut self, records: &[Record], next: i32, placeholder: Option<i32>) -> Vec<HistoryEdit> {
        self.asked = records.iter().rfind(|record| record.outgoing).map(|record| record.id);
        let resumed = |record: &&Record| Some(record.id) == placeholder || Some(record.id) == self.card;
        if self.speaker.is_none() {
            let agent = records.iter().filter(resumed).find_map(|record| record.agent);
            self.speaker = agent.map(|agent| Speaker { agent, round: None, summary: false });
        }
        if let Some(placeholder) = placeholder
            && records.iter().any(|record| record.id == placeholder)
        {
            self.bubble = Some(placeholder);
            return vec![HistoryEdit::Write(String::new(), placeholder)];
        }
        if self.card.is_some() && placeholder.is_none() {
            return Vec::new();
        }
        vec![self.open(next)]
    }

    pub fn join(&mut self, turn: &str) -> Vec<HistoryEdit> {
        self.turn = Some(turn.to_owned());
        let messages = [self.bubble, self.card].into_iter().flatten();
        messages.map(|id| HistoryEdit::Link(id, turn.to_owned())).collect()
    }

    pub fn queue(&mut self) {
        self.is_queued = true;
    }

    pub fn leave_queue(&mut self) -> bool {
        std::mem::take(&mut self.is_queued)
    }

    pub fn write(&mut self, delta: &str, records: &[Record], next: i32) -> Vec<HistoryEdit> {
        if let Some(bubble) = self.bubble {
            self.words.push_str(delta);
            return vec![HistoryEdit::Write(delta.to_owned(), bubble)];
        }
        self.words = delta.to_owned();
        let moved = records.last().filter(|last| Some(last.id) == self.card && last.has_widget).map(|last| last.id);
        let (mut edits, target) = match moved {
            Some(card) => {
                self.bubble = Some(card);
                self.card = Some(next);
                (vec![HistoryEdit::MoveCard(card, next)], card)
            }
            None => (vec![self.open(next)], next),
        };
        edits.extend(self.linked(next));
        edits.push(HistoryEdit::Write(delta.to_owned(), target));
        edits
    }

    pub fn show(&mut self, steps: &str, next: i32) -> Vec<HistoryEdit> {
        if self.is_over {
            return Vec::new();
        }
        if let Some(card) = self.card {
            return vec![HistoryEdit::UpdateCard(card, steps.to_owned())];
        }
        let words = std::mem::take(&mut self.words);
        let bubble = self.bubble.take();
        self.shown.push_str(&words);
        if let Some(bubble) = bubble
            && trimmed(&words).is_empty()
        {
            self.card = Some(bubble);
            let mut edits = vec![HistoryEdit::ShowCard(bubble, steps.to_owned())];
            edits.extend(self.linked(bubble));
            return edits;
        }
        self.card = Some(next);
        let mut edits: Vec<_> = bubble.map(|id| HistoryEdit::CloseBubble(id, words)).into_iter().collect();
        edits.push(HistoryEdit::AddCard(next, steps.to_owned(), self.speaker));
        edits.extend(self.linked(next));
        edits
    }

    pub fn drop_card(&mut self) -> Vec<HistoryEdit> {
        self.card.take().map(HistoryEdit::Remove).into_iter().collect()
    }

    pub fn finish(&mut self, reply: &str, steps: Option<&str>, next: i32) -> Vec<HistoryEdit> {
        let mut edits = self.end(CardState::Done, steps, next);
        let rest = after(reply, &self.shown);
        let text = trimmed(rest.unwrap_or(reply));
        if text.is_empty() {
            edits.extend(self.card.map(HistoryEdit::KeepCard));
            edits.extend(self.bubble.map(HistoryEdit::Remove));
        } else {
            edits.push(HistoryEdit::Answer(text.to_owned(), self.bubble, self.speaker, self.asked));
        }
        if !trimmed(reply).is_empty() {
            edits.push(HistoryEdit::Announce);
        }
        edits
    }

    pub fn stop(&mut self, steps: Option<&str>, next: i32, now: i32, continue_after: Option<i32>) -> Vec<HistoryEdit> {
        let mut edits = self.end(CardState::Stopped, steps, next);
        edits.extend(self.keep_words());
        if steps.is_none() && !self.resumes_card {
            edits.push(HistoryEdit::AddStopped(next, self.started, now, continue_after, self.speaker));
        }
        edits
    }

    pub fn fail(&mut self, steps: Option<&str>, next: i32) -> Vec<HistoryEdit> {
        let mut edits = self.end(CardState::Failed, steps, next);
        edits.extend(self.keep_words());
        edits
    }

    pub fn suspend(&mut self, next: i32) -> Vec<HistoryEdit> {
        self.is_over = true;
        if let Some(bubble) = self.bubble
            && self.words.is_empty()
        {
            return self.linked(bubble).into_iter().collect();
        }
        let closed = self.bubble.map(|id| HistoryEdit::CloseBubble(id, self.words.clone()));
        let mut edits: Vec<_> = closed.into_iter().collect();
        edits.push(self.open(next));
        edits.extend(self.linked(next));
        edits
    }

    pub fn abandon(&mut self) {
        self.is_over = true;
    }

    fn open(&mut self, id: i32) -> HistoryEdit {
        self.bubble = Some(id);
        HistoryEdit::OpenBubble(id, self.speaker)
    }

    fn end(&mut self, state: CardState, steps: Option<&str>, next: i32) -> Vec<HistoryEdit> {
        let edits = match steps {
            Some(steps) => self.show(steps, next),
            None => {
                let card = self.card.filter(|_| self.resumes_card);
                card.map(|card| HistoryEdit::SettleCard(card, state)).into_iter().collect()
            }
        };
        self.is_over = true;
        edits
    }

    fn keep_words(&self) -> Option<HistoryEdit> {
        let text = trimmed(&self.words);
        self.bubble.map(|bubble| {
            if text.is_empty() {
                HistoryEdit::Remove(bubble)
            } else {
                HistoryEdit::CloseBubble(bubble, text.to_owned())
            }
        })
    }

    fn linked(&self, id: i32) -> Option<HistoryEdit> {
        self.turn.clone().map(|turn| HistoryEdit::Link(id, turn))
    }
}
