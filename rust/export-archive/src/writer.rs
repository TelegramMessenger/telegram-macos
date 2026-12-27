use crate::chunks::{Chunk, Shared, Source, Stopping, Written, write_chunks};
use crate::error::Error;
use crate::export::{DATA_FOLDER_NAME, Host, SAFETY_MARGIN, Settings, VIEWER_FILE_NAME, chunk_count};
use crate::files;
use crate::index::{Configuration, IndexedFile, index};
use crate::queue::Queue;
use crate::scan::Item;
use crate::seal::{EXPORT_ID, FILE_ID, Keys, NONCE, SALT, hexadecimal};
use crate::sha256::LANES;
use std::collections::{HashSet, VecDeque};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::AtomicBool;
use std::sync::mpsc::{Receiver, channel};
use std::thread;

const MOST_THREADS: usize = 8;
const SYNCING_THREADS: usize = 16;
const SMALL_CHUNK: u64 = 256 << 10;
const CHUNKS_AHEAD: usize = 8;
const SMALLEST_REPORT: f64 = 0.005;

pub struct Export<'a> {
    pub source: &'a Path,
    pub destination: &'a Path,
    pub root: &'a Path,
    pub settings: &'a Settings<'a>,
    pub keys: &'a Keys,
    pub salt: [u8; SALT],
    pub export_id: [u8; EXPORT_ID],
}

struct Writer<'a> {
    export: &'a Export<'a>,
    host: &'a mut dyn Host,
    data: PathBuf,
    shared: &'a Shared<'a>,
    results: Receiver<Written>,
    pending: VecDeque<Pending>,
    most_pending: usize,
    settled: usize,
    used_ids: HashSet<[u8; FILE_ID]>,
    total: u64,
    done: u64,
    reported: f64,
    since_space_check: u64,
}

struct Pending {
    length: Option<u64>,
    completed: Option<Arc<Path>>,
    result: Option<Result<u64, Error>>,
}

impl Export<'_> {
    pub fn write(&self, mut items: Vec<Item>, host: &mut dyn Host) -> Result<(), Error> {
        let data = self.root.join(DATA_FOLDER_NAME);
        files::make_folder(&data, false).map_err(|error| Error::io("mkdir", &data, &error))?;
        let shared = Shared {
            keys: self.keys,
            export_id: self.export_id,
            sync: self.settings.sync.clone(),
            chunks: Queue::new(),
            is_stopped: AtomicBool::new(false),
        };
        let chunks: u64 = items.iter().map(|item| chunk_count(item.size, self.settings.chunk_size)).sum();
        let total: u64 = items.iter().map(|item| item.size).sum();
        let (threads, lanes) = if total <= chunks.saturating_mul(SMALL_CHUNK) {
            (SYNCING_THREADS, 1)
        } else {
            (thread::available_parallelism().map_or(1, usize::from).min(MOST_THREADS), LANES)
        };
        let threads = threads.min(usize::try_from(chunks + 1).unwrap_or(threads));
        thread::scope(|scope| {
            let _stopping = Stopping(&shared);
            let (sender, results) = channel();
            for started in 0..threads {
                let sender = sender.clone();
                match thread::Builder::new().spawn_scoped(scope, || write_chunks(&shared, sender, lanes)) {
                    Err(error) if started == 0 => return Err(Error::io("start", &data, &error)),
                    Err(_) => break,
                    Ok(_) => {}
                }
            }
            drop(sender);
            let mut writer = Writer {
                export: self,
                host,
                data,
                shared: &shared,
                results,
                pending: VecDeque::new(),
                most_pending: threads * lanes * CHUNKS_AHEAD,
                settled: 0,
                used_ids: HashSet::new(),
                total,
                done: 0,
                reported: 0.0,
                since_space_check: 0,
            };
            writer.shuffle(&mut items)?;
            let files = writer.write_items(items)?;
            writer.write_index(files)
        })
    }
}

