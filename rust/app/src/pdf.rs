use crate::inflate;
use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::{
    collections::HashMap,
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, Condvar, LazyLock, Mutex, OnceLock, PoisonError},
    thread,
};
use telegram_pdf::{
    Dict, Document, MAX_INPUT, MAX_PIXELS, Unpack,
    budget::Budget,
    font::{Family, FontSource, Style},
};

const IDLE_POOL_LIMIT: usize = 4;
const STYLES: usize = 12;
const MAX_FONTS_PER_STYLE: usize = 64;
const MAX_FONT_FILE_BYTES: usize = 64 << 20;
const MAX_FONT_CACHE_BYTES: usize = 256 << 20;
const MAX_LETTER_TABLES: usize = 4096;
const MAX_PIXELS_PART: usize = 1 << 18;

const UNPACK_ZLIB: u64 = 2;
const UNPACK_RAW: u64 = 3;
const UNPACK_KEEPS_WHAT_IT_HAS: u64 = 4 | 8;

const CMD_CONTINUE: u8 = 0;
const CMD_PIXELS: u8 = 1;
const CMD_TEXT: u8 = 2;
const CMD_SIZE: u8 = 3;
const CMD_PIXELS_PART: u8 = 4;

const REPLY_FAIL: u8 = 0;
const REPLY_CHECK_CANCEL: u8 = 1;
const REPLY_FONTS: u8 = 2;
const REPLY_OPENED: u8 = 3;
const REPLY_DRAWN: u8 = 4;
const REPLY_TEXT: u8 = 5;
const REPLY_LETTERS: u8 = 6;
const REPLY_MORE: u8 = 7;
const REPLY_SIZE: u8 = 8;
const REPLY_PIXELS: u8 = 9;

fn read_usize(input: &[u8], offset: usize) -> Option<usize> {
    let number = input.get(offset..)?.first_chunk()?;
    usize::try_from(u64::from_le_bytes(*number)).ok()
}

fn tagged(tag: u8, content: &[u8]) -> Vec<u8> {
    [&[tag], content].concat()
}

type Lead = (u32, u8);
type Letters = Arc<[Option<String>]>;

#[derive(Default)]
struct Fonts {
    styles: [OnceLock<Vec<Arc<[u8]>>>; STYLES],
    letters: Mutex<HashMap<Lead, Letters>>,
}

impl Fonts {
    fn total_bytes(&self, pending: &[Arc<[u8]>]) -> usize {
        let mut seen: Vec<&Arc<[u8]>> = Vec::new();
        let mut total = 0usize;
        for file in self
            .styles
            .iter()
            .filter_map(OnceLock::get)
            .flatten()
            .chain(pending)
        {
            if !seen.iter().any(|known| Arc::ptr_eq(known, file)) {
                seen.push(file);
                total = total.saturating_add(file.len());
            }
        }
        total
    }

    fn kept(&self, file: &[u8], pending: &[Arc<[u8]>]) -> Option<Arc<[u8]>> {
        if file.len() > MAX_FONT_FILE_BYTES {
            return None;
        }
        let known = self
            .styles
            .iter()
            .filter_map(OnceLock::get)
            .flatten()
            .chain(pending)
            .find(|known| ***known == *file)
            .cloned();
        if let Some(known) = known {
            return Some(known);
        }
        if self.total_bytes(pending).checked_add(file.len())? > MAX_FONT_CACHE_BYTES {
            return None;
        }
        Some(Arc::from(file))
    }

    fn letters(&self, lead: Lead) -> Option<Letters> {
        self.letters.lock().ok()?.get(&lead).cloned()
    }

    fn add_letters(&self, lead: Lead, mut input: &[u8]) -> Option<()> {
        let mut letters = vec![None; 256];
        for letter in &mut letters {
            let (&count, rest) = input.split_first()?;
            input = rest;
            if count != u8::MAX {
                let (text, rest) = input.split_at_checked(count.into())?;
                *letter = Some(str::from_utf8(text).ok()?.to_owned());
                input = rest;
            }
        }
        if !input.is_empty() {
            return None;
        }
        let mut table = self.letters.lock().ok()?;
        if !table.contains_key(&lead) && table.len() >= MAX_LETTER_TABLES {
            return None;
        }
        table.insert(lead, letters.into());
        Some(())
    }
}

