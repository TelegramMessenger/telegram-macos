use crate::cache::FrameCache;
use crate::key::{
    CanonicalDescriptor, ColorValue, Descriptor, NamedKeyError, SourceKind, key_for_canonical,
    parse_named_key,
};
use crate::limits::{
    DEFAULT_MAX_IN_FLIGHT, MAX_FPS, MAXIMUM_FRAME_BYTES, MAXIMUM_FRAME_INDEX, MAXIMUM_JSON_SIZE,
    MAXIMUM_REPLY_FRAME_BYTES, MAXIMUM_ROW_BYTES, MIN_FPS, byte_count, is_valid_batch,
    is_valid_dimensions, is_valid_timing, mirror_rows_bgra,
};
use crate::media::{RetryPolicy, resolve_loaded_kind};
use crate::policy::{ChargeKind, RenderPolicy, error_outcome};
use std::collections::{HashMap, HashSet, VecDeque};
use std::sync::Arc;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FailureReason {
    UnknownKey = 1,
    InvalidRequest = 2,
    LoadFailed = 3,
    HelperLost = 4,
    InvalidReply = 5,
    UnsupportedVideo = 6,
}

impl FailureReason {
    pub fn from_raw(raw: u8) -> Option<Self> {
        match raw {
            1 => Some(Self::UnknownKey),
            2 => Some(Self::InvalidRequest),
            3 => Some(Self::LoadFailed),
            4 => Some(Self::HelperLost),
            5 => Some(Self::InvalidReply),
            6 => Some(Self::UnsupportedVideo),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct OpenInfo {
    pub width: u32,
    pub height: u32,
    pub frames: Option<usize>,
    pub rate: u32,
    pub tintable: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct BatchSpec {
    pub frame: i32,
    pub count: i32,
    pub step: i32,
    pub width: i32,
    pub height: i32,
    pub bytes_per_row: i32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Action {
    LoadBytes { key: String, generation: u64 },
    CancelBytes { key: String, generation: u64 },
    HelperOpen { key: String, generation: u64 },
    CancelOpen { key: String, generation: u64 },
    HelperRender { request: u64, key: String, generation: u64, handle: i64, batch: BatchSpec },
    CancelRender { request: u64 },
    HelperClose { handle: i64 },
    ResolveName { key: String, generation: u64, prefix: String, name: String },
    DropBytes { key: String },
    Log { text: String },
    RetryOpen { key: String, generation: u64, delay_ms: u32 },
    CancelRetry { key: String, generation: u64 },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Reply {
    OpenReady { key: String, info: OpenInfo },
    OpenFailed { key: String, reason: FailureReason },
    FramesReady {
        request: u64,
        row_bytes: usize,
        mirror: bool,
        width: u32,
        count: usize,
        is_last: bool,
    },
    FramesFailed { request: u64, reason: FailureReason },
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct StepOutput {
    pub actions: Vec<Action>,
    pub replies: Vec<Reply>,
}

#[derive(Clone, Debug)]
pub struct CacheReadPlan {
    pub encoded: Vec<Arc<[u8]>>,
    pub row_bytes: usize,
    pub frame_bytes: usize,
    pub is_last: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct CacheStorePlan {
    pub frame: i32,
    pub step: i32,
    pub row_bytes: usize,
    pub frame_bytes: usize,
    pub mirror: bool,
    pub is_last: bool,
    pub can_store: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum EntryState {
    Closed,
    Resolving { generation: u64 },
    FetchingBytes { generation: u64 },
    WaitingRetry { generation: u64, tintable: bool },
    OpeningHelper { generation: u64, attempt: u8, tintable: bool },
    Open { generation: u64, handle: Option<i64>, info: OpenInfo, start: i32, end: Option<i32> },
    ReopeningLoad { generation: u64, info: OpenInfo, start: i32, end: Option<i32> },
    ReopeningHelper { generation: u64, info: OpenInfo, start: i32, end: Option<i32> },
    Failed,
}

#[derive(Clone, Copy)]
struct CachedMeta {
    info: OpenInfo,
    start: i32,
    end: Option<i32>,
    kind: Option<SourceKind>,
    webm_estimate: Option<i32>,
}

struct Entry {
    webm_estimate: Option<i32>,
    descriptor: Option<CanonicalDescriptor>,
    effective_kind: Option<SourceKind>,
    retry: RetryPolicy,
    reopen_retry_pending: bool,
    override_colors: Vec<ColorValue>,
    registrations: usize,
    is_resolved: bool,
    open_count: usize,
    has_uncached_reader: bool,
    has_bytes: bool,
    payload: i64,
    unanswered: Option<i64>,
    clean_since: Option<f64>,
    clean_covered: Option<i32>,
    clean_finished: bool,
    state: EntryState,
}

pub const MAXIMUM_PENDING_REQUESTS: usize = 4096;

struct PendingOpenRequest {
    key: String,
    generation: u64,
    first: usize,
    count: usize,
    step: usize,
    width: u32,
    height: u32,
}

struct InFlight {
    key: String,
    generation: u64,
    handle: Option<i64>,
    batch: BatchSpec,
    retried: bool,
    waiting_reopen: bool,
    dispatched: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
enum ActiveOp {
    Open { key: String, generation: u64 },
    Render { request: u64 },
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum QueuedOp {
    Open { key: String, generation: u64 },
    Render { request: u64 },
}

pub struct FrameSource {
    entries: HashMap<String, Entry>,
    requests: HashMap<u64, InFlight>,
    pending_open_requests: HashMap<u64, PendingOpenRequest>,
    active_ops: HashSet<ActiveOp>,
    queued_ops: VecDeque<QueuedOp>,
    cache: FrameCache,
    cached_meta: HashMap<String, CachedMeta>,
    max_in_flight: usize,
    next_generation: u64,
    policy: RenderPolicy,
    now: f64,
}

impl Default for FrameSource {
    fn default() -> Self {
        Self::with_max_in_flight(DEFAULT_MAX_IN_FLIGHT)
    }
}

impl FrameSource {
    pub fn with_max_in_flight(max_in_flight: usize) -> Self {
        Self::with_limits(max_in_flight, crate::cache::DEFAULT_CACHE_BYTES)
    }

    pub fn with_limits(max_in_flight: usize, cache_bytes: usize) -> Self {
        Self {
            entries: HashMap::new(),
            requests: HashMap::new(),
            pending_open_requests: HashMap::new(),
            active_ops: HashSet::new(),
            queued_ops: VecDeque::new(),
            cache: FrameCache::with_budget(cache_bytes),
            cached_meta: HashMap::new(),
            max_in_flight: max_in_flight.max(1),
            next_generation: 0,
            policy: RenderPolicy::default(),
            now: 0.0,
        }
    }

    pub fn advance(&mut self, now: f64) {
        self.now = now;
    }

    pub fn blame(&mut self, error: u8, payload: i64, crash: i64, activity: &str) -> StepOutput {
        let text = self.policy.charge(ChargeKind::for_error(error), payload, crash, activity, self.now);
        let actions = text.map(|text| Action::Log { text }).into_iter().collect();
        StepOutput { actions, ..StepOutput::default() }
    }

    pub fn block(&self, payload: i64) -> (bool, bool) {
        (self.policy.is_poisoned(payload, self.now), self.policy.has_terminal_failure(payload))
    }

    fn refusal(&self, key: &str) -> Option<FailureReason> {
        let entry = self.entries.get(key)?;
        if matches!(entry.effective_kind, Some(SourceKind::VideoWebm | SourceKind::StillImage)) {
            return None;
        }
        match self.block(entry.payload) {
            (_, true) => Some(FailureReason::LoadFailed),
            (true, false) => Some(FailureReason::HelperLost),
            (false, false) => None,
        }
    }

    pub fn cache_used_bytes(&self) -> usize {
        self.cache.used_bytes()
    }

    pub fn register(&mut self, descriptor: Descriptor) -> Option<String> {
        let canonical = descriptor.canonicalize()?;
        let key = key_for_canonical(&canonical);
        let initial_kind = (canonical.kind != SourceKind::Auto).then_some(canonical.kind);
        let entry = self.entries.entry(key.clone()).or_insert_with(|| Entry {
            webm_estimate: None,
            descriptor: None,
            effective_kind: None,
            retry: RetryPolicy::default(),
            reopen_retry_pending: false,
            override_colors: Vec::new(),
            registrations: 0,
            is_resolved: false,
            open_count: 0,
            has_uncached_reader: false,
            has_bytes: false,
            payload: 0,
            unanswered: None,
            clean_since: None,
            clean_covered: None,
            clean_finished: false,
            state: EntryState::Closed,
        });
        if entry.descriptor.is_none() {
            entry.descriptor = Some(canonical);
            if entry.effective_kind.is_none() {
                entry.effective_kind = initial_kind;
            }
        }
        entry.registrations += 1;
        Some(key)
    }

    pub fn unregister(&mut self, key: &str) -> StepOutput {
        if let Some(entry) = self.entries.get_mut(key) {
            entry.registrations = entry.registrations.saturating_sub(1);
            if entry.registrations == 0 && entry.open_count == 0 && !entry.is_resolved {
                self.entries.remove(key);
            }
        }
        StepOutput::default()
    }

    pub fn descriptor(&self, key: &str) -> Option<&CanonicalDescriptor> {
        self.entries.get(key).and_then(|entry| entry.descriptor.as_ref())
    }

    pub fn effective_kind(&self, key: &str) -> Option<SourceKind> {
        self.entries.get(key).and_then(|entry| {
            entry.effective_kind.or_else(|| {
                entry.descriptor.as_ref().and_then(|d| (d.kind != SourceKind::Auto).then_some(d.kind))
            })
        })
    }

    pub fn open(&mut self, key: &str) -> StepOutput {
        let mut out = StepOutput::default();
        if self.entries.contains_key(key) {
            let can_open = {
                let entry = &self.entries[key];
                if entry.registrations == 0 && !entry.is_resolved {
                    Err(FailureReason::UnknownKey)
                } else {
                    Ok(())
                }
            };
            if let Err(reason) = can_open {
                if let Some(entry) = self.entries.get_mut(key) {
                    entry.open_count += 1;
                }
                out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason });
                return out;
            }
            let cached_resume = if matches!(self.entries[key].state, EntryState::Closed)
                && key.starts_with("fs_")
                && self.cache.has_any_for(key)
            {
                self.cached_meta.get(key).copied()
            } else {
                self.cached_meta.remove(key);
                None
            };
            let entry = self.entries.get_mut(key).unwrap();
            entry.open_count += 1;
            match entry.state {
                EntryState::Resolving { .. }
                | EntryState::FetchingBytes { .. }
                | EntryState::WaitingRetry { .. }
                | EntryState::OpeningHelper { .. } => {}
                EntryState::Open { info, .. }
                | EntryState::ReopeningLoad { info, .. }
                | EntryState::ReopeningHelper { info, .. } => {
                    out.replies.push(Reply::OpenReady { key: key.to_owned(), info });
                }
                EntryState::Closed | EntryState::Failed => {
                    self.next_generation += 1;
                    let generation = self.next_generation;
                    entry.retry.reset();
                    if let Some(CachedMeta { info, start, end, kind, webm_estimate }) = cached_resume {
                        entry.webm_estimate = webm_estimate;
                        entry.has_bytes = false;
                        if kind.is_some() {
                            entry.effective_kind = kind;
                        }
                        entry.state = EntryState::Open { generation, handle: None, info, start, end };
                        out.replies.push(Reply::OpenReady { key: key.to_owned(), info });
                    } else if entry.is_resolved {
                        entry.descriptor = None;
                        entry.has_bytes = false;
                        match parse_named_key(key) {
                            Ok(parsed) => {
                                entry.override_colors = parsed.key_path_colors;
                                entry.state = EntryState::Resolving { generation };
                                out.actions.push(Action::ResolveName {
                                    key: key.to_owned(),
                                    generation,
                                    prefix: parsed.prefix,
                                    name: parsed.name,
                                });
                            }
                            Err(_) => {
                                entry.state = EntryState::Failed;
                                out.replies.push(Reply::OpenFailed {
                                    key: key.to_owned(),
                                    reason: FailureReason::InvalidRequest,
                                });
                            }
                        }
                    } else {
                        entry.has_bytes = false;
                        entry.state = EntryState::FetchingBytes { generation };
                        out.actions.push(Action::LoadBytes { key: key.to_owned(), generation });
                    }
                }
            }
            return out;
        }
        match parse_named_key(key) {
            Ok(parsed) => {
                self.next_generation += 1;
                let generation = self.next_generation;
                self.entries.insert(
                    key.to_owned(),
                    Entry {
                        descriptor: None,
                        effective_kind: None,
                        retry: RetryPolicy::default(),
                        reopen_retry_pending: false,
                        webm_estimate: None,
                        override_colors: parsed.key_path_colors,
                        registrations: 0,
                        is_resolved: true,
                        open_count: 1,
                        has_uncached_reader: false,
                        has_bytes: false,
                        payload: 0,
                        unanswered: None,
                        clean_since: None,
                        clean_covered: None,
                        clean_finished: false,
                        state: EntryState::Resolving { generation },
                    },
                );
                out.actions.push(Action::ResolveName {
                    key: key.to_owned(),
                    generation,
                    prefix: parsed.prefix,
                    name: parsed.name,
                });
            }
            Err(err) => {
                let reason = match err {
                    NamedKeyError::NotNamed => FailureReason::UnknownKey,
                    NamedKeyError::InvalidSyntax => FailureReason::InvalidRequest,
                };
                self.entries.insert(
                    key.to_owned(),
                    Entry {
                        descriptor: None,
                        effective_kind: None,
                        retry: RetryPolicy::default(),
                        reopen_retry_pending: false,
                        webm_estimate: None,
                        override_colors: Vec::new(),
                        registrations: 0,
                        is_resolved: false,
                        open_count: 1,
                        has_uncached_reader: false,
                        has_bytes: false,
                        payload: 0,
                        unanswered: None,
                        clean_since: None,
                        clean_covered: None,
                        clean_finished: false,
                        state: EntryState::Closed,
                    },
                );
                out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason });
            }
        }
        out
    }

    pub fn resolved(&mut self, key: &str, generation: u64, descriptor: Descriptor) -> StepOutput {
        let mut out = StepOutput::default();
        let Some(entry) = self.entries.get_mut(key) else {
            return out;
        };
        let EntryState::Resolving { generation: current } = entry.state else {
            return out;
        };
        if current != generation {
            return out;
        }
        let Some(canonical) = descriptor.with_override_colors(&entry.override_colors) else {
            entry.state = EntryState::Failed;
            out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason: FailureReason::InvalidRequest });
            self.fail_pending_open_for(key, FailureReason::InvalidRequest, &mut out);
            return out;
        };
        entry.effective_kind = (canonical.kind != SourceKind::Auto).then_some(canonical.kind);
        entry.descriptor = Some(canonical);
        entry.state = EntryState::FetchingBytes { generation };
        out.actions.push(Action::LoadBytes { key: key.to_owned(), generation });
        out
    }

    pub fn resolve_failed(&mut self, key: &str, generation: u64, reason: FailureReason) -> StepOutput {
        let mut out = StepOutput::default();
        if let Some(entry) = self.entries.get_mut(key)
            && matches!(entry.state, EntryState::Resolving { generation: g } if g == generation)
        {
            entry.state = EntryState::Failed;
            out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason });
            self.fail_pending_open_for(key, reason, &mut out);
        }
        out
    }

    #[cfg(test)]
    fn bytes_loaded(&mut self, key: &str, generation: u64, byte_len: usize, tintable: Option<bool>) -> StepOutput {
        self.bytes_loaded_with_kind(key, generation, byte_len, tintable, None, &[], 0)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn bytes_loaded_with_kind(
        &mut self,
        key: &str,
        generation: u64,
        byte_len: usize,
        tintable: Option<bool>,
        loaded_kind: Option<SourceKind>,
        bytes_prefix: &[u8],
        payload: i64,
    ) -> StepOutput {
        let mut out = StepOutput::default();
        let Some(entry) = self.entries.get_mut(key) else {
            return out;
        };
        match entry.state {
            EntryState::FetchingBytes { generation: current } if current == generation => {
                if byte_len == 0 || byte_len > MAXIMUM_JSON_SIZE {
                    self.fail_open_entry(key, FailureReason::InvalidRequest, &mut out);
                    return out;
                }
                let registered_kind = entry.descriptor.as_ref().map_or(SourceKind::Lottie, |d| d.kind);
                let Some(resolved_kind) = resolve_loaded_kind(registered_kind, loaded_kind, bytes_prefix) else {
                    self.fail_open_entry(key, FailureReason::InvalidRequest, &mut out);
                    return out;
                };
                entry.effective_kind = Some(resolved_kind);
                let resolved_tintable = tintable.unwrap_or_else(|| entry.descriptor.as_ref().is_some_and(|d| d.tintable));
                entry.has_bytes = true;
                entry.payload = payload;
                entry.state = EntryState::OpeningHelper { generation, attempt: 1, tintable: resolved_tintable };
                self.enqueue_open(key, generation);
                self.pump(&mut out);
            }
            EntryState::ReopeningLoad { generation: current, info, start, end } if current == generation => {
                if byte_len == 0 || byte_len > MAXIMUM_JSON_SIZE {
                    entry.state = EntryState::Failed;
                    entry.has_bytes = false;
                    out.actions.push(Action::DropBytes { key: key.to_owned() });
                    self.fail_all_requests_for(key, FailureReason::InvalidReply, &mut out);
                    self.pump(&mut out);
                    return out;
                }
                if entry.effective_kind.is_none() {
                    let registered_kind = entry.descriptor.as_ref().map_or(SourceKind::Lottie, |d| d.kind);
                    entry.effective_kind = resolve_loaded_kind(registered_kind, loaded_kind, bytes_prefix);
                }
                entry.has_bytes = true;
                entry.payload = payload;
                entry.retry.reset();
                entry.state = EntryState::ReopeningHelper { generation, info, start, end };
                self.enqueue_open(key, generation);
                self.pump(&mut out);
            }
            _ => {}
        }
        out
    }

    pub fn bytes_failed(&mut self, key: &str, generation: u64) -> StepOutput {
        let mut out = StepOutput::default();
        let state = self.entries.get(key).map(|e| e.state);
        match state {
            Some(EntryState::FetchingBytes { generation: g }) if g == generation => {
                let is_auto = self.entries.get(key).is_some_and(|e| {
                    e.descriptor.as_ref().is_some_and(|d| d.kind == SourceKind::Auto)
                });
                if is_auto
                    && let Some(entry) = self.entries.get_mut(key)
                    && let Some(delay_ms) = entry.retry.next_delay_ms(true)
                {
                    let tintable = entry.descriptor.as_ref().is_some_and(|d| d.tintable);
                    entry.state = EntryState::WaitingRetry { generation, tintable };
                    out.actions.push(Action::RetryOpen { key: key.to_owned(), generation, delay_ms });
                    return out;
                }
                self.fail_open_entry(key, FailureReason::LoadFailed, &mut out);
            }
            Some(EntryState::ReopeningLoad { generation: g, info, start, end }) if g == generation => {
                if let Some(entry) = self.entries.get_mut(key) {
                    if entry.descriptor.as_ref().is_some_and(|d| d.kind == SourceKind::Auto)
                        && let Some(delay_ms) = entry.retry.next_delay_ms(true)
                    {
                        entry.reopen_retry_pending = true;
                        out.actions.push(Action::RetryOpen { key: key.to_owned(), generation, delay_ms });
                        return out;
                    }
                    entry.retry.reset();
                    entry.state = EntryState::Open { generation, handle: None, info, start, end };
                }
                self.fail_all_requests_for(key, FailureReason::LoadFailed, &mut out);
                self.pump(&mut out);
            }
            _ => {}
        }
        out
    }

    pub fn retry_ready(&mut self, key: &str, generation: u64) -> StepOutput {
        let mut out = StepOutput::default();
        let Some(entry) = self.entries.get_mut(key) else {
            return out;
        };
        if let EntryState::ReopeningHelper { generation: current, .. }
            | EntryState::ReopeningLoad { generation: current, .. } = entry.state
            && current == generation
            && std::mem::take(&mut entry.reopen_retry_pending)
        {
            if entry.has_bytes {
                self.enqueue_open(key, generation);
                self.pump(&mut out);
            } else {
                out.actions.push(Action::LoadBytes { key: key.to_owned(), generation });
            }
            return out;
        }
        let EntryState::WaitingRetry { generation: current, tintable } = entry.state else {
            return out;
        };
        if current != generation {
            return out;
        }
        if entry.has_bytes {
            entry.state = EntryState::OpeningHelper { generation, attempt: 2, tintable };
            self.enqueue_open(key, generation);
            self.pump(&mut out);
        } else if entry.is_resolved {
            let Ok(parsed) = parse_named_key(key) else {
                self.fail_open_entry(key, FailureReason::InvalidRequest, &mut out);
                return out;
            };
            entry.state = EntryState::Resolving { generation };
            out.actions.push(Action::ResolveName {
                key: key.to_owned(), generation, prefix: parsed.prefix, name: parsed.name,
            });
        } else {
            entry.state = EntryState::FetchingBytes { generation };
            out.actions.push(Action::LoadBytes { key: key.to_owned(), generation });
        }
        out
    }

    #[allow(clippy::too_many_arguments)]
    pub fn helper_opened(
        &mut self,
        key: &str,
        generation: u64,
        handle: i64,
        width: i32,
        height: i32,
        start: i32,
        end: i32,
        fps: i32,
    ) -> StepOutput {
        if self.refusal(key) == Some(FailureReason::LoadFailed) {
            let mut out = self.helper_open_failed(key, generation, FailureReason::LoadFailed, false);
            out.actions.push(Action::HelperClose { handle });
            return out;
        }
        let payload = self.entries.get(key).map(|entry| entry.payload);
        let mut out = StepOutput::default();
        self.place_opened(key, generation, handle, width, height, start, Some(end), fps, &mut out);
        let is_mismatched = out.replies.iter().any(|reply| matches!(reply, Reply::FramesFailed { reason: FailureReason::InvalidReply, .. }));
        if let Some(payload) = payload.filter(|_| is_mismatched) {
            let text = self.policy.record_failure(payload, "reopened with other timing", None, self.now);
            out.actions.push(Action::Log { text });
        }
        self.pump(&mut out);
        out
    }

    #[allow(clippy::too_many_arguments)]
    pub fn helper_opened_media(
        &mut self,
        key: &str,
        generation: u64,
        handle: i64,
        width: i32,
        height: i32,
        start: i32,
        end: Option<i32>,
        fps: i32,
    ) -> StepOutput {
        let mut out = StepOutput::default();
        self.place_opened(key, generation, handle, width, height, start, end, fps, &mut out);
        self.pump(&mut out);
        out
    }

    #[allow(clippy::too_many_arguments)]
    fn place_opened(
        &mut self,
        key: &str,
        generation: u64,
        handle: i64,
        width: i32,
        height: i32,
        start: i32,
        end: Option<i32>,
        fps: i32,
        out: &mut StepOutput,
    ) {
        self.active_ops.remove(&ActiveOp::Open { key: key.to_owned(), generation });
        let Some(entry) = self.entries.get_mut(key) else {
            if handle > 0 {
                out.actions.push(Action::HelperClose { handle });
            }
            return;
        };
        let valid = match end {
            Some(end_frame) => {
                handle > 0
                    && is_valid_dimensions(width, height)
                    && is_valid_timing(start, end_frame, fps)
                    && end_frame > start
            }
            None => {
                handle > 0
                    && is_valid_dimensions(width, height)
                    && start == 0
                    && (MIN_FPS..=MAX_FPS).contains(&fps)
            }
        };
        match entry.state {
            EntryState::OpeningHelper { generation: current, tintable, .. } if current == generation => {
                if !valid {
                    if handle > 0 {
                        out.actions.push(Action::HelperClose { handle });
                    }
                    self.fail_open_entry(key, FailureReason::InvalidReply, out);
                    return;
                }
                entry.retry.reset();
                entry.webm_estimate = end.filter(|_| entry.effective_kind == Some(SourceKind::VideoWebm));
                let info = OpenInfo {
                    width: width as u32,
                    height: height as u32,
                    frames: end.map(|e| (e - start) as usize),
                    rate: fps as u32,
                    tintable,
                };
                entry.state = EntryState::Open { generation, handle: Some(handle), info, start, end };
                entry.unanswered = Some(handle);
                out.replies.push(Reply::OpenReady { key: key.to_owned(), info });
                let is_lottie = entry.effective_kind.unwrap_or(SourceKind::Lottie) == SourceKind::Lottie;
                let mut pending: Vec<u64> = self
                    .pending_open_requests
                    .iter()
                    .filter(|(_, req)| req.key == key && req.generation == generation)
                    .map(|(&id, _)| id)
                    .collect();
                pending.sort_unstable();
                for request in pending {
                    if let Some(req) = self.pending_open_requests.remove(&request) {
                        if let Some(batch) = Self::checked_batch(
                            req.first,
                            req.count,
                            req.step,
                            req.width,
                            req.height,
                            start,
                            end,
                            is_lottie,
                        ) {
                            self.requests.insert(
                                request,
                                InFlight {
                                    key: req.key,
                                    generation,
                                    handle: None,
                                    batch,
                                    retried: false,
                                    waiting_reopen: false,
                                    dispatched: false,
                                },
                            );
                            self.queued_ops.push_back(QueuedOp::Render { request });
                        } else {
                            out.replies.push(Reply::FramesFailed {
                                request,
                                reason: FailureReason::InvalidRequest,
                            });
                        }
                    }
                }
            }
            EntryState::ReopeningHelper { generation: current, info: old_info, start: old_start, end: old_end }
                if current == generation =>
            {
                let effective_end = old_end.or(end);
                let end_matches = match (old_end, end) {
                    (Some(a), Some(b)) => a == b || entry.webm_estimate == Some(b),
                    (Some(_), None) | (None, None) | (None, Some(_)) => true,
                };
                let matches = valid
                    && start == old_start
                    && end_matches
                    && fps as u32 == old_info.rate
                    && width as u32 == old_info.width
                    && height as u32 == old_info.height;
                if !matches {
                    if handle > 0 {
                        out.actions.push(Action::HelperClose { handle });
                    }
                    entry.state = EntryState::Failed;
                    entry.has_bytes = false;
                    out.actions.push(Action::DropBytes { key: key.to_owned() });
                    self.fail_all_requests_for(key, FailureReason::InvalidReply, out);
                    return;
                }
                entry.retry.reset();
                entry.unanswered = Some(handle);
                let next_info = OpenInfo {
                    frames: effective_end.map(|e| (e - start) as usize).or(old_info.frames),
                    ..old_info
                };
                entry.state = EntryState::Open {
                    generation,
                    handle: Some(handle),
                    info: next_info,
                    start,
                    end: effective_end,
                };
                let mut waiting: Vec<u64> = self
                    .requests
                    .iter()
                    .filter(|(_, req)| req.key == key && req.generation == generation && req.waiting_reopen)
                    .map(|(&id, _)| id)
                    .collect();
                waiting.sort_unstable();
                for request in waiting {
                    if let Some(in_flight) = self.requests.get_mut(&request) {
                        in_flight.waiting_reopen = false;
                        in_flight.dispatched = false;
                        in_flight.handle = None;
                        self.queued_ops.push_back(QueuedOp::Render { request });
                    }
                }
            }
            _ => {
                if handle > 0 {
                    out.actions.push(Action::HelperClose { handle });
                }
            }
        }
    }

    pub fn helper_open_failed(
        &mut self,
        key: &str,
        generation: u64,
        reason: FailureReason,
        retryable: bool,
    ) -> StepOutput {
        let mut out = StepOutput::default();
        self.active_ops.remove(&ActiveOp::Open { key: key.to_owned(), generation });
        self.fail_open(key, generation, reason, retryable, &mut out);
        self.pump(&mut out);
        out
    }

    pub fn helper_open_refused(&mut self, key: &str, generation: u64, error: u8, dead: &[i64]) -> StepOutput {
        self.invalidate_handles(dead);
        let is_terminal = self.refusal(key) == Some(FailureReason::LoadFailed);
        let (reason, retryable, _) = error_outcome(error, true, true, is_terminal);
        self.helper_open_failed(key, generation, reason, retryable)
    }

    fn fail_open(&mut self, key: &str, generation: u64, reason: FailureReason, retryable: bool, out: &mut StepOutput) {
        let Some(entry) = self.entries.get_mut(key) else {
            return;
        };
        match entry.state {
            EntryState::OpeningHelper { generation: current, attempt, tintable } if current == generation => {
                let kind = entry.effective_kind.unwrap_or(SourceKind::Lottie);
                if retryable && matches!(kind, SourceKind::VideoWebm | SourceKind::StillImage) {
                    if let Some(delay_ms) = entry.retry.next_delay_ms(true) {
                        entry.state = EntryState::WaitingRetry { generation, tintable };
                        out.actions.push(Action::RetryOpen { key: key.to_owned(), generation, delay_ms });
                    } else {
                        self.fail_open_entry(key, reason, out);
                    }
                } else if retryable && attempt == 1 {
                    entry.state = EntryState::OpeningHelper { generation, attempt: 2, tintable };
                    self.enqueue_open(key, generation);
                } else {
                    self.fail_open_entry(key, reason, out);
                }
            }
            EntryState::ReopeningHelper { generation: current, info, start, end } if current == generation => {
                if entry.effective_kind == Some(SourceKind::StillImage)
                    && let Some(delay_ms) = entry.retry.next_delay_ms(retryable)
                {
                    entry.reopen_retry_pending = true;
                    out.actions.push(Action::RetryOpen { key: key.to_owned(), generation, delay_ms });
                    return;
                }
                if retryable && entry.effective_kind == Some(SourceKind::Lottie) && entry.retry.attempts == 0 {
                    entry.retry.attempts = 1;
                    self.enqueue_open(key, generation);
                    return;
                }
                entry.retry.reset();
                if reason == FailureReason::InvalidReply {
                    entry.state = EntryState::Failed;
                    entry.has_bytes = false;
                    out.actions.push(Action::DropBytes { key: key.to_owned() });
                } else {
                    entry.state = EntryState::Open { generation, handle: None, info, start, end };
                }
                self.fail_all_requests_for(key, reason, out);
            }
            _ => {}
        }
    }

    #[allow(clippy::too_many_arguments)]
    pub fn frames(
        &mut self,
        request: u64,
        key: &str,
        first: usize,
        count: usize,
        step: usize,
        width: u32,
        height: u32,
    ) -> StepOutput {
        self.frames_with_mode(request, key, first, count, step, width, height, false)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn frames_with_mode(
        &mut self,
        request: u64,
        key: &str,
        first: usize,
        count: usize,
        step: usize,
        width: u32,
        height: u32,
        cached: bool,
    ) -> StepOutput {
        let mut out = StepOutput::default();
        if request == 0
            || self.requests.contains_key(&request)
            || self.pending_open_requests.contains_key(&request)
            || self.requests.len() + self.pending_open_requests.len() >= MAXIMUM_PENDING_REQUESTS
        {
            out.replies.push(Reply::FramesFailed { request, reason: FailureReason::InvalidRequest });
            return out;
        }
        let Some(entry) = self.entries.get_mut(key) else {
            out.replies.push(Reply::FramesFailed { request, reason: FailureReason::UnknownKey });
            return out;
        };
        let (generation, handle, info, start, end, already_reopening) = match entry.state {
            EntryState::Resolving { generation }
            | EntryState::FetchingBytes { generation }
            | EntryState::WaitingRetry { generation, .. }
            | EntryState::OpeningHelper { generation, .. } => {
                if !cached {
                    entry.has_uncached_reader = true;
                }
                self.pending_open_requests.insert(
                    request,
                    PendingOpenRequest {
                        key: key.to_owned(),
                        generation,
                        first,
                        count,
                        step,
                        width,
                        height,
                    },
                );
                return out;
            }
            EntryState::Open { generation, handle, info, start, end } => (generation, handle, info, start, end, false),
            EntryState::ReopeningHelper { generation, info, start, end }
            | EntryState::ReopeningLoad { generation, info, start, end } => {
                (generation, None, info, start, end, true)
            }
            EntryState::Failed => {
                out.replies.push(Reply::FramesFailed { request, reason: FailureReason::InvalidReply });
                return out;
            }
            _ => {
                out.replies.push(Reply::FramesFailed { request, reason: FailureReason::InvalidRequest });
                return out;
            }
        };
        if !cached {
            entry.has_uncached_reader = true;
        }
        let is_lottie = entry.effective_kind.unwrap_or(SourceKind::Lottie) == SourceKind::Lottie;
        let Some(batch) = Self::checked_batch(first, count, step, width, height, start, end, is_lottie) else {
            out.replies.push(Reply::FramesFailed { request, reason: FailureReason::InvalidRequest });
            return out;
        };
        if handle.is_some() {
            self.requests.insert(
                request,
                InFlight {
                    key: key.to_owned(),
                    generation,
                    handle: None,
                    batch,
                    retried: false,
                    waiting_reopen: false,
                    dispatched: false,
                },
            );
            self.queued_ops.push_back(QueuedOp::Render { request });
        } else {
            self.requests.insert(
                request,
                InFlight {
                    key: key.to_owned(),
                    generation,
                    handle: None,
                    batch,
                    retried: false,
                    waiting_reopen: true,
                    dispatched: false,
                },
            );
            if !already_reopening {
                if entry.has_bytes {
                    entry.state = EntryState::ReopeningHelper { generation, info, start, end };
                    self.enqueue_open(key, generation);
                } else {
                    entry.state = EntryState::ReopeningLoad { generation, info, start, end };
                    out.actions.push(Action::LoadBytes { key: key.to_owned(), generation });
                }
            }
        }
        self.pump(&mut out);
        out
    }

    pub fn helper_frames_ok(&mut self, request: u64, row_bytes: usize, byte_len: usize) -> StepOutput {
        self.helper_frames_ok_inner(request, row_bytes, byte_len, None, None, false, None)
    }

    pub fn helper_frames_ok_timed(
        &mut self,
        request: u64,
        row_bytes: usize,
        byte_len: usize,
        duration: f64,
    ) -> StepOutput {
        self.first_answer(request);
        let drawn = self.requests.get(&request).and_then(|drawn| Some((self.entries.get(&drawn.key)?.payload, drawn.batch.count)));
        let slow = drawn.and_then(|(payload, count)| self.policy.record_slow_render(payload, duration, count, self.now));
        let mut out = self.helper_frames_ok_inner(request, row_bytes, byte_len, None, None, false, Some(slow.is_some()));
        out.actions.extend(slow.map(|text| Action::Log { text }));
        out
    }

    fn first_answer(&mut self, request: u64) -> Option<i64> {
        let answered = self.requests.get(&request)?;
        let entry = self.entries.get_mut(&answered.key)?;
        let EntryState::Open { handle: Some(handle), .. } = entry.state else {
            return None;
        };
        (answered.handle == Some(handle) && entry.unanswered.take_if(|first| *first == handle).is_some()).then_some(entry.payload)
    }

    #[allow(clippy::too_many_arguments)]
    pub fn helper_frames_ok_media(
        &mut self,
        request: u64,
        row_bytes: usize,
        byte_len: usize,
        delivered_count: usize,
        discovered_frames: Option<usize>,
        eof: bool,
    ) -> StepOutput {
        self.helper_frames_ok_inner(request, row_bytes, byte_len, Some(delivered_count), discovered_frames, eof, None)
    }

    #[allow(clippy::too_many_arguments)]
    fn helper_frames_ok_inner(
        &mut self,
        request: u64,
        row_bytes: usize,
        byte_len: usize,
        delivered_override: Option<usize>,
        discovered_frames: Option<usize>,
        eof: bool,
        slow: Option<bool>,
    ) -> StepOutput {
        let mut out = StepOutput::default();
        self.active_ops.remove(&ActiveOp::Render { request });
        let Some(in_flight) = self.requests.remove(&request) else {
            self.pump(&mut out);
            return out;
        };
        let Some(entry) = self.entries.get_mut(&in_flight.key) else {
            out.replies.push(Reply::FramesFailed { request, reason: FailureReason::HelperLost });
            self.pump(&mut out);
            return out;
        };
        let (start, mut end) = match entry.state {
            EntryState::Open { generation, start, end, .. }
            | EntryState::ReopeningHelper { generation, start, end, .. }
            | EntryState::ReopeningLoad { generation, start, end, .. }
                if generation == in_flight.generation =>
            {
                (start, end)
            }
            _ => {
                out.replies.push(Reply::FramesFailed { request, reason: FailureReason::HelperLost });
                self.pump(&mut out);
                return out;
            }
        };
        let requested_count = in_flight.batch.count as usize;
        let count = delivered_override.unwrap_or(requested_count);
        let width = in_flight.batch.width as usize;
        let height = in_flight.batch.height as usize;
        let min_row = width.checked_mul(4);
        let frame_bytes = row_bytes.checked_mul(height);
        let expected = frame_bytes.and_then(|size| size.checked_mul(count));
        let fits = count > 0
            && count <= requested_count
            && min_row.is_some_and(|min_row| row_bytes >= min_row)
            && row_bytes <= MAXIMUM_ROW_BYTES
            && row_bytes % 4 == 0
            && frame_bytes.is_some_and(|size| size <= MAXIMUM_FRAME_BYTES)
            && expected == Some(byte_len);
        if fits {
            if let Some(total) = discovered_frames
                && total > 0
                && total <= MAXIMUM_FRAME_INDEX as usize
                && end.is_none_or(|known| start.saturating_add(total as i32) < known)
            {
                let discovered_end = start.saturating_add(total as i32);
                end = Some(discovered_end);
                match &mut entry.state {
                    EntryState::Open { info, end: state_end, .. }
                    | EntryState::ReopeningHelper { info, end: state_end, .. }
                    | EntryState::ReopeningLoad { info, end: state_end, .. } => {
                        *state_end = Some(discovered_end);
                        info.frames = Some(total);
                    }
                    _ => {}
                }
            }
            let mirror = entry.descriptor.as_ref().is_some_and(|d| d.mirror);
            let last_frame = in_flight.batch.frame + (count as i32 - 1) * in_flight.batch.step;
            let is_last = eof || end.is_some_and(|e| last_frame >= e - 1);
            if let Some(slow) = slow {
                if slow {
                    entry.clean_covered = None;
                    entry.clean_finished = false;
                } else if let Some(known_end) = end {
                    let contiguous = count == 1 || in_flight.batch.step <= 2;
                    let step = in_flight.batch.step.max(1);
                    if entry.clean_finished && in_flight.batch.frame <= start {
                        if let Some(since) = entry.clean_since {
                            self.policy.record_clean_loop(entry.payload, since, self.now);
                        }
                        entry.clean_covered = None;
                        entry.clean_finished = false;
                    }
                    if contiguous && in_flight.batch.frame == start {
                        entry.clean_since = Some(self.now);
                        entry.clean_covered = Some(last_frame);
                        entry.clean_finished = false;
                    } else if contiguous
                        && let Some(covered) = entry.clean_covered
                        && in_flight.batch.frame >= start
                        && in_flight.batch.frame <= covered.saturating_add(step)
                    {
                        entry.clean_covered = Some(covered.max(last_frame));
                    } else {
                        entry.clean_covered = None;
                        entry.clean_finished = false;
                    }
                    if let Some(covered) = entry.clean_covered
                        && covered.saturating_add(step) >= known_end
                    {
                        entry.clean_finished = true;
                    }
                }
            }
            out.replies.push(Reply::FramesReady {
                request,
                row_bytes,
                mirror,
                width: in_flight.batch.width as u32,
                count,
                is_last,
            });
        } else {
            entry.clean_covered = None;
            entry.clean_finished = false;
            out.replies.push(Reply::FramesFailed { request, reason: FailureReason::InvalidReply });
        }
        self.pump(&mut out);
        out
    }

    pub fn helper_frames_failed(
        &mut self,
        request: u64,
        reason: FailureReason,
        retryable: bool,
        drop_handle: bool,
    ) -> StepOutput {
        let mut out = StepOutput::default();
        self.active_ops.remove(&ActiveOp::Render { request });
        self.fail_frames(request, reason, retryable, drop_handle, &mut out);
        self.pump(&mut out);
        out
    }

    pub fn helper_frames_refused(&mut self, request: u64, error: u8, is_live: bool, dead: &[i64]) -> StepOutput {
        let first = self.first_answer(request).filter(|_| matches!(error, 11 | 12 | 14 | 15));
        let refused = first.map(|payload| self.policy.record_failure(payload, "render refused after open", None, self.now));
        self.invalidate_handles(dead);
        let is_terminal = self.requests.get(&request).and_then(|request| self.refusal(&request.key)) == Some(FailureReason::LoadFailed);
        let (reason, retryable, drop_handle) = error_outcome(error, false, is_live, is_terminal);
        let mut out = self.helper_frames_failed(request, reason, retryable, drop_handle);
        out.actions.extend(refused.map(|text| Action::Log { text }));
        out
    }

    fn fail_frames(&mut self, request: u64, reason: FailureReason, retryable: bool, drop_handle: bool, out: &mut StepOutput) {
        let Some(mut in_flight) = self.requests.remove(&request) else {
            return;
        };
        let Some(entry) = self.entries.get_mut(&in_flight.key) else {
            out.replies.push(Reply::FramesFailed { request, reason });
            return;
        };
        let same_gen = match entry.state {
            EntryState::Open { generation, .. }
            | EntryState::ReopeningHelper { generation, .. }
            | EntryState::ReopeningLoad { generation, .. } => generation == in_flight.generation,
            _ => false,
        };
        if !same_gen {
            out.replies.push(Reply::FramesFailed { request, reason });
            return;
        }
        entry.clean_covered = None;
        entry.clean_finished = false;
        let current_handle = match entry.state {
            EntryState::Open { handle, .. } => handle,
            _ => None,
        };
        let matches_current = current_handle.is_some() && current_handle == in_flight.handle;
        if retryable && !in_flight.retried {
            in_flight.retried = true;
            in_flight.dispatched = false;
            in_flight.handle = None;
            let key = in_flight.key.clone();
            let generation = in_flight.generation;
            if current_handle.is_some() && !matches_current {
                in_flight.waiting_reopen = false;
                self.requests.insert(request, in_flight);
                self.queued_ops.push_back(QueuedOp::Render { request });
                return;
            }
            in_flight.waiting_reopen = true;
            self.requests.insert(request, in_flight);
            if let EntryState::Open { handle, info, start, end, .. } = entry.state {
                if let Some(old) = handle {
                    out.actions.push(Action::HelperClose { handle: old });
                }
                if entry.has_bytes {
                    entry.state = EntryState::ReopeningHelper { generation, info, start, end };
                    self.enqueue_open(&key, generation);
                } else {
                    entry.state = EntryState::ReopeningLoad { generation, info, start, end };
                    out.actions.push(Action::LoadBytes { key, generation });
                }
            }
            return;
        }
        if drop_handle
            && matches_current
            && let EntryState::Open { generation, handle, info, start, end } = entry.state
        {
            if let Some(old) = handle {
                out.actions.push(Action::HelperClose { handle: old });
            }
            entry.state = EntryState::Open { generation, handle: None, info, start, end };
        }
        out.replies.push(Reply::FramesFailed { request, reason });
    }

    fn invalidate_handles(&mut self, handles: &[i64]) {
        for entry in self.entries.values_mut() {
            if let EntryState::Open { handle: Some(current), .. } = &mut entry.state
                && handles.contains(current)
            {
                if let EntryState::Open { handle, .. } = &mut entry.state {
                    *handle = None;
                }
            }
        }
    }

    pub fn close(&mut self, key: &str) -> StepOutput {
        let mut out = StepOutput::default();
        let Some(entry) = self.entries.get_mut(key) else {
            return out;
        };
        if entry.open_count == 0 {
            return out;
        }
        entry.open_count -= 1;
        if entry.open_count > 0 {
            return out;
        }
        let state = entry.state;
        let saved_kind = entry.effective_kind;
        entry.state = EntryState::Closed;
        entry.has_uncached_reader = false;
        entry.has_bytes = false;
        entry.clean_since = None;
        entry.clean_covered = None;
        entry.clean_finished = false;
        entry.retry.reset();
        let retry_pending = std::mem::take(&mut entry.reopen_retry_pending);
        let drop_entry = entry.registrations == 0;
        if key.starts_with("fs_") {
            if let EntryState::Open { info, start, end, .. }
            | EntryState::ReopeningHelper { info, start, end, .. }
            | EntryState::ReopeningLoad { info, start, end, .. } = state
                && self.cache.has_any_for(key)
            {
                let meta = CachedMeta { info, start, end, kind: saved_kind, webm_estimate: entry.webm_estimate };
                self.cached_meta.insert(key.to_owned(), meta);
                if self.cached_meta.len() > 256 {
                    let cached: HashSet<_> = self.cache.cached_sources().collect();
                    self.cached_meta.retain(|k, _| cached.contains(k.as_str()));
                }
            }
        } else {
            self.cache.evict_key(key);
            self.cached_meta.remove(key);
        }
        match state {
            EntryState::Closed | EntryState::Failed => {
                if drop_entry {
                    self.entries.remove(key);
                }
                self.fail_all_requests_for(key, FailureReason::HelperLost, &mut out);
                return out;
            }
            EntryState::Resolving { .. } => {}
            EntryState::ReopeningHelper { generation, .. } | EntryState::ReopeningLoad { generation, .. } if retry_pending => {
                out.actions.push(Action::CancelRetry { key: key.to_owned(), generation });
            }
            EntryState::FetchingBytes { generation } | EntryState::ReopeningLoad { generation, .. } => {
                out.actions.push(Action::CancelBytes { key: key.to_owned(), generation });
            }
            EntryState::WaitingRetry { generation, .. } => {
                out.actions.push(Action::CancelRetry { key: key.to_owned(), generation });
            }
            EntryState::OpeningHelper { generation, .. } | EntryState::ReopeningHelper { generation, .. } => {
                self.queued_ops.retain(|op| {
                    !matches!(op, QueuedOp::Open { key: k, generation: g } if k == key && *g == generation)
                });
                let operation = ActiveOp::Open { key: key.to_owned(), generation };
                if self.active_ops.contains(&operation) {
                    if matches!(self.effective_kind(key), Some(SourceKind::VideoWebm | SourceKind::StillImage)) {
                        self.active_ops.remove(&operation);
                    }
                    out.actions.push(Action::CancelOpen { key: key.to_owned(), generation });
                }
            }
            EntryState::Open { handle: Some(handle), .. } => {
                out.actions.push(Action::HelperClose { handle });
            }
            EntryState::Open { handle: None, .. } => {}
        }
        out.actions.push(Action::DropBytes { key: key.to_owned() });
        if drop_entry {
            self.entries.remove(key);
        }
        self.fail_all_requests_for(key, FailureReason::HelperLost, &mut out);
        self.pump(&mut out);
        out
    }

    pub fn park(&mut self, key: &str) -> StepOutput {
        let mut out = StepOutput::default();
        let Some(entry) = self.entries.get_mut(key) else {
            return out;
        };
        if entry.clean_finished {
            if let Some(since) = entry.clean_since {
                self.policy.record_clean_loop(entry.payload, since, self.now);
            }
            entry.clean_covered = None;
            entry.clean_finished = false;
        }
        if entry.has_uncached_reader
            || self.requests.values().any(|req| req.key == key)
            || self.pending_open_requests.values().any(|req| req.key == key)
        {
            return out;
        }
        let EntryState::Open { generation, handle: Some(handle), info, start, end: Some(known_end) } = entry.state else {
            return out;
        };
        if !self.cache.has_complete_loop(key, start, known_end) {
            return out;
        }
        if let Some(entry) = self.entries.get_mut(key) {
            entry.state = EntryState::Open { generation, handle: None, info, start, end: Some(known_end) };
        }
        out.actions.push(Action::HelperClose { handle });
        out
    }

    pub fn park_idle(&mut self, key: &str) -> StepOutput {
        let mut out = StepOutput::default();
        if self.requests.values().any(|req| req.key == key)
            || self.pending_open_requests.values().any(|req| req.key == key)
        {
            return out;
        }
        let Some(entry) = self.entries.get_mut(key) else {
            return out;
        };
        let EntryState::Open { generation, handle: Some(handle), info, start, end } = entry.state else {
            return out;
        };
        entry.state = EntryState::Open { generation, handle: None, info, start, end };
        out.actions.push(Action::HelperClose { handle });
        out
    }

    #[allow(clippy::too_many_arguments)]
    pub fn cache_lookup(
        &mut self,
        key: &str,
        first: usize,
        count: usize,
        step: usize,
        width: u32,
        height: u32,
    ) -> Option<CacheReadPlan> {
        let entry = self.entries.get(key)?;
        let (start, end) = match entry.state {
            EntryState::Open { start, end, .. }
            | EntryState::ReopeningHelper { start, end, .. }
            | EntryState::ReopeningLoad { start, end, .. } => (start, end),
            _ => return None,
        };
        let is_lottie = entry.effective_kind.unwrap_or(SourceKind::Lottie) == SourceKind::Lottie;
        let batch = Self::checked_batch(first, count, step, width, height, start, end, is_lottie)?;
        let frame_bytes = byte_count(batch.height, batch.bytes_per_row)?;
        let encoded = self.cache.lookup_batch(key, width, height, batch.frame, batch.count as usize, batch.step, frame_bytes)?;
        let last_frame = batch.frame + (batch.count - 1) * batch.step;
        Some(CacheReadPlan {
            encoded,
            row_bytes: batch.bytes_per_row as usize,
            frame_bytes,
            is_last: end.is_some_and(|e| last_frame >= e - 1),
        })
    }

    #[allow(clippy::too_many_arguments)]
    pub fn cache_store_plan(
        &self,
        key: &str,
        first: usize,
        count: usize,
        step: usize,
        width: u32,
        height: u32,
        raw_len: usize,
    ) -> Option<CacheStorePlan> {
        let entry = self.entries.get(key)?;
        let (start, end) = match entry.state {
            EntryState::Open { start, end, .. }
            | EntryState::ReopeningHelper { start, end, .. }
            | EntryState::ReopeningLoad { start, end, .. } => (start, end),
            _ => return None,
        };
        let is_lottie = entry.effective_kind.unwrap_or(SourceKind::Lottie) == SourceKind::Lottie;
        let batch = Self::checked_batch(first, count, step, width, height, start, end, is_lottie)?;
        let frame_bytes = byte_count(batch.height, batch.bytes_per_row)?;
        if frame_bytes.checked_mul(batch.count as usize)? != raw_len {
            return None;
        }
        let mirror = entry.descriptor.as_ref().is_some_and(|d| d.mirror);
        let last_frame = batch.frame + (batch.count - 1) * batch.step;
        let entries = &self.entries;
        let can_store = self.cache.can_accept(|k| {
            entries.get(k).is_some_and(|e| {
                e.open_count > 0 && !matches!(e.state, EntryState::Closed | EntryState::Failed)
            })
        });
        Some(CacheStorePlan {
            frame: batch.frame,
            step: batch.step,
            row_bytes: batch.bytes_per_row as usize,
            frame_bytes,
            mirror,
            is_last: end.is_some_and(|e| last_frame >= e - 1),
            can_store,
        })
    }

    #[allow(clippy::too_many_arguments)]
    pub fn cache_commit(
        &mut self,
        key: &str,
        width: u32,
        height: u32,
        frame: i32,
        step: i32,
        frame_bytes: usize,
        encoded: Vec<Vec<u8>>,
    ) {
        let is_open = self.entries.get(key).is_some_and(|e| {
            matches!(
                e.state,
                EntryState::Open { .. } | EntryState::ReopeningHelper { .. } | EntryState::ReopeningLoad { .. }
            )
        });
        if is_open {
            let entries = &self.entries;
            self.cache.insert_encoded_batch_with(
                key,
                width,
                height,
                frame,
                step,
                frame_bytes,
                encoded,
                |k| entries.get(k).is_some_and(|e| e.open_count > 0 && !matches!(e.state, EntryState::Closed | EntryState::Failed)),
            );
        }
    }

    pub fn cache_get(
        &mut self,
        key: &str,
        first: usize,
        count: usize,
        step: usize,
        width: u32,
        height: u32,
    ) -> Option<(usize, bool, Vec<u8>)> {
        let plan = self.cache_lookup(key, first, count, step, width, height)?;
        let total = plan.frame_bytes.checked_mul(plan.encoded.len())?;
        let mut pixels = vec![0u8; total];
        FrameCache::decode_batch_into(&plan.encoded, plan.frame_bytes, &mut pixels)
            .then_some((plan.row_bytes, plan.is_last, pixels))
    }

    #[allow(clippy::too_many_arguments)]
    pub fn cache_put(
        &mut self,
        key: &str,
        first: usize,
        count: usize,
        step: usize,
        width: u32,
        height: u32,
        raw: &[u8],
    ) -> Option<(usize, bool, Vec<u8>)> {
        let plan = self.cache_store_plan(key, first, count, step, width, height, raw.len())?;
        let mut pixels = raw.to_vec();
        if plan.mirror
            && !mirror_rows_bgra(&mut pixels, width as usize, height as usize, plan.row_bytes, count)
        {
            return None;
        }
        if let Some(encoded) = FrameCache::encode_batch(count, plan.frame_bytes, &pixels) {
            let entries = &self.entries;
            self.cache.insert_encoded_batch_with(
                key,
                width,
                height,
                plan.frame,
                plan.step,
                plan.frame_bytes,
                encoded,
                |k| entries.get(k).is_some_and(|e| e.open_count > 0 && !matches!(e.state, EntryState::Closed | EntryState::Failed)),
            );
        }
        Some((plan.row_bytes, plan.is_last, pixels))
    }

    fn fail_open_entry(&mut self, key: &str, reason: FailureReason, out: &mut StepOutput) {
        if let Some(entry) = self.entries.get_mut(key) {
            entry.state = EntryState::Failed;
            entry.has_bytes = false;
            if entry.registrations == 0 && entry.open_count == 0 {
                self.entries.remove(key);
            }
        }
        out.actions.push(Action::DropBytes { key: key.to_owned() });
        out.replies.push(Reply::OpenFailed { key: key.to_owned(), reason });
        self.fail_pending_open_for(key, reason, out);
    }

    fn fail_pending_open_for(&mut self, key: &str, reason: FailureReason, out: &mut StepOutput) {
        let mut ids: Vec<u64> = self
            .pending_open_requests
            .iter()
            .filter(|(_, req)| req.key == key)
            .map(|(&id, _)| id)
            .collect();
        ids.sort_unstable();
        for request in ids {
            self.pending_open_requests.remove(&request);
            out.replies.push(Reply::FramesFailed { request, reason });
        }
    }

    fn enqueue_open(&mut self, key: &str, generation: u64) {
        let already = self.queued_ops.iter().any(|op| {
            matches!(op, QueuedOp::Open { key: k, generation: g } if k == key && *g == generation)
        });
        if !already {
            self.queued_ops.push_back(QueuedOp::Open { key: key.to_owned(), generation });
        }
    }

    fn pump(&mut self, out: &mut StepOutput) {
        while self.active_ops.len() < self.max_in_flight {
            let Some(op) = self.queued_ops.pop_front() else {
                break;
            };
            match op {
                QueuedOp::Open { key, generation } => {
                    let still_waiting = self.entries.get(&key).is_some_and(|e| {
                        matches!(
                            e.state,
                            EntryState::OpeningHelper { generation: g, .. }
                                | EntryState::ReopeningHelper { generation: g, .. }
                                if g == generation
                        )
                    });
                    if !still_waiting {
                        continue;
                    }
                    if let Some(reason) = self.refusal(&key) {
                        self.fail_open(&key, generation, reason, false, out);
                        continue;
                    }
                    let active = ActiveOp::Open { key: key.clone(), generation };
                    if self.active_ops.insert(active) {
                        out.actions.push(Action::HelperOpen { key, generation });
                    }
                }
                QueuedOp::Render { request } => {
                    let Some(req) = self.requests.get_mut(&request) else {
                        continue;
                    };
                    if req.waiting_reopen || req.dispatched {
                        continue;
                    }
                    let key = req.key.clone();
                    let generation = req.generation;
                    let batch = req.batch;
                    enum RenderAction {
                        Dispatch(i64),
                        WaitReopenHelper(OpenInfo, i32, Option<i32>),
                        WaitReopenLoad(OpenInfo, i32, Option<i32>),
                        AlreadyReopening,
                        Fail(FailureReason),
                    }
                    let decision = match self.entries.get(&key) {
                        Some(entry) => match entry.state {
                            EntryState::Open { generation: g, handle: Some(h), .. } if g == generation => {
                                RenderAction::Dispatch(h)
                            }
                            EntryState::Open { generation: g, handle: None, info, start, end } if g == generation => {
                                if entry.has_bytes {
                                    RenderAction::WaitReopenHelper(info, start, end)
                                } else {
                                    RenderAction::WaitReopenLoad(info, start, end)
                                }
                            }
                            EntryState::ReopeningHelper { generation: g, .. }
                            | EntryState::ReopeningLoad { generation: g, .. }
                                if g == generation =>
                            {
                                RenderAction::AlreadyReopening
                            }
                            EntryState::Failed => RenderAction::Fail(FailureReason::InvalidReply),
                            _ => RenderAction::Fail(FailureReason::HelperLost),
                        },
                        None => RenderAction::Fail(FailureReason::HelperLost),
                    };
                    match decision {
                        RenderAction::Dispatch(handle) => {
                            req.dispatched = true;
                            req.handle = Some(handle);
                            if let Some(reason) = self.refusal(&key) {
                                self.fail_frames(request, reason, false, true, out);
                                continue;
                            }
                            self.active_ops.insert(ActiveOp::Render { request });
                            out.actions.push(Action::HelperRender { request, key, generation, handle, batch });
                        }
                        RenderAction::WaitReopenHelper(info, start, end) => {
                            req.waiting_reopen = true;
                            if let Some(entry) = self.entries.get_mut(&key) {
                                entry.state = EntryState::ReopeningHelper { generation, info, start, end };
                            }
                            self.enqueue_open(&key, generation);
                        }
                        RenderAction::WaitReopenLoad(info, start, end) => {
                            req.waiting_reopen = true;
                            if let Some(entry) = self.entries.get_mut(&key) {
                                entry.state = EntryState::ReopeningLoad { generation, info, start, end };
                            }
                            out.actions.push(Action::LoadBytes { key, generation });
                        }
                        RenderAction::AlreadyReopening => {
                            req.waiting_reopen = true;
                        }
                        RenderAction::Fail(reason) => {
                            self.requests.remove(&request);
                            out.replies.push(Reply::FramesFailed { request, reason });
                        }
                    }
                }
            }
        }
    }

    fn fail_all_requests_for(&mut self, key: &str, reason: FailureReason, out: &mut StepOutput) {
        let mut ids: Vec<u64> = self
            .requests
            .iter()
            .filter(|(_, req)| req.key == key)
            .map(|(&id, _)| id)
            .collect();
        ids.sort_unstable();
        for request in ids {
            self.requests.remove(&request);
            self.queued_ops.retain(|op| !matches!(op, QueuedOp::Render { request: r } if *r == request));
            if self.active_ops.contains(&ActiveOp::Render { request }) {
                out.actions.push(Action::CancelRender { request });
            }
            out.replies.push(Reply::FramesFailed { request, reason });
        }
        self.fail_pending_open_for(key, reason, out);
    }

    #[allow(clippy::too_many_arguments)]
    fn checked_batch(
        first: usize,
        count: usize,
        step: usize,
        width: u32,
        height: u32,
        start: i32,
        end: Option<i32>,
        is_lottie: bool,
    ) -> Option<BatchSpec> {
        let known_end = end.unwrap_or(MAXIMUM_FRAME_INDEX);
        let first_i32 = i32::try_from(first).ok()?;
        let count_i32 = i32::try_from(count).ok()?;
        let step_i32 = i32::try_from(step).ok()?;
        let width_i32 = i32::try_from(width).ok()?;
        let height_i32 = i32::try_from(height).ok()?;
        let row_bytes = width_i32.checked_mul(4)?;
        let lottie_frame = start.checked_add(first_i32)?;
        if !is_valid_batch(lottie_frame, count_i32, step_i32, width_i32, height_i32, row_bytes) {
            return None;
        }
        let frame_bytes = byte_count(height_i32, row_bytes)?;
        let total_bytes = frame_bytes.checked_mul(count)?;
        if is_lottie && total_bytes > MAXIMUM_REPLY_FRAME_BYTES {
            return None;
        }
        let span = count_i32.checked_sub(1)?.checked_mul(step_i32)?;
        let last = lottie_frame.checked_add(span)?;
        if is_lottie && count_i32 == 1 {
            if last > known_end {
                return None;
            }
        } else if last >= known_end {
            return None;
        }
        Some(BatchSpec {
            frame: lottie_frame,
            count: count_i32,
            step: step_i32,
            width: width_i32,
            height: height_i32,
            bytes_per_row: row_bytes,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::key::{ColorValue, SourceKind};
    use crate::limits::MAXIMUM_SIDE;

    fn lottie(id: &str, tintable: bool) -> Descriptor {
        Descriptor {
            kind: SourceKind::Lottie,
            content_id: id.into(),
            tintable,
            fitz_modifier: None,
            color: None,
            key_path_colors: Vec::new(),
            mirror: false,
        }
    }

    #[test]
    fn hundred_identical_pictures_open_once_and_refcount_close() {
        let mut source = FrameSource::default();
        let keys: Vec<String> = (0..100).map(|_| source.register(lottie("emoji/42", true)).unwrap()).collect();
        assert!(keys.iter().all(|k| k == &keys[0]));
        let key = &keys[0];

        let first = source.open(key);
        assert_eq!(first.actions, vec![Action::LoadBytes { key: key.clone(), generation: 1 }]);
        assert!(first.replies.is_empty());

        for _ in 1..100 {
            let dup = source.open(key);
            assert!(dup.actions.is_empty());
            assert!(dup.replies.is_empty());
        }

        let loaded = source.bytes_loaded(key, 1, 2048, None);
        assert_eq!(loaded.actions, vec![Action::HelperOpen { key: key.clone(), generation: 1 }]);
        let opened = source.helper_opened(key, 1, 7, 512, 512, 0, 60, 60);
        let expected = OpenInfo { width: 512, height: 512, frames: Some(60), rate: 60, tintable: true };
        assert_eq!(opened.replies, vec![Reply::OpenReady { key: key.clone(), info: expected }]);

        let again = source.open(key);
        assert!(again.actions.is_empty());
        assert_eq!(again.replies, vec![Reply::OpenReady { key: key.clone(), info: expected }]);

        for _ in 0..100 {
            assert!(source.close(key).actions.is_empty());
        }
        assert_eq!(source.close(key).actions, vec![Action::HelperClose { handle: 7 }, Action::DropBytes { key: key.clone() }]);
    }

    #[test]
    fn registration_lifecycle_shared_owners_and_open_survives_until_close() {
        let mut source = FrameSource::default();
        let k1 = source.register(lottie("shared/1", false)).unwrap();
        let k2 = source.register(lottie("shared/1", false)).unwrap();
        assert_eq!(k1, k2);

        source.unregister(&k1);
        let open_while_second_lives = source.open(&k2);
        assert_eq!(open_while_second_lives.actions, vec![Action::LoadBytes { key: k2.clone(), generation: 1 }]);
        source.bytes_loaded(&k2, 1, 512, None);
        source.helper_opened(&k2, 1, 5, 64, 64, 0, 10, 30);

        source.unregister(&k2);
        let frame_while_open = source.frames(1, &k2, 0, 1, 1, 32, 32);
        assert!(matches!(frame_while_open.actions[0], Action::HelperRender { request: 1, handle: 5, .. }));
        let ready = source.helper_frames_ok(1, 128, 128 * 32);
        assert_eq!(
            ready.replies,
            vec![Reply::FramesReady {
                request: 1,
                row_bytes: 128,
                mirror: false,
                width: 32,
                count: 1,
                is_last: false,
            }]
        );

        let new_open_after_drop = source.open(&k2);
        assert_eq!(
            new_open_after_drop.replies,
            vec![Reply::OpenFailed { key: k2.clone(), reason: FailureReason::UnknownKey }]
        );
        assert!(source.close(&k2).actions.is_empty());

        assert_eq!(source.close(&k2).actions, vec![Action::HelperClose { handle: 5 }, Action::DropBytes { key: k2.clone() }]);
        let reopen_after_close = source.open(&k2);
        assert_eq!(
            reopen_after_close.replies,
            vec![Reply::OpenFailed { key: k2, reason: FailureReason::UnknownKey }]
        );
    }

    #[test]
    fn hundred_opens_ninety_closes_drops_queued_before_helper() {
        let mut source = FrameSource::with_max_in_flight(16);
        let keys: Vec<String> = (0..100).map(|i| source.register(lottie(&format!("item/{i}"), false)).unwrap()).collect();

        let mut started_by_helper = Vec::new();
        for (i, key) in keys.iter().enumerate() {
            source.open(key);
            let out = source.bytes_loaded(key, (i + 1) as u64, 256, None);
            for action in out.actions {
                if let Action::HelperOpen { key, .. } = action {
                    started_by_helper.push(key);
                }
            }
        }
        assert_eq!(started_by_helper.len(), 16);

        let mut cancelled_active = 0;
        let mut pumped_opens = Vec::new();
        for key in &keys[10..100] {
            let out = source.close(key);
            for action in out.actions {
                match action {
                    Action::CancelOpen { .. } => cancelled_active += 1,
                    Action::HelperOpen { key, .. } => pumped_opens.push(key),
                    _ => {}
                }
            }
        }
        assert_eq!(cancelled_active, 6);
        assert!(pumped_opens.is_empty());

        for (i, key) in keys[10..16].iter().enumerate() {
            let out = source.helper_open_failed(key, (i + 11) as u64, FailureReason::LoadFailed, false);
            assert!(out.actions.is_empty());
            assert!(out.replies.is_empty());
        }

        for (i, key) in keys[..10].iter().enumerate() {
            let out = source.helper_opened(key, (i + 1) as u64, (i + 100) as i64, 64, 64, 0, 10, 30);
            assert_eq!(out.replies.len(), 1);
            assert!(out.actions.is_empty());
        }

        let mut source2 = FrameSource::with_max_in_flight(16);
        let keys2: Vec<String> = (0..100).map(|i| source2.register(lottie(&format!("tail/{i}"), false)).unwrap()).collect();
        for (i, key) in keys2.iter().enumerate() {
            source2.open(key);
            source2.bytes_loaded(key, (i + 1) as u64, 256, None);
        }
        for key in &keys2[..90] {
            source2.close(key);
        }
        let mut pumped_tail = Vec::new();
        for (i, key) in keys2[..16].iter().enumerate() {
            let out = source2.helper_open_failed(key, (i + 1) as u64, FailureReason::LoadFailed, false);
            for action in out.actions {
                if let Action::HelperOpen { key, .. } = action {
                    pumped_tail.push(key);
                }
            }
        }
        assert_eq!(pumped_tail, keys2[90..100].to_vec());
    }

    #[test]
    fn prefix_resolve_and_bracket_colors_work_and_refcount() {
        let mut source = FrameSource::default();
        let raw = "app.device_safari[Com 2.Com 2.Заливка 1=0079FF]";
        let first = source.open(raw);
        assert_eq!(
            first.actions,
            vec![Action::ResolveName {
                key: raw.into(),
                generation: 1,
                prefix: "app".into(),
                name: "device_safari".into(),
            }]
        );
        let second = source.open(raw);
        assert!(second.actions.is_empty());
        assert!(second.replies.is_empty());

        let resolved = source.resolved(raw, 1, lottie("local/device_safari", true));
        assert_eq!(resolved.actions, vec![Action::LoadBytes { key: raw.into(), generation: 1 }]);
        let desc = source.descriptor(raw).unwrap();
        assert_eq!(desc.key_path_colors.len(), 1);
        assert_eq!(desc.key_path_colors[0].key_path, "Com 2.Com 2.Заливка 1");

        source.bytes_loaded(raw, 1, 512, None);
        let opened = source.helper_opened(raw, 1, 77, 128, 128, 0, 20, 60);
        assert_eq!(
            opened.replies,
            vec![Reply::OpenReady {
                key: raw.into(),
                info: OpenInfo { width: 128, height: 128, frames: Some(20), rate: 60, tintable: true },
            }]
        );

        assert!(source.close(raw).actions.is_empty());
        assert_eq!(source.close(raw).actions, vec![Action::HelperClose { handle: 77 }, Action::DropBytes { key: raw.into() }]);

        let bad_syntax = source.open("app.bad[unclosed=0079FF");
        assert!(bad_syntax.actions.is_empty());
        assert_eq!(
            bad_syntax.replies,
            vec![Reply::OpenFailed { key: "app.bad[unclosed=0079FF".into(), reason: FailureReason::InvalidRequest }]
        );

        let missing = source.open("app.missing");
        assert_eq!(missing.actions.len(), 1);
        let failed = source.resolve_failed("app.missing", 2, FailureReason::UnknownKey);
        assert_eq!(
            failed.replies,
            vec![Reply::OpenFailed { key: "app.missing".into(), reason: FailureReason::UnknownKey }]
        );
    }

    #[test]
    fn two_sizes_of_one_key_render_concurrently_on_one_handle() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("sticker/9", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 1024, None);
        source.helper_opened(&key, 1, 11, 512, 512, 0, 30, 30);

        let small = source.frames(1, &key, 0, 4, 1, 32, 32);
        let big = source.frames(2, &key, 28, 2, 1, 128, 128);
        assert_eq!(
            small.actions,
            vec![Action::HelperRender {
                request: 1,
                key: key.clone(),
                generation: 1,
                handle: 11,
                batch: BatchSpec { frame: 0, count: 4, step: 1, width: 32, height: 32, bytes_per_row: 128 },
            }]
        );
        assert_eq!(
            big.actions,
            vec![Action::HelperRender {
                request: 2,
                key: key.clone(),
                generation: 1,
                handle: 11,
                batch: BatchSpec { frame: 28, count: 2, step: 1, width: 128, height: 128, bytes_per_row: 512 },
            }]
        );

        let r1 = source.helper_frames_ok(1, 128, 128 * 32 * 4);
        let r2 = source.helper_frames_ok(2, 512, 512 * 128 * 2);
        assert_eq!(
            r1.replies,
            vec![Reply::FramesReady {
                request: 1,
                row_bytes: 128,
                mirror: false,
                width: 32,
                count: 4,
                is_last: false,
            }]
        );
        assert_eq!(
            r2.replies,
            vec![Reply::FramesReady {
                request: 2,
                row_bytes: 512,
                mirror: false,
                width: 128,
                count: 2,
                is_last: true,
            }]
        );
    }

    #[test]
    fn closed_key_cancels_pending_work_ignores_late_replies_and_can_reopen() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("remote/duck", false)).unwrap();

        assert_eq!(
            source.open(&key).actions,
            vec![Action::LoadBytes { key: key.clone(), generation: 1 }]
        );
        assert_eq!(
            source.close(&key).actions,
            vec![Action::CancelBytes { key: key.clone(), generation: 1 }, Action::DropBytes { key: key.clone() }]
        );
        assert!(source.bytes_loaded(&key, 1, 512, None).actions.is_empty());

        assert_eq!(
            source.open(&key).actions,
            vec![Action::LoadBytes { key: key.clone(), generation: 2 }]
        );
        assert_eq!(
            source.bytes_loaded(&key, 2, 512, None).actions,
            vec![Action::HelperOpen { key: key.clone(), generation: 2 }]
        );
        assert_eq!(
            source.close(&key).actions,
            vec![Action::CancelOpen { key: key.clone(), generation: 2 }, Action::DropBytes { key: key.clone() }]
        );
        let late_open = source.helper_opened(&key, 2, 99, 64, 64, 0, 10, 30);
        assert_eq!(late_open.actions, vec![Action::HelperClose { handle: 99 }]);
        assert!(late_open.replies.is_empty());

        assert_eq!(
            source.open(&key).actions,
            vec![Action::LoadBytes { key: key.clone(), generation: 3 }]
        );
        source.bytes_loaded(&key, 3, 512, None);
        let opened = source.helper_opened(&key, 3, 100, 64, 64, 0, 10, 30);
        assert_eq!(opened.replies.len(), 1);
        source.frames(5, &key, 0, 2, 1, 64, 64);

        let closed = source.close(&key);
        assert_eq!(
            closed.actions,
            vec![
                Action::HelperClose { handle: 100 },
                Action::DropBytes { key: key.clone() },
                Action::CancelRender { request: 5 },
            ]
        );
        assert!(source.helper_frames_ok(5, 256, 256 * 64 * 2).replies.is_empty());
        assert!(source.helper_frames_failed(5, FailureReason::HelperLost, true, true).replies.is_empty());

        assert_eq!(
            source.open(&key).actions,
            vec![Action::LoadBytes { key: key.clone(), generation: 4 }]
        );
    }

    #[test]
    fn helper_loss_reopens_and_retries_once_then_fails() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("sticker/crash", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 1000, None);

        let retry_open = source.helper_open_failed(&key, 1, FailureReason::HelperLost, true);
        assert_eq!(retry_open.actions, vec![Action::HelperOpen { key: key.clone(), generation: 1 }]);
        assert!(retry_open.replies.is_empty());

        let second_open_fail = source.helper_open_failed(&key, 1, FailureReason::HelperLost, true);
        assert_eq!(second_open_fail.actions, vec![Action::DropBytes { key: key.clone() }]);
        assert_eq!(
            second_open_fail.replies,
            vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::HelperLost }]
        );

        source.open(&key);
        source.bytes_loaded(&key, 2, 1000, None);
        let invalid_open = source.helper_open_failed(&key, 2, FailureReason::InvalidReply, false);
        assert_eq!(invalid_open.actions, vec![Action::DropBytes { key: key.clone() }]);
        assert_eq!(
            invalid_open.replies,
            vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::InvalidReply }]
        );

        source.open(&key);
        source.bytes_loaded(&key, 3, 1000, None);
        source.helper_opened(&key, 3, 10, 64, 64, 0, 20, 30);

        source.frames(1, &key, 0, 1, 1, 64, 64);
        source.frames(2, &key, 1, 1, 1, 64, 64);
        source.invalidate_handles(&[10]);
        let lost1 = source.helper_frames_failed(1, FailureReason::HelperLost, true, true);
        assert_eq!(lost1.actions, vec![Action::HelperOpen { key: key.clone(), generation: 3 }]);
        assert!(lost1.replies.is_empty());
        let lost2 = source.helper_frames_failed(2, FailureReason::HelperLost, true, true);
        assert!(lost2.actions.is_empty());
        assert!(lost2.replies.is_empty());

        let reopened = source.helper_opened(&key, 3, 20, 64, 64, 0, 20, 30);
        assert_eq!(reopened.actions.len(), 2);
        assert!(matches!(reopened.actions[0], Action::HelperRender { request: 1, handle: 20, .. }));
        assert!(matches!(reopened.actions[1], Action::HelperRender { request: 2, handle: 20, .. }));

        let done1 = source.helper_frames_ok(1, 256, 256 * 64);
        assert_eq!(done1.replies.len(), 1);
        source.invalidate_handles(&[20]);
        let lost2_again = source.helper_frames_failed(2, FailureReason::HelperLost, true, true);
        assert!(lost2_again.actions.is_empty());
        assert_eq!(
            lost2_again.replies,
            vec![Reply::FramesFailed { request: 2, reason: FailureReason::HelperLost }]
        );
    }

