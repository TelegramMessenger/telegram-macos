use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::fs::File;
#[cfg(target_os = "macos")]
use std::io;
use std::io::{Read, Write};
#[cfg(target_os = "macos")]
use std::os::unix::io::AsRawFd;
use std::path::Path;
use std::sync::mpsc::{Receiver, Sender, channel};
use std::sync::{Arc, Mutex};
use std::thread::{self, JoinHandle};
use std::time::{Duration, Instant, SystemTime};
use telegram_export_archive::{
    Error, Host, LARGEST_CHUNK_SIZE, Lock, Outcome, Settings, SyncFile, Temporary, chunk_script,
    create_file, create_staging, ctr_apply, derive_key_bytes, error_code, hmac_sha256,
    is_partial_name, is_staging_name, make_folder, new_password, open_file, page_html,
    password_check_bytes, regular_size, remove_leftover_partials, remove_partial_if_stale,
    required_space, run, scan, seal_chunk, sweep_staging, write_noting,
};

struct Cursor<'a> {
    bytes: &'a [u8],
    offset: usize,
}

impl<'a> Cursor<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, offset: 0 }
    }

    fn byte(&mut self) -> Option<u8> {
        let value = *self.bytes.get(self.offset)?;
        self.offset += 1;
        Some(value)
    }

    fn u32(&mut self) -> Option<u32> {
        let slice: [u8; 4] = self.slice(4)?.try_into().ok()?;
        Some(u32::from_le_bytes(slice))
    }

    fn u64(&mut self) -> Option<u64> {
        let slice: [u8; 8] = self.slice(8)?.try_into().ok()?;
        Some(u64::from_le_bytes(slice))
    }

    fn i64(&mut self) -> Option<i64> {
        let slice: [u8; 8] = self.slice(8)?.try_into().ok()?;
        Some(i64::from_le_bytes(slice))
    }

    fn f64(&mut self) -> Option<f64> {
        let slice: [u8; 8] = self.slice(8)?.try_into().ok()?;
        Some(f64::from_le_bytes(slice))
    }

    fn slice(&mut self, len: usize) -> Option<&'a [u8]> {
        let end = self.offset.checked_add(len)?;
        let part = self.bytes.get(self.offset..end)?;
        self.offset = end;
        Some(part)
    }

    fn bytes_u32(&mut self) -> Option<&'a [u8]> {
        let len = self.u32()? as usize;
        self.slice(len)
    }

    fn str_u32(&mut self) -> Option<&'a str> {
        std::str::from_utf8(self.bytes_u32()?).ok()
    }

    fn rest(&mut self) -> &'a [u8] {
        let part = &self.bytes[self.offset..];
        self.offset = self.bytes.len();
        part
    }
}

fn put_bytes(out: &mut Vec<u8>, data: &[u8]) {
    out.extend_from_slice(&(data.len() as u32).to_le_bytes());
    out.extend_from_slice(data);
}

fn encode_error(error: &Error, out: &mut Vec<u8>) {
    match error {
        Error::Cancelled => out.push(1),
        Error::RandomUnavailable(code) => {
            out.push(2);
            out.extend_from_slice(&code.to_le_bytes());
        }
        Error::Io {
            operation,
            path,
            code,
        } => {
            out.push(3);
            put_bytes(out, operation.as_bytes());
            put_bytes(out, path.to_string_lossy().as_bytes());
            out.extend_from_slice(&code.to_le_bytes());
        }
        Error::SizeChanged(path) => {
            out.push(4);
            put_bytes(out, path.to_string_lossy().as_bytes());
        }
        Error::InvalidName(path) => {
            out.push(5);
            put_bytes(out, path.to_string_lossy().as_bytes());
        }
        Error::InsufficientSpace {
            required,
            available,
        } => {
            out.push(6);
            out.extend_from_slice(&required.to_le_bytes());
            out.extend_from_slice(&available.to_le_bytes());
        }
        Error::LowDiskSpace { available } => {
            out.push(7);
            out.extend_from_slice(&available.to_le_bytes());
        }
        Error::NotAFolder(path) => {
            out.push(8);
            put_bytes(out, path.to_string_lossy().as_bytes());
        }
        Error::InvalidPassword => out.push(9),
    }
}

