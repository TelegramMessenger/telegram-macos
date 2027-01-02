use crate::{Document, Event, File, Outcome, Refusal, SendResult, Timing, Window, name_hint};
use std::borrow::Cow;
use std::collections::{BTreeMap, HashMap, HashSet, hash_map::RandomState};
use std::hash::BuildHasher;
use std::ops::Range;
use telegram_characters::{canonical, composed};

/// Ranges of a checked file inside one owned initialization packet.
#[derive(Debug)]
pub struct OwnedFile {
    pub name: Range<usize>,
    pub bytes: Range<usize>,
}

enum Files<'a> {
    Borrowed(&'a [File<'a>]),
    Owned { packet: Vec<u8>, ranges: Vec<OwnedFile> },
}

impl<'a> Files<'a> {
    fn len(&self) -> usize {
        match self {
            Self::Borrowed(files) => files.len(),
            Self::Owned { ranges, .. } => ranges.len(),
        }
    }

    fn get(&self, index: usize) -> Option<File<'_>> {
        match self {
            Self::Borrowed(files) => files.get(index).map(|file| File { name: file.name, bytes: file.bytes }),
            Self::Owned { packet, ranges } => {
                let file = ranges.get(index)?;
                Some(File {
                    name: str::from_utf8(packet.get(file.name.clone())?).ok()?,
                    bytes: packet.get(file.bytes.clone())?,
                })
            }
        }
    }

    fn key(&self, index: usize) -> Option<Cow<'a, str>> {
        match self {
            Self::Borrowed(files) => Some(Cow::Borrowed(files.get(index)?.name)),
            Self::Owned { .. } => Some(Cow::Owned(canonical(self.get(index)?.name).into_owned())),
        }
    }

    fn bytes(&self, index: usize) -> Option<&[u8]> {
        match self {
            Self::Borrowed(files) => Some(files.get(index)?.bytes),
            Self::Owned { packet, ranges } => packet.get(ranges.get(index)?.bytes.clone()),
        }
    }

    fn borrowed_name(&self, index: usize) -> &'a str {
        match self {
            Self::Borrowed(files) => files[index].name,
            Self::Owned { .. } => unreachable!("borrowed plan"),
        }
    }
}

/// A single real channel operation. File indices and the pending document
/// refer to this machine; neither file bytes nor download bytes are cached twice.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Effect {
    Scan(i32),
    Download { source: usize, message_id: i32 },
    Send(usize),
    Sleep(f64),
    Done,
}

pub enum Reply<'a> {
    Begin,
    Scanned(Option<Window>),
    Downloaded(Option<&'a [u8]>),
    Sent(SendResult),
    Slept,
}

/// Log events between I/O operations. File names remain owned by the corpus.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Notice {
    CannotDownload(i32),
    Mismatch(usize, i32),
    Found(usize, i32),
    CannotRead(i32),
    CannotReadRecent,
    Scanned { posted: usize, missing: usize, newest: i32 },
    CapReached(usize),
    Failed(usize),
    TimedOut(usize),
    Unconfirmed(usize),
}

#[derive(Clone, Copy)]
enum Scan {
    All { from: i32, empty: usize },
    BeforeSend { file: usize },
    Confirm { file: usize, attempt: i64 },
}

struct Documents {
    empty: bool,
    remaining: std::vec::IntoIter<Document>,
}

enum Phase {
    Ready,
    Scanning(Scan),
    Downloading { scan: Scan, window: Documents, document: Document, hinted: Option<usize> },
    Sending(usize),
    ConfirmSleep { file: usize, attempt: i64 },
    PostSleep,
    Finished { stopped_early: bool, history_readable: bool },
    Refused,
}

// A size hint is already part of the old eligibility rule. Small groups
// need only direct exact comparisons; hashing the entire file twice is wasted
// work when one or a few candidates have this size. Dense groups use the same
// randomized hash index, still confirming every candidate byte-for-byte.
enum Candidates {
    One(usize),
    Few(Vec<usize>),
    Hashed(HashMap<u64, Vec<usize>>),
}

