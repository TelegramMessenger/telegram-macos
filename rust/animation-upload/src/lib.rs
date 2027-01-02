#![forbid(unsafe_code)]

mod machine;
mod names;
mod plan;

pub use machine::{Effect, Machine, Notice, OwnedFile, Reply};
pub use names::{name_hint, upload_key};
pub use plan::Plan;

use std::collections::BTreeMap;

pub struct File<'a> {
    pub name: &'a str,
    pub bytes: &'a [u8],
}

pub struct Document {
    pub source: usize,
    pub message_id: i32,
    pub file_name: Option<String>,
    pub caption: String,
    pub size: i64,
}

#[derive(Default)]
pub struct Window {
    pub message_ids: Vec<i32>,
    pub documents: Vec<Document>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SendResult {
    Left,
    Failed,
    TimedOut,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Event<'a> {
    CannotDownload(i32),
    Mismatch(&'a str, i32),
    Found(&'a str, i32),
    CannotRead(i32),
    CannotReadRecent,
    Scanned { posted: usize, missing: usize, newest: i32 },
    CapReached(usize),
    Failed(&'a str),
    TimedOut(&'a str),
    Unconfirmed(&'a str),
}

impl Event<'_> {
    /// Existing debug upload log wording, in the same order as channel operations.
    pub fn line(self) -> String {
        match self {
            Self::CannotDownload(id) => format!("message {id}: cannot download it"),
            Self::Mismatch(name, id) => format!("{name}: message {id} carries its name but different bytes"),
            Self::Found(name, id) => format!("{name}: found as {id}"),
            Self::CannotRead(from) => format!("cannot read the channel history after {from}"),
            Self::CannotReadRecent => "cannot read the latest channel history".into(),
            Self::Scanned { posted, missing, newest } => {
                format!("{posted} already posted, {missing} to post, newest message {newest}")
            }
            Self::CapReached(cap) => format!("post cap of {cap} reached, stopping"),
            Self::Failed(name) => format!("{name}: sending failed"),
            Self::TimedOut(name) => format!("{name}: still in the outgoing queue, checking the channel"),
            Self::Unconfirmed(name) => format!("{name}: not confirmed; stopping the run"),
        }
    }
}

pub trait Channel {
    fn scan(&mut self, from: i32) -> Option<Window>;
    fn download(&mut self, document: &Document) -> Option<&[u8]>;
    fn send(&mut self, name: &str, bytes: &[u8]) -> SendResult;
    fn sleep(&mut self, seconds: f64);
    fn log(&mut self, event: Event<'_>);
}

#[derive(Clone, Copy, Debug)]
pub struct Timing {
    pub attempts: i64,
    pub interval: f64,
    pub post_delay: f64,
}

impl Default for Timing {
    fn default() -> Self {
        Self { attempts: 6, interval: 10.0, post_delay: 2.0 }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Refusal {
    NonAsciiFileName,
    NegativeAttempts,
    HistoryOverflow,
    InvalidCorpus,
    InvalidStep,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Outcome<'a> {
    pub posted: BTreeMap<&'a str, i32>,
    pub unconfirmed: Vec<&'a str>,
    pub mismatched: Vec<&'a str>,
    pub posts_made: usize,
    pub stopped_early: bool,
    pub history_readable: bool,
}