fn fill_os_random(file: &mut Option<File>, data: &mut [u8]) -> Result<(), Error> {
    #[cfg(unix)]
    {
        if file.is_none() {
            *file = Some(File::open("/dev/urandom").map_err(|_| Error::RandomUnavailable(-1))?);
        }
        if let Some(urandom) = file.as_mut() {
            return urandom
                .read_exact(data)
                .map_err(|_| Error::RandomUnavailable(-1));
        }
    }
    let _ = (file, data);
    Err(Error::RandomUnavailable(-1))
}

struct PoolRandom<'a> {
    pool: &'a [u8],
    offset: usize,
    os: Option<File>,
}

impl<'a> PoolRandom<'a> {
    fn new(pool: &'a [u8]) -> Self {
        Self {
            pool,
            offset: 0,
            os: None,
        }
    }

    fn fill(&mut self, data: &mut [u8]) -> Result<(), Error> {
        let avail = self.pool.len().saturating_sub(self.offset);
        if avail >= data.len() {
            data.copy_from_slice(&self.pool[self.offset..self.offset + data.len()]);
            self.offset += data.len();
            return Ok(());
        }
        fill_os_random(&mut self.os, data)
    }
}

pub fn make_password(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut rng = PoolRandom::new(input);
        let password = new_password(&mut |data| rng.fill(data)).ok()?;
        Some(password.into_bytes())
    })
}

pub fn viewer_html(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let config = std::str::from_utf8(input).ok()?;
        Some(page_html(config).into_bytes())
    })
}

pub fn calc_required_space(chunk_size: u64, input: &[u8], out: &mut [u8]) -> bool {
    let chunk_size = chunk_size as usize;
    if out.len() < 8 || chunk_size == 0 || chunk_size > LARGEST_CHUNK_SIZE || input.len() % 8 != 0 {
        return false;
    }
    let sizes = input.chunks_exact(8).map(|chunk| {
        u64::from_le_bytes([
            chunk[0], chunk[1], chunk[2], chunk[3], chunk[4], chunk[5], chunk[6], chunk[7],
        ])
    });
    let required = required_space(sizes, chunk_size);
    out[..8].copy_from_slice(&required.to_le_bytes());
    true
}

pub fn crypto_derive(iterations: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.len() < 64 {
        return false;
    }
    let Ok(iterations) = u32::try_from(iterations) else {
        return false;
    };
    let mut cursor = Cursor::new(input);
    let Some(password) = cursor.str_u32() else {
        return false;
    };
    let salt = cursor.rest();
    let Some((enc, auth)) = derive_key_bytes(password, salt, iterations) else {
        return false;
    };
    out[..32].copy_from_slice(&enc);
    out[32..64].copy_from_slice(&auth);
    true
}

pub fn crypto_hmac(_: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.len() < 32 {
        return false;
    }
    let mut cursor = Cursor::new(input);
    let Some(key) = cursor.bytes_u32() else {
        return false;
    };
    let data = cursor.rest();
    let tag = hmac_sha256(key, data);
    out[..32].copy_from_slice(&tag);
    true
}

pub fn crypto_ctr(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut cursor = Cursor::new(input);
        let key: [u8; 32] = cursor.slice(32)?.try_into().ok()?;
        let iv: [u8; 16] = cursor.slice(16)?.try_into().ok()?;
        let mut data = cursor.rest().to_vec();
        if !ctr_apply(&key, &iv, &mut data) {
            return None;
        }
        Some(data)
    })
}