    #[test]
    fn cancelled_media_open_yields_its_slot_without_a_callback() {
        let mut source = FrameSource::with_max_in_flight(1);
        let desc = Descriptor { kind: SourceKind::StillImage, ..lottie("still/cancel", false) };
        let key = source.register(desc).unwrap();
        source.open(&key);
        assert!(matches!(source.bytes_loaded(&key, 1, 128, None).actions[..], [Action::HelperOpen { .. }]));
        source.close(&key);
        source.open(&key);
        let next = source.bytes_loaded(&key, 2, 128, None);
        assert_eq!(next.actions, vec![Action::HelperOpen { key, generation: 2 }]);
    }

    #[test]
    fn cancelled_webm_render_holds_its_slot_until_the_callback() {
        let mut source = FrameSource::with_max_in_flight(1);
        let desc = Descriptor { kind: SourceKind::VideoWebm, ..lottie("video/cancel", false) };
        let key = source.register(desc).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened_media(&key, 1, 10, 64, 64, 0, None, 30);
        assert!(matches!(source.frames(1, &key, 0, 1, 1, 16, 16).actions[..], [Action::HelperRender { .. }]));
        source.close(&key);
        source.open(&key);
        assert!(source.bytes_loaded(&key, 2, 128, None).actions.is_empty());
        let next = source.helper_frames_failed(1, FailureReason::HelperLost, true, true);
        assert!(next.replies.is_empty());
        assert_eq!(next.actions, vec![Action::HelperOpen { key, generation: 2 }]);
    }