enum WorkerEvent {
    CheckCancel,
    Fonts(usize),
    Letters(Lead),
    Opened(Vec<(f64, f64)>),
    Drawn(Option<Vec<u8>>),
    Text(Option<String>),
    Closed,
}

enum HostMessage {
    CancelReply(bool),
    Kept,
    Pixels {
        index: usize,
        width: usize,
        height: usize,
    },
    Text {
        index: usize,
    },
    Close,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase {
    Initial,
    WaitCancel,
    WaitFonts(usize),
    WaitLetters(Lead),
    Ready,
    Closed,
}

struct ChannelState {
    event: Option<WorkerEvent>,
    message: Option<HostMessage>,
    closed: bool,
    worker_done: bool,
}

struct Channel {
    state: Mutex<ChannelState>,
    signal: Condvar,
}

impl Channel {
    fn new() -> Self {
        Self {
            state: Mutex::new(ChannelState {
                event: None,
                message: None,
                closed: false,
                worker_done: true,
            }),
            signal: Condvar::new(),
        }
    }

    fn worker_send_and_wait(&self, event: WorkerEvent) -> HostMessage {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        if guard.closed {
            return HostMessage::Close;
        }
        guard.event = Some(event);
        self.signal.notify_all();
        loop {
            if let Some(msg) = guard.message.take() {
                return msg;
            }
            if guard.closed {
                return HostMessage::Close;
            }
            guard = self
                .signal
                .wait(guard)
                .unwrap_or_else(PoisonError::into_inner);
        }
    }

    fn worker_finish(&self, final_event: WorkerEvent) {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        if guard.event.is_none() {
            guard.event = Some(final_event);
        }
        guard.worker_done = true;
        self.signal.notify_all();
    }

    fn host_exchange(&self, message: Option<HostMessage>) -> WorkerEvent {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(msg) = message {
            guard.message = Some(msg);
            self.signal.notify_all();
        }
        loop {
            if let Some(event) = guard.event.take() {
                return event;
            }
            if guard.worker_done {
                return WorkerEvent::Closed;
            }
            guard = self
                .signal
                .wait(guard)
                .unwrap_or_else(PoisonError::into_inner);
        }
    }

    fn host_close(&self) {
        let mut guard = self.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.closed = true;
        guard.message = Some(HostMessage::Close);
        self.signal.notify_all();
        while !guard.worker_done {
            guard = self
                .signal
                .wait(guard)
                .unwrap_or_else(PoisonError::into_inner);
        }
    }
}

struct Host {
    channel: Arc<Channel>,
    fonts: Arc<Fonts>,
}

impl Host {
    fn new(channel: &Arc<Channel>, fonts: &Arc<Fonts>) -> Self {
        let mut guard = channel.state.lock().unwrap_or_else(PoisonError::into_inner);
        guard.worker_done = false;
        Self {
            channel: Arc::clone(channel),
            fonts: Arc::clone(fonts),
        }
    }

    fn is_cancelled(&self) -> bool {
        match self.channel.worker_send_and_wait(WorkerEvent::CheckCancel) {
            HostMessage::CancelReply(cancelled) => cancelled,
            _ => true,
        }
    }
}

impl Drop for Host {
    fn drop(&mut self) {
        self.channel.worker_finish(WorkerEvent::Closed);
    }
}

impl Unpack for Host {
    fn unpack(
        &self,
        _filter: &str,
        input: &[u8],
        _settings: &Dict<'_>,
        limit: usize,
        _budget: &mut Budget<'_>,
    ) -> Option<Vec<u8>> {
        if input.len() <= 2 {
            return Some(Vec::new());
        }
        let capped = (limit as u64).min(u64::MAX >> 4);
        let options = UNPACK_KEEPS_WHAT_IT_HAS | (capped << 4);
        let start = if input[0] & 15 == 8 { 2 } else { 0 };
        inflate::decompress_vec(UNPACK_ZLIB | options, input)
            .filter(|output| !output.is_empty())
            .or_else(|| inflate::decompress_vec(UNPACK_RAW | options, &input[start..]))
    }
}

impl FontSource for Host {
    fn replacements(&self, style: Style) -> Vec<&[u8]> {
        let family = match style.family {
            Family::Sans => 0,
            Family::Serif => 1,
            Family::Mono => 2,
        };
        let style = family * 4 + usize::from(style.italic) * 2 + usize::from(style.bold);
        let files = &self.fonts.styles[style];
        if files.get().is_none() {
            self.channel.worker_send_and_wait(WorkerEvent::Fonts(style));
        }
        let files = files.get().into_iter().flatten();
        files.map(|file| &**file).collect()
    }

