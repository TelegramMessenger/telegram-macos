use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use std::{
    panic::{AssertUnwindSafe, catch_unwind},
    sync::{Arc, Condvar, LazyLock, Mutex, PoisonError},
    thread,
};
use telegram_pdf::{
    Dict, File, MAX_INPUT, Object, Reference, Unpack,
    budget::Budget,
    names::{DINGBATS, GLYPHS, MAC, SYMBOL, WINDOWS},
};

const IDLE_POOL_LIMIT: usize = 4;
const MAX_ENCODE_DEPTH: usize = 64;
const MAX_ENCODE_ITEMS: usize = 1 << 21;
const MAX_ENCODE_BYTES: usize = 64 << 20;
const MIN_ENCODE_BYTES: usize = 1 << 20;

const CMD_CONTINUE: u8 = 0;
const CMD_PAGE_SIZE: u8 = 1;
const CMD_PAGE: u8 = 2;
const CMD_LOAD: u8 = 3;
const CMD_PLAIN: u8 = 4;

const REPLY_FAIL: u8 = 0;
const REPLY_CHECK_CANCEL: u8 = 1;
const REPLY_UNPACK: u8 = 2;
const REPLY_OPENED: u8 = 3;
const REPLY_PAGE_SIZE: u8 = 4;
const REPLY_PAGE: u8 = 5;
const REPLY_OBJECT: u8 = 6;
const REPLY_BYTES: u8 = 7;

const OBJ_NULL: u8 = 0;
const OBJ_FALSE: u8 = 1;
const OBJ_TRUE: u8 = 2;
const OBJ_NUMBER: u8 = 3;
const OBJ_STRING: u8 = 4;
const OBJ_NAME: u8 = 5;
const OBJ_WORD: u8 = 6;
const OBJ_ARRAY: u8 = 7;
const OBJ_DICT: u8 = 8;
const OBJ_REF: u8 = 9;
const OBJ_STREAM: u8 = 10;