pub fn crypto_seal(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut cursor = Cursor::new(input);
        let enc_key: [u8; 32] = cursor.slice(32)?.try_into().ok()?;
        let auth_key: [u8; 32] = cursor.slice(32)?.try_into().ok()?;
        let export_id: [u8; 16] = cursor.slice(16)?.try_into().ok()?;
        let file_id: [u8; 8] = cursor.slice(8)?.try_into().ok()?;
        let index = cursor.u32()?;
        let is_last = cursor.byte()? != 0;
        let nonce: [u8; 8] = cursor.slice(8)?.try_into().ok()?;
        let plaintext = cursor.rest();
        Some(seal_chunk(
            plaintext, &enc_key, &auth_key, &export_id, file_id, index, is_last, nonce,
        ))
    })
}

pub fn crypto_password_check(_: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.len() < 32 || input.len() != 48 {
        return false;
    }
    let Ok(auth_key): Result<[u8; 32], _> = input[..32].try_into() else {
        return false;
    };
    let Ok(export_id): Result<[u8; 16], _> = input[32..48].try_into() else {
        return false;
    };
    let check = password_check_bytes(&auth_key, &export_id);
    out[..32].copy_from_slice(&check);
    true
}

pub fn crypto_chunk_script(index: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let index = u32::try_from(index).ok()?;
        let mut cursor = Cursor::new(input);
        let file_id = cursor.str_u32()?;
        let sealed = cursor.rest();
        Some(chunk_script(file_id, index, sealed))
    })
}

pub fn name_check(kind: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    let Ok(name) = std::str::from_utf8(input) else {
        return false;
    };
    let matched = match kind {
        0 => is_partial_name(name),
        1 => is_staging_name(name),
        _ => return false,
    };
    out[0] = u8::from(matched);
    true
}

struct StoredLock(Mutex<Result<Option<Lock>, Error>>);

pub fn lock_open(creates: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 64,
        || {
            let path = std::str::from_utf8(input).ok()?;
            let result = if creates != 0 {
                Lock::create(Path::new(path))
            } else {
                Lock::open(Path::new(path))
            };
            Some(StoredLock(Mutex::new(result.map(Some))))
        },
    )
}

pub fn lock_status(handle: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let stored = find::<StoredLock>(handle)?;
        let guard = stored.0.lock().ok()?;
        let mut out = Vec::new();
        match &*guard {
            Ok(_) => out.push(0),
            Err(error) => encode_error(error, &mut out),
        }
        Some(out)
    })
}

pub fn lock_is_free(_: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    let Ok(path) = std::str::from_utf8(input) else {
        return false;
    };
    out[0] = u8::from(Lock::is_free(Path::new(path)));
    true
}

pub fn lock_discard(handle: u64, input: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    let Ok(folder) = std::str::from_utf8(input) else {
        return false;
    };
    let Some(stored) = find::<StoredLock>(handle) else {
        return false;
    };
    if let Ok(mut guard) = stored.0.lock()
        && let Ok(slot) = guard.as_mut()
        && let Some(mut lock) = slot.take()
    {
        lock.discard(Path::new(folder));
    }
    out[0] = 1;
    true
}

struct StoredStaging(Mutex<Result<Option<Temporary>, Error>>);

pub fn staging_create(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 128,
        || {
            let mut cursor = Cursor::new(input);
            let pool = cursor.bytes_u32()?;
            let root = std::str::from_utf8(cursor.rest()).ok()?;
            let mut rng = PoolRandom::new(pool);
            let result = create_staging(Path::new(root), &mut |data| rng.fill(data));
            Some(StoredStaging(Mutex::new(result.map(Some))))
        },
    )
}

pub fn staging_info(handle: u64, _: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let stored = find::<StoredStaging>(handle)?;
        let guard = stored.0.lock().ok()?;
        let mut out = Vec::new();
        match &*guard {
            Ok(Some(temp)) => {
                let path_str = temp.path.to_string_lossy();
                let name_str = temp
                    .path
                    .file_name()
                    .map(|name| name.to_string_lossy().into_owned())
                    .unwrap_or_default();
                out.push(0);
                put_bytes(&mut out, path_str.as_bytes());
                put_bytes(&mut out, name_str.as_bytes());
            }
            Ok(None) => return None,
            Err(error) => encode_error(error, &mut out),
        }
        Some(out)
    })
}

