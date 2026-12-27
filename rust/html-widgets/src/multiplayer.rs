use crate::{Fallback, ascii};
use std::collections::HashMap;
use std::hash::Hash;
pub fn player_name(name: &str) -> Result<&str, Fallback> {
    let name = name.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}');
    if name.is_empty() {
        return Ok("Player");
    }
    if name.encode_utf16().count() <= 24 {
        return Ok(name);
    }
    let name = ascii(name)?;
    Ok(if name.as_bytes().get(23..25) == Some(b"\r\n") { &name[..23] } else { &name[..24] })
}

pub enum Failure {
    Load,
    Read,
    Write,
}

pub enum Reply<I> {
    State,
    Ack(I),
    Error(Option<I>),
    Other,
}

#[derive(Default)]
pub struct Connection<I, A> {
    connected: bool,
    attempts: u8,
    retry: f64,
    ping: f64,
    pending: HashMap<I, A>,
}

impl<I: Eq + Hash, A> Connection<I, A> {
    pub fn connected(&self) -> bool {
        self.connected
    }

    pub fn can_retry(&self, now: f64) -> bool {
        now >= self.retry
    }

    pub fn take_ping(&mut self, now: f64) -> bool {
        if self.connected && now - self.ping >= 5. {
            self.ping = now;
            true
        } else {
            false
        }
    }

    pub fn failed(&mut self, failure: Failure, now: f64) {
        self.retry = now
            + match failure {
                Failure::Load => 4.,
                Failure::Write => {
                    self.connected = false;
                    2.
                }
                Failure::Read => {
                    self.connected = false;
                    self.attempts = (self.attempts + 1).min(6);
                    1.6f64.powf(self.attempts.into()).min(12.)
                }
            };
    }

    pub fn send<'a>(&mut self, id: I, kind: &'a str, action: A) -> Option<&'a str> {
        if !self.connected || self.pending.len() >= 8 {
            return None;
        }
        self.pending.insert(id, action);
        Some(match kind {
            "raid" => "attack",
            "reset" => "rematch",
            _ => kind,
        })
    }

    pub fn receive(&mut self, reply: Reply<I>) -> impl Iterator<Item = (&I, &A)> {
        let mut resend = false;
        match reply {
            Reply::State => {
                resend = !self.connected;
                self.connected = true;
                self.attempts = 0;
            }
            Reply::Ack(id) | Reply::Error(Some(id)) => {
                self.pending.remove(&id);
            }
            Reply::Error(None) => self.pending.clear(),
            Reply::Other => {}
        }
        self.pending.iter().take(if resend { self.pending.len() } else { 0 })
    }

    pub fn reset(&mut self) {
        self.connected = false;
        self.attempts = 0;
        self.retry = 0.;
        self.pending.clear()
    }
}
