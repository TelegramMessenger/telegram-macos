use crate::channel::ChannelEnd;
use crate::manifest::Manifest;
use crate::policy::{
    CallTarget, Decision, DenyReason, MAX_PENDING_CALLS, MAX_SUBSCRIPTIONS, Policy, ReadTarget,
    RequestKind, convert_store_value,
};
use crate::wire::{Fields, Frame, Message, with_fields};
use loom_strings::characters;
use std::collections::{BTreeSet, VecDeque};
use telegram_script_arguments::{Parameter, Value as ScriptValue};

pub const MAX_LOG: usize = 64;
pub const MAX_LOG_TEXT_CHARACTERS: usize = 512;
pub const MAX_PROBES: usize = 4;

#[derive(Clone, Debug)]
pub struct ReadEntry {
    pub name: String,
    pub permission: String,
    pub parameters: Vec<Parameter>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WriteEntry {
    pub name: String,
    pub accepted_permissions: Vec<String>,
}

#[derive(Clone, Debug, Default)]
pub struct Catalog {
    pub reads: Vec<ReadEntry>,
    pub writes: Vec<WriteEntry>,
}

pub trait TargetLookup {
    fn read_target(&self, name: &str) -> Option<ReadTarget<'_>>;
    fn write_permissions(&self, name: &str) -> Option<Vec<&str>>;
    fn has_read(&self, name: &str) -> bool;
}

impl TargetLookup for Catalog {
    fn read_target(&self, name: &str) -> Option<ReadTarget<'_>> {
        let entry = self.reads.iter().find(|entry| entry.name == name)?;
        Some(ReadTarget { permission: &entry.permission, parameters: &entry.parameters })
    }

    fn write_permissions(&self, name: &str) -> Option<Vec<&str>> {
        let entry = self.writes.iter().find(|entry| entry.name == name)?;
        Some(entry.accepted_permissions.iter().map(String::as_str).collect())
    }

