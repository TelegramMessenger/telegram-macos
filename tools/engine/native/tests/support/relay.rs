use std::{
    collections::{BTreeMap, HashMap, HashSet},
    io::{ErrorKind, Read, Write},
    net::{SocketAddr, TcpListener, TcpStream},
    sync::{
        Arc, Condvar, Mutex, MutexGuard,
        atomic::{AtomicBool, AtomicIsize, AtomicUsize, Ordering},
        mpsc::{Sender, channel},
    },
    thread,
    time::{Duration, Instant},
};

use mtproto_core::transport::accept_for;
use rustls::{
    ClientConfig, RootCertStore, ServerConfig, ServerConnection, StreamOwned,
    pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer},
};

pub const NAME: &str = "relay.web.test";
pub const CERTIFICATE: &[u8] = include_bytes!("../../../engine/crates/mtproto-testserver/src/web_front/cert.der");
const PRIVATE_KEY: &[u8] = include_bytes!("../../../engine/crates/mtproto-testserver/src/web_front/key.der");
const BOOTSTRAP: &str = "bootstrap-token-bootstrap-token-bootstrap-0";
const CREDIT: usize = 4 << 20;
const POLL: Duration = Duration::from_millis(400);

pub fn trusting(certificate: Option<&[u8]>) -> Arc<ClientConfig> {
    let mut roots = RootCertStore::empty();
    if let Some(certificate) = certificate {
        roots.add(CertificateDer::from(certificate.to_vec())).unwrap();
    }
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    Arc::new(ClientConfig::builder_with_provider(provider).with_safe_default_protocol_versions().unwrap().with_root_certificates(roots).with_no_client_auth())
}

#[derive(Default)]
pub struct Switches {
    pub silent: AtomicBool,
    pub deaf: AtomicUsize,
    pub lost_answers: AtomicIsize,
    pub busy_answers: AtomicIsize,
    pub cut: AtomicUsize,
}

#[derive(Default, Debug, Clone)]
pub struct Stats {
    pub pages: usize,
    pub sessions: usize,
    pub deleted: usize,
    pub sockets: usize,
    pub polls: usize,
    pub repeats: usize,
    pub opened: usize,
    pub closed: usize,
    pub violations: Vec<String>,
}

struct Shared {
    mode: &'static str,
    base: String,
    capability: String,
    backend: SocketAddr,
    sessions: Mutex<HashMap<String, Arc<Session>>>,
    stats: Mutex<Stats>,
    stop: AtomicBool,
}

pub struct TestRelay {
    pub address: SocketAddr,
    pub switches: Arc<Switches>,
    shared: Arc<Shared>,
}

impl TestRelay {
    pub fn start(mode: &'static str, base: &str, capability: &str, backend: SocketAddr) -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        listener.set_nonblocking(true).unwrap();
        let address = listener.local_addr().unwrap();
        let provider = Arc::new(rustls::crypto::ring::default_provider());
        let mut config = ServerConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()
            .unwrap()
            .with_no_client_auth()
            .with_single_cert(vec![CertificateDer::from(CERTIFICATE.to_vec())], PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(PRIVATE_KEY.to_vec())))
            .unwrap();
        config.alpn_protocols = vec![b"h2".to_vec(), b"http/1.1".to_vec()];
        let (config, switches) = (Arc::new(config), Arc::new(Switches::default()));
        let shared = Arc::new(Shared {
            mode,
            base: base.into(),
            capability: capability.into(),
            backend,
            sessions: Mutex::default(),
            stats: Mutex::default(),
            stop: AtomicBool::new(false),
        });
        let (accepting, faults) = (shared.clone(), switches.clone());
        thread::spawn(move || {
            while !accepting.stop.load(Ordering::Relaxed) {
                let Ok((socket, _)) = listener.accept() else {
                    thread::sleep(Duration::from_millis(2));
                    continue;
                };
                socket.set_nonblocking(false).unwrap();
                let _ = socket.set_nodelay(true);
                let (shared, faults, config) = (accepting.clone(), faults.clone(), config.clone());
                thread::spawn(move || {
                    let (generation, hearing) = (faults.cut.load(Ordering::Relaxed), faults.deaf.load(Ordering::Relaxed));
                    let mut visit = Visit { stream: StreamOwned::new(ServerConnection::new(config).unwrap(), socket), input: Vec::new(), shared, faults, generation, hearing };
                    while visit.serve().is_some() {}
                });
            }
        });
        Self { address, switches, shared }
    }

    pub fn stats(&self) -> Stats {
        lock(&self.shared.stats).clone()
    }

    pub fn forget_sessions(&self) {
        for (_, session) in lock(&self.shared.sessions).drain() {
            session.end();
        }
        self.cut();
    }

    pub fn cut(&self) {
        self.switches.cut.fetch_add(1, Ordering::Relaxed);
    }
}