fn push_u32(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_u64(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_f64(out: &mut Vec<u8>, value: f64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn push_str(out: &mut Vec<u8>, text: &str) -> Option<()> {
    let len = u32::try_from(text.len()).ok()?;
    push_u32(out, len);
    out.extend_from_slice(text.as_bytes());
    Some(())
}

fn read_u64(input: &[u8], offset: usize) -> Option<u64> {
    let slice: [u8; 8] = input.get(offset..offset + 8)?.try_into().ok()?;
    Some(u64::from_le_bytes(slice))
}

fn read_usize(input: &[u8], offset: usize) -> Option<usize> {
    usize::try_from(read_u64(input, offset)?).ok()
}

pub fn names_tables(_id: u64, _input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let glyphs = &*GLYPHS;
        let mut out = Vec::with_capacity(16_384);
        push_u32(&mut out, u32::try_from(glyphs.standard.len()).ok()?);
        for &name in glyphs.standard {
            push_str(&mut out, name)?;
        }
        push_u32(&mut out, u32::try_from(glyphs.scalars.len()).ok()?);
        let mut pairs: Vec<(&str, char)> = glyphs.scalars.iter().map(|(&k, &v)| (k, v)).collect();
        pairs.sort_unstable_by_key(|&(k, _)| k);
        for (name, ch) in pairs {
            push_str(&mut out, name)?;
            push_u32(&mut out, ch as u32);
        }
        for entry in glyphs.standard_codes {
            push_str(&mut out, entry.unwrap_or_default())?;
        }
        for table in [&*WINDOWS, &*MAC, &*SYMBOL, &*DINGBATS] {
            for entry in table {
                push_u32(&mut out, entry.map_or(u32::MAX, |c| c as u32));
            }
        }
        push_u32(&mut out, u32::try_from(glyphs.mac_order.len()).ok()?);
        for &name in &glyphs.mac_order {
            push_str(&mut out, name)?;
        }
        Some(out)
    })
}

struct EncodeBudget {
    items: usize,
    max_items: usize,
    max_bytes: usize,
}

impl EncodeBudget {
    fn new(data_budget: usize) -> Self {
        Self {
            items: 0,
            max_items: MAX_ENCODE_ITEMS,
            max_bytes: data_budget.clamp(MIN_ENCODE_BYTES, MAX_ENCODE_BYTES),
        }
    }

    fn take_item(&mut self, out: &[u8], extra_bytes: usize) -> Option<()> {
        if self.items >= self.max_items {
            return None;
        }
        let next_bytes = out.len().checked_add(extra_bytes)?;
        if next_bytes > self.max_bytes {
            return None;
        }
        self.items += 1;
        Some(())
    }

    fn encode_bytes(&mut self, out: &mut Vec<u8>, bytes: &[u8]) -> Option<()> {
        let len = u32::try_from(bytes.len()).ok()?;
        let next_bytes = out.len().checked_add(4)?.checked_add(bytes.len())?;
        if next_bytes > self.max_bytes {
            return None;
        }
        push_u32(out, len);
        out.extend_from_slice(bytes);
        Some(())
    }

    fn encode_dict(&mut self, out: &mut Vec<u8>, dict: &Dict<'_>, depth: usize) -> Option<()> {
        if depth >= MAX_ENCODE_DEPTH {
            return None;
        }
        let pairs = dict.pairs();
        self.take_item(out, 4)?;
        let count = u32::try_from(pairs.len()).ok()?;
        push_u32(out, count);
        for (key, value) in pairs {
            self.encode_bytes(out, key)?;
            self.encode_object(out, value, depth + 1)?;
        }
        Some(())
    }

    fn encode_object(&mut self, out: &mut Vec<u8>, value: &Object<'_>, depth: usize) -> Option<()> {
        if depth >= MAX_ENCODE_DEPTH {
            return None;
        }
        match value {
            Object::Null => {
                self.take_item(out, 1)?;
                out.push(OBJ_NULL);
            }
            Object::Bool(flag) => {
                self.take_item(out, 1)?;
                out.push(if *flag { OBJ_TRUE } else { OBJ_FALSE });
            }
            Object::Number(number) => {
                self.take_item(out, 9)?;
                out.push(OBJ_NUMBER);
                push_f64(out, *number);
            }
            Object::String(data) => {
                self.take_item(out, 1)?;
                out.push(OBJ_STRING);
                self.encode_bytes(out, data)?;
            }
            Object::Name(name) => {
                self.take_item(out, 1)?;
                out.push(OBJ_NAME);
                self.encode_bytes(out, name)?;
            }
            Object::Word(word) => {
                self.take_item(out, 1)?;
                out.push(OBJ_WORD);
                self.encode_bytes(out, word)?;
            }
            Object::Array(values) => {
                self.take_item(out, 5)?;
                out.push(OBJ_ARRAY);
                let count = u32::try_from(values.len()).ok()?;
                push_u32(out, count);
                for item in values.iter() {
                    self.encode_object(out, item, depth + 1)?;
                }
            }
            Object::Dictionary(dict) => {
                self.take_item(out, 1)?;
                out.push(OBJ_DICT);
                self.encode_dict(out, dict, depth + 1)?;
            }
            Object::Reference(reference) => {
                self.take_item(out, 17)?;
                out.push(OBJ_REF);
                push_u64(out, reference.number as u64);
                push_u64(out, reference.generation as u64);
            }
            Object::Stream(stream) => {
                self.take_item(out, 33)?;
                out.push(OBJ_STREAM);
                self.encode_dict(out, &stream.dictionary, depth + 1)?;
                push_u64(out, stream.offset as u64);
                push_u64(out, stream.bytes.len() as u64);
                push_u64(out, stream.reference.number as u64);
                push_u64(out, stream.reference.generation as u64);
            }
        }
        Some(())
    }
}

fn push_budget(out: &mut Vec<u8>, budget: &Budget<'_>) {
    push_u64(out, budget.left() as u64);
    push_u64(out, budget.next() as u64);
    push_u64(out, budget.data() as u64);
    out.push(u8::from(budget.stopped()));
}

#[derive(Clone, Copy)]
struct BudgetSnapshot {
    left: usize,
    next: usize,
    data: usize,
    stopped: bool,
}

fn read_budget(input: &[u8], offset: usize) -> Option<BudgetSnapshot> {
    let left = read_usize(input, offset)?;
    let next = read_usize(input, offset + 8)?;
    let data = read_usize(input, offset + 16)?;
    let stopped = *input.get(offset + 24)? != 0;
    Some(BudgetSnapshot {
        left,
        next,
        data,
        stopped,
    })
}

enum WorkerEvent {
    CheckCancel,
    Unpack(Vec<u8>),
    Opened(Vec<u8>),
    CommandDone(Vec<u8>),
    Closed,
}

enum HostMessage {
    CancelReply(bool),
    UnpackReply {
        ok: bool,
        budget: BudgetSnapshot,
        output: Vec<u8>,
    },
    PageSize {
        index: usize,
    },
    Page {
        index: usize,
        budget: BudgetSnapshot,
    },
    Load {
        number: usize,
        budget: BudgetSnapshot,
    },
    Plain {
        offset: usize,
        len: usize,
        reference: Reference,
        budget: BudgetSnapshot,
    },
    Close,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Phase {
    Initial,
    WaitCancel,
    WaitUnpack,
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
                worker_done: false,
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

struct HostUnpacker {
    channel: Arc<Channel>,
}

impl Unpack for HostUnpacker {
    fn unpack(
        &self,
        filter: &str,
        input: &[u8],
        settings: &Dict<'_>,
        limit: usize,
        budget: &mut Budget<'_>,
    ) -> Option<Vec<u8>> {
        let mut packet = Vec::with_capacity(64 + filter.len() + input.len());
        packet.push(REPLY_UNPACK);
        push_u64(&mut packet, limit as u64);
        push_budget(&mut packet, budget);
        push_str(&mut packet, filter)?;
        let mut encoder = EncodeBudget::new(budget.data());
        encoder.encode_dict(&mut packet, settings, 0)?;
        encoder.encode_bytes(&mut packet, input)?;
        match self
            .channel
            .worker_send_and_wait(WorkerEvent::Unpack(packet))
        {
            HostMessage::UnpackReply {
                ok,
                budget: next,
                output,
            } => {
                budget.restore(next.left, next.next, next.data, next.stopped);
                ok.then_some(output)
            }
            _ => {
                budget.restore(0, 0, budget.data(), true);
                None
            }
        }
    }
}

fn encode_opened(file: &File<'_>) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(128);
    out.push(REPLY_OPENED);
    push_u64(&mut out, file.pages.len() as u64);
    let flags = u8::from(file.is_encrypted()) | (u8::from(file.keeps_metadata()) << 1);
    out.push(flags);
    push_budget(&mut out, &file.budget);
    if let Some(root) = file.trailer.get("Root") {
        out.push(1);
        let mut encoder = EncodeBudget::new(file.budget.data());
        encoder.encode_object(&mut out, root, 0)?;
    } else {
        out.push(0);
    }
    Some(out)
}

fn encode_page(file: &File<'_>, index: usize) -> Option<Vec<u8>> {
    let page = file.pages.get(index)?;
    let mut out = Vec::with_capacity(256);
    out.push(REPLY_PAGE);
    push_f64(&mut out, page.bounds.left);
    push_f64(&mut out, page.bounds.bottom);
    push_f64(&mut out, page.bounds.right);
    push_f64(&mut out, page.bounds.top);
    out.push(page.turns);
    push_f64(&mut out, page.unit);
    let mut encoder = EncodeBudget::new(file.budget.data());
    let pairs: Vec<(&'static str, &Object<'_>)> = page.dictionary.iter().collect();
    push_u32(&mut out, u32::try_from(pairs.len()).ok()?);
    for (key, value) in pairs {
        encoder.encode_bytes(&mut out, key.as_bytes())?;
        encoder.encode_object(&mut out, value, 0)?;
    }
    encoder.encode_dict(&mut out, &page.resources, 0)?;
    Some(out)
}

fn run_worker(data: Vec<u8>, channel: Arc<Channel>) {
    let cancel_channel = Arc::clone(&channel);
    let cancel = || match cancel_channel.worker_send_and_wait(WorkerEvent::CheckCancel) {
        HostMessage::CancelReply(cancelled) => cancelled,
        _ => true,
    };
    let unpacker = HostUnpacker {
        channel: Arc::clone(&channel),
    };
    let Some(mut file) = File::with_options(&data, &cancel, &unpacker) else {
        channel.worker_finish(WorkerEvent::Closed);
        return;
    };
    let Some(opened_packet) = encode_opened(&file) else {
        channel.worker_finish(WorkerEvent::Closed);
        return;
    };
    let mut next_event = WorkerEvent::Opened(opened_packet);
    loop {
        match channel.worker_send_and_wait(next_event) {
            HostMessage::PageSize { index } => {
                let reply = if let Some((w, h)) = file.size(index) {
                    let mut out = Vec::with_capacity(17);
                    out.push(REPLY_PAGE_SIZE);
                    push_f64(&mut out, w);
                    push_f64(&mut out, h);
                    out
                } else {
                    vec![REPLY_FAIL]
                };
                next_event = WorkerEvent::CommandDone(reply);
            }
            HostMessage::Page { index, budget } => {
                file.budget
                    .restore(budget.left, budget.next, budget.data, budget.stopped);
                let reply = if file.budget.left() == 0 || file.budget.stopped() {
                    vec![REPLY_FAIL]
                } else {
                    encode_page(&file, index).unwrap_or_else(|| vec![REPLY_FAIL])
                };
                next_event = WorkerEvent::CommandDone(reply);
            }
            HostMessage::Load { number, budget } => {
                file.budget
                    .restore(budget.left, budget.next, budget.data, budget.stopped);
                let object = if file.budget.left() == 0 || file.budget.stopped() {
                    Object::Null
                } else {
                    file.load(number)
                };
                let mut out = Vec::with_capacity(64);
                out.push(REPLY_OBJECT);
                push_budget(&mut out, &file.budget);
                let mut encoder = EncodeBudget::new(file.budget.data());
                if encoder.encode_object(&mut out, &object, 0).is_none() {
                    out.truncate(26);
                    out.push(OBJ_NULL);
                }
                next_event = WorkerEvent::CommandDone(out);
            }
            HostMessage::Plain {
                offset,
                len,
                reference,
                budget,
            } => {
                file.budget
                    .restore(budget.left, budget.next, budget.data, budget.stopped);
                let plain = if file.budget.left() == 0 || file.budget.stopped() {
                    Some(Vec::new())
                } else {
                    file.decrypt_stream(offset, len, reference)
                };
                let reply = if let Some(decrypted) = plain {
                    let mut out = Vec::with_capacity(26 + decrypted.len());
                    out.push(REPLY_BYTES);
                    push_budget(&mut out, &file.budget);
                    out.extend_from_slice(&decrypted);
                    out
                } else {
                    vec![REPLY_FAIL]
                };
                next_event = WorkerEvent::CommandDone(reply);
            }
            _ => {
                channel.worker_finish(WorkerEvent::Closed);
                return;
            }
        }
    }
}

struct Job {
    data: Vec<u8>,
    channel: Arc<Channel>,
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
            let channel = Arc::clone(&next.channel);
            if catch_unwind(AssertUnwindSafe(move || {
                run_worker(next.data, next.channel)
            }))
            .is_err()
            {
                channel.worker_finish(WorkerEvent::Closed);
            }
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
    phase: Mutex<Phase>,
}

impl Drop for Session {
    fn drop(&mut self) {
        self.channel.host_close();
    }
}

pub fn open(_flags: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
            if input.is_empty() || input.len() > MAX_INPUT {
                return None;
            }
            let channel = Arc::new(Channel::new());
            dispatch(Job {
                data: input.to_vec(),
                channel: Arc::clone(&channel),
            });
            Some(Session {
                channel,
                phase: Mutex::new(Phase::Initial),
            })
        },
    )
}

pub fn step(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let session = find::<Session>(id)?;
        let mut phase = session.phase.lock().ok()?;
        let cmd = *input.first()?;
        let message = match (*phase, cmd) {
            (Phase::Initial, CMD_CONTINUE) if input.len() == 1 => None,
            (Phase::WaitCancel, CMD_CONTINUE) if input.len() == 2 => {
                Some(HostMessage::CancelReply(input[1] != 0))
            }
            (Phase::WaitUnpack, CMD_CONTINUE) if input.len() >= 27 => {
                let ok = input[1] != 0;
                let budget = read_budget(input, 2)?;
                let output = input[27..].to_vec();
                Some(HostMessage::UnpackReply { ok, budget, output })
            }
            (Phase::Ready, CMD_PAGE_SIZE) if input.len() == 9 => Some(HostMessage::PageSize {
                index: read_usize(input, 1)?,
            }),
            (Phase::Ready, CMD_PAGE) if input.len() == 34 => {
                let index = read_usize(input, 1)?;
                let budget = read_budget(input, 9)?;
                Some(HostMessage::Page { index, budget })
            }
            (Phase::Ready, CMD_LOAD) if input.len() == 34 => {
                let number = read_usize(input, 1)?;
                let budget = read_budget(input, 9)?;
                Some(HostMessage::Load { number, budget })
            }
            (Phase::Ready, CMD_PLAIN) if input.len() == 58 => {
                let offset = read_usize(input, 1)?;
                let len = read_usize(input, 9)?;
                let reference = Reference {
                    number: read_usize(input, 17)?,
                    generation: read_usize(input, 25)?,
                };
                let budget = read_budget(input, 33)?;
                Some(HostMessage::Plain {
                    offset,
                    len,
                    reference,
                    budget,
                })
            }
            _ => return None,
        };
        let event = session.channel.host_exchange(message);
        match event {
            WorkerEvent::CheckCancel => {
                *phase = Phase::WaitCancel;
                Some(vec![REPLY_CHECK_CANCEL])
            }
            WorkerEvent::Unpack(packet) => {
                *phase = Phase::WaitUnpack;
                Some(packet)
            }
            WorkerEvent::Opened(packet) => {
                *phase = Phase::Ready;
                Some(packet)
            }
            WorkerEvent::CommandDone(packet) => {
                *phase = Phase::Ready;
                Some(packet)
            }
            WorkerEvent::Closed => {
                *phase = Phase::Closed;
                Some(vec![REPLY_FAIL])
            }
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn is_done(answer: LoomBridgeAnswer) -> bool {
        format!("{answer:?}").ends_with("state: 0 }")
    }

    #[test]
    fn names_and_open_check_bounds() {
        assert!(is_done(names_tables(0, &[])));
        assert!(!is_done(open(0, &[])));
        let sample = b"%PDF-1.7\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 40 20]>>endobj\n3 0 obj<</Type/Page/Parent 2 0 R/Contents 4 0 R>>endobj\n4 0 obj<</Length 2>>stream\n()\nendstream endobj\n";
        let channel = Arc::new(Channel::new());
        dispatch(Job {
            data: sample.to_vec(),
            channel: Arc::clone(&channel),
        });
        let mut event = channel.host_exchange(None);
        while matches!(event, WorkerEvent::CheckCancel) {
            event = channel.host_exchange(Some(HostMessage::CancelReply(false)));
        }
        let WorkerEvent::Opened(packet) = event else {
            panic!()
        };
        assert_eq!(packet[0], REPLY_OPENED);
        assert_eq!(read_u64(&packet, 1), Some(1));
        let WorkerEvent::CommandDone(size) =
            channel.host_exchange(Some(HostMessage::PageSize { index: 0 }))
        else {
            panic!()
        };
        assert_eq!(size[0], REPLY_PAGE_SIZE);
        assert_eq!(f64::from_le_bytes(size[1..9].try_into().unwrap()), 40.0);
        assert_eq!(f64::from_le_bytes(size[9..17].try_into().unwrap()), 20.0);
        channel.host_close();
    }
}