    #[test]
    fn failed_webm_reopen_keeps_the_other_render_counted_until_it_finishes() {
        let mut source = FrameSource::with_max_in_flight(2);
        let desc = Descriptor { kind: SourceKind::VideoWebm, ..lottie("video/reopen", false) };
        let key = source.register(desc).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened_media(&key, 1, 10, 64, 64, 0, None, 30);
        for request in 1..=2 {
            let step = source.frames(request, &key, 0, 1, 1, 16, 16);
            assert!(matches!(step.actions[..], [Action::HelperRender { .. }]));
        }
        let retry = source.helper_frames_failed(1, FailureReason::HelperLost, true, true);
        assert!(retry.actions.contains(&Action::HelperOpen { key: key.clone(), generation: 1 }));
        let failure = source.helper_open_failed(&key, 1, FailureReason::LoadFailed, false);
        assert!(failure.actions.contains(&Action::CancelRender { request: 2 }));
        source.close(&key);
        source.open(&key);
        source.bytes_loaded(&key, 2, 128, None);
        source.helper_opened_media(&key, 2, 20, 64, 64, 0, None, 30);
        assert!(matches!(source.frames(3, &key, 0, 1, 1, 16, 16).actions[..], [Action::HelperRender { .. }]));
        assert!(source.frames(4, &key, 1, 1, 1, 16, 16).actions.is_empty());
        let late = source.helper_frames_ok_media(2, 64, 1024, 1, None, false);
        assert!(late.replies.is_empty());
        assert!(matches!(late.actions[..], [Action::HelperRender { request: 4, handle: 20, .. }]));
    }