pub fn staging_remove(handle: u64, _: &[u8], out: &mut [u8]) -> bool {
    if out.is_empty() {
        return false;
    }
    let Some(stored) = find::<StoredStaging>(handle) else {
        return false;
    };
    if let Ok(mut guard) = stored.0.lock()
        && let Ok(slot) = guard.as_mut()
    {
        let _ = slot.take();
    }
    out[0] = 1;
    true
}

pub fn sweep(kind: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut cursor = Cursor::new(input);
        let now_secs = cursor.f64()?;
        let pool = cursor.bytes_u32()?;
        let path = std::str::from_utf8(cursor.rest()).ok()?;
        let now = if now_secs >= 0.0 && now_secs.is_finite() {
            SystemTime::UNIX_EPOCH + Duration::from_secs_f64(now_secs)
        } else {
            SystemTime::UNIX_EPOCH
        };
        let mut rng = PoolRandom::new(pool);
        let mut out = Vec::new();
        match kind {
            0 => {
                let removed =
                    remove_leftover_partials(Path::new(path), now, &mut |data| rng.fill(data));
                out.extend_from_slice(&(removed.len() as u32).to_le_bytes());
                for name in removed {
                    put_bytes(&mut out, name.as_bytes());
                }
            }
            1 => {
                let removed = sweep_staging(Path::new(path), now, &mut |data| rng.fill(data));
                out.extend_from_slice(&(removed.len() as u32).to_le_bytes());
                for name in removed {
                    put_bytes(&mut out, name.as_bytes());
                }
            }
            2 => {
                let removed =
                    remove_partial_if_stale(Path::new(path), now, &mut |data| rng.fill(data));
                out.push(u8::from(removed));
            }
            _ => return None,
        }
        Some(out)
    })
}

pub fn write_file_checked(make_parent: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut cursor = Cursor::new(input);
        let path_str = cursor.str_u32()?;
        let data = cursor.rest();
        let path = Path::new(path_str);
        let mut out = Vec::new();
        if make_parent != 0
            && let Some(parent) = path.parent()
        {
            match make_folder(parent, false) {
                Err(error) if error.kind() != std::io::ErrorKind::AlreadyExists => {
                    encode_error(
                        &Error::Io {
                            operation: "mkdir",
                            path: parent.into(),
                            code: error_code(&error),
                        },
                        &mut out,
                    );
                    return Some(out);
                }
                _ => {}
            }
        }
        let mut file = match create_file(path) {
            Ok(file) => file,
            Err(error) => {
                encode_error(
                    &Error::Io {
                        operation: "create",
                        path: path.into(),
                        code: error_code(&error),
                    },
                    &mut out,
                );
                return Some(out);
            }
        };
        if let Err(error) = file.write_all(data) {
            encode_error(
                &Error::Io {
                    operation: "write",
                    path: path.into(),
                    code: error_code(&error),
                },
                &mut out,
            );
            return Some(out);
        }
        if let Err(error) = file.sync_data() {
            encode_error(
                &Error::Io {
                    operation: "sync",
                    path: path.into(),
                    code: error_code(&error),
                },
                &mut out,
            );
            return Some(out);
        }
        out.push(0);
        Some(out)
    })
}

pub fn read_file_checked(expected: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let path_str = std::str::from_utf8(input).ok()?;
        let path = Path::new(path_str);
        let mut out = Vec::new();
        let mut file = match open_file(path) {
            Ok(file) => file,
            Err(error) => {
                encode_error(&error, &mut out);
                return Some(out);
            }
        };
        let size = match regular_size(&file, path) {
            Ok(size) => size,
            Err(error) => {
                encode_error(&error, &mut out);
                return Some(out);
            }
        };
        if size != expected {
            encode_error(&Error::SizeChanged(path.into()), &mut out);
            return Some(out);
        }
        let Ok(len) = usize::try_from(size) else {
            encode_error(&Error::SizeChanged(path.into()), &mut out);
            return Some(out);
        };
        out.resize(1 + len, 0);
        if let Err(error) = file.read_exact(&mut out[1..]) {
            out.clear();
            if error.kind() == std::io::ErrorKind::UnexpectedEof {
                encode_error(&Error::SizeChanged(path.into()), &mut out);
            } else {
                encode_error(
                    &Error::Io {
                        operation: "read",
                        path: path.into(),
                        code: error_code(&error),
                    },
                    &mut out,
                );
            }
            return Some(out);
        }
        let mut extra = [0u8; 1];
        if !matches!(file.read(&mut extra), Ok(0)) {
            out.clear();
            encode_error(&Error::SizeChanged(path.into()), &mut out);
            return Some(out);
        }
        out[0] = 0;
        Some(out)
    })
}