impl Writer<'_> {
    fn shuffle(&mut self, items: &mut [Item]) -> Result<(), Error> {
        let mut numbers = vec![0; items.len().saturating_sub(1) * 8];
        self.host.fill_random(&mut numbers)?;
        for (place, number) in numbers.as_chunks::<8>().0.iter().enumerate() {
            let rest = (items.len() - place) as u128;
            let distance = ((u128::from(u64::from_le_bytes(*number)) * rest) >> 64) as usize;
            items.swap(place, place + distance);
        }
        Ok(())
    }

    fn write_items(&mut self, items: Vec<Item>) -> Result<Vec<IndexedFile>, Error> {
        let mut files = Vec::with_capacity(items.len());
        for Item { path, size } in items {
            self.check_cancelled()?;
            let place: Arc<Path> = self.export.source.join(&path).into();
            let id = self.write_chunks_of(Source::File { path: place.clone(), size }, size, Some(place))?;
            files.push(IndexedFile { path, id, size, chunks: self.chunk_count(size) });
        }
        files.sort_unstable_by(|first, second| first.path.cmp(&second.path));
        Ok(files)
    }

    fn write_index(&mut self, files: Vec<IndexedFile>) -> Result<(), Error> {
        let text = index(&files).into_bytes();
        drop(files);
        let size = text.len() as u64;
        let index_id = self.write_chunks_of(Source::Memory(Arc::new(text)), size, None)?;
        while !self.pending.is_empty() {
            self.settle_oldest()?;
        }
        let export = self.export;
        let configuration = Configuration {
            salt: &export.salt,
            iterations: export.settings.iterations,
            check: export.keys.password_check(&export.export_id),
            export_id: &export.export_id,
            index_id,
            index_chunks: self.chunk_count(size),
            chunk_size: export.settings.chunk_size,
        };
        let page = configuration.page();
        write_file(&export.root.join(VIEWER_FILE_NAME), page.as_bytes(), export.settings)?;
        self.count_written(page.len() as u64)
    }

    fn write_chunks_of(
        &mut self,
        source: Source,
        size: u64,
        completed: Option<Arc<Path>>,
    ) -> Result<[u8; FILE_ID], Error> {
        let file_id = self.new_file_id()?;
        let digits = hexadecimal(&file_id);
        let folder = self.data.join(&digits[..2]);
        let (count, chunk_size) = (self.chunk_count(size), self.export.settings.chunk_size as u64);
        for index in 0..count {
            self.check_cancelled()?;
            let mut nonce = [0; NONCE];
            self.host.fill_random(&mut nonce)?;
            let (start, is_last) = (index * chunk_size, index + 1 == count);
            let length = chunk_size.min(size - start);
            let order = self.settled + self.pending.len();
            let target = folder.join(format!("{digits}.{index}.js"));
            let index = u32::try_from(index).map_err(|_| Error::SizeChanged(target.clone()))?;
            self.shared.chunks.put(Chunk {
                order,
                source: source.clone(),
                start,
                length,
                index,
                is_last,
                file_id,
                nonce,
                target,
            });
            let reported = matches!(source, Source::File { .. }).then_some(length);
            let completed = completed.clone().filter(|_| is_last);
            self.pending.push_back(Pending { length: reported, completed, result: None });
            while self.pending.len() >= self.most_pending {
                self.settle_oldest()?;
            }
        }
        Ok(file_id)
    }

    fn new_file_id(&mut self) -> Result<[u8; FILE_ID], Error> {
        loop {
            let mut id = [0; FILE_ID];
            self.host.fill_random(&mut id)?;
            if self.used_ids.insert(id) {
                return Ok(id);
            }
        }
    }

    fn chunk_count(&self, size: u64) -> u64 {
        chunk_count(size, self.export.settings.chunk_size)
    }

    fn check_cancelled(&mut self) -> Result<(), Error> {
        if self.host.is_cancelled() { Err(Error::Cancelled) } else { Ok(()) }
    }

    fn settle_oldest(&mut self) -> Result<(), Error> {
        while self.pending.front().is_some_and(|oldest| oldest.result.is_none()) {
            let (order, result) = self.results.recv().map_err(|_| Error::Cancelled)?;
            self.pending[order - self.settled].result = Some(result);
        }
        let Some(Pending { length, completed, result: Some(result) }) = self.pending.pop_front() else {
            return Ok(());
        };
        self.settled += 1;
        self.count_written(result?)?;
        if let Some(length) = length {
            self.report(length);
        }
        if let Some(path) = completed.filter(|_| self.export.settings.removes_source_files) {
            let _ = files::remove(&path);
        }
        Ok(())
    }

    fn report(&mut self, length: u64) {
        self.done += length;
        let fraction = if self.total == 0 { 1.0 } else { (self.done as f64 / self.total as f64).min(1.0) };
        if fraction - self.reported >= SMALLEST_REPORT {
            self.reported = fraction;
            self.host.progress(fraction);
        }
    }

    fn count_written(&mut self, bytes: u64) -> Result<(), Error> {
        self.since_space_check += bytes;
        if self.since_space_check < self.export.settings.space_check_interval {
            return Ok(());
        }
        self.since_space_check = 0;
        match self.host.available_capacity(self.export.destination) {
            Some(available) if available < SAFETY_MARGIN => Err(Error::LowDiskSpace { available }),
            _ => Ok(()),
        }
    }
}

fn write_file(path: &Path, bytes: &[u8], settings: &Settings) -> Result<(), Error> {
    let mut file = files::create(path).map_err(|error| Error::io("create", path, &error))?;
    file.write_all(bytes).map_err(|error| Error::io("write", path, &error))?;
    (settings.sync)(&file).map_err(|error| Error::io("sync", path, &error))
}