    #[test]
    fn video_webm_deduplicates_hundred_opens_discovers_frames_and_caches_loop() {
        let mut source = FrameSource::default();
        let desc = Descriptor {
            kind: SourceKind::VideoWebm,
            content_id: "media/0/777".into(),
            tintable: false,
            fitz_modifier: None,
            color: None,
            key_path_colors: Vec::new(),
            mirror: false,
        };
        let key = source.register(desc).unwrap();
        let first = source.open(&key);
        assert_eq!(first.actions, vec![Action::LoadBytes { key: key.clone(), generation: 1 }]);
        for _ in 1..100 {
            let dup = source.open(&key);
            assert!(dup.actions.is_empty());
            assert!(dup.replies.is_empty());
        }
        let loaded = source.bytes_loaded_with_kind(&key, 1, 4096, Some(false), Some(SourceKind::VideoWebm), &[], 0);
        assert_eq!(loaded.actions, vec![Action::HelperOpen { key: key.clone(), generation: 1 }]);
        assert_eq!(source.effective_kind(&key), Some(SourceKind::VideoWebm));

        let opened = source.helper_opened_media(&key, 1, 90, 512, 512, 0, None, 30);
        assert_eq!(
            opened.replies,
            vec![Reply::OpenReady {
                key: key.clone(),
                info: OpenInfo { width: 512, height: 512, frames: None, rate: 30, tintable: false },
            }]
        );

        let r1 = source.frames_with_mode(1, &key, 0, 4, 1, 16, 16, true);
        assert!(matches!(r1.actions.as_slice(), [Action::HelperRender { request: 1, .. }]));
        let ok1 = source.helper_frames_ok_media(1, 64, 4 * 16 * 64, 4, None, false);
        assert!(matches!(ok1.replies.as_slice(), [Reply::FramesReady { request: 1, count: 4, is_last: false, .. }]));
        assert!(source.cache_put(&key, 0, 4, 1, 16, 16, &vec![7u8; 4 * 16 * 64]).is_some());

        let r2 = source.frames_with_mode(2, &key, 4, 4, 1, 16, 16, true);
        assert!(matches!(r2.actions.as_slice(), [Action::HelperRender { request: 2, .. }]));
        let ok2 = source.helper_frames_ok_media(2, 64, 2 * 16 * 64, 2, Some(6), true);
        assert!(matches!(ok2.replies.as_slice(), [Reply::FramesReady { request: 2, count: 2, is_last: true, .. }]));
        assert!(source.cache_put(&key, 4, 2, 1, 16, 16, &vec![9u8; 2 * 16 * 64]).is_some());

        let hit = source.cache_get(&key, 0, 4, 1, 16, 16).unwrap();
        assert!(!hit.1 && hit.2.len() == 4 * 16 * 64);
        let tail = source.cache_get(&key, 4, 2, 1, 16, 16).unwrap();
        assert!(tail.1 && tail.2.len() == 2 * 16 * 64);
        let oob = source.frames_with_mode(3, &key, 6, 1, 1, 16, 16, true);
        assert_eq!(oob.replies, vec![Reply::FramesFailed { request: 3, reason: FailureReason::InvalidRequest }]);

        let parked = source.park(&key);
        assert_eq!(parked.actions, vec![Action::HelperClose { handle: 90 }]);
        for _ in 0..99 {
            assert!(source.close(&key).actions.is_empty());
        }
        assert_eq!(source.close(&key).actions, vec![Action::DropBytes { key }]);
    }