impl Drop for TestRelay {
    fn drop(&mut self) {
        self.shared.stop.store(true, Ordering::Relaxed);
        self.forget_sessions();
    }
}

fn lock<T>(value: &Mutex<T>) -> MutexGuard<'_, T> {
    value.lock().unwrap_or_else(|error| error.into_inner())
}

fn frame(kind: u8, stream: u32, payload: &[u8]) -> Vec<u8> {
    [&(u32::from(kind) << 24 | stream).to_be_bytes()[..], &(payload.len() as u32).to_be_bytes(), payload].concat()
}

fn frames(mut body: &[u8]) -> Option<Vec<(u8, u32, Vec<u8>)>> {
    let mut found = Vec::new();
    while !body.is_empty() {
        let (head, rest) = body.split_first_chunk::<8>()?;
        let length = u32::from_be_bytes(head[4..].try_into().unwrap()) as usize;
        found.push((head[0], u32::from_be_bytes([0, head[1], head[2], head[3]]), rest.get(..length)?.to_vec()));
        body = &rest[length..];
    }
    (1..=4096).contains(&found.len()).then_some(found)
}

#[derive(Default)]
struct Lane {
    sequence: u64,
    last: Vec<u8>,
    cursor: u64,
    unread: Vec<u8>,
    pending: Vec<u8>,
}

struct Backend {
    socket: TcpStream,
    output: Sender<Vec<u8>>,
    window: usize,
    credit: usize,
}

#[derive(Default)]
struct Inner {
    lanes: BTreeMap<u32, Lane>,
    streams: HashMap<u32, Backend>,
    closed: HashSet<u32>,
    over: bool,
}

struct Session {
    has_lanes: bool,
    inner: Mutex<Inner>,
    news: Condvar,
}

impl Session {
    fn end(&self) {
        let mut inner = lock(&self.inner);
        inner.over = true;
        for backend in inner.streams.values() {
            let _ = backend.socket.shutdown(std::net::Shutdown::Both);
        }
        self.news.notify_all();
    }

    fn post(&self, inner: &mut Inner, kind: u8, stream: u32, payload: &[u8]) {
        let lane = if self.has_lanes { stream } else { 0 };
        inner.lanes.entry(lane).or_default().pending.extend(frame(kind, stream, payload));
        self.news.notify_all();
    }