    fn has_read(&self, name: &str) -> bool {
        self.reads.iter().any(|entry| entry.name == name)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SessionPhase {
    Starting,
    Running,
    Ended(String),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CompileFailure {
    pub message: String,
    pub line: i64,
    pub column: i64,
}

impl CompileFailure {
    pub fn text(&self) -> String {
        if self.line > 0 {
            format!("main.loom:{}:{}: {}", self.line, self.column, self.message)
        } else {
            self.message.clone()
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ReplyErrorCode {
    RateLimited,
    PermissionDenied,
    InvalidArguments,
}

impl ReplyErrorCode {
    pub fn code(self) -> u8 {
        match self {
            Self::RateLimited => 0,
            Self::PermissionDenied => 1,
            Self::InvalidArguments => 2,
        }
    }

    pub fn api_code(self) -> &'static str {
        match self {
            Self::RateLimited => "ERR_RATE_LIMITED",
            Self::PermissionDenied => "ERR_PERMISSION_DENIED",
            Self::InvalidArguments => "ERR_INVALID_ARGUMENTS",
        }
    }

    pub fn summary(self) -> &'static str {
        match self {
            Self::RateLimited => "Per-document or per-plugin rate limit was exceeded; retry after cooldown.",
            Self::PermissionDenied => "Document trust level or granted permission category does not allow this operation.",
            Self::InvalidArguments => "One or more arguments failed type, range, identifier, or length validation.",
        }
    }

    pub fn retryable(self) -> bool {
        matches!(self, Self::RateLimited)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum SessionEffect {
    Log(String),
    Terminate,
    Stop,
    SendHello {
        app: String,
        title: String,
        width: i64,
        height: i64,
        grants: Vec<String>,
        dark: bool,
    },
    Reload,
    StartWatching,
    Compile {
        generation: u64,
        source_id: String,
    },
    SendDocument {
        version: i64,
    },
    SendDiagnostic(String),
    SendComplete(i64),
    SendTheme(bool),
    SendTap(String),
    StartRead {
        sub: i64,
        name: String,
    },
    CancelRead(i64),
    OpenChat {
        call_id: i64,
        peer: String,
        message: Option<String>,
    },
    StartWrite {
        call_id: i64,
        name: String,
    },
    CancelCall(i64),
    ReplyError {
        call_id: i64,
        code: ReplyErrorCode,
        operation: String,
    },
    DeliverProbe,
    Ended {
        cancel_reads: Vec<i64>,
        cancel_calls: Vec<i64>,
        cancel_probes: usize,
    },
}

pub struct Session {
    id: String,
    title: String,
    width: i64,
    height: i64,
    policy: Policy,
    catalog: Catalog,
    phase: SessionPhase,
    log: VecDeque<String>,
    last_diagnostic: Option<CompileFailure>,
    documents_sent: i64,
    compile_generation: u64,
    stamp: Option<String>,
    subscriptions: BTreeSet<i64>,
    calls: BTreeSet<i64>,
    pending_probes: usize,
}

fn frame_arguments<'a>(fields: &Fields<'a>) -> Vec<ScriptValue<'a>> {
    match fields.list("args") {
        Some(items) => items.map(|(_, item)| convert_store_value(item, 0)).collect(),
        None => Vec::new(),
    }
}

impl Session {
    pub fn new(manifest: &Manifest, approved: &[&str], allowed: &[&str], catalog: Catalog) -> Self {
        Self {
            id: manifest.id.clone(),
            title: manifest.title.clone(),
            width: manifest.width,
            height: manifest.height,
            policy: Policy::for_manifest(manifest, approved, allowed),
            catalog,
            phase: SessionPhase::Starting,
            log: VecDeque::new(),
            last_diagnostic: None,
            documents_sent: 0,
            compile_generation: 0,
            stamp: None,
            subscriptions: BTreeSet::new(),
            calls: BTreeSet::new(),
            pending_probes: 0,
        }
    }

    pub fn grants(&self) -> &[String] {
        self.policy.grants()
    }

    pub fn phase(&self) -> &SessionPhase {
        &self.phase
    }

    pub fn is_running(&self) -> bool {
        matches!(self.phase, SessionPhase::Running)
    }

    pub fn log(&self) -> &VecDeque<String> {
        &self.log
    }

    pub fn last_diagnostic(&self) -> Option<&CompileFailure> {
        self.last_diagnostic.as_ref()
    }

    pub fn documents_sent(&self) -> i64 {
        self.documents_sent
    }

    pub fn compile_generation(&self) -> u64 {
        self.compile_generation
    }

    pub fn subscription_count(&self) -> usize {
        self.subscriptions.len()
    }

    pub fn call_count(&self) -> usize {
        self.calls.len()
    }

    pub fn pending_probes(&self) -> usize {
        self.pending_probes
    }

    pub fn has_subscription(&self, sub: i64) -> bool {
        self.subscriptions.contains(&sub)
    }

    pub fn stamp_changed(&self, current: Option<&str>) -> bool {
        self.is_running() && self.stamp.as_deref() != current
    }

    pub fn started(&mut self, pid: i32) -> Vec<SessionEffect> {
        vec![self.record(format!("started pid {pid}"))]
    }

    pub fn channel_ended(&mut self, reason: ChannelEnd) -> Vec<SessionEffect> {
        let label = match reason {
            ChannelEnd::Closed => return Vec::new(),
            ChannelEnd::Malformed => "malformed",
            ChannelEnd::Overloaded => "overloaded",
        };
        vec![self.record(format!("channel ended: {label}")), SessionEffect::Terminate]
    }

    pub fn stop(&self) -> Vec<SessionEffect> {
        if matches!(self.phase, SessionPhase::Ended(_)) {
            return Vec::new();
        }
        vec![SessionEffect::Stop]
    }

    pub fn begin_reload(&mut self, stamp: Option<String>, source_error: Option<String>) -> Vec<SessionEffect> {
        if !self.is_running() {
            return Vec::new();
        }
        self.stamp = stamp;
        if let Some(message) = source_error {
            return self.diagnose(CompileFailure { message, line: 0, column: 0 });
        }
        self.compile_generation += 1;
        vec![SessionEffect::Compile {
            generation: self.compile_generation,
            source_id: format!("app:{}/main.loom", self.id),
        }]
    }

    pub fn finish_compile(&mut self, generation: u64, outcome: Result<(), CompileFailure>) -> Vec<SessionEffect> {
        if generation != self.compile_generation || !self.is_running() {
            return Vec::new();
        }
        match outcome {
            Ok(()) => {
                self.last_diagnostic = None;
                self.documents_sent += 1;
                vec![SessionEffect::SendDocument { version: self.documents_sent }]
            }
            Err(failure) => self.diagnose(failure),
        }
    }

    pub fn set_dark(&self, dark: bool) -> Vec<SessionEffect> {
        if matches!(self.phase, SessionPhase::Ended(_)) {
            return Vec::new();
        }
        vec![SessionEffect::SendTheme(dark)]
    }

    pub fn tap(&self, element_id: &str) -> Vec<SessionEffect> {
        if matches!(self.phase, SessionPhase::Ended(_)) {
            return Vec::new();
        }
        vec![SessionEffect::SendTap(element_id.to_owned())]
    }

    pub fn request_probe(&mut self) -> bool {
        if !self.is_running() || self.pending_probes >= MAX_PROBES {
            return false;
        }
        self.pending_probes += 1;
        true
    }

    pub fn handle_frame_object(&mut self, frame: &Frame, is_contained: bool, is_dark: bool) -> Vec<SessionEffect> {
        self.handle_frame(frame.message, frame.fields(), is_contained, is_dark)
    }

    pub fn handle_frame_bytes(
        &mut self,
        message: Message,
        fields_bytes: &[u8],
        is_contained: bool,
        is_dark: bool,
    ) -> Vec<SessionEffect> {
        with_fields(fields_bytes, |fields| self.handle_frame(message, fields, is_contained, is_dark))
    }

    pub fn handle_frame_bytes_with(
        &mut self,
        message: Message,
        fields_bytes: &[u8],
        is_contained: bool,
        is_dark: bool,
        lookup: &impl TargetLookup,
    ) -> Vec<SessionEffect> {
        with_fields(fields_bytes, |fields| {
            self.handle_frame_with(message, fields, is_contained, is_dark, lookup)
        })
    }

    pub fn handle_frame(
        &mut self,
        message: Message,
        fields: Option<Fields<'_>>,
        is_contained: bool,
        is_dark: bool,
    ) -> Vec<SessionEffect> {
        let catalog = std::mem::take(&mut self.catalog);
        let effects = self.handle_frame_with(message, fields, is_contained, is_dark, &catalog);
        self.catalog = catalog;
        effects
    }

    pub fn handle_frame_with(
        &mut self,
        message: Message,
        fields: Option<Fields<'_>>,
        is_contained: bool,
        is_dark: bool,
        lookup: &impl TargetLookup,
    ) -> Vec<SessionEffect> {
        if message.from_telegram() {
            return vec![
                self.record(format!("unexpected {} from the app", message.name())),
                SessionEffect::Terminate,
            ];
        }
        match message.name() {
            "ready" => {
                if self.phase != SessionPhase::Starting {
                    return Vec::new();
                }
                if !is_contained {
                    return vec![
                        self.record("the app is not in a protected process".to_owned()),
                        SessionEffect::Terminate,
                    ];
                }
                self.phase = SessionPhase::Running;
                vec![
                    SessionEffect::SendHello {
                        app: self.id.clone(),
                        title: self.title.clone(),
                        width: self.width,
                        height: self.height,
                        grants: self.policy.grants().to_vec(),
                        dark: is_dark,
                    },
                    SessionEffect::Reload,
                    SessionEffect::StartWatching,
                ]
            }
            "subscribe" => match fields {
                Some(fields) => self.handle_subscribe(&fields, lookup),
                None => Vec::new(),
            },
            "unsubscribe" => {
                let Some(sub) = fields.and_then(|f| f.int("sub")) else {
                    return Vec::new();
                };
                if self.subscriptions.remove(&sub) {
                    vec![SessionEffect::CancelRead(sub)]
                } else {
                    Vec::new()
                }
            }
            "call" => match fields {
                Some(fields) => self.handle_call(&fields, lookup),
                None => Vec::new(),
            },
            "cancel" => {
                let Some(call_id) = fields.and_then(|f| f.int("call")) else {
                    return Vec::new();
                };
                if self.calls.remove(&call_id) {
                    vec![SessionEffect::CancelCall(call_id)]
                } else {
                    Vec::new()
                }
            }
            "probeResult" => {
                if self.pending_probes == 0 {
                    return Vec::new();
                }
                self.pending_probes -= 1;
                vec![SessionEffect::DeliverProbe]
            }
            "log" => {
                let Some(text) = fields.and_then(|f| f.string("text")) else {
                    return Vec::new();
                };
                let truncated: String = characters(text).take(MAX_LOG_TEXT_CHARACTERS).collect();
                vec![self.record(format!("app: {truncated}"))]
            }
            _ => Vec::new(),
        }
    }

    pub fn emit_failed(&mut self, sub: i64) -> Vec<SessionEffect> {
        let mut effects = vec![self.record("dropped a read result that is too large".to_owned())];
        if self.subscriptions.remove(&sub) {
            effects.push(SessionEffect::CancelRead(sub));
            effects.push(SessionEffect::SendComplete(sub));
        }
        effects
    }

    pub fn complete_subscription(&mut self, sub: i64) -> Vec<SessionEffect> {
        if self.subscriptions.remove(&sub) {
            vec![SessionEffect::CancelRead(sub), SessionEffect::SendComplete(sub)]
        } else {
            Vec::new()
        }
    }

    pub fn finish_call(&mut self, call_id: i64) -> bool {
        self.calls.remove(&call_id)
    }

    pub fn end(&mut self, reason: &str) -> Vec<SessionEffect> {
        if matches!(self.phase, SessionPhase::Ended(_)) {
            return Vec::new();
        }
        self.phase = SessionPhase::Ended(reason.to_owned());
        let cancel_reads = std::mem::take(&mut self.subscriptions).into_iter().collect();
        let cancel_calls = std::mem::take(&mut self.calls).into_iter().collect();
        let cancel_probes = std::mem::take(&mut self.pending_probes);
        vec![
            self.record(reason.to_owned()),
            SessionEffect::Ended { cancel_reads, cancel_calls, cancel_probes },
        ]
    }

    fn handle_subscribe(&mut self, fields: &Fields<'_>, lookup: &impl TargetLookup) -> Vec<SessionEffect> {
        if !self.is_running() {
            return Vec::new();
        }
        let Some(sub) = fields.int("sub") else {
            return Vec::new();
        };
        if self.subscriptions.contains(&sub) {
            return Vec::new();
        }
        let Some(name) = fields.string("name") else {
            return Vec::new();
        };
        if self.subscriptions.len() >= MAX_SUBSCRIPTIONS {
            return vec![
                self.record(format!("refused {name}: too many reads")),
                SessionEffect::SendComplete(sub),
            ];
        }
        let arguments = frame_arguments(fields);
        match self.policy.subscribe(lookup.read_target(name), Some(&arguments)) {
            Decision::Deny(reason) => vec![
                self.record(format!("refused {name}: {}", reason.as_str())),
                SessionEffect::SendComplete(sub),
            ],
            Decision::Allow(RequestKind::Read) => {
                self.subscriptions.insert(sub);
                vec![SessionEffect::StartRead { sub, name: name.to_owned() }]
            }
            Decision::Allow(_) => vec![SessionEffect::SendComplete(sub)],
        }
    }

    fn handle_call(&mut self, fields: &Fields<'_>, lookup: &impl TargetLookup) -> Vec<SessionEffect> {
        if !self.is_running() {
            return Vec::new();
        }
        let Some(call_id) = fields.int("call") else {
            return Vec::new();
        };
        let Some(name) = fields.string("name") else {
            return Vec::new();
        };
        if self.calls.contains(&call_id) || self.calls.len() >= MAX_PENDING_CALLS {
            return vec![SessionEffect::ReplyError {
                call_id,
                code: ReplyErrorCode::RateLimited,
                operation: name.to_owned(),
            }];
        }
        let arguments = frame_arguments(fields);
        let write_perms = lookup.write_permissions(name);
        let target = match write_perms.as_deref() {
            Some(accepted_permissions) => CallTarget::Write { accepted_permissions },
            None if lookup.has_read(name) => CallTarget::Read,
            None => CallTarget::Unknown,
        };
        match self.policy.call(name, target, arguments.len(), Some(&arguments)) {
            Decision::Deny(reason) => {
                let code = if reason == DenyReason::PermissionDenied {
                    ReplyErrorCode::PermissionDenied
                } else {
                    ReplyErrorCode::InvalidArguments
                };
                vec![
                    self.record(format!("refused {name}: {}", reason.as_str())),
                    SessionEffect::ReplyError { call_id, code, operation: name.to_owned() },
                ]
            }
            Decision::Allow(RequestKind::OpenChat) => {
                let peer = match arguments.first() {
                    Some(ScriptValue::Text(peer)) => (*peer).to_owned(),
                    _ => String::new(),
                };
                let message = match arguments.get(1) {
                    Some(ScriptValue::Text(message)) => Some((*message).to_owned()),
                    _ => None,
                };
                vec![SessionEffect::OpenChat { call_id, peer, message }]
            }
            Decision::Allow(RequestKind::Write) => {
                self.calls.insert(call_id);
                vec![SessionEffect::StartWrite { call_id, name: name.to_owned() }]
            }
            Decision::Allow(RequestKind::Read) => vec![SessionEffect::ReplyError {
                call_id,
                code: ReplyErrorCode::InvalidArguments,
                operation: name.to_owned(),
            }],
        }
    }

    fn diagnose(&mut self, failure: CompileFailure) -> Vec<SessionEffect> {
        let text = failure.text();
        self.last_diagnostic = Some(failure);
        vec![self.record(text.clone()), SessionEffect::SendDiagnostic(text)]
    }

    fn record(&mut self, text: String) -> SessionEffect {
        if self.log.len() >= MAX_LOG {
            self.log.pop_front();
        }
        self.log.push_back(text.clone());
        SessionEffect::Log(text)
    }
}

fn push_varint(out: &mut Vec<u8>, mut value: u64) {
    while value >= 0x80 {
        out.push(value as u8 | 0x80);
        value >>= 7;
    }
    out.push(value as u8);
}

fn push_key(out: &mut Vec<u8>, key: &str) {
    push_varint(out, key.len() as u64);
    out.extend_from_slice(key.as_bytes());
}

fn push_bool(out: &mut Vec<u8>, value: bool) {
    out.push(1 + u8::from(value));
}

fn push_int(out: &mut Vec<u8>, value: i64) {
    out.push(3);
    push_varint(out, ((value << 1) ^ (value >> 63)) as u64);
}

fn push_string(out: &mut Vec<u8>, text: &str) {
    out.push(5);
    push_key(out, text);
}

impl SessionEffect {
    pub fn encode_outbound_frame(&self) -> Option<(u8, Vec<u8>)> {
        let mut out = Vec::new();
        match self {
            Self::SendHello { app, title, width, height, grants, dark } => {
                out.extend_from_slice(&[7, 6]);
                push_key(&mut out, "app");
                push_string(&mut out, app);
                push_key(&mut out, "dark");
                push_bool(&mut out, *dark);
                push_key(&mut out, "grants");
                out.push(6);
                push_varint(&mut out, grants.len() as u64);
                for grant in grants {
                    push_string(&mut out, grant);
                }
                push_key(&mut out, "height");
                push_int(&mut out, *height);
                push_key(&mut out, "title");
                push_string(&mut out, title);
                push_key(&mut out, "width");
                push_int(&mut out, *width);
                Some((0, out))
            }
            Self::SendDocument { version } => {
                out.extend_from_slice(&[7, 1]);
                push_key(&mut out, "version");
                push_int(&mut out, *version);
                Some((1, out))
            }
            Self::SendDiagnostic(text) => {
                out.extend_from_slice(&[7, 1]);
                push_key(&mut out, "message");
                push_string(&mut out, text);
                Some((2, out))
            }
            Self::SendComplete(sub) => {
                out.extend_from_slice(&[7, 1]);
                push_key(&mut out, "sub");
                push_int(&mut out, *sub);
                Some((4, out))
            }
            Self::ReplyError { call_id, code, operation } => {
                out.extend_from_slice(&[7, 3]);
                push_key(&mut out, "call");
                push_int(&mut out, *call_id);
                push_key(&mut out, "ok");
                push_bool(&mut out, false);
                push_key(&mut out, "value");
                out.extend_from_slice(&[7, 5]);
                push_key(&mut out, "code");
                push_string(&mut out, code.api_code());
                push_key(&mut out, "message");
                push_string(&mut out, code.summary());
                push_key(&mut out, "ok");
                push_bool(&mut out, false);
                push_key(&mut out, "operation");
                push_string(&mut out, operation);
                push_key(&mut out, "retryable");
                push_bool(&mut out, code.retryable());
                Some((5, out))
            }
            Self::SendTheme(dark) => {
                out.extend_from_slice(&[7, 1]);
                push_key(&mut out, "dark");
                push_bool(&mut out, *dark);
                Some((6, out))
            }
            Self::SendTap(element) => {
                out.extend_from_slice(&[7, 1]);
                push_key(&mut out, "id");
                push_string(&mut out, element);
                Some((8, out))
            }
            _ => None,
        }
    }
}