    #[test]
    fn still_image_and_auto_kind_resolve_and_retry_without_permanent_failure() {
        let mut source = FrameSource::default();
        let still_key = source
            .register(Descriptor {
                kind: SourceKind::StillImage,
                content_id: "emoji/still".into(),
                tintable: false,
                fitz_modifier: None,
                color: None,
                key_path_colors: Vec::new(),
                mirror: false,
            })
            .unwrap();
        assert_eq!(source.open(&still_key).actions, vec![Action::LoadBytes { key: still_key.clone(), generation: 1 }]);
        let open_still = source.bytes_loaded_with_kind(&still_key, 1, 512, Some(false), Some(SourceKind::StillImage), &[], 0);
        assert_eq!(open_still.actions, vec![Action::HelperOpen { key: still_key.clone(), generation: 1 }]);
        let retry_still = source.helper_open_failed(&still_key, 1, FailureReason::HelperLost, true);
        assert_eq!(retry_still.actions, vec![Action::RetryOpen { key: still_key.clone(), generation: 1, delay_ms: 200 }]);
        let reopened_still = source.retry_ready(&still_key, 1);
        assert_eq!(reopened_still.actions, vec![Action::HelperOpen { key: still_key.clone(), generation: 1 }]);
        let ready_still = source.helper_opened(&still_key, 1, 51, 128, 128, 0, 1, 1);
        assert_eq!(
            ready_still.replies,
            vec![Reply::OpenReady {
                key: still_key.clone(),
                info: OpenInfo { width: 128, height: 128, frames: Some(1), rate: 1, tintable: false },
            }]
        );
        assert_eq!(
            source.frames(1, &still_key, 1, 1, 1, 16, 16).replies,
            vec![Reply::FramesFailed { request: 1, reason: FailureReason::InvalidRequest }]
        );

        let auto_key = source
            .register(Descriptor {
                kind: SourceKind::Auto,
                content_id: "emoji/unknown-9".into(),
                tintable: false,
                fitz_modifier: None,
                color: None,
                key_path_colors: Vec::new(),
                mirror: false,
            })
            .unwrap();
        assert_eq!(source.open(&auto_key).actions, vec![Action::LoadBytes { key: auto_key.clone(), generation: 2 }]);
        let failed_once = source.bytes_failed(&auto_key, 2);
        assert!(failed_once.replies.is_empty());
        assert_eq!(failed_once.actions, vec![Action::RetryOpen { key: auto_key.clone(), generation: 2, delay_ms: 200 }]);
        assert_eq!(source.retry_ready(&auto_key, 2).actions, vec![Action::LoadBytes { key: auto_key.clone(), generation: 2 }]);
        let webp_header = b"RIFF\x20\x00\x00\x00WEBPVP8 ";
        let auto_loaded = source.bytes_loaded_with_kind(&auto_key, 2, 1024, Some(true), None, webp_header, 0);
        assert_eq!(source.effective_kind(&auto_key), Some(SourceKind::StillImage));
        assert_eq!(auto_loaded.actions, vec![Action::HelperOpen { key: auto_key.clone(), generation: 2 }]);

        let cancelled_key = source
            .register(Descriptor {
                kind: SourceKind::Auto,
                content_id: "emoji/cancel-retry".into(),
                tintable: false,
                fitz_modifier: None,
                color: None,
                key_path_colors: Vec::new(),
                mirror: false,
            })
            .unwrap();
        source.open(&cancelled_key);
        let retry = source.bytes_failed(&cancelled_key, 3);
        assert_eq!(retry.actions, vec![Action::RetryOpen { key: cancelled_key.clone(), generation: 3, delay_ms: 200 }]);
        assert_eq!(
            source.close(&cancelled_key).actions,
            vec![Action::CancelRetry { key: cancelled_key.clone(), generation: 3 }, Action::DropBytes { key: cancelled_key }]
        );
    }

    #[test]
    fn a_reopened_webm_keeps_the_decoded_end_when_the_duration_estimate_returns() {
        let mut source = FrameSource::default();
        let desc = Descriptor { kind: SourceKind::VideoWebm, ..lottie("video/estimate", false) };
        let key = source.register(desc).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened_media(&key, 1, 10, 64, 64, 0, Some(30), 30);
        source.frames(1, &key, 26, 4, 1, 16, 16);
        let tail = source.helper_frames_ok_media(1, 64, 3072, 3, Some(29), true);
        assert!(matches!(tail.replies[..], [Reply::FramesReady { count: 3, is_last: true, .. }]));
        source.park_idle(&key);
        source.frames(2, &key, 28, 1, 1, 16, 16);
        let resumed = source.helper_opened_media(&key, 1, 11, 64, 64, 0, Some(30), 30);
        assert!(matches!(resumed.actions[..], [Action::HelperRender { request: 2, handle: 11, .. }]));
        let last = source.helper_frames_ok_media(2, 64, 1024, 1, None, false);
        assert!(matches!(last.replies[..], [Reply::FramesReady { is_last: true, .. }]));
        assert!(source.cache_put(&key, 28, 1, 1, 16, 16, &[0; 1024]).is_some());
        source.close(&key);
        let cached = source.open(&key);
        assert!(matches!(cached.replies[..], [Reply::OpenReady { info: OpenInfo { frames: Some(29), .. }, .. }]));
        source.frames(3, &key, 0, 1, 1, 32, 32);
        source.bytes_loaded(&key, 2, 128, None);
        let ready = source.helper_opened_media(&key, 2, 12, 64, 64, 0, Some(30), 30);
        assert!(matches!(ready.actions[..], [Action::HelperRender { request: 3, handle: 12, .. }]));
        source.helper_frames_ok_media(3, 128, 4096, 1, None, false);
        source.park_idle(&key);
        source.frames(4, &key, 0, 1, 1, 16, 16);
        let wrong = source.helper_opened_media(&key, 2, 13, 64, 64, 0, Some(31), 30);
        assert_eq!(wrong.replies, [Reply::FramesFailed { request: 4, reason: FailureReason::InvalidReply }]);
    }

    #[test]
    fn unknown_video_length_still_checks_the_last_frame() {
        let mut source = FrameSource::default();
        let desc = Descriptor { kind: SourceKind::VideoWebm, ..lottie("video/span", false) };
        let key = source.register(desc).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened_media(&key, 1, 10, 64, 64, 0, None, 30);
        let answer = source.frames(1, &key, 99_999, 2, 2, 16, 16);
        assert_eq!(answer.replies, vec![Reply::FramesFailed { request: 1, reason: FailureReason::InvalidRequest }]);
    }

