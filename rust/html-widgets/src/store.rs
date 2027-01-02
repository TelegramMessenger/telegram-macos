use crate::files::{self, Key, Message, Removal};
use crate::values::{Pruning, Values};
use std::collections::HashSet;
use std::sync::{Mutex, PoisonError};

#[derive(Default)]
struct State {
    values: Values<String, Vec<u8>>,
    pruning: Pruning<String>,
}

#[derive(Default)]
pub struct Store(Mutex<State>);

struct Input<'a>(&'a [u8]);

impl<'a> Input<'a> {
    fn take<const N: usize>(&mut self) -> Option<[u8; N]> {
        let (head, rest) = self.0.split_first_chunk::<N>()?;
        self.0 = rest;
        Some(*head)
    }

    fn rest(&mut self) -> &'a [u8] {
        std::mem::take(&mut self.0)
    }

    fn end(&self) -> Option<()> {
        self.0.is_empty().then_some(())
    }

    fn byte(&mut self) -> Option<u8> {
        self.take().map(u8::from_le_bytes)
    }

    fn long(&mut self) -> Option<i64> {
        self.take().map(i64::from_le_bytes)
    }

    fn int(&mut self) -> Option<i32> {
        self.take().map(i32::from_le_bytes)
    }

    fn text(&mut self) -> Option<String> {
        let length = u32::from_le_bytes(self.take()?) as usize;
        let (head, rest) = self.0.split_at_checked(length)?;
        self.0 = rest;
        String::from_utf8(head.to_vec()).ok()
    }

    fn message(&mut self) -> Option<Message> {
        Some(Message { peer: self.long()?, namespace: self.int()?, id: self.int()? })
    }

    fn key(&mut self) -> Option<Key<String>> {
        let base = self.text()?;
        let account = self.long()?;
        let message = self.message()?;
        let profile = match self.byte()? {
            0 => false,
            1 => true,
            _ => return None,
        };
        Some(Key { base, account, message, profile })
    }
}

impl Store {
    pub fn run(&self, request: &[u8]) -> Option<Vec<u8>> {
        let mut input = Input(request);
        let operation = input.byte()?;
        let mut state = self.0.lock().unwrap_or_else(PoisonError::into_inner);
        match operation {
            1 => {
                let key = input.key()?;
                input.end()?;
                let path = key.path(&key.base);
                return Some(state.values.local(key, || files::read(&path).unwrap_or_default()).clone());
            }
            2 => {
                let key = input.key()?;
                input.end()?;
                return Some(state.values.session(&key).cloned().unwrap_or_default());
            }
            3 => {
                let key = input.key()?;
                return Some(vec![u8::from(state.values.set_local(key, input.rest().to_vec()))]);
            }
            4 => {
                let key = input.key()?;
                state.values.set_session(key, input.rest().to_vec());
            }
            5 => {
                let key = input.key()?;
                input.end()?;
                if let Some(values) = state.values.take(&key) {
                    files::save(&key, values);
                }
            }
            6 => {
                input.end()?;
                for (key, values) in state.values.take_all() {
                    files::save(&key, values);
                }
            }
            7 => {
                let base = input.text()?;
                let mut messages = HashSet::new();
                let removal = match input.byte()? {
                    0 => Removal::All,
                    1 => Removal::Peer(input.long()?),
                    2 => {
                        while input.end().is_none() {
                            messages.insert(input.message()?);
                        }
                        Removal::Messages(&messages)
                    }
                    _ => return None,
                };
                input.end()?;
                state.values.forget(&base, &removal);
                files::remove(&removal, &base);
            }
            8 => {
                let now = f64::from_le_bytes(input.take()?);
                return Some(vec![u8::from(state.pruning.start(input.text()?, now))]);
            }
            9 => {
                let base = input.text()?;
                input.end()?;
                let mut bytes = Vec::new();
                for message in files::messages(&base) {
                    bytes.extend(message.peer.to_le_bytes());
                    bytes.extend(message.namespace.to_le_bytes());
                    bytes.extend(message.id.to_le_bytes());
                }
                return Some(bytes);
            }
            _ => return None,
        }
        Some(Vec::new())
    }
}