pub fn scan_folder(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let path = std::str::from_utf8(input).ok()?;
        let mut out = Vec::new();
        match scan(Path::new(path)) {
            Ok(items) => {
                out.push(0);
                out.extend_from_slice(&(items.len() as u32).to_le_bytes());
                for item in items {
                    put_bytes(&mut out, item.path.as_bytes());
                    out.extend_from_slice(&item.size.to_le_bytes());
                }
            }
            Err(error) => encode_error(&error, &mut out),
        }
        Some(out)
    })
}

#[cfg(target_os = "macos")]
fn sync_of(events: Sender<Event>) -> SyncFile {
    Arc::new(move |file| {
        let (done, code) = channel();
        if events.send(Event::Sync(file.as_raw_fd(), done)).is_err() {
            return file.sync_data();
        }
        match code.recv() {
            Ok(0) => Ok(()),
            Ok(code) => Err(io::Error::from_raw_os_error(code)),
            Err(_) => file.sync_data(),
        }
    })
}

#[cfg(not(target_os = "macos"))]
fn sync_of(_: Sender<Event>) -> SyncFile {
    Arc::new(File::sync_data)
}

enum Event {
    AvailableCapacity(String),
    IsCancelled,
    Progress(f64),
    Partial(Option<String>),
    Produce(String),
    #[allow(dead_code)]
    Random(usize),
    #[allow(dead_code)]
    Sync(i32, Sender<i32>),
    WriteDone(Result<String, Error>),
    JobDone(Outcome),
}

enum Reply {
    AvailableCapacity(Option<i64>),
    IsCancelled(bool),
    #[allow(dead_code)]
    Random(Vec<u8>),
}

struct ChannelHost {
    events: Sender<Event>,
    replies: Receiver<Reply>,
    os_random: Option<File>,
    last_cancel_check: Option<Instant>,
    cancel_dirty: bool,
}

impl ChannelHost {
    fn ask(&mut self, event: Event) -> Option<Reply> {
        self.events.send(event).ok()?;
        self.replies.recv().ok()
    }
}

impl Host for ChannelHost {
    fn fill_random(&mut self, data: &mut [u8]) -> Result<(), Error> {
        if data.is_empty() {
            return Ok(());
        }
        #[cfg(unix)]
        {
            fill_os_random(&mut self.os_random, data)
        }
        #[cfg(not(unix))]
        {
            match self.ask(Event::Random(data.len())) {
                Some(Reply::Random(got)) if got.len() == data.len() => {
                    data.copy_from_slice(&got);
                    Ok(())
                }
                _ => Err(Error::RandomUnavailable(-1)),
            }
        }
    }

    fn available_capacity(&mut self, folder: &Path) -> Option<i64> {
        self.cancel_dirty = true;
        match self.ask(Event::AvailableCapacity(
            folder.to_string_lossy().into_owned(),
        )) {
            Some(Reply::AvailableCapacity(value)) => value,
            _ => None,
        }
    }

    fn is_cancelled(&mut self) -> bool {
        let due = self.cancel_dirty
            || self
                .last_cancel_check
                .is_none_or(|last| last.elapsed() >= Duration::from_millis(5));
        if !due {
            return false;
        }
        self.cancel_dirty = false;
        self.last_cancel_check = Some(Instant::now());
        match self.ask(Event::IsCancelled) {
            Some(Reply::IsCancelled(value)) => value,
            _ => true,
        }
    }