impl Candidates {
    fn add(&mut self, index: usize, files: &Files<'_>, hash: &RandomState) {
        let key = |index| hash.hash_one(files.bytes(index).expect("validated index"));
        match self {
            Self::One(first) => *self = Self::Few(vec![*first, index]),
            Self::Few(indices) if indices.len() < 3 => indices.push(index),
            Self::Few(indices) => {
                let mut buckets: HashMap<_, Vec<_>> = HashMap::new();
                for &prior in indices.iter().chain(std::iter::once(&index)) {
                    buckets.entry(key(prior)).or_default().push(prior);
                }
                *self = Self::Hashed(buckets);
            }
            Self::Hashed(buckets) => buckets.entry(key(index)).or_default().push(index),
        }
    }

    fn indices(&self, bytes: &[u8], hash: &RandomState) -> Option<&[usize]> {
        match self {
            Self::One(index) => Some(std::slice::from_ref(index)),
            Self::Few(indices) => Some(indices),
            Self::Hashed(buckets) => buckets.get(&hash.hash_one(bytes)).map(Vec::as_slice),
        }
    }
}

/// One upload plan, driven by replies to exactly the operations it requests.
/// The owned form keeps one packed buffer; the legacy driver borrows its files.
/// The size/byte index stores only sizes, hashes and file indices; every match also checks
/// the complete unmodified bytes, including when hashes collide.
pub struct Machine<'a> {
    files: Files<'a>,
    timing: Timing,
    names: HashMap<Cow<'a, str>, usize>,
    groups: Vec<usize>,
    hash: RandomState,
    matches: HashMap<usize, Candidates>,
    newest: i32,
    inspected: HashSet<i32>,
    posted: Vec<Option<(usize, i32)>>,
    mismatched: Vec<Option<usize>>,
    posts_made: usize,
    missing: Vec<usize>,
    cursor: usize,
    notices: Vec<Notice>,
    phase: Phase,
}

impl Machine<'static> {
    pub fn owned(packet: Vec<u8>, ranges: Vec<OwnedFile>, timing: Timing) -> Result<Self, Refusal> {
        if timing.attempts < 0 {
            return Err(Refusal::NegativeAttempts);
        }
        let mut spans = Vec::new();
        for file in &ranges {
            if packet.get(file.bytes.clone()).is_none()
                || packet.get(file.name.clone()).and_then(|name| str::from_utf8(name).ok()).is_none()
            {
                return Err(Refusal::InvalidCorpus);
            }
            for (range, data) in [(&file.name, false), (&file.bytes, true)] {
                if !range.is_empty() {
                    spans.push((range.start, range.end, data));
                }
            }
        }
        spans.sort_unstable();
        for pair in spans.windows(2) {
            if pair[0].1 > pair[1].0 && pair[0] != pair[1] {
                return Err(Refusal::InvalidCorpus);
            }
        }
        // Exact shared spans are allowed: aliases of the same validated file
        // need not put its bytes in the initialization packet a second time.
        Self::new(Files::Owned { packet, ranges }, timing)
    }
}