    fn take(self: &Arc<Self>, shared: &Arc<Shared>, lane: u32, body: &[u8]) -> Result<(), String> {
        let frames = frames(body).ok_or("a body that is no batch of frames")?;
        for (kind, stream, payload) in frames {
            if self.has_lanes && stream != lane {
                return Err(format!("stream {stream} on lane {lane}"));
            }
            let mut inner = lock(&self.inner);
            if kind == 6 && stream == 0 {
                continue;
            }
            let (is_known, was_closed) = (inner.streams.contains_key(&stream), inner.closed.contains(&stream));
            match kind {
                1 if stream != 0 && payload.is_empty() && !is_known && !was_closed => {
                    lock(&shared.stats).opened += 1;
                    let Ok(socket) = TcpStream::connect(shared.backend) else {
                        inner.closed.insert(stream);
                        self.post(&mut inner, 3, stream, &[]);
                        continue;
                    };
                    let [mut reader, mut writer] = [(); 2].map(|()| socket.try_clone().unwrap());
                    let (output, input) = channel::<Vec<u8>>();
                    inner.streams.insert(stream, Backend { socket, output, window: CREDIT, credit: CREDIT });
                    let session = self.clone();
                    thread::spawn(move || {
                        for bytes in input {
                            let done = writer.write_all(&bytes);
                            let mut inner = lock(&session.inner);
                            let (Ok(()), Some(backend)) = (done, inner.streams.get_mut(&stream)) else { return };
                            backend.window += bytes.len();
                            session.post(&mut inner, 4, stream, &(bytes.len() as u32).to_be_bytes());
                        }
                    });
                    let session = self.clone();
                    thread::spawn(move || {
                        let mut buffer = vec![0u8; 64 << 10];
                        loop {
                            let mut inner = lock(&session.inner);
                            while inner.streams.get(&stream).is_some_and(|backend| backend.credit == 0) {
                                inner = session.news.wait(inner).unwrap();
                            }
                            let Some(most) = inner.streams.get(&stream).map(|backend| backend.credit.min(buffer.len())) else { return };
                            drop(inner);
                            let count = reader.read(&mut buffer[..most]).unwrap_or(0);
                            let mut inner = lock(&session.inner);
                            let Some(backend) = inner.streams.get_mut(&stream) else { return };
                            if count == 0 {
                                inner.streams.remove(&stream);
                                inner.closed.insert(stream);
                                return session.post(&mut inner, 3, stream, &[]);
                            }
                            backend.credit -= count;
                            session.post(&mut inner, 2, stream, &buffer[..count]);
                        }
                    });
                }
                2..=4 if was_closed => {}
                2 if is_known && !payload.is_empty() => {
                    let backend = inner.streams.get_mut(&stream).unwrap();
                    backend.window = backend.window.checked_sub(payload.len()).ok_or("more data than the window allows")?;
                    let _ = backend.output.send(payload);
                }
                3 if is_known && payload.is_empty() => {
                    lock(&shared.stats).closed += 1;
                    let _ = inner.streams.remove(&stream).unwrap().socket.shutdown(std::net::Shutdown::Both);
                    inner.closed.insert(stream);
                    self.news.notify_all();
                }
                4 if is_known && payload.len() == 4 => {
                    let backend = inner.streams.get_mut(&stream).unwrap();
                    backend.credit += u32::from_be_bytes(payload[..].try_into().unwrap()) as usize;
                    if backend.credit > CREDIT {
                        return Err("more credit than was used".into());
                    }
                    self.news.notify_all();
                }
                _ => return Err(format!("frame {kind:#x} of {} bytes on stream {stream}", payload.len())),
            }
        }
        Ok(())
    }

    fn give(&self, lane: u32, cursor: u64, wait: Duration) -> Result<(Vec<u8>, u64, bool), String> {
        let until = Instant::now() + wait;
        let mut inner = lock(&self.inner);
        loop {
            if inner.over {
                return Err("the session is over".into());
            }
            let is_closed = lane != 0 && inner.closed.contains(&lane);
            let state = inner.lanes.get_mut(&lane).ok_or("a poll of no lane")?;
            if !state.unread.is_empty() && cursor + 1 == state.cursor {
                return Ok((state.unread.clone(), state.cursor, false));
            }
            if cursor != state.cursor {
                return Err(format!("cursor {cursor} instead of {}", state.cursor));
            }
            state.unread.clear();
            if !state.pending.is_empty() {
                let mut end = 0;
                while let Some(head) = state.pending.get(end..end + 8) {
                    let next = end + 8 + u32::from_be_bytes(head[4..].try_into().unwrap()) as usize;
                    if next > 2 << 20 {
                        break;
                    }
                    end = next;
                }
                state.unread = state.pending.drain(..end).collect();
                state.cursor += 1;
                return Ok((state.unread.clone(), state.cursor, false));
            }
            let left = until.saturating_duration_since(Instant::now());
            if is_closed || left.is_zero() {
                return Ok((Vec::new(), cursor, is_closed));
            }
            inner = self.news.wait_timeout(inner, left).unwrap().0;
        }
    }
}