    fn decode(&self, encoding: u32, bytes: &[u8]) -> Option<String> {
        let (lead, trail) = match *bytes {
            [trail] => (0, trail),
            [lead, trail] => (lead, trail),
            _ => return None,
        };
        let lead = (encoding, lead);
        let letters = self.fonts.letters(lead).or_else(|| {
            self.channel
                .worker_send_and_wait(WorkerEvent::Letters(lead));
            self.fonts.letters(lead)
        })?;
        letters[usize::from(trail)].clone()
    }
}

fn run_worker(data: Vec<u8>, host: Host) {
    let cancel = || host.is_cancelled();
    let Some(mut document) = Document::with_options(&data, &cancel, &host, &host) else {
        return;
    };
    let sizes = (0..document.page_count()).filter_map(|index| document.size(index));
    let mut next_event = WorkerEvent::Opened(sizes.collect());
    loop {
        next_event = match host.channel.worker_send_and_wait(next_event) {
            HostMessage::Pixels {
                index,
                width,
                height,
            } => WorkerEvent::Drawn(document.pixels(index, width, height)),
            HostMessage::Text { index } => WorkerEvent::Text(document.text(index)),
            _ => return,
        };
    }
}

struct Job {
    data: Vec<u8>,
    host: Host,
}

struct WorkerSlot {
    job: Mutex<Option<Job>>,
    signal: Condvar,
}

static WORKER_POOL: LazyLock<Mutex<Vec<Arc<WorkerSlot>>>> =
    LazyLock::new(|| Mutex::new(Vec::new()));

fn dispatch(job: Job) {
    let reused = {
        let mut pool = WORKER_POOL.lock().unwrap_or_else(PoisonError::into_inner);
        pool.pop()
    };
    if let Some(slot) = reused {
        let mut guard = slot.job.lock().unwrap_or_else(PoisonError::into_inner);
        *guard = Some(job);
        slot.signal.notify_one();
        return;
    }
    let slot = Arc::new(WorkerSlot {
        job: Mutex::new(Some(job)),
        signal: Condvar::new(),
    });
    let worker_slot = Arc::clone(&slot);
    thread::spawn(move || {
        loop {
            let next = {
                let mut guard = worker_slot
                    .job
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner);
                loop {
                    if let Some(job) = guard.take() {
                        break job;
                    }
                    guard = worker_slot
                        .signal
                        .wait(guard)
                        .unwrap_or_else(PoisonError::into_inner);
                }
            };
            _ = catch_unwind(AssertUnwindSafe(move || run_worker(next.data, next.host)));
            let mut pool = WORKER_POOL.lock().unwrap_or_else(PoisonError::into_inner);
            if pool.len() >= IDLE_POOL_LIMIT {
                return;
            }
            pool.push(Arc::clone(&worker_slot));
        }
    });
}

struct Session {
    channel: Arc<Channel>,
    fonts: Arc<Fonts>,
    phase: Mutex<Phase>,
    count: usize,
    data: Mutex<Vec<u8>>,
    files: Mutex<Vec<Arc<[u8]>>>,
    sizes: OnceLock<Vec<(f64, f64)>>,
    pixels: Mutex<Vec<u8>>,
}

impl Drop for Session {
    fn drop(&mut self) {
        self.channel.host_close();
    }
}

