//! How much memory the helper's work may take at once: drawings that are open, files being opened
//! and frames being drawn. A request that doesn't fit yet waits in line.

use std::collections::{HashMap, VecDeque};

use crate::Failure;
use crate::picture::Picture;

const FRAME_BUDGET: usize = 1 << 20;
const DRAWING_BASE: usize = 1 << 20;

pub(crate) struct Drawing {
    file_bytes: usize,
    held: usize,
    users: usize,
    last_use: u64,
    pub picture: Option<Picture>,
}

/// What one request has reserved.
#[derive(Default)]
pub(crate) struct Claim {
    bytes: usize,
    file_bytes: usize,
    drawing: Option<u64>,
}

pub(crate) enum Admission {
    Granted,
    Wait,
}

pub(crate) struct Gate {
    limit: usize,
    files: usize,
    used: usize,
    file_bytes: usize,
    active: usize,
    queue: VecDeque<u64>,
    uses: u64,
    drawings: HashMap<u64, Drawing>,
}

fn drawing_bytes(file_bytes: usize, frame: usize) -> usize {
    DRAWING_BASE + file_bytes * 8 + frame * 4
}

impl Gate {
    pub fn new(limit: usize, files: usize) -> Self {
        Self { limit, files, used: 0, file_bytes: 0, active: 0, queue: VecDeque::new(), uses: 0, drawings: HashMap::new() }
    }

    /// Drawings that hold memory, bytes of open files and all reserved bytes.
    pub fn usage(&self) -> (usize, usize, usize) {
        (self.drawings.values().filter(|drawing| drawing.held > 0).count(), self.file_bytes, self.used)
    }

    /// Room to open a file of `file` bytes. A claim that already covers it stays as it is.
    pub fn opens(&mut self, token: u64, claim: &mut Claim, file: usize, opening: usize, cancelled: bool) -> Result<Admission, Failure> {
        if file <= claim.file_bytes {
            return Ok(Admission::Granted);
        }
        self.finish(claim);
        let bytes = opening.max(file.saturating_mul(12));
        self.admit(token, claim, bytes, file, None, 0, cancelled)
    }

    /// Room to draw frames of `frame` bytes. Only the first frame of a request asks.
    pub fn draws(&mut self, token: u64, claim: &mut Claim, key: u64, frame: usize, cancelled: bool) -> Result<Admission, Failure> {
        if claim.drawing.is_some() {
            return Ok(Admission::Granted);
        }
        let file = self.drawings.get(&key).ok_or(Failure::InternalError)?.file_bytes;
        let bytes = frame.max(FRAME_BUDGET) * 3;
        self.admit(token, claim, bytes, 0, Some(key), drawing_bytes(file, frame), cancelled)
    }

    #[allow(clippy::too_many_arguments)]
    fn admit(
        &mut self,
        token: u64,
        claim: &mut Claim,
        bytes: usize,
        file: usize,
        key: Option<u64>,
        held: usize,
        cancelled: bool,
    ) -> Result<Admission, Failure> {
        if !self.queue.contains(&token) {
            let own = key.and_then(|key| self.drawings.get(&key)).map_or(file, |drawing| drawing.file_bytes);
            if own.saturating_add(held).saturating_add(bytes) > self.limit {
                return Err(Failure::UnsupportedInput);
            }
            self.queue.push_back(token);
        }
        let refusal = loop {
            let next = self.queue.front() == Some(&token);
            let growth = key.and_then(|key| self.drawings.get(&key)).map_or(0, |drawing| held.saturating_sub(drawing.held));
            if file > 0 && self.file_bytes + file > self.files {
                break Some(Failure::ResourceLimit);
            }
            if next && self.used + file + growth + bytes <= self.limit {
                break None;
            }
            let idle = || {
                let idle = self.drawings.iter().filter(|(other, drawing)| drawing.users == 0 && drawing.held > 0 && Some(**other) != key);
                idle.min_by_key(|(_, drawing)| drawing.last_use).map(|(other, _)| *other)
            };
            if next && let Some(idle) = idle() {
                self.release(idle);
            } else if next && self.active == 0 {
                break Some(Failure::ResourceLimit);
            } else if cancelled {
                break Some(Failure::Cancelled);
            } else {
                return Ok(Admission::Wait);
            }
        };
        self.leave(token);
        if let Some(refusal) = refusal {
            return Err(refusal);
        }
        if let Some(key) = key {
            let held = held.max(self.drawings.get(&key).map_or(0, |drawing| drawing.held));
            self.hold(key, held);
            if let Some(drawing) = self.drawings.get_mut(&key) {
                drawing.users += 1;
            }
        }
        *claim = Claim { bytes, file_bytes: file, drawing: key };
        self.file_bytes += file;
        self.used += bytes + file;
        self.active += 1;
        Ok(Admission::Granted)
    }

    pub fn leave(&mut self, token: u64) {
        self.queue.retain(|&waiting| waiting != token);
    }

    pub fn finish(&mut self, claim: &mut Claim) {
        let claim = std::mem::take(claim);
        if claim.bytes == 0 {
            return;
        }
        if let Some(drawing) = claim.drawing.and_then(|key| self.drawings.get_mut(&key)) {
            drawing.users -= 1;
        }
        self.file_bytes -= claim.file_bytes;
        self.used -= claim.bytes + claim.file_bytes;
        self.active -= 1;
    }

    /// The file reserved by `claim` becomes an open drawing.
    pub fn add(&mut self, key: u64, claim: &mut Claim, file_bytes: usize, picture: Picture) {
        let reserved = std::mem::take(&mut claim.file_bytes);
        self.file_bytes = self.file_bytes - reserved + file_bytes;
        self.used = self.used - reserved + file_bytes;
        self.drawings.insert(key, Drawing { file_bytes, held: 0, users: 0, last_use: 0, picture: Some(picture) });
        self.hold(key, drawing_bytes(file_bytes, 0));
    }

    pub fn remove(&mut self, key: u64) {
        if !self.drawings.contains_key(&key) {
            return;
        }
        self.release(key);
        if let Some(drawing) = self.drawings.remove(&key) {
            self.file_bytes -= drawing.file_bytes;
            self.used -= drawing.file_bytes;
        }
    }

    pub fn drawing(&mut self, key: u64) -> Option<&mut Drawing> {
        self.drawings.get_mut(&key)
    }

    fn hold(&mut self, key: u64, bytes: usize) {
        let Some(drawing) = self.drawings.get_mut(&key) else { return };
        self.used = self.used - drawing.held + bytes;
        drawing.held = bytes;
        self.uses += 1;
        drawing.last_use = self.uses;
    }

    fn release(&mut self, key: u64) {
        let Some(drawing) = self.drawings.get_mut(&key) else { return };
        self.used -= drawing.held;
        drawing.held = 0;
        drawing.picture = None;
    }
}
