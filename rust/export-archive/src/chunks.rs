use crate::error::Error;
use crate::export::SyncFile;
use crate::queue::Queue;
use crate::seal::{EXPORT_ID, FILE_ID, HEADER, Keys, NONCE, TAG, hexadecimal};
use crate::sha256::{self, BLOCK, LANES, State};
use crate::{base64, files};
use std::array::from_fn;
use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::Sender;

const PREFIX: usize = HEADER + 16;
const PIECE: usize = 48 << 10;

#[derive(Clone)]
pub enum Source {
    File { path: Arc<Path>, size: u64 },
    Memory(Arc<Vec<u8>>),
}

pub struct Chunk {
    pub order: usize,
    pub source: Source,
    pub start: u64,
    pub length: u64,
    pub index: u32,
    pub is_last: bool,
    pub file_id: [u8; FILE_ID],
    pub nonce: [u8; NONCE],
    pub target: PathBuf,
}

pub struct Shared<'a> {
    pub keys: &'a Keys,
    pub export_id: [u8; EXPORT_ID],
    pub sync: SyncFile,
    pub chunks: Queue<Chunk>,
    pub is_stopped: AtomicBool,
}

pub struct Stopping<'a>(pub &'a Shared<'a>);

impl Drop for Stopping<'_> {
    fn drop(&mut self) {
        self.0.is_stopped.store(true, Ordering::Relaxed);
        self.0.chunks.close();
    }
}

pub type Written = (usize, Result<u64, Error>);

enum Input {
    File(File),
    Memory(Arc<Vec<u8>>),
    Closed,
}

struct Work {
    chunk: Chunk,
    input: Input,
    output: Option<File>,
    done: u64,
    written: u64,
}

struct Lane {
    work: Option<Work>,
    message: Vec<u8>,
    authenticated: usize,
    filled: usize,
    text: Vec<u8>,
}

pub fn write_chunks(shared: &Shared, results: Sender<Written>, most_lanes: usize) {
    let _stopping = Stopping(shared);
    let mut lanes: [Lane; LANES] = from_fn(|_| Lane::new());
    let mut states = [shared.keys.mac.start(); LANES];
    loop {
        for index in 0..most_lanes {
            while lanes[index].work.is_none() {
                let is_idle = lanes.iter().all(|lane| lane.work.is_none());
                let next = if is_idle { shared.chunks.take() } else { shared.chunks.take_what_nobody_waits_for() };
                let Some(chunk) = next else { break };
                states[index] = shared.keys.mac.start();
                lanes[index].start(chunk, shared, &results);
            }
        }
        if shared.is_stopped.load(Ordering::Relaxed) || lanes.iter().all(|lane| lane.work.is_none()) {
            return;
        }
        for lane in &mut lanes {
            lane.go_on(&results, |lane, work| lane.read(work, shared));
        }
        sha256::compress_all(&mut states, from_fn(|index| &lanes[index].message[..lanes[index].filled]));
        for (lane, state) in lanes.iter_mut().zip(&states) {
            lane.go_on(&results, |lane, work| lane.write(work, shared, state));
        }
    }
}

impl Lane {
    fn new() -> Self {
        Self { work: None, message: Vec::new(), authenticated: 0, filled: 0, text: Vec::new() }
    }

    fn start(&mut self, chunk: Chunk, shared: &Shared, results: &Sender<Written>) {
        let order = chunk.order;
        self.message.resize(PIECE + TAG, 0);
        self.message[..HEADER].copy_from_slice(&header(&shared.export_id, &chunk));
        self.message[HEADER..PREFIX].fill(0);
        self.message[HEADER..][..NONCE].copy_from_slice(&chunk.nonce);
        self.text.clear();
        self.text.extend_from_slice(format!("tgx(\"{}\",{},\"", hexadecimal(&chunk.file_id), chunk.index).as_bytes());
        match Work::new(chunk) {
            Ok(work) => self.work = Some(work),
            Err(error) => drop(results.send((order, Err(error)))),
        }
    }

    fn go_on(&mut self, results: &Sender<Written>, step: impl FnOnce(&mut Self, &mut Work) -> Result<bool, Error>) {
        let Some(mut work) = self.work.take() else { return };
        let result = match step(self, &mut work) {
            Ok(false) => return self.work = Some(work),
            Ok(true) => Ok(work.written),
            Err(error) => Err(error),
        };
        self.filled = 0;
        let order = work.chunk.order;
        drop(work);
        drop(results.send((order, result)));
    }