    #[test]
    fn direct_media_accepts_large_frames_but_lottie_respects_the_reply_limit() {
        for frames in [None, Some(10)] {
            let mut source = FrameSource::default();
            let desc = Descriptor { kind: SourceKind::VideoWebm, ..lottie("video/size", false) };
            let key = source.register(desc).unwrap();
            source.open(&key);
            source.bytes_loaded(&key, 1, 128, None);
            source.helper_opened_media(&key, 1, 10, 64, 64, 0, frames, 30);
            let answer = source.frames(1, &key, 1, 1, 1, 4096, 4096);
            assert!(matches!(answer.actions[..], [Action::HelperRender { .. }]), "{:?}", answer.replies);
        }
        let mut source = FrameSource::default();
        let key = source.register(lottie("tgs/size", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened(&key, 1, 10, 64, 64, 0, 10, 30);
        let large = source.frames(2, &key, 1, 1, 1, 4095, 4095);
        assert!(matches!(large.actions[..], [Action::HelperRender { .. }]));
        assert_eq!(source.frames(1, &key, 1, 1, 1, 4096, 4096).replies,
            vec![Reply::FramesFailed { request: 1, reason: FailureReason::InvalidRequest }]);
    }

    #[test]
    fn invalid_limits_and_bad_helper_replies_are_rejected() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("bad/limits", false)).unwrap();

        assert_eq!(
            source.open("unknown").replies,
            vec![Reply::OpenFailed { key: "unknown".into(), reason: FailureReason::UnknownKey }]
        );

        source.open(&key);
        let empty = source.bytes_loaded(&key, 1, 0, None);
        assert_eq!(
            empty.replies,
            vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::InvalidRequest }]
        );

        source.open(&key);
        source.bytes_loaded(&key, 2, 100, None);
        let bad_open = source.helper_opened(&key, 2, 5, 0, 64, 0, 10, 30);
        assert_eq!(bad_open.actions, vec![Action::HelperClose { handle: 5 }, Action::DropBytes { key: key.clone() }]);
        assert_eq!(
            bad_open.replies,
            vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::InvalidReply }]
        );

        source.open(&key);
        source.bytes_loaded(&key, 3, 100, None);
        let zero_frames = source.helper_opened(&key, 3, 6, 64, 64, 10, 10, 30);
        assert_eq!(zero_frames.actions, vec![Action::HelperClose { handle: 6 }, Action::DropBytes { key: key.clone() }]);
        assert_eq!(
            zero_frames.replies,
            vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::InvalidReply }]
        );

        source.open(&key);
        source.bytes_loaded(&key, 4, 100, None);
        source.helper_opened(&key, 4, 7, 64, 64, 0, 10, 30);

        for (req, first, count, step, w, h) in [
            (1, 0, 0, 1, 64, 64),
            (2, 0, 5, 1, 64, 64),
            (3, 0, 2, 3, 64, 64),
            (4, 11, 1, 1, 64, 64),
            (5, 9, 2, 1, 64, 64),
            (6, 0, 1, 1, 0, 64),
            (7, 0, 1, 1, (MAXIMUM_SIDE + 1) as u32, 64),
            (8, 0, 2, 1, 1024, 1024),
            (9, 0, 1, 1, 4096, 4096),
        ] {
            let out = source.frames(req, &key, first, count, step, w, h);
            assert!(out.actions.is_empty(), "req {req}");
            assert_eq!(
                out.replies,
                vec![Reply::FramesFailed { request: req, reason: FailureReason::InvalidRequest }],
                "req {req}"
            );
        }

        let max_fit = source.frames(10, &key, 0, 1, 1, 4096, 4095);
        assert_eq!(max_fit.actions.len(), 1);
        assert!(max_fit.replies.is_empty());

        let at_end = source.frames(11, &key, 10, 1, 1, 8, 8);
        assert_eq!(at_end.actions.len(), 1);
        let at_end_ok = source.helper_frames_ok(11, 32, 32 * 8);
        assert_eq!(
            at_end_ok.replies,
            vec![Reply::FramesReady {
                request: 11,
                row_bytes: 32,
                mirror: false,
                width: 8,
                count: 1,
                is_last: true,
            }]
        );

        source.frames(50, &key, 0, 2, 1, 8, 8);
        let bad_bytes = source.helper_frames_ok(50, 32, 32 * 8 * 2 - 1);
        assert_eq!(
            bad_bytes.replies,
            vec![Reply::FramesFailed { request: 50, reason: FailureReason::InvalidReply }]
        );

        source.frames(51, &key, 0, 1, 1, 8, 8);
        let bad_row = source.helper_frames_ok(51, 30, 30 * 8);
        assert_eq!(
            bad_row.replies,
            vec![Reply::FramesFailed { request: 51, reason: FailureReason::InvalidReply }]
        );
    }

    #[test]
    fn invalidate_handles_clears_only_dead_handles_and_reopens_with_mirror() {
        let mut source = FrameSource::default();
        let mut desc = lottie("mirror/1", false);
        desc.mirror = true;
        desc.key_path_colors = vec![ColorValue::new("a.**".into(), 1.0, 0.0, 0.0).unwrap()];
        let k1 = source.register(desc).unwrap();
        let k2 = source.register(lottie("alive/2", false)).unwrap();
        source.open(&k1);
        source.bytes_loaded(&k1, 1, 100, None);
        source.helper_opened(&k1, 1, 42, 64, 64, 0, 10, 30);
        source.open(&k2);
        source.bytes_loaded(&k2, 2, 100, None);
        source.helper_opened(&k2, 2, 43, 64, 64, 0, 10, 30);

        let k3 = source.register(lottie("refused/3", false)).unwrap();
        source.open(&k3);
        source.bytes_loaded(&k3, 3, 100, None);
        source.policy.record_failure(7, "slow", None, 0.0);
        source.helper_open_refused(&k3, 3, 3, &[42]);
        assert_eq!(source.policy.failure_count(7, 0.0), 1);

        let ask2 = source.frames(9, &k2, 0, 1, 1, 32, 32);
        assert!(matches!(ask2.actions[0], Action::HelperRender { request: 9, handle: 43, .. }));

        let ask1 = source.frames(1, &k1, 0, 1, 1, 32, 32);
        assert_eq!(ask1.actions, vec![Action::HelperOpen { key: k1.clone(), generation: 1 }]);
        let reopened = source.helper_opened(&k1, 1, 44, 64, 64, 0, 10, 30);
        assert!(matches!(reopened.actions[0], Action::HelperRender { request: 1, handle: 44, .. }));
        let ready = source.helper_frames_ok(1, 128, 128 * 32);
        assert_eq!(
            ready.replies,
            vec![Reply::FramesReady {
                request: 1,
                row_bytes: 128,
                mirror: true,
                width: 32,
                count: 1,
                is_last: false,
            }]
        );
    }

    #[test]
    fn an_auto_emoji_retries_loading_bytes_for_an_uncached_size() {
        let mut source = FrameSource::default();
        let desc = Descriptor { kind: SourceKind::Auto, ..lottie("emoji/resize", false) };
        let key = source.register(desc).unwrap();
        source.open(&key);
        source.bytes_loaded_with_kind(&key, 1, 128, None, Some(SourceKind::Lottie), &[], 0);
        source.helper_opened(&key, 1, 10, 64, 64, 0, 10, 30);
        source.cache_put(&key, 0, 1, 1, 16, 16, &[0; 1024]).unwrap();
        source.close(&key);
        for generation in 2..=3 {
            source.open(&key);
            let miss = source.frames_with_mode(generation, &key, 0, 1, 1, 32, 32, true);
            assert_eq!(miss.actions, [Action::LoadBytes { key: key.clone(), generation }]);
            let failed = source.bytes_failed(&key, generation);
            assert!(failed.replies.is_empty());
            assert_eq!(failed.actions, [Action::RetryOpen { key: key.clone(), generation, delay_ms: 200 }]);
            assert!(source.cache_get(&key, 0, 1, 1, 16, 16).is_some());
            if generation == 3 {
                let closed = source.close(&key);
                assert!(closed.actions.contains(&Action::CancelRetry { key: key.clone(), generation }));
                assert!(source.retry_ready(&key, generation).actions.is_empty());
                break;
            }
            assert_eq!(source.retry_ready(&key, generation).actions, miss.actions);
            source.bytes_loaded_with_kind(&key, generation, 128, None, Some(SourceKind::Lottie), &[], 0);
            let ready = source.helper_opened(&key, generation, 11, 64, 64, 0, 10, 30);
            assert!(matches!(ready.actions[..], [Action::HelperRender { request: 2, handle: 11, .. }]));
            source.helper_frames_ok(2, 128, 4096);
            source.close(&key);
        }
    }

    #[test]
    fn a_busy_still_decoder_keeps_parked_readers_until_retry_or_close() {
        let mut source = FrameSource::with_max_in_flight(1);
        let desc = Descriptor { kind: SourceKind::StillImage, ..lottie("park/still", false) };
        let key = source.register(desc).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened_media(&key, 1, 10, 64, 64, 0, Some(1), 1);
        for id in [1, 3] {
            source.park_idle(&key);
            source.frames(id, &key, 0, 1, 1, 16, 16);
            let busy = source.helper_open_failed(&key, 1, FailureReason::HelperLost, true);
            assert_eq!(busy.actions, [Action::RetryOpen { key: key.clone(), generation: 1, delay_ms: 200 }]);
            assert!(busy.replies.is_empty());
            if id == 3 {
                let closed = source.close(&key);
                assert!(closed.actions.contains(&Action::CancelRetry { key: key.clone(), generation: 1 }));
                assert!(source.retry_ready(&key, 1).actions.is_empty());
                break;
            }
            assert!(source.frames(2, &key, 0, 1, 1, 32, 32).actions.is_empty());
            assert!(source.retry_ready(&key, 2).actions.is_empty());
            assert_eq!(source.retry_ready(&key, 1).actions, [Action::HelperOpen { key: key.clone(), generation: 1 }]);
            assert!(source.retry_ready(&key, 1).actions.is_empty());
            let ready = source.helper_opened_media(&key, 1, 11, 64, 64, 0, Some(1), 1);
            assert!(matches!(ready.actions[..], [Action::HelperRender { request: 1, handle: 11, .. }]));
            let next = source.helper_frames_ok(1, 64, 1024);
            assert!(matches!(next.actions[..], [Action::HelperRender { request: 2, handle: 11, .. }]));
            source.helper_frames_ok(2, 128, 4096);
        }
    }

    #[test]
    fn a_lost_lottie_connection_retries_the_parked_open_once_per_recovery() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("park/connection", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened(&key, 1, 10, 64, 64, 0, 10, 30);
        for id in 1..=2 {
            source.park_idle(&key);
            source.frames(id, &key, 1, 1, 1, 16, 16);
            let retry = source.helper_open_failed(&key, 1, FailureReason::HelperLost, true);
            assert_eq!(retry.actions, [Action::HelperOpen { key: key.clone(), generation: 1 }]);
            assert!(retry.replies.is_empty());
            if id == 1 {
                let ready = source.helper_opened(&key, 1, 11, 64, 64, 0, 10, 30);
                assert!(matches!(ready.actions[..], [Action::HelperRender { request: 1, handle: 11, .. }]));
                source.helper_frames_ok(1, 64, 1024);
            } else {
                let lost = source.helper_open_failed(&key, 1, FailureReason::HelperLost, true);
                assert!(lost.actions.is_empty());
                assert_eq!(lost.replies, [Reply::FramesFailed { request: 2, reason: FailureReason::HelperLost }]);
            }
        }
    }

    #[test]
    fn mismatched_reopen_metadata_closes_handle_and_fails_waiting_requests() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("changing/1", false)).unwrap();
        source.open(&key);
        source.bytes_loaded_with_kind(&key, 1, 100, None, None, &[], 7);
        source.helper_opened(&key, 1, 10, 64, 64, 0, 30, 30);
        source.frames(1, &key, 0, 1, 1, 32, 32);
        source.helper_frames_failed(1, FailureReason::HelperLost, true, true);

        let bad = source.helper_opened(&key, 1, 11, 64, 64, 0, 15, 30);
        assert_eq!(
            bad.actions,
            vec![
                Action::HelperClose { handle: 11 },
                Action::DropBytes { key: key.clone() },
                Action::Log { text: "animation 7 reopened with other timing (1)".into() },
            ]
        );
        assert_eq!(
            bad.replies,
            vec![Reply::FramesFailed { request: 1, reason: FailureReason::InvalidReply }]
        );
    }

    #[test]
    fn loaded_tintable_overrides_descriptor_and_survives_open_retry() {
        let mut source = FrameSource::default();
        let k_false = source.register(lottie("emoji/dynamic_true", false)).unwrap();
        source.open(&k_false);
        source.bytes_loaded(&k_false, 1, 128, Some(true));
        source.helper_open_failed(&k_false, 1, FailureReason::HelperLost, true);
        let opened = source.helper_opened(&k_false, 1, 50, 64, 64, 0, 10, 30);
        assert_eq!(
            opened.replies,
            vec![Reply::OpenReady {
                key: k_false,
                info: OpenInfo { width: 64, height: 64, frames: Some(10), rate: 30, tintable: true },
            }]
        );

        let k_true = source.register(lottie("emoji/dynamic_false", true)).unwrap();
        source.open(&k_true);
        source.bytes_loaded(&k_true, 2, 128, Some(false));
        let opened2 = source.helper_opened(&k_true, 2, 51, 64, 64, 0, 10, 30);
        assert_eq!(
            opened2.replies,
            vec![Reply::OpenReady {
                key: k_true,
                info: OpenInfo { width: 64, height: 64, frames: Some(10), rate: 30, tintable: false },
            }]
        );
    }

    #[test]
    fn closing_a_cached_emoji_does_not_probe_every_saved_loop() {
        let mut source = FrameSource::with_max_in_flight(8);
        let mut keys: Vec<String> = Vec::new();
        for index in 0..258 {
            let key = source.register(lottie(&format!("emoji/{index}"), false)).unwrap();
            let opened = source.open(&key);
            let Action::LoadBytes { generation, .. } = opened.actions[0] else { panic!() };
            source.bytes_loaded(&key, generation, 256, None);
            source.helper_opened(&key, generation, index + 1, 64, 64, 0, 4, 30);
            source.cache_put(&key, 0, 1, 1, 2, 2, &[0; 16]).unwrap();
            if index == 256 {
                source.cache.evict_key(&keys[0]);
            }
            crate::cache::PROBES.set(0);
            source.close(&key);
            assert_eq!(crate::cache::PROBES.get(), 1);
            keys.push(key);
        }
        assert_eq!(source.cached_meta.len(), 257);
        assert!(!source.cached_meta.contains_key(&keys[0]));
        assert!(keys[1..].iter().all(|key| source.cached_meta.contains_key(key)));
    }

    #[test]
    fn cache_hits_parks_reopens_on_eviction_and_respects_uncached_reader() {
        let mut source = FrameSource::with_limits(8, 8192);
        let mut desc = lottie("emoji/cached", false);
        desc.mirror = true;
        let key = source.register(desc).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 256, None);
        source.helper_opened(&key, 1, 70, 64, 64, 0, 4, 30);

        assert!(source.cache_get(&key, 0, 2, 1, 2, 2).is_none());
        let ask = source.frames_with_mode(1, &key, 0, 2, 1, 2, 2, true);
        assert!(matches!(ask.actions[0], Action::HelperRender { request: 1, handle: 70, .. }));
        source.helper_frames_ok(1, 8, 32);
        let raw = vec![
            1, 2, 3, 255, 4, 5, 6, 255, 7, 8, 9, 255, 10, 11, 12, 255,
            21, 22, 23, 255, 24, 25, 26, 255, 27, 28, 29, 255, 30, 31, 32, 255,
        ];
        let (row, is_last, mirrored) = source.cache_put(&key, 0, 2, 1, 2, 2, &raw).unwrap();
        assert_eq!((row, is_last), (8, false));
        assert_eq!(&mirrored[..8], &[4, 5, 6, 255, 1, 2, 3, 255]);
        assert!(source.cache_used_bytes() > 0);
        assert!(source.park(&key).actions.is_empty());

        let ask2 = source.frames_with_mode(2, &key, 2, 2, 1, 2, 2, true);
        assert!(matches!(ask2.actions[0], Action::HelperRender { request: 2, handle: 70, .. }));
        source.helper_frames_ok(2, 8, 32);
        source.cache_put(&key, 2, 2, 1, 2, 2, &raw).unwrap();

        let parked = source.park(&key);
        assert_eq!(parked.actions, vec![Action::HelperClose { handle: 70 }]);
        let (hit_row, hit_last, hit_pixels) = source.cache_get(&key, 0, 2, 1, 2, 2).unwrap();
        assert_eq!((hit_row, hit_last, hit_pixels), (8, false, mirrored.clone()));

        let uncached = source.frames(3, &key, 0, 1, 1, 2, 2);
        assert_eq!(uncached.actions, vec![Action::HelperOpen { key: key.clone(), generation: 1 }]);
        let reopened = source.helper_opened(&key, 1, 71, 64, 64, 0, 4, 30);
        assert!(matches!(reopened.actions[0], Action::HelperRender { request: 3, handle: 71, .. }));
        source.helper_frames_ok(3, 8, 32);
        assert!(source.park(&key).actions.is_empty());

        let closed = source.close(&key);
        assert!(closed.actions.contains(&Action::HelperClose { handle: 71 }));
        assert!(source.cache_used_bytes() > 0);
        let reopen_cached = source.open(&key);
        assert!(reopen_cached.actions.is_empty());
        assert_eq!(reopen_cached.replies.len(), 1);
        let (re_row, re_last, re_pixels) = source.cache_get(&key, 0, 2, 1, 2, 2).unwrap();
        assert_eq!((re_row, re_last, re_pixels), (8, false, mirrored));

        let miss_reopen = source.frames_with_mode(4, &key, 0, 1, 1, 4, 4, true);
        assert_eq!(miss_reopen.actions, vec![Action::LoadBytes { key: key.clone(), generation: 2 }]);
        let loaded = source.bytes_loaded(&key, 2, 256, None);
        assert_eq!(loaded.actions, vec![Action::HelperOpen { key: key.clone(), generation: 2 }]);
        let opened = source.helper_opened(&key, 2, 72, 64, 64, 0, 4, 30);
        assert!(matches!(opened.actions[0], Action::HelperRender { request: 4, handle: 72, .. }));
        source.helper_frames_ok(4, 16, 64);
        source.close(&key);

        let named = "app.temp";
        source.open(named);
        source.resolved(named, 3, lottie("local/temp", false));
        source.bytes_loaded(named, 3, 128, None);
        source.helper_opened(named, 3, 73, 64, 64, 0, 2, 30);
        source.cache_put(named, 0, 2, 1, 2, 2, &raw).unwrap();
        source.close(named);
        let named_reopen = source.open(named);
        assert!(matches!(named_reopen.actions.as_slice(), [Action::ResolveName { .. }]));
    }

    #[test]
    fn resource_limit_keeps_handle_and_refused_render_reopens_cleanly() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("busy/1", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened(&key, 1, 80, 64, 64, 0, 10, 30);

        source.frames(1, &key, 0, 1, 1, 16, 16);
        let full = source.helper_frames_failed(1, FailureReason::LoadFailed, false, false);
        assert_eq!(full.replies, vec![Reply::FramesFailed { request: 1, reason: FailureReason::LoadFailed }]);
        let next = source.frames(2, &key, 1, 1, 1, 16, 16);
        assert!(matches!(next.actions[0], Action::HelperRender { request: 2, handle: 80, .. }));

        let refused = source.helper_frames_failed(2, FailureReason::InvalidReply, false, true);
        assert_eq!(refused.replies, vec![Reply::FramesFailed { request: 2, reason: FailureReason::InvalidReply }]);
        let reopen = source.frames(3, &key, 2, 1, 1, 16, 16);
        assert_eq!(reopen.actions, vec![Action::HelperOpen { key, generation: 1 }]);
    }

    #[test]
    fn a1_close_answers_active_and_queued_requests_with_helper_lost() {
        let mut source = FrameSource::with_max_in_flight(1);
        let key = source.register(lottie("a1/close", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened(&key, 1, 10, 64, 64, 0, 10, 30);

        source.frames(1, &key, 0, 1, 1, 16, 16);
        source.frames(2, &key, 1, 1, 1, 16, 16);

        let closed = source.close(&key);
        assert_eq!(
            closed.replies,
            vec![
                Reply::FramesFailed { request: 1, reason: FailureReason::HelperLost },
                Reply::FramesFailed { request: 2, reason: FailureReason::HelperLost },
            ]
        );
        assert!(source.helper_frames_ok(1, 64, 64 * 16).replies.is_empty());
    }

    #[test]
    fn a2_queued_render_with_limit_one_reopens_when_handle_is_lost() {
        let mut source = FrameSource::with_max_in_flight(1);
        let key = source.register(lottie("a2/limit1", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened(&key, 1, 10, 64, 64, 0, 10, 30);

        let r1 = source.frames(1, &key, 0, 1, 1, 16, 16);
        assert!(matches!(r1.actions.as_slice(), [Action::HelperRender { request: 1, handle: 10, .. }]));
        let r2 = source.frames(2, &key, 1, 1, 1, 16, 16);
        assert!(r2.actions.is_empty());

        let fail1 = source.helper_frames_failed(1, FailureReason::HelperLost, false, true);
        assert_eq!(fail1.replies, vec![Reply::FramesFailed { request: 1, reason: FailureReason::HelperLost }]);
        assert_eq!(
            fail1.actions,
            vec![Action::HelperClose { handle: 10 }, Action::HelperOpen { key: key.clone(), generation: 1 }]
        );

        let reopened = source.helper_opened(&key, 1, 20, 64, 64, 0, 10, 30);
        assert!(matches!(reopened.actions.as_slice(), [Action::HelperRender { request: 2, handle: 20, .. }]));
        let ok2 = source.helper_frames_ok(2, 64, 64 * 16);
        assert_eq!(ok2.replies.len(), 1);
    }

    #[test]
    fn a4_failed_reopen_answers_all_requests_drops_bytes_and_failed_state_replies_invalid_reply() {
        let mut source = FrameSource::with_max_in_flight(1);
        let key = source.register(lottie("a4/reopen", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened(&key, 1, 10, 64, 64, 0, 10, 30);

        source.frames(1, &key, 0, 1, 1, 16, 16);
        source.frames(2, &key, 1, 1, 1, 16, 16);
        source.helper_frames_failed(1, FailureReason::HelperLost, true, true);

        let mismatch = source.helper_opened(&key, 1, 11, 64, 64, 0, 5, 30);
        assert!(mismatch.actions.contains(&Action::HelperClose { handle: 11 }));
        assert!(mismatch.actions.contains(&Action::DropBytes { key: key.clone() }));
        assert_eq!(
            mismatch.replies,
            vec![
                Reply::FramesFailed { request: 1, reason: FailureReason::InvalidReply },
                Reply::FramesFailed { request: 2, reason: FailureReason::InvalidReply },
            ]
        );
        let after_fail = source.frames(3, &key, 0, 1, 1, 16, 16);
        assert_eq!(after_fail.replies, vec![Reply::FramesFailed { request: 3, reason: FailureReason::InvalidReply }]);
    }

    #[test]
    fn a5_failed_open_keeps_open_count_so_each_open_pairs_with_one_close() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("a5/count", false)).unwrap();
        source.open(&key);
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        let failed = source.helper_open_failed(&key, 1, FailureReason::LoadFailed, false);
        assert_eq!(failed.replies, vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::LoadFailed }]);

        source.close(&key);
        let retry = source.open(&key);
        assert_eq!(retry.actions, vec![Action::LoadBytes { key: key.clone(), generation: 2 }]);
        let close_stale = source.close(&key);
        assert!(close_stale.actions.is_empty());

        let loaded = source.bytes_loaded(&key, 2, 128, None);
        assert_eq!(loaded.actions, vec![Action::HelperOpen { key: key.clone(), generation: 2 }]);
        let final_close = source.close(&key);
        assert!(final_close.actions.contains(&Action::DropBytes { key }));
    }

    #[test]
    fn a6_park_waits_for_pending_requests_and_full_cached_loop() {
        let mut source = FrameSource::with_limits(8, 16 * 1024);
        let key = source.register(lottie("a6/park", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened(&key, 1, 70, 64, 64, 0, 2, 30);

        let raw1 = vec![1u8; 16];
        source.frames_with_mode(1, &key, 0, 1, 1, 2, 2, true);
        assert!(source.park(&key).actions.is_empty());
        source.helper_frames_ok(1, 8, 16);
        source.cache_put(&key, 0, 1, 1, 2, 2, &raw1).unwrap();
        assert!(source.park(&key).actions.is_empty());

        source.frames_with_mode(2, &key, 1, 1, 1, 2, 2, true);
        source.helper_frames_ok(2, 8, 16);
        source.cache_put(&key, 1, 1, 1, 2, 2, &raw1).unwrap();
        assert_eq!(source.park(&key).actions, vec![Action::HelperClose { handle: 70 }]);
    }

    #[test]
    fn a_reader_joining_a_reopen_still_has_its_first_render_retry() {
        let mut source = FrameSource::with_max_in_flight(2);
        let key = source.register(lottie("shared/recovery", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened(&key, 1, 10, 64, 64, 0, 10, 30);
        source.frames(1, &key, 0, 1, 1, 16, 16);
        source.helper_frames_failed(1, FailureReason::HelperLost, true, true);
        assert!(source.frames(2, &key, 0, 1, 1, 32, 32).actions.is_empty());
        let reopened = source.helper_opened(&key, 1, 20, 64, 64, 0, 10, 30);
        assert_eq!(reopened.actions.len(), 2);
        let spent = source.helper_frames_failed(1, FailureReason::HelperLost, true, true);
        assert_eq!(spent.replies, [Reply::FramesFailed { request: 1, reason: FailureReason::HelperLost }]);
        let fresh = source.helper_frames_failed(2, FailureReason::HelperLost, true, true);
        assert_eq!(fresh.actions, [Action::HelperOpen { key: key.clone(), generation: 1 }]);
        assert!(fresh.replies.is_empty());
        let ready = source.helper_opened(&key, 1, 30, 64, 64, 0, 10, 30);
        assert!(matches!(ready.actions[..], [Action::HelperRender { request: 2, handle: 30, .. }]));
        assert!(matches!(source.helper_frames_ok(2, 128, 4096).replies[..], [Reply::FramesReady { request: 2, .. }]));
    }

    #[test]
    fn a7_late_failure_of_old_handle_does_not_drop_new_handle() {
        let mut source = FrameSource::with_max_in_flight(4);
        let key = source.register(lottie("a7/handle", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened(&key, 1, 10, 64, 64, 0, 10, 30);

        source.frames(1, &key, 0, 1, 1, 16, 16);
        source.frames(2, &key, 1, 1, 1, 16, 16);
        let r1_lost = source.helper_frames_failed(1, FailureReason::HelperLost, true, true);
        assert_eq!(
            r1_lost.actions,
            vec![Action::HelperClose { handle: 10 }, Action::HelperOpen { key: key.clone(), generation: 1 }]
        );
        let reopened = source.helper_opened(&key, 1, 20, 64, 64, 0, 10, 30);
        assert!(matches!(reopened.actions.as_slice(), [Action::HelperRender { request: 1, handle: 20, .. }]));

        let late_r2 = source.helper_frames_failed(2, FailureReason::HelperLost, false, true);
        assert_eq!(late_r2.replies, vec![Reply::FramesFailed { request: 2, reason: FailureReason::HelperLost }]);

        let r3 = source.frames(3, &key, 2, 1, 1, 16, 16);
        assert!(matches!(r3.actions.as_slice(), [Action::HelperRender { request: 3, handle: 20, .. }]));
    }

    #[test]
    fn a_status_retry_obtains_a_new_loader_for_the_waiting_readers() {
        let mut source = FrameSource::default();
        let key = "status.40";
        let descriptor = Descriptor { kind: SourceKind::Auto, ..lottie("emoji/40", false) };
        let resolve = source.open(key).actions;
        assert!(matches!(resolve[..], [Action::ResolveName { generation: 1, .. }]));
        for delay_ms in [200, 400] {
            let load = source.resolved(key, 1, descriptor.clone());
            assert_eq!(load.actions, [Action::LoadBytes { key: key.into(), generation: 1 }]);
            let failed = source.bytes_failed(key, 1);
            assert_eq!(failed.actions, [Action::RetryOpen { key: key.into(), generation: 1, delay_ms }]);
            assert!(source.retry_ready(key, 2).actions.is_empty());
            assert_eq!(source.retry_ready(key, 1).actions, resolve);
            assert!(source.retry_ready(key, 1).actions.is_empty());
        }
        assert!(source.open(key).actions.is_empty());
        source.frames(1, key, 0, 1, 1, 16, 16);
        source.resolved(key, 1, descriptor);
        source.bytes_loaded_with_kind(key, 1, 128, None, Some(SourceKind::Lottie), &[], 0);
        let ready = source.helper_opened(key, 1, 10, 64, 64, 0, 10, 30);
        assert!(matches!(ready.actions[..], [Action::HelperRender { request: 1, .. }]));
        assert!(source.close(key).actions.is_empty());
        assert!(matches!(source.helper_frames_ok(1, 64, 1024).replies[..], [Reply::FramesReady { .. }]));
        assert!(source.close(key).actions.contains(&Action::HelperClose { handle: 10 }));
    }

    #[test]
    fn named_picture_restarts_from_resolve_after_failed_open_even_before_all_closes() {
        let mut source = FrameSource::default();
        assert!(matches!(source.open("app.x").actions.as_slice(), [Action::ResolveName { .. }]));
        assert!(source.open("app.x").actions.is_empty());
        source.resolved("app.x", 1, lottie("app/x", true));
        source.bytes_loaded("app.x", 1, 128, None);
        let failed = source.helper_open_failed("app.x", 1, FailureReason::HelperLost, false);
        assert!(matches!(failed.replies.as_slice(), [Reply::OpenFailed { .. }]));

        assert!(source.close("app.x").actions.is_empty());
        let again = source.open("app.x");
        assert!(matches!(again.actions.as_slice(), [Action::ResolveName { generation: 2, .. }]), "{:?}", again.actions);
        assert!(source.close("app.x").actions.is_empty());

        source.resolved("app.x", 2, lottie("app/x", true));
        source.bytes_loaded("app.x", 2, 128, None);
        let opened = source.helper_opened("app.x", 2, 7, 64, 64, 0, 10, 30);
        assert_eq!(opened.replies.len(), 1);
        let closed = source.close("app.x");
        assert!(closed.actions.contains(&Action::HelperClose { handle: 7 }), "{:?}", closed.actions);
    }

    #[test]
    fn named_picture_is_released_after_failed_resolve_and_close() {
        let mut source = FrameSource::default();
        source.open("app.x");
        source.resolve_failed("app.x", 1, FailureReason::UnknownKey);
        source.close("app.x");
        source.open("app.x");
        source.resolved("app.x", 2, lottie("app/x", true));
        source.bytes_loaded("app.x", 2, 128, None);
        source.helper_opened("app.x", 2, 7, 64, 64, 0, 10, 30);
        let closed = source.close("app.x");
        assert!(closed.actions.contains(&Action::HelperClose { handle: 7 }), "{:?}", closed.actions);
    }

    #[test]
    fn frames_asked_while_opening_wait_then_render_validate_or_fail() {
        let mut source = FrameSource::default();
        source.open("app.x");
        source.resolved("app.x", 1, lottie("app/x", true));
        source.bytes_loaded("app.x", 1, 128, None);
        source.helper_opened("app.x", 1, 7, 64, 64, 0, 10, 30);
        source.close("app.x");

        source.open("app.x");
        let asked = source.frames(1, "app.x", 0, 1, 1, 16, 16);
        assert!(asked.replies.is_empty(), "{:?}", asked.replies);
        let bad_bounds = source.frames(2, "app.x", 99, 1, 1, 16, 16);
        assert!(bad_bounds.replies.is_empty(), "{:?}", bad_bounds.replies);

        source.resolved("app.x", 2, lottie("app/x", true));
        source.bytes_loaded("app.x", 2, 128, None);
        let opened = source.helper_opened("app.x", 2, 8, 64, 64, 0, 10, 30);
        assert!(opened.actions.iter().any(|a| matches!(a, Action::HelperRender { request: 1, handle: 8, .. })), "{:?}", opened.actions);
        assert!(opened.replies.contains(&Reply::FramesFailed { request: 2, reason: FailureReason::InvalidRequest }), "{:?}", opened.replies);
        assert_eq!(source.helper_frames_ok(1, 64, 64 * 16).replies.len(), 1);
        source.close("app.x");

        let k2 = source.register(lottie("pending/fail", false)).unwrap();
        source.open(&k2);
        assert!(source.frames(3, &k2, 0, 1, 1, 16, 16).replies.is_empty());
        let failed = source.bytes_failed(&k2, 3);
        assert!(failed.replies.contains(&Reply::FramesFailed { request: 3, reason: FailureReason::LoadFailed }), "{:?}", failed.replies);
        source.close(&k2);

        let k3 = source.register(lottie("pending/close", false)).unwrap();
        source.open(&k3);
        assert!(source.frames(4, &k3, 0, 1, 1, 16, 16).replies.is_empty());
        let closed = source.close(&k3);
        assert!(closed.replies.contains(&Reply::FramesFailed { request: 4, reason: FailureReason::HelperLost }), "{:?}", closed.replies);

        let k4 = source.register(lottie("pending/cap", false)).unwrap();
        source.open(&k4);
        for id in 100 .. (100 + MAXIMUM_PENDING_REQUESTS as u64) {
            assert!(source.frames(id, &k4, 0, 1, 1, 16, 16).replies.is_empty());
        }
        let overflow = source.frames(100 + MAXIMUM_PENDING_REQUESTS as u64, &k4, 0, 1, 1, 16, 16);
        assert_eq!(overflow.replies, vec![Reply::FramesFailed { request: 100 + MAXIMUM_PENDING_REQUESTS as u64, reason: FailureReason::InvalidRequest }]);
        assert_eq!(source.close(&k4).replies.len(), MAXIMUM_PENDING_REQUESTS);
    }

    #[test]
    fn open_keys_are_not_evicted_by_other_open_keys_while_closed_keys_are() {
        let mut source = FrameSource::with_limits(8, 1900);
        let ka = source.register(lottie("over/a", false)).unwrap();
        let kb = source.register(lottie("over/b", false)).unwrap();
        let kc = source.register(lottie("over/c", false)).unwrap();
        for (idx, key) in [(&ka), (&kb), (&kc)].into_iter().enumerate() {
            let generation = (idx + 1) as u64;
            source.open(key);
            source.bytes_loaded(key, generation, 128, None);
            source.helper_opened(key, generation, 10 + idx as i64, 64, 64, 0, 1, 30);
        }
        let make_frame = |seed: u8| -> Vec<u8> {
            (0..512).map(|i| seed.wrapping_mul(53).wrapping_add(((i * 97) ^ (i >> 2)) as u8)).collect()
        };
        let fa = make_frame(1);
        let fb = make_frame(2);
        let fc = make_frame(3);
        source.cache_put(&ka, 0, 1, 1, 16, 8, &fa).unwrap();
        source.cache_put(&kb, 0, 1, 1, 16, 8, &fb).unwrap();
        assert!(source.cache_get(&ka, 0, 1, 1, 16, 8).is_some());
        assert!(source.cache_get(&kb, 0, 1, 1, 16, 8).is_some());
        assert!(source.cache_used_bytes() > 1100);

        source.cache_put(&kc, 0, 1, 1, 16, 8, &fc).unwrap();
        assert!(source.cache_get(&ka, 0, 1, 1, 16, 8).is_some());
        assert!(source.cache_get(&kb, 0, 1, 1, 16, 8).is_some());
        assert!(source.cache_get(&kc, 0, 1, 1, 16, 8).is_none());

        source.close(&ka);
        source.cache_put(&kc, 0, 1, 1, 16, 8, &fc).unwrap();
        assert!(source.cache_get(&kb, 0, 1, 1, 16, 8).is_some());
        assert!(source.cache_get(&kc, 0, 1, 1, 16, 8).is_some());
    }

    #[test]
    fn live_helper_render_failure_closes_old_handle_before_reopen_or_drop() {
        let mut source = FrameSource::with_max_in_flight(4);
        let key = source.register(lottie("live/close", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened(&key, 1, 10, 64, 64, 0, 10, 30);

        source.frames(1, &key, 0, 1, 1, 16, 16);
        let retried = source.helper_frames_failed(1, FailureReason::HelperLost, true, true);
        assert!(retried.actions.contains(&Action::HelperClose { handle: 10 }), "{:?}", retried.actions);
        assert!(retried.actions.contains(&Action::HelperOpen { key: key.clone(), generation: 1 }), "{:?}", retried.actions);

        source.helper_opened(&key, 1, 20, 64, 64, 0, 10, 30);
        source.helper_frames_ok(1, 64, 64 * 16);
        source.frames(2, &key, 1, 1, 1, 16, 16);
        let dropped = source.helper_frames_failed(2, FailureReason::InvalidReply, false, true);
        assert!(dropped.actions.contains(&Action::HelperClose { handle: 20 }), "{:?}", dropped.actions);
    }

    #[test]
    fn failed_open_still_counts_for_close_across_all_kinds() {
        let mut source = FrameSource::default();
        let desc_a = lottie("count/a", false);
        let key_a = source.register(desc_a).unwrap();
        source.open(&key_a);
        source.bytes_loaded(&key_a, 1, 128, None);
        source.helper_opened(&key_a, 1, 7, 64, 64, 0, 10, 30);
        source.unregister(&key_a);

        let b_fail = source.open(&key_a);
        assert_eq!(b_fail.replies, vec![Reply::OpenFailed { key: key_a.clone(), reason: FailureReason::UnknownKey }]);
        assert!(source.close(&key_a).actions.is_empty());
        assert!(matches!(source.frames(1, &key_a, 0, 1, 1, 16, 16).actions.as_slice(), [Action::HelperRender { request: 1, handle: 7, .. }]));
        source.helper_frames_ok(1, 64, 64 * 16);
        assert!(source.close(&key_a).actions.contains(&Action::HelperClose { handle: 7 }));

        let desc_c = lottie("count/c", false);
        let key_c = crate::key::key_for_canonical(&desc_c.canonicalize().unwrap());
        assert_eq!(source.open(&key_c).replies, vec![Reply::OpenFailed { key: key_c.clone(), reason: FailureReason::UnknownKey }]);
        assert_eq!(source.register(desc_c).unwrap(), key_c);
        assert!(matches!(source.open(&key_c).actions.as_slice(), [Action::LoadBytes { .. }]));
        source.bytes_loaded(&key_c, 2, 128, None);
        source.helper_opened(&key_c, 2, 8, 64, 64, 0, 10, 30);
        assert!(source.close(&key_c).actions.is_empty());
        assert!(matches!(source.frames(2, &key_c, 0, 1, 1, 16, 16).actions.as_slice(), [Action::HelperRender { request: 2, handle: 8, .. }]));
        source.helper_frames_ok(2, 64, 64 * 16);
        assert!(source.close(&key_c).actions.contains(&Action::HelperClose { handle: 8 }));

        for (kind, id, gen_id, handle) in [
            (SourceKind::VideoWebm, "count/webm", 3u64, 30i64),
            (SourceKind::StillImage, "count/still", 4u64, 40i64),
        ] {
            let mut desc = lottie(id, false);
            desc.kind = kind;
            let key = source.register(desc).unwrap();
            source.open(&key);
            source.bytes_loaded_with_kind(&key, gen_id, 256, None, Some(kind), &[], 0);
            source.helper_opened_media(&key, gen_id, handle, 64, 64, 0, Some(1), 30);
            source.unregister(&key);
            assert_eq!(source.open(&key).replies, vec![Reply::OpenFailed { key: key.clone(), reason: FailureReason::UnknownKey }]);
            assert!(source.close(&key).actions.is_empty());
            assert!(source.close(&key).actions.contains(&Action::HelperClose { handle }));
        }
    }

    #[test]
    fn webm_and_still_preserve_open_cache_and_reopen_on_helper_death() {
        let mut source = FrameSource::with_limits(8, 1900);
        let mut d_webm = lottie("media/webm", false);
        d_webm.kind = SourceKind::VideoWebm;
        let mut d_still = lottie("media/still", false);
        d_still.kind = SourceKind::StillImage;
        let mut d_extra = lottie("media/extra", false);
        d_extra.kind = SourceKind::VideoWebm;

        let kw = source.register(d_webm).unwrap();
        let ks = source.register(d_still).unwrap();
        let ke = source.register(d_extra).unwrap();

        source.open(&kw);
        source.bytes_loaded_with_kind(&kw, 1, 256, None, Some(SourceKind::VideoWebm), &[], 0);
        source.helper_opened_media(&kw, 1, 100, 64, 64, 0, None, 30);

        source.open(&ks);
        source.bytes_loaded_with_kind(&ks, 2, 256, None, Some(SourceKind::StillImage), &[], 0);
        source.helper_opened_media(&ks, 2, 200, 64, 64, 0, Some(1), 1);

        source.open(&ke);
        source.bytes_loaded_with_kind(&ke, 3, 256, None, Some(SourceKind::VideoWebm), &[], 0);
        source.helper_opened_media(&ke, 3, 300, 64, 64, 0, None, 30);

        let make_frame = |seed: u8| -> Vec<u8> {
            (0..512).map(|i| seed.wrapping_mul(61).wrapping_add(((i * 89) ^ (i >> 2)) as u8)).collect()
        };
        source.cache_put(&kw, 0, 1, 1, 16, 8, &make_frame(1)).unwrap();
        source.cache_put(&ks, 0, 1, 1, 16, 8, &make_frame(2)).unwrap();
        source.cache_put(&ke, 0, 1, 1, 16, 8, &make_frame(3)).unwrap();
        assert!(source.cache_get(&kw, 0, 1, 1, 16, 8).is_some());
        assert!(source.cache_get(&ks, 0, 1, 1, 16, 8).is_some());
        assert!(source.cache_get(&ke, 0, 1, 1, 16, 8).is_none());

        source.close(&kw);
        source.cache_put(&ke, 0, 1, 1, 16, 8, &make_frame(3)).unwrap();
        assert!(source.cache_get(&ks, 0, 1, 1, 16, 8).is_some());
        assert!(source.cache_get(&ke, 0, 1, 1, 16, 8).is_some());

        source.frames(10, &ke, 0, 1, 1, 16, 8);
        let reopen_w = source.helper_frames_failed(10, FailureReason::HelperLost, true, true);
        assert!(reopen_w.actions.contains(&Action::HelperClose { handle: 300 }));
        assert!(reopen_w.actions.contains(&Action::HelperOpen { key: ke.clone(), generation: 3 }));
        let resumed_w = source.helper_opened_media(&ke, 3, 301, 64, 64, 0, None, 30);
        assert!(matches!(resumed_w.actions.as_slice(), [Action::HelperRender { request: 10, handle: 301, .. }]));
        assert_eq!(source.helper_frames_ok_media(10, 64, 512, 1, Some(4), false).replies.len(), 1);

        source.frames(11, &ks, 0, 1, 1, 16, 8);
        let reopen_s = source.helper_frames_failed(11, FailureReason::HelperLost, true, true);
        assert!(reopen_s.actions.contains(&Action::HelperClose { handle: 200 }));
        assert!(reopen_s.actions.contains(&Action::HelperOpen { key: ks.clone(), generation: 2 }));
        let resumed_s = source.helper_opened_media(&ks, 2, 201, 64, 64, 0, Some(1), 1);
        assert!(matches!(resumed_s.actions.as_slice(), [Action::HelperRender { request: 11, handle: 201, .. }]));
        assert_eq!(source.helper_frames_ok_media(11, 64, 512, 1, None, true).replies.len(), 1);
    }

    #[test]
    fn park_idle_closes_open_handle_and_reopens_transparently_on_next_frames() {
        let mut source = FrameSource::default();
        let key = source.register(lottie("idle/emoji", false)).unwrap();
        source.open(&key);
        source.bytes_loaded(&key, 1, 128, None);
        source.helper_opened(&key, 1, 70, 64, 64, 0, 10, 30);

        source.frames(1, &key, 0, 1, 1, 16, 16);
        assert!(source.park_idle(&key).actions.is_empty());
        source.helper_frames_ok(1, 64, 64 * 16);

        assert_eq!(source.park_idle(&key).actions, vec![Action::HelperClose { handle: 70 }]);
        assert!(source.park_idle(&key).actions.is_empty());

        let reopen = source.frames(2, &key, 0, 1, 1, 16, 16);
        assert_eq!(reopen.actions, vec![Action::HelperOpen { key: key.clone(), generation: 1 }]);
        let resumed = source.helper_opened(&key, 1, 71, 64, 64, 0, 10, 30);
        assert!(matches!(resumed.actions.as_slice(), [Action::HelperRender { request: 2, handle: 71, .. }]));
        assert_eq!(source.helper_frames_ok(2, 64, 64 * 16).replies.len(), 1);
        assert_eq!(source.close(&key).actions, vec![Action::HelperClose { handle: 71 }, Action::DropBytes { key }]);
    }

    fn load(source: &mut FrameSource, id: &str, payload: i64) -> (String, StepOutput) {
        let key = source.register(lottie(id, false)).unwrap();
        source.open(&key);
        let loaded = source.bytes_loaded_with_kind(&key, source.next_generation, 100, None, None, &[], payload);
        (key, loaded)
    }

    fn play(source: &mut FrameSource, id: &str, payload: i64, handle: i64) -> String {
        let (key, _) = load(source, id, payload);
        source.helper_opened(&key, source.next_generation, handle, 64, 64, 0, 10, 30);
        key
    }

    fn logged(out: &StepOutput) -> Vec<&str> {
        out.actions.iter().filter_map(|action| if let Action::Log { text } = action { Some(text.as_str()) } else { None }).collect()
    }

    #[test]
    fn slow_renders_block_the_file_under_every_key_until_the_time_passes() {
        let mut source = FrameSource::default();
        source.advance(100.0);
        let key = play(&mut source, "slow/1", 7, 10);
        for (request, text) in [
            (1, "animation 7 slow render 600 ms for 1 frames (1)"),
            (2, "animation 7 slow render 600 ms for 1 frames (2)"),
            (3, "animation 7 blocked for 15 s after 3 failures, last: slow render 600 ms for 1 frames"),
        ] {
            source.frames(request, &key, 0, 1, 1, 16, 16);
            let slow = source.helper_frames_ok_timed(request, 64, 1024, 0.6);
            assert_eq!(logged(&slow), [text]);
            assert!(matches!(slow.replies[..], [Reply::FramesReady { .. }]));
        }
        source.advance(114.9);
        assert_eq!(source.block(7), (true, false));
        let refused = source.frames(4, &key, 0, 1, 1, 16, 16);
        assert_eq!(refused.actions, [Action::HelperClose { handle: 10 }]);
        assert_eq!(refused.replies, [Reply::FramesFailed { request: 4, reason: FailureReason::HelperLost }]);
        let (other, blocked) = load(&mut source, "slow/2", 7);
        assert_eq!(blocked.actions, [Action::DropBytes { key: other.clone() }]);
        assert_eq!(blocked.replies, [Reply::OpenFailed { key: other, reason: FailureReason::HelperLost }]);
        source.advance(115.0);
        assert_eq!(source.block(7), (false, false));
        let again = source.frames(5, &key, 0, 1, 1, 16, 16);
        assert_eq!(again.actions, [Action::HelperOpen { key, generation: 1 }]);
    }

    #[test]
    fn a_blamed_file_never_opens_again_and_its_late_handle_is_closed() {
        let mut source = FrameSource::default();
        let (late, opening) = load(&mut source, "fatal/1", 7);
        assert_eq!(opening.actions, [Action::HelperOpen { key: late.clone(), generation: 1 }]);
        let blamed = source.blame(3, 7, 1, "drawing it");
        assert_eq!(logged(&blamed), ["animation 7 disabled for this session after attributed service failure while drawing it"]);
        assert_eq!(source.block(7), (true, true));
        let opened = source.helper_opened(&late, 1, 10, 64, 64, 0, 10, 30);
        assert_eq!(opened.actions, [Action::DropBytes { key: late.clone() }, Action::HelperClose { handle: 10 }]);
        assert_eq!(opened.replies, [Reply::OpenFailed { key: late, reason: FailureReason::LoadFailed }]);
        source.advance(1e9);
        let (again, blocked) = load(&mut source, "fatal/2", 7);
        assert_eq!(blocked.replies, [Reply::OpenFailed { key: again, reason: FailureReason::LoadFailed }]);
        let (fine, allowed) = load(&mut source, "fine", 8);
        assert_eq!(allowed.actions, [Action::HelperOpen { key: fine, generation: 3 }]);
        let video = source.register(Descriptor { kind: SourceKind::VideoWebm, ..lottie("video", false) }).unwrap();
        source.open(&video);
        let video_open = source.bytes_loaded_with_kind(&video, 4, 100, None, None, &[], 7);
        assert_eq!(video_open.actions, [Action::HelperOpen { key: video, generation: 4 }]);
    }

    #[test]
    fn a_refused_file_gives_its_place_to_the_next_one() {
        let mut source = FrameSource::with_max_in_flight(1);
        let (first, _) = load(&mut source, "first", 1);
        let (bad, waiting) = load(&mut source, "bad", 7);
        assert!(waiting.actions.is_empty());
        let (next, _) = load(&mut source, "next", 2);
        source.blame(5, 7, 1, "opening it");
        let out = source.helper_open_refused(&first, 1, 3, &[]);
        assert_eq!(
            out.actions,
            [
                Action::DropBytes { key: first.clone() },
                Action::DropBytes { key: bad.clone() },
                Action::HelperOpen { key: next, generation: 3 },
            ]
        );
        assert_eq!(
            out.replies,
            [
                Reply::OpenFailed { key: first, reason: FailureReason::HelperLost },
                Reply::OpenFailed { key: bad, reason: FailureReason::LoadFailed },
            ]
        );
    }

    #[test]
    fn only_a_refusal_that_is_the_first_answer_after_an_open_counts() {
        let refused = ["animation 7 render refused after open (1)"];
        for (error, expected) in [(11, &refused[..]), (12, &refused), (13, &[]), (14, &refused), (15, &refused), (1, &[]), (4, &[]), (6, &[])] {
            let mut source = FrameSource::default();
            let key = play(&mut source, "fresh", 7, 10);
            source.frames(1, &key, 0, 1, 1, 16, 16);
            source.frames(2, &key, 1, 1, 1, 32, 32);
            let dead: &[i64] = if error == 11 { &[10] } else { &[] };
            assert_eq!(logged(&source.helper_frames_refused(1, error, error != 11, dead)), expected, "{error}");
            assert!(logged(&source.helper_frames_refused(2, 15, true, &[])).is_empty(), "{error}");
        }
        let mut source = FrameSource::default();
        let key = play(&mut source, "fresh", 7, 10);
        for (request, refusal) in [(1, None), (2, Some(15))] {
            source.frames(request, &key, 0, 1, 1, 16, 16);
            let out = match refusal {
                None => source.helper_frames_ok_timed(request, 64, 1024, 0.01),
                Some(error) => source.helper_frames_refused(request, error, true, &[]),
            };
            assert!(logged(&out).is_empty());
        }
    }

    #[test]
    fn a_clean_loop_forgives_a_strike_and_a_slow_one_does_not() {
        for (cost, count) in [(0.01, "(1)"), (0.6, "after 3 failures")] {
            let mut source = FrameSource::default();
            source.advance(100.0);
            let key = play(&mut source, "loop", 7, 10);
            source.frames(1, &key, 0, 1, 1, 32, 32);
            assert_eq!(logged(&source.helper_frames_refused(1, 15, true, &[])), ["animation 7 render refused after open (1)"]);
            source.advance(101.0);
            for (request, first, frames, cost) in [(2, 0, 4, 0.01), (3, 4, 4, cost), (4, 8, 2, 0.01), (5, 0, 1, 0.01)] {
                source.frames(request, &key, first, frames, 1, 16, 16);
                if request == 2 {
                    source.helper_opened(&key, 1, 11, 64, 64, 0, 10, 30);
                }
                source.helper_frames_ok_timed(request, 64, frames * 1024, cost * frames as f64);
            }
            let text = source.policy.record_failure(7, "slow", None, 102.0);
            assert!(text.contains(count), "{text}");
        }
    }

    #[test]
    fn a_clean_loop_forgives_a_strike_when_the_animation_is_parked() {
        let mut source = FrameSource::default();
        source.advance(100.0);
        let key = play(&mut source, "parked", 7, 10);
        source.policy.record_failure(7, "slow", None, 100.0);
        source.advance(101.0);
        for (request, first, frames) in [(1, 0, 4), (2, 4, 4), (3, 8, 2)] {
            source.frames(request, &key, first, frames, 1, 16, 16);
            source.helper_frames_ok_timed(request, 64, frames * 1024, 0.01);
        }
        assert_eq!(source.policy.failure_count(7, 101.0), 1);
        source.park(&key);
        assert_eq!(source.policy.failure_count(7, 101.0), 0);
    }

    #[test]
    fn a_file_that_changed_its_size_is_counted_before_the_next_one_opens() {
        let mut source = FrameSource::with_max_in_flight(1);
        source.advance(100.0);
        let key = play(&mut source, "changed/1", 7, 10);
        source.policy.record_failure(7, "slow", None, 100.0);
        source.policy.record_failure(7, "slow", None, 100.0);
        source.park_idle(&key);
        assert_eq!(source.frames(1, &key, 0, 1, 1, 16, 16).actions, [Action::HelperOpen { key: key.clone(), generation: 1 }]);
        let (other, waiting) = load(&mut source, "changed/2", 7);
        assert!(waiting.actions.is_empty());
        let out = source.helper_opened(&key, 1, 11, 32, 64, 0, 10, 30);
        assert_eq!(logged(&out), ["animation 7 blocked for 15 s after 3 failures, last: reopened with other timing"]);
        assert_eq!(
            out.replies,
            [
                Reply::FramesFailed { request: 1, reason: FailureReason::InvalidReply },
                Reply::OpenFailed { key: other, reason: FailureReason::HelperLost },
            ]
        );
    }

    #[test]
    fn past_the_limit_of_remembered_culprits_every_file_is_refused() {
        let mut source = FrameSource::default();
        for payload in 0..4096 {
            source.blame(3, payload, 1, "opening it");
        }
        assert_eq!(source.block(-1), (false, false));
        source.blame(3, 0, 1, "opening it");
        assert_eq!(source.block(-1), (false, false));
        source.blame(3, 5000, 1, "opening it");
        assert_eq!(source.block(-1), (true, true));
    }
}