struct Visit {
    stream: StreamOwned<ServerConnection, TcpStream>,
    input: Vec<u8>,
    shared: Arc<Shared>,
    faults: Arc<Switches>,
    generation: usize,
    hearing: usize,
}

struct Request {
    line: String,
    fields: HashMap<String, String>,
    body: Vec<u8>,
}

fn spend(counter: &AtomicIsize) -> bool {
    counter.fetch_sub(1, Ordering::Relaxed) > 0
}

impl Visit {
    fn is_cut(&self) -> bool {
        self.faults.cut.load(Ordering::Relaxed) != self.generation
    }

    fn is_silent(&self) -> bool {
        self.faults.silent.load(Ordering::Relaxed) || self.faults.deaf.load(Ordering::Relaxed) != self.hearing
    }

    fn fill(&mut self) -> Option<bool> {
        self.stream.sock.set_read_timeout(Some(Duration::from_millis(5))).unwrap();
        if self.is_cut() {
            return None;
        }
        let mut buffer = [0u8; 64 << 10];
        match self.stream.read(&mut buffer) {
            Ok(0) => None,
            Ok(count) => {
                self.input.extend_from_slice(&buffer[..count]);
                Some(true)
            }
            Err(error) if matches!(error.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => Some(false),
            Err(_) => None,
        }
    }

    fn request(&mut self) -> Option<Request> {
        let end = loop {
            if let Some(end) = self.input.windows(4).position(|window| window == b"\r\n\r\n") {
                break end;
            }
            self.fill()?;
        };
        let text = String::from_utf8(self.input.drain(..end + 4).collect()).ok()?;
        let mut lines = text.trim_end().split("\r\n");
        let line = lines.next()?.to_owned();
        let fields: HashMap<String, String> = lines.filter_map(|line| line.split_once(": ")).map(|(name, value)| (name.to_ascii_lowercase(), value.to_owned())).collect();
        let length = fields.get("content-length").map_or(0, |length| length.parse().unwrap());
        while self.input.len() < length {
            self.fill()?;
        }
        Some(Request { line, fields, body: self.input.drain(..length).collect() })
    }

    fn answer(&mut self, status: &str, fields: &[(&str, &str)], body: &[u8]) -> Option<()> {
        let fields: String = fields.iter().map(|(name, value)| format!("{name}: {value}\r\n")).collect();
        let length = if status.starts_with("204") { String::new() } else { format!("Content-Length: {}\r\n", body.len()) };
        self.stream.write_all(&[format!("HTTP/1.1 {status}\r\nCache-Control: no-store\r\n{fields}{length}\r\n").as_bytes(), body].concat()).ok()
    }

    fn site(&mut self) -> Option<()> {
        self.answer("404 Not Found", &[("Content-Type", "text/html")], b"<h1>Nothing here</h1>")
    }

    fn violation(&mut self, text: String) -> Option<()> {
        lock(&self.shared.stats).violations.push(text);
        self.site()
    }

    fn serve(&mut self) -> Option<()> {
        let request = self.request()?;
        while self.is_silent() {
            self.fill()?;
        }
        let (shared, field) = (self.shared.clone(), |name: &str| request.fields.get(name).map_or("", String::as_str));
        if !field("host").ends_with(".web.test") || !field("cookie").is_empty() {
            return self.violation(format!("host {:?}", field("host")));
        }
        let base = &shared.base;
        if request.line == format!("GET {base}?bridge={} HTTP/1.1", shared.capability) {
            lock(&shared.stats).pages += 1;
            let page = format!(r#"<!doctype html><script nonce="bm9uY2Utbm9uY2Utbm9uY2U">const relayBase="https://{NAME}{base}",bootstrap="{BOOTSTRAP}",carrierMode="{}";</script>"#, shared.mode);
            return self.answer("200 OK", &[("Content-Type", "text/html; charset=utf-8")], page.as_bytes());
        }
        let Some(path) = request.line.split(' ').nth(1).and_then(|path| path.strip_prefix(&base[..])?.strip_prefix("api/v1/")) else { return self.site() };
        if field("origin") != format!("https://{}", field("host")) {
            return self.violation(format!("origin {:?}", field("origin")));
        }
        if path == "ws" {
            return self.socket(field("sec-websocket-key"), field("sec-websocket-protocol"));
        }
        let Some(token) = field("authorization").strip_prefix("Bearer ") else { return self.site() };
        if spend(&self.faults.busy_answers) {
            return self.answer("503 Service Unavailable", &[("Retry-After", "0")], b"");
        }
        let is_binary = field("content-type") == "application/octet-stream";
        if request.line.starts_with("POST") && path == "session" && token == BOOTSTRAP {
            if !is_binary || request.body != frame(0x10, 0, &[1]) {
                return self.violation("no HELLO".into());
            }
            let count = {
                let mut stats = lock(&shared.stats);
                stats.sessions += 1;
                stats.sessions
            };
            let (token, has_lanes) = (format!("session-{count:0>35}"), shared.mode.ends_with("-lanes"));
            let mut inner = Inner::default();
            if shared.mode != "websocket-lanes" {
                inner.lanes.insert(0, Lane::default());
            }
            lock(&shared.sessions).insert(token.clone(), Arc::new(Session { has_lanes, inner: Mutex::new(inner), news: Condvar::new() }));
            return self.answer("200 OK", &[("X-Session-Token", &token), ("X-Down-Cursor", "0"), ("X-Carrier-Mode", shared.mode)], &frame(0x11, 0, &[]));
        }
        let Some(session) = lock(&shared.sessions).get(token).cloned() else { return self.site() };
        if request.line.starts_with("DELETE") && path == "session" {
            lock(&shared.stats).deleted += 1;
            lock(&shared.sessions).remove(token);
            session.end();
            return self.answer("204 No Content", &[], b"");
        }
        let lane = if session.has_lanes { field("x-lane-id").parse().unwrap_or(u32::MAX) } else { 0 };
        if session.has_lanes == field("x-lane-id").is_empty() || shared.mode.starts_with("websocket") {
            return self.violation(format!("lane {:?} in mode {}", field("x-lane-id"), shared.mode));
        }
        lock(&shared.stats).polls += usize::from(path == "down");
        match path {
            "up" if is_binary => {
                let sequence: u64 = field("x-up-seq").parse().unwrap_or(0);
                let mut inner = lock(&session.inner);
                if request.body.first() == Some(&1) {
                    inner.lanes.entry(lane).or_default();
                }
                let Some(state) = inner.lanes.get_mut(&lane) else { return self.violation(format!("lane {lane} does not begin with OPEN")) };
                if sequence == state.sequence && request.body == state.last {
                    lock(&shared.stats).repeats += 1;
                } else if sequence != state.sequence + 1 || request.body.len() > 2 << 20 {
                    return self.violation(format!("sequence {sequence} after {}", state.sequence));
                } else {
                    (state.sequence, state.last) = (sequence, request.body.clone());
                    drop(inner);
                    if let Err(text) = session.take(&shared, lane, &request.body) {
                        return self.violation(text);
                    }
                }
                if spend(&self.faults.lost_answers) {
                    return None;
                }
                self.answer("204 No Content", &[("X-Up-Ack", &sequence.to_string())], b"")
            }
            "down" if request.body.is_empty() && field("content-type").is_empty() => match session.give(lane, field("x-down-cursor").parse().unwrap_or(u64::MAX), POLL) {
                Ok(_) if spend(&self.faults.lost_answers) => None,
                Ok((body, cursor, closed)) => {
                    let fields = [("X-Down-Cursor", &cursor.to_string()[..]), ("X-Lane-Closed", "1")];
                    self.answer(if body.is_empty() { "204 No Content" } else { "200 OK" }, &fields[..if closed { 2 } else { 1 }], &body)
                }
                Err(_) if lock(&session.inner).over => self.site(),
                Err(text) => self.violation(text),
            },
            _ => self.violation(format!("{} {is_binary}", request.line)),
        }
    }

    fn socket(&mut self, key: &str, protocol: &str) -> Option<()> {
        let shared = self.shared.clone();
        let (token, lane) = match (protocol.strip_prefix("tproxy-v1."), protocol.strip_prefix("tproxy-lane-v1.").and_then(|rest| rest.split_once('.'))) {
            (Some(token), _) if shared.mode == "websocket" => (token, 0),
            (_, Some((token, lane))) if shared.mode == "websocket-lanes" => (token, lane.parse().ok()?),
            _ => return self.violation(format!("protocol {protocol:?}")),
        };
        let Some(session) = lock(&shared.sessions).get(token).cloned() else { return self.site() };
        lock(&shared.stats).sockets += 1;
        lock(&session.inner).lanes.entry(lane).or_default();
        self.answer("101 Switching Protocols", &[("Upgrade", "websocket"), ("Connection", "Upgrade"), ("Sec-WebSocket-Accept", &accept_for(key)), ("Sec-WebSocket-Protocol", protocol)], b"")?;
        let end = self.converse(&shared, &session, lane);
        if lane == 0 {
            lock(&shared.sessions).remove(token);
            session.end();
        } else if let Some(backend) = lock(&session.inner).streams.remove(&lane) {
            lock(&shared.stats).closed += 1;
            let _ = backend.socket.shutdown(std::net::Shutdown::Both);
        }
        if let Err(text) = end {
            lock(&shared.stats).violations.push(text);
        }
        None
    }

    fn converse(&mut self, shared: &Arc<Shared>, session: &Arc<Session>, lane: u32) -> Result<(), String> {
        let (mut cursor, mut asked) = (0, Instant::now());
        loop {
            while let Some((opcode, payload)) = self.message()? {
                match opcode {
                    0x82 if !self.is_silent() => session.take(shared, lane, &payload)?,
                    0x82 | 0x8a => {}
                    0x89 if !self.is_silent() => drop(self.stream.write_all(&[&[0x8a, payload.len() as u8], &payload[..]].concat())),
                    0x89 => {}
                    _ => return Ok(()),
                }
            }
            if self.fill().is_none() {
                return Ok(());
            }
            if self.is_silent() {
                continue;
            }
            let Ok((body, next, closed)) = session.give(lane, cursor, Duration::from_millis(1)) else { return Ok(()) };
            cursor = next;
            if !body.is_empty() {
                let head = [&[0x82, 127][..], &(body.len() as u64).to_be_bytes()].concat();
                let end: &[u8] = if closed { &[0x88, 0] } else { &[] };
                if self.stream.write_all(&[&head[..], &body, end].concat()).is_err() {
                    return Ok(());
                }
            } else if closed {
                let _ = self.stream.write_all(&[0x88, 0]);
                return Ok(());
            } else if asked.elapsed() > POLL {
                asked = Instant::now();
                let _ = self.stream.write_all(&[0x89, 0]);
            }
        }
    }

    fn message(&mut self) -> Result<Option<(u8, Vec<u8>)>, String> {
        let (length, start) = match self.input[..] {
            [_, 254, a, b, ..] => (usize::from(u16::from_be_bytes([a, b])), 4),
            [_, 255, a, b, c, d, e, f, g, h, ..] => (u64::from_be_bytes([a, b, c, d, e, f, g, h]) as usize, 10),
            [_, length @ 128..=253, ..] => (usize::from(length - 128), 2),
            [_, 0..=127, ..] => return Err("an unmasked frame".into()),
            _ => return Ok(None),
        };
        if self.input.len() < start + 4 + length {
            return Ok(None);
        }
        let bytes: Vec<u8> = self.input.drain(..start + 4 + length).collect();
        let key = &bytes[start..start + 4];
        Ok(Some((bytes[0], bytes[start + 4..].iter().zip(key.iter().cycle()).map(|(byte, key)| byte ^ key).collect())))
    }
}