impl<'a> Machine<'a> {
    pub(crate) fn borrowed(files: &'a [File<'a>], timing: Timing) -> Result<Self, Refusal> {
        if timing.attempts < 0 {
            return Err(Refusal::NegativeAttempts);
        }
        if files.iter().any(|file| !file.name.is_ascii()) {
            return Err(Refusal::NonAsciiFileName);
        }
        Self::new(Files::Borrowed(files), timing)
    }

    fn new(files: Files<'a>, timing: Timing) -> Result<Self, Refusal> {
        let count = files.len();
        let mut names = HashMap::with_capacity(count);
        let mut groups = Vec::with_capacity(count);
        let hash = RandomState::new();
        let mut matches = HashMap::new();
        for index in 0..files.len() {
            let key = files.key(index).ok_or(Refusal::InvalidCorpus)?;
            groups.push(*names.entry(key).or_insert(index));
            let bytes = files.bytes(index).ok_or(Refusal::InvalidCorpus)?;
            match matches.entry(bytes.len()) {
                std::collections::hash_map::Entry::Vacant(slot) => {
                    slot.insert(Candidates::One(index));
                }
                std::collections::hash_map::Entry::Occupied(mut slot) => slot.get_mut().add(index, &files, &hash),
            }
        }
        Ok(Self {
            files,
            timing,
            names,
            groups,
            hash,
            matches,
            newest: 0,
            inspected: HashSet::new(),
            posted: vec![None; count],
            mismatched: vec![None; count],
            posts_made: 0,
            missing: Vec::new(),
            cursor: 0,
            notices: Vec::new(),
            phase: Phase::Ready,
        })
    }

    pub fn file(&self, index: usize) -> Option<File<'_>> {
        self.files.get(index)
    }

    pub fn pending_document(&self) -> Option<&Document> {
        match &self.phase {
            Phase::Downloading { document, .. } => Some(document),
            _ => None,
        }
    }

    pub fn notices(&self) -> &[Notice] {
        &self.notices
    }

    pub fn event(&self, notice: Notice) -> Option<Event<'_>> {
        let name = |index| self.file(index).map(|file| file.name);
        Some(match notice {
            Notice::CannotDownload(id) => Event::CannotDownload(id),
            Notice::Mismatch(file, id) => Event::Mismatch(name(file)?, id),
            Notice::Found(file, id) => Event::Found(name(file)?, id),
            Notice::CannotRead(from) => Event::CannotRead(from),
            Notice::CannotReadRecent => Event::CannotReadRecent,
            Notice::Scanned { posted, missing, newest } => Event::Scanned { posted, missing, newest },
            Notice::CapReached(cap) => Event::CapReached(cap),
            Notice::Failed(file) => Event::Failed(name(file)?),
            Notice::TimedOut(file) => Event::TimedOut(name(file)?),
            Notice::Unconfirmed(file) => Event::Unconfirmed(name(file)?),
        })
    }

    /// Incompatible replies are rejected before changing the phase or notices.
    /// A valid reply runs only until the next real operation (or completion).
    pub fn advance(&mut self, reply: Reply<'_>) -> Result<Effect, Refusal> {
        if !matches!(
            (&self.phase, &reply),
            (Phase::Ready, Reply::Begin)
                | (Phase::Scanning(_), Reply::Scanned(_))
                | (Phase::Downloading { .. }, Reply::Downloaded(_))
                | (Phase::Sending(_), Reply::Sent(_))
                | (Phase::ConfirmSleep { .. } | Phase::PostSleep, Reply::Slept)
        ) {
            return Err(Refusal::InvalidStep);
        }
        self.notices.clear();
        let phase = std::mem::replace(&mut self.phase, Phase::Refused);
        match (phase, reply) {
            (Phase::Ready, Reply::Begin) => Ok(self.scan(Scan::All { from: 0, empty: 0 })),
            (Phase::Scanning(scan), Reply::Scanned(Some(mut window))) => {
                let empty = window.message_ids.is_empty();
                if let Some(id) = window.message_ids.into_iter().max() {
                    self.newest = self.newest.max(id);
                }
                window.documents.sort_by_key(|document| document.message_id);
                self.read_documents(scan, Documents { empty, remaining: window.documents.into_iter() })
            }
            (Phase::Scanning(scan), Reply::Scanned(None)) => self.scanned(scan, None),
            (Phase::Downloading { scan, window, document, hinted }, Reply::Downloaded(bytes)) => {
                self.absorb(document.message_id, hinted, bytes);
                self.read_documents(scan, window)
            }
            (Phase::Sending(file), Reply::Sent(sent)) => {
                match sent {
                    SendResult::Failed => self.notices.push(Notice::Failed(file)),
                    SendResult::TimedOut => self.notices.push(Notice::TimedOut(file)),
                    SendResult::Left => (),
                }
                if self.timing.attempts == 0 {
                    Ok(self.unconfirmed(file))
                } else {
                    Ok(self.scan(Scan::Confirm { file, attempt: 0 }))
                }
            }
            (Phase::ConfirmSleep { file, attempt }, Reply::Slept) => Ok(self.scan(Scan::Confirm { file, attempt })),
            (Phase::PostSleep, Reply::Slept) => Ok(self.select_next()),
            _ => unreachable!("checked reply and phase"),
        }
    }

    fn scan(&mut self, mode: Scan) -> Effect {
        let from = match mode {
            Scan::All { from, .. } => from,
            _ => (self.newest - 10).max(0),
        };
        self.phase = Phase::Scanning(mode);
        Effect::Scan(from)
    }

    fn read_documents(&mut self, scan: Scan, mut window: Documents) -> Result<Effect, Refusal> {
        while let Some(document) = window.remaining.next() {
            let id = document.message_id;
            self.newest = self.newest.max(id);
            if !self.inspected.insert(id) {
                continue;
            }
            let hinted = name_hint(document.file_name.as_deref(), &document.caption)
                .and_then(|name| self.names.get(canonical(name).as_ref()).copied());
            if hinted.is_none()
                && !usize::try_from(document.size).ok().is_some_and(|size| self.matches.contains_key(&size))
            {
                continue;
            }
            let effect = Effect::Download { source: document.source, message_id: id };
            self.phase = Phase::Downloading { scan, window, document, hinted };
            return Ok(effect);
        }
        self.scanned(scan, Some(window.empty))
    }

    fn absorb(&mut self, id: i32, hinted: Option<usize>, bytes: Option<&[u8]>) {
        let Some(data) = bytes else {
            self.notices.push(Notice::CannotDownload(id));
            self.inspected.remove(&id);
            return;
        };
        let mut matched = false;
        if let Some(indices) = self.matches.get(&data.len()).and_then(|group| group.indices(data, &self.hash)) {
            for &index in indices {
                if self.files.bytes(index).expect("validated index") != data {
                    continue;
                }
                matched = true;
                let group = self.groups[index];
                if self.posted[group].is_none() {
                    self.posted[group] = Some((index, id));
                    self.mismatched[group] = None;
                    self.notices.push(Notice::Found(index, id));
                }
            }
        }
        if !matched && let Some(index) = hinted {
            let group = self.groups[index];
            if self.posted[group].is_none() {
                self.mismatched[group].get_or_insert(index);
                self.notices.push(Notice::Mismatch(index, id));
            }
        }
    }

    fn is_posted(&self, file: usize) -> bool {
        self.posted[self.groups[file]].is_some()
    }

    fn scanned(&mut self, mode: Scan, empty: Option<bool>) -> Result<Effect, Refusal> {
        match mode {
            Scan::All { from, empty: previous } => {
                let Some(empty) = empty else {
                    self.notices.push(Notice::CannotRead(from));
                    return Ok(self.finish(true, false));
                };
                let empty = if empty { previous + 1 } else { 0 };
                let from = from.checked_add(100).ok_or(Refusal::HistoryOverflow)?;
                if empty < 3 {
                    return Ok(self.scan(Scan::All { from, empty }));
                }
                self.missing = (0..self.files.len()).filter(|&file| !self.is_posted(file)).collect();
                self.cursor = 0;
                self.notices.push(Notice::Scanned {
                    posted: self.files.len() - self.missing.len(),
                    missing: self.missing.len(),
                    newest: self.newest,
                });
                Ok(self.select_next())
            }
            Scan::BeforeSend { file } => {
                if empty.is_none() {
                    self.notices.push(Notice::CannotReadRecent);
                    return Ok(self.finish(true, false));
                }
                if self.is_posted(file) {
                    return Ok(self.select_next());
                }
                if self.posts_made >= self.missing.len() {
                    self.notices.push(Notice::CapReached(self.missing.len()));
                    return Ok(self.finish(true, true));
                }
                self.posts_made += 1;
                self.phase = Phase::Sending(file);
                Ok(Effect::Send(file))
            }
            Scan::Confirm { file, attempt } => {
                if empty.is_none() {
                    self.notices.push(Notice::CannotReadRecent);
                }
                if self.is_posted(file) {
                    self.phase = Phase::PostSleep;
                    return Ok(Effect::Sleep(self.timing.post_delay));
                }
                let attempt = attempt + 1;
                if attempt < self.timing.attempts {
                    self.phase = Phase::ConfirmSleep { file, attempt };
                    Ok(Effect::Sleep(self.timing.interval))
                } else {
                    Ok(self.unconfirmed(file))
                }
            }
        }
    }

    fn select_next(&mut self) -> Effect {
        while let Some(&file) = self.missing.get(self.cursor) {
            self.cursor += 1;
            if !self.is_posted(file) {
                return self.scan(Scan::BeforeSend { file });
            }
        }
        self.finish(false, true)
    }

    fn unconfirmed(&mut self, file: usize) -> Effect {
        self.notices.push(Notice::Unconfirmed(file));
        self.finish(true, true)
    }

    fn finish(&mut self, stopped_early: bool, history_readable: bool) -> Effect {
        self.phase = Phase::Finished { stopped_early, history_readable };
        Effect::Done
    }

    fn outcome_with<'name>(&self, name: impl Fn(usize) -> &'name str) -> Option<Outcome<'name>> {
        let Phase::Finished { stopped_early, history_readable } = self.phase else {
            return None;
        };
        let posted: BTreeMap<_, _> = self.posted.iter().flatten().map(|&(index, id)| (name(index), id)).collect();
        let unconfirmed = (0..self.files.len()).filter(|&index| !self.is_posted(index)).map(&name).collect();
        let mut mismatched: Vec<_> =
            self.mismatched.iter().flatten().copied().filter(|&index| !self.is_posted(index)).map(name).collect();
        mismatched.sort_by(|a, b| composed(a).cmp(&composed(b)));
        Some(Outcome { posted, unconfirmed, mismatched, posts_made: self.posts_made, stopped_early, history_readable })
    }

    pub fn outcome(&self) -> Option<Outcome<'_>> {
        self.outcome_with(|index| self.files.get(index).expect("validated index").name)
    }

    pub(crate) fn borrowed_outcome(&self) -> Option<Outcome<'a>> {
        self.outcome_with(|index| self.files.borrowed_name(index))
    }

    // Preserve the reusable legacy Plan::run API. A native owned handle is
    // one-shot: only a fresh machine accepts Begin through advance().
    pub(crate) fn begin_legacy_run(&mut self) -> Result<Effect, Refusal> {
        self.phase = Phase::Ready;
        self.advance(Reply::Begin)
    }
}