pub fn open(fonts: u64, input: &[u8]) -> LoomBridgeAnswer {
    if fonts == 0 && input.is_empty() {
        return keep(|_| 0, || Some(Arc::<Fonts>::default()));
    }
    keep(
        |_| 0,
        || {
            if fonts == 0 || input.len() != 8 {
                return None;
            }
            let count = read_usize(input, 0)?;
            if count == 0 || count > MAX_INPUT {
                return None;
            }
            let fonts = Arc::clone(&*find::<Arc<Fonts>>(fonts)?);
            let mut data = Vec::new();
            data.try_reserve_exact(count).ok()?;
            Some(Session {
                channel: Arc::new(Channel::new()),
                fonts,
                phase: Mutex::new(Phase::Initial),
                count,
                data: Mutex::new(data),
                files: Mutex::default(),
                sizes: OnceLock::new(),
                pixels: Mutex::default(),
            })
        },
    )
}

pub fn step(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let session = find::<Session>(id)?;
        let mut phase = session.phase.lock().ok()?;
        let (&command, rest) = input.split_first()?;
        let message = match (*phase, command) {
            (Phase::Initial, CMD_CONTINUE) => {
                let mut data = session.data.lock().ok()?;
                if rest.is_empty() || rest.len() > session.count - data.len() {
                    return None;
                }
                data.extend_from_slice(rest);
                if data.len() < session.count {
                    return Some(vec![REPLY_MORE]);
                }
                dispatch(Job {
                    data: std::mem::take(&mut *data),
                    host: Host::new(&session.channel, &session.fonts),
                });
                None
            }
            (Phase::WaitCancel, CMD_CONTINUE) if rest.len() == 1 => {
                Some(HostMessage::CancelReply(rest[0] != 0))
            }
            (Phase::WaitFonts(style), CMD_CONTINUE) => {
                let mut files = session.files.lock().ok()?;
                if !rest.is_empty() {
                    if files.len() >= MAX_FONTS_PER_STYLE {
                        return None;
                    }
                    let kept = session.fonts.kept(rest, &files)?;
                    files.push(kept);
                    let next = u8::try_from(files.len()).ok()?;
                    return Some(vec![REPLY_FONTS, style as u8, next]);
                }
                _ = session.fonts.styles.get(style)?.set(std::mem::take(&mut *files));
                Some(HostMessage::Kept)
            }
            (Phase::WaitLetters(lead), CMD_CONTINUE) => {
                session.fonts.add_letters(lead, rest)?;
                Some(HostMessage::Kept)
            }
            (Phase::Ready, CMD_PIXELS) if rest.len() == 24 => {
                let index = read_usize(rest, 0)?;
                let width = read_usize(rest, 8)?;
                let height = read_usize(rest, 16)?;
                if width == 0 || height == 0 || width > MAX_PIXELS / height {
                    return None;
                }
                *session.pixels.lock().ok()? = Vec::new();
                Some(HostMessage::Pixels {
                    index,
                    width,
                    height,
                })
            }
            (Phase::Ready, CMD_TEXT) if rest.len() == 8 => Some(HostMessage::Text {
                index: read_usize(rest, 0)?,
            }),
            (Phase::Ready, CMD_SIZE) if rest.len() == 8 => {
                let index = read_usize(rest, 0)?;
                let (width, height) = *session.sizes.get()?.get(index)?;
                let mut reply = Vec::with_capacity(17);
                reply.push(REPLY_SIZE);
                reply.extend_from_slice(&width.to_le_bytes());
                reply.extend_from_slice(&height.to_le_bytes());
                return Some(reply);
            }
            (Phase::Ready, CMD_PIXELS_PART) if rest.len() == 16 => {
                let start = read_usize(rest, 0)?;
                let count = read_usize(rest, 8)?;
                if count == 0 || count > MAX_PIXELS_PART || start % 4 != 0 || count % 4 != 0 {
                    return None;
                }
                let end = start.checked_add(count)?;
                let mut pixels = session.pixels.lock().ok()?;
                let part = pixels.get(start..end)?;
                let mut reply = Vec::with_capacity(1 + count);
                reply.push(REPLY_PIXELS);
                for &[red, green, blue, alpha] in part.as_chunks::<4>().0 {
                    reply.extend_from_slice(&[blue, green, red, alpha]);
                }
                if end == pixels.len() {
                    *pixels = Vec::new();
                }
                return Some(reply);
            }
            _ => return None,
        };
        let event = session.channel.host_exchange(message);
        let (next, reply) = match event {
            WorkerEvent::CheckCancel => (Phase::WaitCancel, vec![REPLY_CHECK_CANCEL]),
            WorkerEvent::Fonts(style) => {
                (Phase::WaitFonts(style), vec![REPLY_FONTS, style as u8, 0])
            }
            WorkerEvent::Letters((encoding, lead)) => {
                let mut packet = tagged(REPLY_LETTERS, &encoding.to_le_bytes());
                packet.push(lead);
                (Phase::WaitLetters((encoding, lead)), packet)
            }
            WorkerEvent::Opened(sizes) => {
                let count = (sizes.len() as u64).to_le_bytes();
                _ = session.sizes.set(sizes);
                (Phase::Ready, tagged(REPLY_OPENED, &count))
            }
            WorkerEvent::Drawn(Some(pixels)) => {
                *session.pixels.lock().ok()? = pixels;
                (Phase::Ready, vec![REPLY_DRAWN])
            }
            WorkerEvent::Text(Some(text)) => (Phase::Ready, tagged(REPLY_TEXT, text.as_bytes())),
            WorkerEvent::Drawn(None) | WorkerEvent::Text(None) => (Phase::Ready, vec![REPLY_FAIL]),
            WorkerEvent::Closed => {
                *session.pixels.lock().ok()? = Vec::new();
                (Phase::Closed, vec![REPLY_FAIL])
            }
        };
        *phase = next;
        Some(reply)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use loom_bridge::loom_bridge_free;
    use std::{sync::mpsc, time::Duration};

    const SAMPLE: &[u8] = b"%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 40 20]>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<</Font<</F<</Type/Font/Subtype/Type1/BaseFont/Courier-Bold>>>>>>>>endobj\n4 0 obj<</Length 47>>stream\n1 0 0 rg 0 0 40 20 re f BT /F 9 Tf (Page) Tj ET\nendstream endobj\n";

    fn read_answer(answer: LoomBridgeAnswer) -> Option<Vec<u8>> {
        if answer.state != 0 {
            return None;
        }
        let data = find::<Vec<u8>>(answer.id).map(|bytes| Vec::clone(&bytes));
        assert!(loom_bridge_free(answer.id));
        data
    }

    fn step_until(id: u64, initial: Vec<u8>) -> Option<Vec<u8>> {
        let mut command = initial;
        loop {
            let reply = read_answer(step(id, &command))?;
            match *reply.first()? {
                REPLY_CHECK_CANCEL => command = vec![CMD_CONTINUE, 0],
                REPLY_FONTS => command = vec![CMD_CONTINUE],
                _ => return Some(reply),
            }
        }
    }

    fn host(fonts: &Arc<Fonts>) -> (Arc<Channel>, WorkerEvent) {
        let channel = Arc::new(Channel::new());
        dispatch(Job {
            data: SAMPLE.to_vec(),
            host: Host::new(&channel, fonts),
        });
        let event = until_done(&channel, None);
        (channel, event)
    }

    fn until_done(channel: &Channel, message: Option<HostMessage>) -> WorkerEvent {
        let mut event = channel.host_exchange(message);
        while matches!(event, WorkerEvent::CheckCancel) {
            event = channel.host_exchange(Some(HostMessage::CancelReply(false)));
        }
        event
    }

    #[test]
    fn a_page_is_drawn_and_read_and_asks_for_fonts_once() {
        let fonts = Arc::<Fonts>::default();
        let (channel, opened) = host(&fonts);
        assert!(matches!(opened, WorkerEvent::Opened(sizes) if sizes == [(40., 20.)]));
        let page = || HostMessage::Pixels {
            index: 0,
            width: 4,
            height: 2,
        };
        assert!(matches!(
            until_done(&channel, Some(page())),
            WorkerEvent::Fonts(9)
        ));
        fonts.styles[9].set(Vec::new()).expect("no fonts");
        let drawn = until_done(&channel, Some(HostMessage::Kept));
        let red = [255, 0, 0, 255].repeat(8);
        assert!(matches!(drawn, WorkerEvent::Drawn(Some(pixels)) if pixels == red));
        let text = until_done(&channel, Some(HostMessage::Text { index: 0 }));
        assert!(matches!(text, WorkerEvent::Text(Some(text)) if text == "Page"));
        channel.host_close();
        let (channel, _) = host(&fonts);
        assert!(matches!(
            until_done(&channel, Some(page())),
            WorkerEvent::Drawn(Some(_))
        ));
        channel.host_close();
    }

    #[test]
    fn a_session_that_closes_while_it_waits_for_fonts_ends() {
        let fonts = Arc::<Fonts>::default();
        let (channel, _) = host(&fonts);
        let page = HostMessage::Pixels {
            index: 0,
            width: 4,
            height: 2,
        };
        let asked = until_done(&channel, Some(page));
        assert!(matches!(asked, WorkerEvent::Fonts(9)));
        channel.host_close();
        assert!(fonts.styles[9].get().is_none());
    }

    fn ends(work: impl FnOnce() + Send + 'static) {
        let (done, wait) = mpsc::channel();
        thread::spawn(move || {
            work();
            _ = done.send(());
        });
        assert_eq!(wait.recv_timeout(Duration::from_secs(10)), Ok(()));
    }

    #[test]
    fn a_session_without_its_whole_file_can_be_freed() {
        ends(|| {
            let count = SAMPLE.len() as u64;
            let fonts = open(0, &[]).id;
            assert_ne!(fonts, 0);
            let id = open(fonts, &count.to_le_bytes()).id;
            assert_ne!(id, 0);
            let more = read_answer(step(id, &tagged(CMD_CONTINUE, &SAMPLE[..9]))).expect("more");
            assert_eq!(more, [REPLY_MORE]);
            assert!(loom_bridge_free(id));
            assert!(loom_bridge_free(fonts));
        });
    }

    #[test]
    fn a_session_whose_job_never_starts_can_be_closed() {
        ends(|| {
            let channel = Arc::new(Channel::new());
            drop(Host::new(&channel, &Arc::default()));
            assert!(matches!(channel.host_exchange(None), WorkerEvent::Closed));
            channel.host_close();
        });
    }

    #[test]
    fn a_font_file_of_two_styles_is_kept_once() {
        let fonts = Fonts::default();
        let first = fonts.kept(b"abc", &[]).expect("first");
        fonts.styles[0]
            .set(vec![Arc::clone(&first)])
            .expect("style");
        assert!(Arc::ptr_eq(&first, &fonts.kept(b"abc", &[]).expect("same")));
        assert_eq!(*fonts.kept(b"abd", &[]).expect("other"), *b"abd");
        assert!(fonts.kept(&vec![0; MAX_FONT_FILE_BYTES + 1], &[]).is_none());
    }

    #[test]
    fn a_row_of_letters_is_whole_or_refused() {
        let fonts = Fonts::default();
        let parts: [&[u8]; 4] = [&[255; 65], &[1, b'A'], &[255; 189], &[2, 0xD0, 0x96]];
        let row = parts.concat();
        fonts.add_letters((8, 0), &row).expect("row");
        let letters = fonts.letters((8, 0)).expect("letters");
        assert_eq!(letters[65].as_deref(), Some("A"));
        assert_eq!(letters[255].as_deref(), Some("Ж"));
        assert_eq!(letters.iter().flatten().count(), 2);
        assert!(fonts.add_letters((8, 1), &row[..257]).is_none());
        assert!(fonts.letters((8, 1)).is_none());
        let trailing = [row.as_slice(), &[0]].concat();
        assert!(fonts.add_letters((8, 2), &trailing).is_none());
        assert!(fonts.letters((8, 2)).is_none());
    }

    #[test]
    fn open_validates_fonts_handle_and_input_limits() {
        let fonts = open(0, &[]);
        assert_eq!(fonts.state, 0);
        assert_ne!(fonts.id, 0);
        assert_ne!(open(0, &(10u64).to_le_bytes()).state, 0);
        assert_ne!(open(fonts.id, &[]).state, 0);
        assert_ne!(open(fonts.id, &[1, 2, 3]).state, 0);
        assert_ne!(open(fonts.id, &(0u64).to_le_bytes()).state, 0);
        assert_ne!(open(fonts.id, &((MAX_INPUT as u64) + 1).to_le_bytes()).state, 0);
        assert_ne!(open(u64::MAX, &(10u64).to_le_bytes()).state, 0);
        assert!(loom_bridge_free(fonts.id));
    }

    #[test]
    fn step_handles_size_and_chunked_bgra_pixels_with_bounds() {
        let fonts = open(0, &[]);
        assert_eq!(fonts.state, 0);
        let session = open(fonts.id, &(SAMPLE.len() as u64).to_le_bytes());
        assert_eq!(session.state, 0);
        let id = session.id;

        assert!(read_answer(step(id, &tagged(CMD_SIZE, &(0u64).to_le_bytes()))).is_none());

        let split = SAMPLE.len() / 2;
        assert_eq!(
            read_answer(step(id, &tagged(CMD_CONTINUE, &SAMPLE[..split]))),
            Some(vec![REPLY_MORE])
        );
        let opened = step_until(id, tagged(CMD_CONTINUE, &SAMPLE[split..])).expect("opened");
        assert_eq!(opened[0], REPLY_OPENED);
        assert_eq!(read_usize(&opened, 1), Some(1));

        let size_ok =
            read_answer(step(id, &tagged(CMD_SIZE, &(0u64).to_le_bytes()))).expect("size");
        assert_eq!(size_ok.len(), 17);
        assert_eq!(size_ok[0], REPLY_SIZE);
        assert_eq!(f64::from_le_bytes(size_ok[1..9].try_into().unwrap()), 40.0);
        assert_eq!(f64::from_le_bytes(size_ok[9..17].try_into().unwrap()), 20.0);
        assert!(read_answer(step(id, &tagged(CMD_SIZE, &(1u64).to_le_bytes()))).is_none());

        let over_pixels = [
            &[CMD_PIXELS][..],
            &(0u64).to_le_bytes(),
            &((MAX_PIXELS as u64) + 1).to_le_bytes(),
            &(1u64).to_le_bytes(),
        ]
        .concat();
        assert!(read_answer(step(id, &over_pixels)).is_none());

        let zero_dim = [
            &[CMD_PIXELS][..],
            &(0u64).to_le_bytes(),
            &(0u64).to_le_bytes(),
            &(2u64).to_le_bytes(),
        ]
        .concat();
        assert!(read_answer(step(id, &zero_dim)).is_none());

        let draw = [
            &[CMD_PIXELS][..],
            &(0u64).to_le_bytes(),
            &(4u64).to_le_bytes(),
            &(2u64).to_le_bytes(),
        ]
        .concat();
        let drawn = step_until(id, draw).expect("drawn");
        assert_eq!(drawn, [REPLY_DRAWN]);

        let part_cmd = |start: u64, count: u64| {
            [&[CMD_PIXELS_PART][..], &start.to_le_bytes(), &count.to_le_bytes()].concat()
        };
        assert!(read_answer(step(id, &part_cmd(0, 0))).is_none());
        assert!(read_answer(step(id, &part_cmd(1, 4))).is_none());
        assert!(read_answer(step(id, &part_cmd(0, 3))).is_none());
        assert!(read_answer(step(id, &part_cmd(0, (MAX_PIXELS_PART as u64) + 4))).is_none());
        assert!(read_answer(step(id, &part_cmd(u64::MAX - 3, 4))).is_none());
        assert!(read_answer(step(id, &part_cmd(0, 36))).is_none());

        let first = read_answer(step(id, &part_cmd(0, 16))).expect("first chunk");
        assert_eq!(first[0], REPLY_PIXELS);
        assert_eq!(&first[1..], &[0, 0, 255, 255].repeat(4));

        let second = read_answer(step(id, &part_cmd(16, 16))).expect("second chunk");
        assert_eq!(second[0], REPLY_PIXELS);
        assert_eq!(&second[1..], &[0, 0, 255, 255].repeat(4));

        assert!(read_answer(step(id, &part_cmd(0, 4))).is_none());

        let text = step_until(id, tagged(CMD_TEXT, &(0u64).to_le_bytes())).expect("text");
        assert_eq!(text[0], REPLY_TEXT);
        assert_eq!(&text[1..], b"Page");

        assert!(loom_bridge_free(id));
        assert!(loom_bridge_free(fonts.id));
    }
}