    fn progress(&mut self, fraction: f64) {
        self.cancel_dirty = true;
        let _ = self.events.send(Event::Progress(fraction));
    }
}

struct SessionState {
    events: Option<Receiver<Event>>,
    peeked: Option<Event>,
    replies: Option<Sender<Reply>>,
    produce_reply: Option<Sender<bool>>,
    sync_replies: Vec<Sender<i32>>,
    worker: Option<JoinHandle<()>>,
}

impl Drop for SessionState {
    fn drop(&mut self) {
        self.events = None;
        self.peeked = None;
        self.replies = None;
        self.produce_reply = None;
        self.sync_replies.clear();
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

struct StoredSession(Mutex<SessionState>);

pub fn session_start(mode: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 4096,
        || {
            let mut cursor = Cursor::new(input);
            let removes_source = cursor.byte()? != 0;
            let has_on_partial = cursor.byte()? != 0;
            let chunk_size = cursor.u32()? as usize;
            let iterations = cursor.u32()?;
            let space_check_interval = cursor.u64()?;
            let base_name = cursor.str_u32()?.to_owned();
            let password = cursor.str_u32()?.to_owned();
            let destination = cursor.str_u32()?.to_owned();
            if chunk_size == 0 || chunk_size > LARGEST_CHUNK_SIZE {
                return None;
            }
            let (arg1, arg2) = match mode {
                0 => (cursor.str_u32()?.to_owned(), String::new()),
                1 => (cursor.str_u32()?.to_owned(), cursor.str_u32()?.to_owned()),
                _ => return None,
            };

            let (event_tx, event_rx) = channel::<Event>();
            let (reply_tx, reply_rx) = channel::<Reply>();
            let (produce_tx, produce_rx) = channel::<bool>();
            let worker = thread::Builder::new()
                .spawn(move || {
                    let mut settings = Settings::new(&base_name, &password);
                    settings.removes_source_files = removes_source;
                    settings.chunk_size = chunk_size;
                    settings.iterations = iterations;
                    settings.space_check_interval = space_check_interval;
                    settings.sync = sync_of(event_tx.clone());
                    let mut host = ChannelHost {
                        events: event_tx.clone(),
                        replies: reply_rx,
                        os_random: None,
                        last_cancel_check: None,
                        cancel_dirty: true,
                    };
                    if mode == 0 {
                        let result = if has_on_partial {
                            let tx = event_tx.clone();
                            write_noting(
                                Path::new(&arg1),
                                Path::new(&destination),
                                &settings,
                                &mut host,
                                &mut |partial| {
                                    let path = partial.map(|p| p.to_string_lossy().into_owned());
                                    let _ = tx.send(Event::Partial(path));
                                },
                            )
                        } else {
                            write_noting(
                                Path::new(&arg1),
                                Path::new(&destination),
                                &settings,
                                &mut host,
                                &mut |_| (),
                            )
                        };
                        let _ = event_tx.send(Event::WriteDone(
                            result.map(|path| path.to_string_lossy().into_owned()),
                        ));
                    } else {
                        let produce_event_tx = event_tx.clone();
                        let outcome = run(
                            Path::new(&arg1),
                            Path::new(&destination),
                            &arg2,
                            &settings,
                            &mut host,
                            |folder, _| {
                                let _ = produce_event_tx
                                    .send(Event::Produce(folder.to_string_lossy().into_owned()));
                                matches!(produce_rx.recv(), Ok(true))
                            },
                        );
                        let _ = event_tx.send(Event::JobDone(outcome));
                    }
                })
                .ok()?;
            let state = SessionState {
                events: Some(event_rx),
                peeked: None,
                replies: Some(reply_tx),
                produce_reply: Some(produce_tx),
                sync_replies: Vec::new(),
                worker: Some(worker),
            };
            Some(StoredSession(Mutex::new(state)))
        },
    )
}

pub fn session_step(handle: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let mut cursor = Cursor::new(input);
        let reply_tag = cursor.byte()?;
        let stored = find::<StoredSession>(handle)?;
        let mut guard = stored.0.lock().ok()?;
        let state = &mut *guard;
        if reply_tag == 4 {
            let produced = cursor.byte()? != 0;
            if let Some(tx) = state.produce_reply.as_ref() {
                let _ = tx.send(produced);
            }
        } else if reply_tag == 6 {
            let replies = std::mem::take(&mut state.sync_replies);
            for tx in replies {
                let code = cursor
                    .u32()
                    .map(|v| i32::from_le_bytes(v.to_le_bytes()))
                    .unwrap_or(5);
                let _ = tx.send(code);
            }
        } else if reply_tag != 0 {
            let reply = match reply_tag {
                1 => {
                    let has = cursor.byte()? != 0;
                    let value = if has { Some(cursor.i64()?) } else { None };
                    Reply::AvailableCapacity(value)
                }
                2 => Reply::IsCancelled(cursor.byte()? != 0),
                5 => Reply::Random(cursor.rest().to_vec()),
                _ => return None,
            };
            if let Some(tx) = state.replies.as_ref() {
                let _ = tx.send(reply);
            }
        }
        let event = match state.peeked.take() {
            Some(event) => event,
            None => state.events.as_ref()?.recv().ok()?,
        };
        let mut out = Vec::new();
        match event {
            Event::AvailableCapacity(path) => {
                out.push(1);
                out.extend_from_slice(path.as_bytes());
            }
            Event::IsCancelled => {
                out.push(2);
            }
            Event::Progress(first) => {
                let mut fractions = vec![first];
                if let Some(rx) = state.events.as_ref() {
                    while let Ok(next) = rx.try_recv() {
                        if let Event::Progress(fraction) = next {
                            fractions.push(fraction);
                        } else {
                            state.peeked = Some(next);
                            break;
                        }
                    }
                }
                out.push(3);
                out.extend_from_slice(&(fractions.len() as u32).to_le_bytes());
                for fraction in fractions {
                    out.extend_from_slice(&fraction.to_le_bytes());
                }
            }
            Event::Partial(path) => {
                out.push(4);
                match path {
                    Some(path) => {
                        out.push(1);
                        out.extend_from_slice(path.as_bytes());
                    }
                    None => out.push(0),
                }
            }
            Event::Produce(folder) => {
                out.push(5);
                out.extend_from_slice(folder.as_bytes());
            }
            Event::Random(count) => {
                out.push(6);
                out.extend_from_slice(&(count as u32).to_le_bytes());
            }
            Event::Sync(first_fd, first_tx) => {
                let mut fds = vec![first_fd];
                state.sync_replies.clear();
                state.sync_replies.push(first_tx);
                if let Some(rx) = state.events.as_ref() {
                    while let Ok(next) = rx.try_recv() {
                        if let Event::Sync(fd, tx) = next {
                            fds.push(fd);
                            state.sync_replies.push(tx);
                        } else {
                            state.peeked = Some(next);
                            break;
                        }
                    }
                }
                out.push(7);
                out.extend_from_slice(&(fds.len() as u32).to_le_bytes());
                for fd in fds {
                    out.extend_from_slice(&fd.to_le_bytes());
                }
            }
            Event::WriteDone(result) => {
                state.replies = None;
                state.produce_reply = None;
                state.sync_replies.clear();
                if let Some(worker) = state.worker.take() {
                    let _ = worker.join();
                }
                out.push(10);
                match result {
                    Ok(path) => {
                        out.push(0);
                        out.extend_from_slice(path.as_bytes());
                    }
                    Err(error) => encode_error(&error, &mut out),
                }
            }
            Event::JobDone(outcome) => {
                state.replies = None;
                state.produce_reply = None;
                state.sync_replies.clear();
                if let Some(worker) = state.worker.take() {
                    let _ = worker.join();
                }
                out.push(11);
                match outcome {
                    Outcome::Exported(path) => {
                        out.push(0);
                        out.extend_from_slice(path.to_string_lossy().as_bytes());
                    }
                    Outcome::Cancelled => out.push(1),
                    Outcome::ExportFailed => out.push(2),
                    Outcome::StagingFailed(error) => {
                        out.push(3);
                        encode_error(&error, &mut out);
                    }
                    Outcome::Failed(error) => {
                        out.push(4);
                        encode_error(&error, &mut out);
                    }
                }
            }
        }
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn required_space_and_crypto_round_trip() {
        let mut out = [0u8; 8];
        assert!(calc_required_space(4 << 20, &[], &mut out));
        assert_eq!(i64::from_le_bytes(out), 4096 + (1 << 20) + (256 << 20));
        let mut keys = [0u8; 64];
        let mut derive_in = Vec::new();
        derive_in.extend_from_slice(&10u32.to_le_bytes());
        derive_in.extend_from_slice(b"Kp7=mXq2!r");
        derive_in.extend_from_slice(&(0u8..16u8).collect::<Vec<_>>());
        assert!(crypto_derive(1000, &derive_in, &mut keys));
        let hex: String = keys.iter().map(|b| format!("{b:02x}")).collect();
        assert_eq!(
            hex,
            "99d842f997eae17b1b77dba145f66e4f7db070f904ba3ed9bccff4aae79c6259\
             bb97d8b47d17d228fd35488d64b388579ec7ab5c30ff2ac8c66f39ec84ad0817"
        );
    }

    fn id(answer: LoomBridgeAnswer) -> u64 {
        format!("{answer:?}")
            .split(['{', ':', ','])
            .nth(2)
            .and_then(|id| id.trim().parse().ok())
            .unwrap()
    }

    fn start(mode: u64, texts: &[&str]) -> u64 {
        let mut input = vec![0, 0];
        input.extend_from_slice(&1024u32.to_le_bytes());
        input.extend_from_slice(&10u32.to_le_bytes());
        input.extend_from_slice(&(64u64 << 20).to_le_bytes());
        for text in texts {
            put_bytes(&mut input, text.as_bytes());
        }
        id(session_start(mode, &input))
    }

    fn step_until(session: u64, last: u8) -> Vec<u8> {
        let (mut reply, mut asked) = (vec![0], 0);
        loop {
            let event = find::<Vec<u8>>(id(session_step(session, &reply))).unwrap();
            if event[0] == last {
                return event.to_vec();
            }
            reply = match event[0] {
                1 => vec![1, 0],
                2 => vec![2, 0],
                6 => {
                    asked += 1;
                    let count = u32::from_le_bytes(event[1..5].try_into().unwrap());
                    [5].into_iter().chain((0..count).map(|_| asked)).collect()
                }
                7 => [6]
                    .into_iter()
                    .chain(event[5..].iter().map(|_| 0))
                    .collect(),
                _ => vec![0],
            };
        }
    }

    #[test]
    fn an_export_does_not_wait_for_another_that_still_collects_messages() {
        let root = std::env::temp_dir().join(format!("two-exports-{}", std::process::id()));
        let place = |name: &str| {
            let folder = root.join(name);
            std::fs::create_dir_all(&folder).unwrap();
            folder.to_string_lossy().into_owned()
        };
        let [first, second, staging, chats] = ["first", "second", "staging", "chats"].map(place);
        std::fs::write(root.join("chats/messages.html"), vec![b'x'; 5000]).unwrap();
        let collecting = start(1, &["Export", "Kp7=mXq2!r", &first, &staging, "Chats"]);
        step_until(collecting, 5);
        let (done, answer) = channel();
        thread::spawn(move || {
            let writing = start(0, &["Export", "Kp7=mXq2!r", &second, &chats]);
            done.send(step_until(writing, 10)).unwrap();
        });
        let written = answer
            .recv_timeout(Duration::from_secs(60))
            .expect("the second export ends");
        assert_eq!(written[1], 0);
        assert!(root.join("second/Export").is_dir());
        std::fs::remove_dir_all(root).unwrap();
    }
}
