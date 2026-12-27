use crate::{Key, Refusal, trimmed};
use std::collections::HashMap;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub struct Speaker {
    pub agent: i64,
    pub round: Option<i64>,
    pub summary: bool,
}

impl Speaker {
    pub fn new(agent: i64) -> Self {
        Self { agent, ..Self::default() }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CardState {
    Done,
    Failed,
    Stopped,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Edit {
    OpenBubble(i32, Option<Speaker>),
    Write(String, i32),
    CloseBubble(i32, String),
    Answer(String, Option<i32>, Option<Speaker>, Option<i32>),
    Reply(String, i32, Speaker),
    AddCard(i32, String, Option<Speaker>),
    ShowCard(i32, String),
    UpdateCard(i32, String),
    MoveCard(i32, i32),
    SettleCard(i32, CardState),
    KeepCard(i32),
    AddStopped(i32, i32, i32, Option<i32>, Option<Speaker>),
    AddError(String, Speaker),
    Announce,
    AskAgain(i32),
    Expire(i32),
    FailCompaction(i32),
    ReplaceStoppedText(i32),
    Link(i32, Key),
    Remove(i32),
}

impl Edit {
    pub(crate) fn keep(words: &str, id: i32) -> Self {
        match trimmed(words) {
            "" => Self::Remove(id),
            text => Self::CloseBubble(id, text.into()),
        }
    }

    pub(crate) fn stopped(
        id: i32,
        start: f64,
        now: f64,
        after: Option<i32>,
        speaker: Option<Speaker>,
    ) -> Result<Self, Refusal> {
        let seconds = |value: f64| {
            let time = value.trunc();
            if (i32::MIN as f64..=i32::MAX as f64).contains(&time) {
                Ok(time as i32)
            } else {
                Err(Refusal::InvalidTime)
            }
        };
        Ok(Self::AddStopped(id, seconds(start)?, seconds(now)?, after, speaker))
    }
}

#[derive(Default)]
pub struct HistoryRecord {
    pub id: i32,
    pub outgoing: bool,
    pub widget: bool,
    pub agent: Option<i64>,
    pub can_continue: Option<bool>,
}

#[derive(Clone, Copy)]
pub struct History<'a> {
    pub records: &'a [HistoryRecord],
    pub next: i32,
}

impl History<'_> {
    pub fn asked(self) -> Option<i32> {
        self.records.iter().rev().find(|r| r.outgoing).map(|r| r.id)
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Action {
    Resume,
    Retry,
}

#[derive(Debug, PartialEq, Eq)]
pub enum RetryCommand {
    Run(i32, Action),
    Ignore,
    Pass,
}

pub fn action(can_continue: bool, can_retry: bool) -> Option<Action> {
    if can_continue { Some(Action::Resume) } else { can_retry.then_some(Action::Retry) }
}

impl HistoryRecord {
    pub fn keeps_retry(&self) -> bool {
        self.can_continue == Some(false)
    }
}

pub fn live(records: &[HistoryRecord], before: Option<i32>) -> Option<&HistoryRecord> {
    let end = before.and_then(|id| records.iter().position(|r| r.id == id)).unwrap_or(records.len());
    records[..end].iter().rev().find(|r| r.can_continue.is_some() || r.outgoing).filter(|r| r.can_continue.is_some())
}

pub fn followed(records: &[HistoryRecord], id: i32) -> bool {
    records.iter().position(|r| r.id == id).is_some_and(|i| records[i + 1..].iter().any(|r| r.outgoing))
}

pub fn retry_command(
    records: &[HistoryRecord],
    before: Option<i32>,
    can_retry: impl FnOnce(i32) -> bool,
    ran: impl FnOnce(i32) -> bool,
) -> RetryCommand {
    let Some(card) = live(records, before) else { return RetryCommand::Pass };
    if ran(card.id) {
        return RetryCommand::Ignore;
    }
    let resume = card.can_continue == Some(true);
    action(resume, !resume && can_retry(card.id)).map_or(RetryCommand::Pass, |a| RetryCommand::Run(card.id, a))
}

#[derive(Clone, Copy)]
pub enum Unfinished {
    Words,
    Steps(Option<f64>),
    Task(i64),
    Question(bool),
    Compaction,
    StoppedText,
}

#[derive(Debug, Default, PartialEq)]
pub struct RestoredTurn {
    pub id: Key,
    pub bubble: Option<i32>,
    pub card: Option<i32>,
    pub started: Option<f64>,
}

#[derive(Default)]
pub struct Restoration {
    pub edits: Vec<Edit>,
    pub turns: Vec<RestoredTurn>,
    pub tasks: Vec<(i32, i64)>,
}

pub fn restore(records: &[(i32, Option<Key>, Unfinished)]) -> Restoration {
    let mut result = Restoration::default();
    let mut indices = HashMap::new();
    let waiting = records.iter().rev().find_map(|&(id, turn, u)| match u {
        Unfinished::Words => Some((id, turn?)),
        _ => None,
    });
    if let Some((id, turn)) = waiting {
        indices.insert(turn, 0);
        result.turns.push(RestoredTurn { id: turn, bubble: Some(id), ..Default::default() });
        result.edits.push(Edit::Write(String::new(), id));
    }
    for &(id, turn, u) in records {
        result.edits.push(match u {
            Unfinished::Words if waiting.is_some_and(|w| w.0 == id) => continue,
            Unfinished::Words => Edit::Remove(id),
            Unfinished::Steps(started) => {
                if let Some(key) = turn {
                    let i = *indices.entry(key).or_insert_with(|| {
                        result.turns.push(RestoredTurn { id: key, ..Default::default() });
                        result.turns.len() - 1
                    });
                    result.turns[i].card = Some(id);
                    result.turns[i].started = started;
                    continue;
                }
                Edit::SettleCard(id, CardState::Failed)
            }
            Unfinished::Task(task) => {
                result.tasks.push((id, task));
                continue;
            }
            Unfinished::Question(true) => Edit::AskAgain(id),
            Unfinished::Question(false) => Edit::Expire(id),
            Unfinished::Compaction => Edit::FailCompaction(id),
            Unfinished::StoppedText => Edit::ReplaceStoppedText(id),
        });
    }
    result
}
