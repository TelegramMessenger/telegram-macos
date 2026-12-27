use crate::{Channel, Event, File, Outcome, Refusal, SendResult, Timing, Window, name_hint};
use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use telegram_characters::canonical;

pub struct Plan<'a> {
    files: &'a [File<'a>],
    timing: Timing,
    names: HashSet<&'a str>,
    sizes: HashSet<i64>,
    matches: HashMap<&'a [u8], Vec<&'a str>>,
    newest: i32,
    inspected: HashSet<i32>,
    posted: BTreeMap<&'a str, i32>,
    mismatched: BTreeSet<&'a str>,
    posts_made: usize,
}

impl<'a> Plan<'a> {
    pub fn new(files: &'a [File<'a>], timing: Timing) -> Result<Self, Refusal> {
        if timing.attempts < 0 {
            return Err(Refusal::NegativeAttempts);
        }
        let mut names = HashSet::new();
        let mut sizes = HashSet::new();
        let mut matches: HashMap<_, Vec<_>> = HashMap::new();
        for file in files {
            if !file.name.is_ascii() {
                return Err(Refusal::NonAsciiFileName);
            }
            names.insert(file.name);
            sizes.insert(file.bytes.len() as i64);
            matches.entry(file.bytes).or_default().push(file.name);
        }
        Ok(Self {
            files,
            timing,
            names,
            sizes,
            matches,
            newest: 0,
            inspected: HashSet::new(),
            posted: BTreeMap::new(),
            mismatched: BTreeSet::new(),
            posts_made: 0,
        })
    }

    fn absorb(&mut self, mut window: Window, channel: &mut impl Channel) {
        if let Some(id) = window.message_ids.into_iter().max() {
            self.newest = self.newest.max(id);
        }
        window.documents.sort_by_key(|d| d.message_id);
        for document in window.documents {
            let id = document.message_id;
            self.newest = self.newest.max(id);
            if !self.inspected.insert(id) {
                continue;
            }
            let hinted = name_hint(document.file_name.as_deref(), &document.caption)
                .and_then(|name| self.names.get(canonical(name).as_ref()).copied());
            if hinted.is_none() && !self.sizes.contains(&document.size) {
                continue;
            }
            let Some(data) = channel.download(&document) else {
                channel.log(Event::CannotDownload(id));
                self.inspected.remove(&id);
                continue;
            };
            let Some(matches) = self.matches.get(data) else {
                if let Some(name) = hinted
                    && !self.posted.contains_key(name)
                {
                    self.mismatched.insert(name);
                    channel.log(Event::Mismatch(name, id));
                }
                continue;
            };
            for &name in matches {
                if let std::collections::btree_map::Entry::Vacant(slot) = self.posted.entry(name) {
                    slot.insert(id);
                    self.mismatched.remove(name);
                    channel.log(Event::Found(name, id));
                }
            }
        }
    }

    fn read_recent(&mut self, channel: &mut impl Channel) -> bool {
        let Some(window) = channel.scan((self.newest - 10).max(0)) else {
            channel.log(Event::CannotReadRecent);
            return false;
        };
        self.absorb(window, channel);
        true
    }

    fn read_all(&mut self, channel: &mut impl Channel) -> Result<bool, Refusal> {
        let mut from = 0;
        let mut empty = 0;
        while empty < 3 {
            let Some(window) = channel.scan(from) else {
                channel.log(Event::CannotRead(from));
                return Ok(false);
            };
            empty = if window.message_ids.is_empty() { empty + 1 } else { 0 };
            self.absorb(window, channel);
            from = from.checked_add(100).ok_or(Refusal::HistoryOverflow)?;
        }
        Ok(true)
    }

    pub fn run(&mut self, channel: &mut impl Channel) -> Result<Outcome<'a>, Refusal> {
        if !self.read_all(channel)? {
            return Ok(self.outcome(true, false));
        }
        let missing: Vec<_> = self.files.iter().filter(|f| !self.posted.contains_key(f.name)).collect();
        let cap = missing.len();
        channel.log(Event::Scanned { posted: self.files.len() - cap, missing: cap, newest: self.newest });
        for file in missing {
            let name = file.name;
            if self.posted.contains_key(name) {
                continue;
            }
            if !self.read_recent(channel) {
                return Ok(self.outcome(true, false));
            }
            if self.posted.contains_key(name) {
                continue;
            }
            if self.posts_made >= cap {
                channel.log(Event::CapReached(cap));
                return Ok(self.outcome(true, true));
            }
            self.posts_made += 1;
            match channel.send(name, file.bytes) {
                SendResult::Failed => channel.log(Event::Failed(name)),
                SendResult::TimedOut => channel.log(Event::TimedOut(name)),
                SendResult::Left => {}
            }
            for attempt in 0..self.timing.attempts {
                if attempt > 0 {
                    channel.sleep(self.timing.interval)
                }
                self.read_recent(channel);
                if self.posted.contains_key(name) {
                    break;
                }
            }
            if !self.posted.contains_key(name) {
                channel.log(Event::Unconfirmed(name));
                return Ok(self.outcome(true, true));
            }
            channel.sleep(self.timing.post_delay);
        }
        Ok(self.outcome(false, true))
    }

    fn outcome(&self, stopped_early: bool, history_readable: bool) -> Outcome<'a> {
        Outcome {
            posted: self.posted.clone(),
            unconfirmed: self.files.iter().map(|f| f.name).filter(|name| !self.posted.contains_key(name)).collect(),
            mismatched: self.mismatched.iter().copied().collect(),
            posts_made: self.posts_made,
            stopped_early,
            history_readable,
        }
    }
}