#[cfg(test)]
mod size_tests {
    use super::*;

    #[test]
    fn small_size_groups_use_exact_comparisons_and_large_group_collisions_never_match_wrong_bytes() {
        let files = [
            File { name: "a", bytes: b"a" },
            File { name: "b", bytes: b"bb" },
            File { name: "c", bytes: b"cc" },
            File { name: "d", bytes: b"ddd" },
            File { name: "e", bytes: b"eee" },
            File { name: "f", bytes: b"fff" },
            File { name: "g", bytes: b"gggg" },
            File { name: "h", bytes: b"hhhh" },
            File { name: "i", bytes: b"iiii" },
            File { name: "j", bytes: b"gggg" },
        ];
        let mut machine = Machine::borrowed(&files, Timing::default()).unwrap();
        assert!(matches!(machine.matches.get(&1), Some(Candidates::One(0))));
        assert!(matches!(machine.matches.get(&2), Some(Candidates::Few(indices)) if indices == &[1,2]));
        assert!(matches!(machine.matches.get(&3), Some(Candidates::Few(indices)) if indices == &[3,4,5]));
        let Some(Candidates::Hashed(buckets)) = machine.matches.get_mut(&4) else {
            panic!("expected dense group index")
        };
        let hash = machine.hash.hash_one(b"gggg".as_slice());
        // Force a collision to prove an index hit alone cannot confirm a file.
        buckets.get_mut(&hash).unwrap().insert(0, 7);
        machine.absorb(1, None, Some(b"gggg"));
        assert_eq!(machine.notices(), [Notice::Found(6, 1), Notice::Found(9, 1)]);
        assert!(!machine.is_posted(7));
        machine.notices.clear();
        machine.absorb(2, None, Some(b"cc"));
        assert_eq!(machine.notices(), [Notice::Found(2, 2)]);
        assert!(!machine.is_posted(1));
    }
}