    fn read(&mut self, work: &mut Work, shared: &Shared) -> Result<bool, Error> {
        let start = if work.done == 0 { PREFIX } else { 0 };
        let count = (work.chunk.length - work.done).min((PIECE - start) as u64) as usize;
        let piece = &mut self.message[start..start + count];
        work.fill(piece)?;
        shared.keys.cipher.apply(work.chunk.nonce, work.done, piece);
        self.authenticated = if start == 0 { 0 } else { HEADER };
        self.filled = start + count;
        work.done += count as u64;
        if work.done == work.chunk.length {
            work.input = Input::Closed;
        }
        Ok(false)
    }

    fn write(&mut self, work: &mut Work, shared: &Shared, state: &State) -> Result<bool, Error> {
        let is_complete = work.done == work.chunk.length;
        let mut end = self.filled;
        if is_complete {
            let rest = &self.message[end / BLOCK * BLOCK..end];
            let tag = shared.keys.mac.finish(*state, rest, PREFIX as u64 + work.done);
            self.message[end..end + TAG].copy_from_slice(&tag);
            end += TAG;
        }
        base64::encode(&self.message[self.authenticated..end], &mut self.text);
        if is_complete {
            self.text.extend_from_slice(b"\");\n");
        }
        let target = &work.chunk.target;
        let mut output = match work.output.take() {
            Some(output) => output,
            None => create(target)?,
        };
        output.write_all(&self.text).map_err(|error| Error::io("write", target, &error))?;
        work.written += self.text.len() as u64;
        self.text.clear();
        if is_complete {
            (shared.sync)(&output).map_err(|error| Error::io("sync", target, &error))?;
        } else {
            work.output = Some(output);
        }
        Ok(is_complete)
    }
}

impl Work {
    fn new(chunk: Chunk) -> Result<Self, Error> {
        let input = match &chunk.source {
            Source::Memory(bytes) => Input::Memory(bytes.clone()),
            Source::File { path, size } => {
                let mut file = files::open(path)?;
                if files::regular_size(&file, path)? != *size {
                    return Err(Error::SizeChanged(path.to_path_buf()));
                }
                if chunk.start > 0 {
                    file.seek(SeekFrom::Start(chunk.start)).map_err(|error| Error::io("read", path, &error))?;
                }
                Input::File(file)
            }
        };
        Ok(Self { chunk, input, output: None, done: 0, written: 0 })
    }

    fn fill(&mut self, piece: &mut [u8]) -> Result<(), Error> {
        let file = match &mut self.input {
            Input::Memory(bytes) => {
                piece.copy_from_slice(&bytes[(self.chunk.start + self.done) as usize..][..piece.len()]);
                return Ok(());
            }
            Input::File(file) => file,
            Input::Closed => return Ok(()),
        };
        let Source::File { path, .. } = &self.chunk.source else { return Ok(()) };
        file.read_exact(piece).map_err(|error| match error.kind() {
            io::ErrorKind::UnexpectedEof => Error::SizeChanged(path.to_path_buf()),
            _ => Error::io("read", path, &error),
        })?;
        let is_end = self.chunk.is_last && self.done + piece.len() as u64 == self.chunk.length;
        if is_end && !matches!(file.read(&mut [0]), Ok(0)) {
            return Err(Error::SizeChanged(path.to_path_buf()));
        }
        Ok(())
    }
}

fn create(target: &Path) -> Result<File, Error> {
    let mut created = files::create(target);
    if let (Err(error), Some(folder)) = (&created, target.parent())
        && error.kind() == io::ErrorKind::NotFound
    {
        match files::make_folder(folder, false) {
            Err(error) if error.kind() != io::ErrorKind::AlreadyExists => {
                return Err(Error::io("mkdir", folder, &error));
            }
            _ => created = files::create(target),
        }
    }
    created.map_err(|error| Error::io("create", target, &error))
}

fn header(export_id: &[u8; EXPORT_ID], chunk: &Chunk) -> [u8; HEADER] {
    crate::seal::header(export_id, chunk.file_id, chunk.index, chunk.is_last)
}
