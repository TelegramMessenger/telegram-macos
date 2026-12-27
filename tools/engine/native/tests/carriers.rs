#[path = "support/relay.rs"]
mod relay;

use std::{
    collections::HashMap,
    io::{Read, Write},
    net::{SocketAddr, TcpListener, TcpStream},
    sync::{
        Arc, Condvar, Mutex,
        atomic::{AtomicUsize, Ordering},
    },
    thread,
    time::{Duration, Instant},
};

use client_native::carriers::{Door, Failure, Handle, Network, Order, Pace, Sink, start};
use mtproto_core::{
    auth_key::AuthKey,
    rpc::{RequestFlags, RequestId, RpcEvent, RpcRequest, SessionRole},
    session::ServerSalt,
};
use mtproto_engine::{
    AuthKeyMaterial, DcAddress, Engine, EngineCallbacks, EngineConfig, EngineEvent, LogLevel, ProxyConfig, SessionHandle, SessionSetup, StreamHost, StreamId, StreamTarget, TransportPreference,
    WebEndpoint, unix_seconds,
};
use mtproto_testserver::{Blackhole, SERVER_SALT, ServerOptions, TestServer, WEB_FRONT_NAME, WebFront, call, random_key, sized_call};
use relay::{CERTIFICATE, NAME, TestRelay, trusting};

const MODES: [&str; 4] = ["https", "https-lanes", "websocket", "websocket-lanes"];
const CAPABILITY: &str = "MHLEY5PmW1GWqJkSrlmJpvJUiLhBH_QKy6yKg8a0JPk";
const LONG: Duration = Duration::from_secs(20);

fn pace() -> Pace {
    let [connect, greet, open, push, poll, silence, rest, steady] = [2000, 2000, 3000, 1000, 2000, 700, 50, 1000].map(Duration::from_millis);
    Pace { connect, greet, open, push, poll, silence, rest, steady }
}

fn door(base: &str) -> Door {
    Door::new(&format!("https://{NAME}{base}?bridge={CAPABILITY}")).unwrap()
}

#[derive(Clone, Default)]
struct Places(Arc<Mutex<HashMap<String, SocketAddr>>>);

impl Places {
    fn set(&self, name: &str, address: SocketAddr) {
        self.0.lock().unwrap().insert(name.into(), address);
    }

    fn network(&self) -> Network {
        let (places, config) = (self.clone(), trusting(Some(CERTIFICATE)));
        let dial = move |host: &str, _: u16, _: Instant| {
            let address = places.0.lock().unwrap().get(host).copied().ok_or(Failure::Name)?;
            TcpStream::connect(address).map_err(|_| Failure::Unreachable)
        };
        Network { trust: Arc::new(move || Some(config.clone())), dial: Arc::new(dial) }
    }
}

struct Host(Handle<Order>);

impl StreamHost for Host {
    fn open(&self, stream: StreamId, target: &StreamTarget) {
        let (stream, host, port, name) = (stream.0, target.host.clone(), target.port, target.tls_server_name.clone());
        self.0.send(if target.carrier { Order::Carry(stream) } else { Order::Open { stream, host, port, name } });
    }

    fn write(&self, stream: StreamId, bytes: &[u8]) {
        self.0.send(Order::Write(stream.0, bytes.to_vec()));
    }

    fn close(&self, stream: StreamId) {
        self.0.send(Order::Close(stream.0));
    }

    fn resume(&self, stream: StreamId) {
        self.0.send(Order::Resume(stream.0));
    }
}

struct Streams(Engine);

impl Sink for Streams {
    fn opened(&self, stream: u64) {
        self.0.stream_opened(StreamId(stream));
    }

    fn received(&self, stream: u64, bytes: &[u8]) -> bool {
        self.0.stream_received(StreamId(stream), bytes)
    }

    fn sent(&self, stream: u64, count: usize) {
        self.0.stream_sent(StreamId(stream), count);
    }

    fn closed(&self, stream: u64, failure: Option<Failure>) {
        self.0.stream_closed(StreamId(stream), failure.map(|failure| failure.name().into()));
    }
}

#[derive(Default)]
struct Answers {
    done: Mutex<Vec<u64>>,
    news: Condvar,
    log: Mutex<String>,
}

impl EngineCallbacks for Answers {
    fn on_event(&self, _: SessionHandle, event: EngineEvent) {
        if let EngineEvent::Rpc(RpcEvent::Completed { id, .. }) = event {
            self.done.lock().unwrap().push(id.0);
            self.news.notify_all();
        }
    }

    fn on_log(&self, _: LogLevel, message: &str) {
        *self.log.lock().unwrap() += &format!("{message}\n");
        if std::env::var_os("CARRIER_LOG").is_some() {
            eprintln!("{message}");
        }
    }
}

struct Client {
    engine: Engine,
    answers: Arc<Answers>,
    carriers: Handle<Order>,
    places: Places,
}

impl Client {
    fn new(places: Places) -> Self {
        let answers = Arc::new(Answers::default());
        let engine = Engine::new(EngineConfig { worker_threads: 2, ..EngineConfig::default() }, answers.clone()).unwrap();
        let carriers = start(places.network(), pace(), Arc::new(Streams(engine.clone()))).unwrap();
        engine.set_stream_host(Some(Arc::new(Host(carriers.clone()))));
        Self { engine, answers, carriers, places }
    }

    fn carry(&self, base: &str) {
        self.carriers.send(Order::Aim(Some(door(base))));
        self.carriers.send(Order::Want(true));
    }

    fn session(&self, address: SocketAddr, key: &AuthKey, proxy: Option<ProxyConfig>, role: SessionRole) -> SessionHandle {
        let now = unix_seconds();
        let mut setup = SessionSetup::new(2, role, vec![DcAddress { host: address.ip().to_string(), port: address.port(), secret: None }]);
        let salts = vec![ServerSalt { salt: SERVER_SALT, valid_since: now - 60., valid_until: now + 3600. }];
        setup.auth_key = Some(AuthKeyMaterial { key: key.clone(), salts, init_hash: None });
        setup.transport = TransportPreference::Auto;
        setup.http_port = Some(1);
        setup.proxy = proxy;
        self.engine.create_session(setup)
    }

    fn ask(&self, session: SessionHandle, id: u64, body: Vec<u8>) {
        self.engine.send(session, RpcRequest { id: RequestId(id), body, flags: RequestFlags::default(), invoke_after: None });
    }

    fn has(&self, ids: impl IntoIterator<Item = u64>, limit: Duration) -> bool {
        let (ids, until) = (Vec::from_iter(ids), Instant::now() + limit);
        let mut done = self.answers.done.lock().unwrap();
        while !ids.iter().all(|id| done.contains(id)) {
            let left = until.saturating_duration_since(Instant::now());
            if left.is_zero() {
                return false;
            }
            done = self.answers.news.wait_timeout(done, left).unwrap().0;
        }
        true
    }
}

fn web(secret: &[u8]) -> Option<ProxyConfig> {
    Some(ProxyConfig::Web { host: NAME.into(), secret: secret.to_vec() })
}

struct Setting {
    client: Client,
    backend: TestServer,
    relay: TestRelay,
    session: SessionHandle,
    key: AuthKey,
    secret: Vec<u8>,
}

fn setting(mode: &'static str, base: &str, secret: Vec<u8>) -> Setting {
    let key = random_key(77);
    let backend = TestServer::start(vec![key.clone()], ServerOptions { secret: Some(secret.clone()), ..Default::default() });
    let relay = TestRelay::start(mode, base, CAPABILITY, backend.address);
    let places = Places::default();
    places.set(NAME, relay.address);
    let client = Client::new(places);
    client.carry(base);
    let session = client.session(Blackhole::start().address, &key, web(&secret), SessionRole::Main);
    Setting { client, backend, relay, session, key, secret }
}

fn eventually(limit: Duration, mut holds: impl FnMut() -> bool) -> bool {
    let until = Instant::now() + limit;
    while Instant::now() < until {
        if holds() {
            return true;
        }
        thread::sleep(Duration::from_millis(10));
    }
    holds()
}

#[test]
fn web_proxies_carry_calls_in_every_mode() {
    let padded = [&[0xdd][..], &[0x3c; 16]].concat();
    for (mode, base, secret) in MODES.iter().zip(["/", "/my-app/", "/a/B_c/", "/"]).map(|(mode, base)| (*mode, base, if base == "/" { vec![0x5a; 16] } else { padded.clone() })) {
        let Setting { client, relay, session, key, secret, backend } = setting(mode, base, secret);
        let worker = client.session(Blackhole::start().address, &key, web(&secret), SessionRole::Worker { requires_auth_token: false });
        for id in 1..=6 {
            client.ask(if id % 2 == 0 { session } else { worker }, id, call(id as u32, &id.to_le_bytes()));
        }
        client.ask(session, 7, sized_call(6_000_000));
        client.ask(worker, 8, call(8, &vec![7; 900_000]));
        client.ask(session, 9, call(9, &vec![9; 900_000]));
        assert!(client.has(1..=9, LONG), "{mode}: {:?}", relay.stats());
        let stats = relay.stats();
        assert_eq!((stats.violations, stats.pages, stats.sessions), (vec![], 1, 1), "{mode}");
        assert!(stats.opened >= 2, "{mode}: a stream for each session");
        assert_eq!(stats.sockets, match mode { "websocket" => 1, "websocket-lanes" => stats.opened, _ => 0 }, "{mode}");
        assert!(backend.with_stats(|stats| stats.obfuscation_dc_ids.iter().all(|id| *id == 2)), "{mode}");
        client.engine.destroy_session(worker);
        assert!(eventually(LONG, || relay.stats().closed >= 1), "{mode}: closing a session closes its stream");
        client.carriers.send(Order::Want(false));
        assert!(mode == "websocket" || eventually(LONG, || relay.stats().deleted == 1), "{mode}: turning the proxy off ends the session at the relay");
        assert_eq!(relay.stats().violations, Vec::<String>::new(), "{mode}");
    }
}

#[test]
fn mtproxy_and_socks5_carry_calls_and_a_wrong_secret_carries_none() {
    let secret = |kind: &[u8], key: u8, domain: &str| [kind, &[key; 16], domain.as_bytes()].concat();
    let mtproxy = |right: Vec<u8>, given: Vec<u8>| (ServerOptions { secret: Some(right), ..Default::default() }, Some(given), true);
    let socks5 = || ServerOptions { socks5: true, ..Default::default() };
    let cases = [
        mtproxy(secret(&[], 1, ""), secret(&[], 1, "")),
        mtproxy(secret(&[0xdd], 2, ""), secret(&[0xdd], 2, "")),
        mtproxy(secret(&[0xee], 3, "www.example.com"), secret(&[0xee], 3, "www.example.com")),
        (socks5(), None, true),
        (ServerOptions { secret: Some(secret(&[0xee], 3, "www.example.com")), ..Default::default() }, Some(secret(&[0xee], 4, "www.example.com")), false),
    ];
    let (key, client) = (random_key(3), Client::new(Places::default()));
    for (id, (options, secret, works)) in (1..).zip(cases) {
        let server = TestServer::start(vec![key.clone()], options);
        let (host, port) = (server.address.ip().to_string(), server.address.port());
        let proxy = match secret {
            Some(secret) => ProxyConfig::MtProxy { host, port, secret },
            None => ProxyConfig::Socks5 { host, port, username: Some("user".into()), password: Some("right".into()) },
        };
        let session = client.session(server.address, &key, Some(proxy), SessionRole::Main);
        client.ask(session, id, call(id as u32, b"abcd"));
        assert_eq!(client.has([id], if works { LONG } else { Duration::from_secs(2) }), works, "case {id}");
        client.engine.destroy_session(session);
    }
}

#[test]
fn the_log_holds_no_credentials() {
    let secret = [&[0xdd][..], &[0x5a; 16]].concat();
    let Setting { client, relay, session, key, backend: _backend, .. } = setting("https", "/", secret.clone());
    for id in 1..=2 {
        client.ask(session, id, call(id as u32, b"abcd"));
        assert!(client.has([id], LONG));
        relay.forget_sessions();
    }
    let server = TestServer::start(vec![key], ServerOptions { socks5: true, ..Default::default() });
    let (host, port) = (server.address.ip().to_string(), server.address.port());
    let refused = [
        ProxyConfig::Socks5 { host: host.clone(), port, username: Some("sample-user".into()), password: Some("wrong".into()) },
        ProxyConfig::MtProxy { host, port, secret: [&[0xee][..], &[0x5a; 16], b"www.example.com"].concat() },
    ];
    for proxy in refused {
        client.engine.set_proxy(session, Some(proxy));
        assert!(!client.has([3], Duration::from_millis(1500)));
    }
    let log = client.answers.log.lock().unwrap().clone();
    assert!(log.matches("connection closed").count() >= 3, "{log}");
    for hidden in ["sample-user", "wrong", CAPABILITY, "session-0", "5a5a5a5a", "WlpaWlpa", "90, 90, 90"] {
        assert!(!log.contains(hidden), "{hidden} in {log}");
    }
}

#[test]
fn lost_and_busy_answers_are_asked_for_again_and_nothing_runs_twice() {
    for mode in ["https", "https-lanes"] {
        let Setting { client, relay, session, backend, .. } = setting(mode, "/", vec![0x5a; 16]);
        for id in 1..=20 {
            relay.switches.busy_answers.store(2, Ordering::Relaxed);
            relay.switches.lost_answers.store(2, Ordering::Relaxed);
            client.ask(session, id, call(id as u32, &id.to_le_bytes()));
            assert!(client.has([id], LONG), "{mode}: {id} {:?}", relay.stats());
        }
        let stats = relay.stats();
        assert_eq!((stats.violations, stats.sessions), (vec![], 1), "{mode}");
        assert!(stats.repeats > 0, "{mode}: {}", stats.repeats);
        assert!((1..=20).all(|tag| backend.executions(tag) == 1), "{mode}");
    }
}

#[test]
fn a_relay_that_forgot_the_session_gets_a_new_one() {
    for mode in MODES {
        let Setting { client, relay, session, backend: _backend, .. } = setting(mode, "/", vec![0x5a; 16]);
        for id in 1..=3 {
            client.ask(session, id, call(id as u32, b"abcd"));
            assert!(client.has([id], LONG), "{mode}: {id} {:?}", relay.stats());
            relay.forget_sessions();
        }
        assert!(relay.stats().sessions >= 3, "{mode}");
    }
}

#[test]
fn a_relay_that_comes_back_is_found_without_help() {
    for mode in ["https", "websocket"] {
        let Setting { client, relay, session, backend: _backend, .. } = setting(mode, "/", vec![0x5a; 16]);
        let closed = TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap();
        client.places.set(NAME, closed);
        relay.forget_sessions();
        client.ask(session, 1, call(1, b"abcd"));
        assert!(!client.has([1], Duration::from_millis(1500)), "{mode}");
        client.places.set(NAME, relay.address);
        assert!(client.has([1], LONG), "{mode}: {:?}", relay.stats());
    }
}

#[test]
fn a_websocket_that_went_silent_is_replaced() {
    for mode in ["websocket", "websocket-lanes"] {
        let Setting { client, relay, session, backend: _backend, .. } = setting(mode, "/", vec![0x5a; 16]);
        client.ask(session, 1, call(1, b"abcd"));
        assert!(client.has([1], LONG), "{mode}");
        let sockets = relay.stats().sockets;
        relay.switches.deaf.fetch_add(1, Ordering::Relaxed);
        client.ask(session, 2, call(2, b"abcd"));
        assert!(client.has([2], LONG), "{mode}: {:?}", relay.stats());
        assert!(relay.stats().sockets > sockets, "{mode}");
    }
}

#[test]
fn another_proxy_works_at_once_after_a_dead_one() {
    let Setting { client, relay, session, key, backend: _backend, .. } = setting("websocket", "/", vec![0x5a; 16]);
    relay.switches.silent.store(true, Ordering::Relaxed);
    client.ask(session, 1, call(1, b"abcd"));
    assert!(!client.has([1], Duration::from_millis(500)));
    let fake_tls = [&[0xee][..], &[0x33; 16], b"www.example.com"].concat();
    let datacenter = TestServer::start(vec![key.clone()], ServerOptions::default());
    let steps = [
        (Some(ServerOptions { secret: Some(fake_tls.clone()), ..Default::default() }), 2),
        (Some(ServerOptions { socks5: true, ..Default::default() }), 3),
        (None, 4),
    ];
    for (options, id) in steps {
        let server = options.map(|options| TestServer::start(vec![key.clone()], options));
        let place = server.as_ref().map(|server| (server.address.ip().to_string(), server.address.port()));
        let proxy = place.map(|(host, port)| match id {
            2 => ProxyConfig::MtProxy { host, port, secret: fake_tls.clone() },
            _ => ProxyConfig::Socks5 { host, port, username: Some("user".into()), password: Some("right".into()) },
        });
        client.engine.set_addresses(session, vec![DcAddress { host: datacenter.address.ip().to_string(), port: datacenter.address.port(), secret: None }]);
        client.engine.set_proxy(session, proxy);
        client.carriers.send(Order::Aim(None));
        client.ask(session, id, call(id as u32, b"abcd"));
        assert!(client.has([1, id], Duration::from_secs(5)), "step {id}");
    }
    relay.switches.silent.store(false, Ordering::Relaxed);
    relay.cut();
    client.engine.set_proxy(session, web(&[0x5a; 16]));
    client.carry("/");
    client.ask(session, 5, call(5, b"abcd"));
    assert!(client.has([5], LONG), "{:?}", relay.stats());
}

#[test]
fn telegram_webs_fronts_are_used_when_tcp_stays_silent_and_only_with_a_valid_certificate() {
    for (name, works) in [(WEB_FRONT_NAME, true), ("venus.other.test", false)] {
        let key = random_key(5);
        let server = TestServer::start(vec![key.clone()], ServerOptions::default());
        let front = WebFront::start(server.address);
        let places = Places::default();
        places.set("127.0.0.1", front.address);
        let (client, silent) = (Client::new(places), Blackhole::start());
        let session = client.session(silent.address, &key, None, SessionRole::Main);
        let endpoint = WebEndpoint { host: name.into(), port: front.address.port(), path: "/apiw1".into(), ws_path: "/apiws".into(), address: Some("127.0.0.1".into()) };
        client.engine.set_web_endpoint(session, Some(endpoint));
        client.ask(session, 1, sized_call(2_000_000));
        client.ask(session, 2, call(2, &vec![1; 700_000]));
        assert_eq!(client.has([1, 2], if works { LONG } else { Duration::from_secs(6) }), works, "{name}");
        let stats = front.stats();
        assert_eq!((stats.websockets > 0, stats.requests.is_empty(), stats.violations), (works, !works, 0), "{name}: {stats:?}");
        assert!(stats.connections > 0, "{name}");
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum News {
    Opened(u64),
    Received(u64, usize),
    Sent(u64, usize),
    Closed(u64, Option<Failure>),
}

#[derive(Default)]
struct Notes {
    news: Mutex<Vec<News>>,
    full: Mutex<bool>,
}

impl Notes {
    fn add(&self, news: News) {
        self.news.lock().unwrap().push(news);
    }

    fn sum(&self, pick: impl Fn(&News) -> usize) -> usize {
        self.news.lock().unwrap().iter().map(pick).sum()
    }

    fn received(&self, stream: u64) -> usize {
        self.sum(|news| if let News::Received(id, count) = news && *id == stream { *count } else { 0 })
    }

    fn has(&self, news: News) -> bool {
        self.news.lock().unwrap().contains(&news)
    }
}

impl Sink for Notes {
    fn opened(&self, stream: u64) {
        self.add(News::Opened(stream));
    }

    fn received(&self, stream: u64, bytes: &[u8]) -> bool {
        self.add(News::Received(stream, bytes.len()));
        !*self.full.lock().unwrap()
    }

    fn sent(&self, stream: u64, count: usize) {
        self.add(News::Sent(stream, count));
    }

    fn closed(&self, stream: u64, failure: Option<Failure>) {
        self.add(News::Closed(stream, failure));
    }
}

fn echo() -> SocketAddr {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = listener.local_addr().unwrap();
    thread::spawn(move || {
        for mut socket in listener.incoming().flatten() {
            thread::spawn(move || {
                let (mut buffer, mut last) = (vec![0u8; 1 << 16], 0);
                while let Ok(count @ 1..) = socket.read(&mut buffer) {
                    last = buffer[count - 1];
                    if socket.write_all(&buffer[..count]).is_err() || last == b'!' {
                        break;
                    }
                }
                last
            });
        }
    });
    address
}

fn noted(places: &Places) -> (Arc<Notes>, Handle<Order>) {
    let notes = Arc::new(Notes::default());
    let carriers = start(places.network(), pace(), notes.clone()).unwrap();
    (notes, carriers)
}

#[test]
fn a_full_reader_stops_the_relay_at_the_window_until_it_reads_again() {
    for mode in MODES {
        let relay = TestRelay::start(mode, "/", CAPABILITY, echo());
        let places = Places::default();
        places.set(NAME, relay.address);
        let (notes, carriers) = noted(&places);
        *notes.full.lock().unwrap() = true;
        carriers.send(Order::Carry(1));
        carriers.send(Order::Aim(Some(door("/"))));
        carriers.send(Order::Carry(2));
        carriers.send(Order::Want(true));
        for _ in 0..10 {
            carriers.send(Order::Write(2, vec![1; 1 << 20]));
        }
        assert!(eventually(LONG, || notes.received(2) == 4 << 20), "{mode}: {}", notes.received(2));
        thread::sleep(Duration::from_millis(300));
        assert_eq!(notes.received(2), 4 << 20, "{mode}: not a byte more than the window");
        *notes.full.lock().unwrap() = false;
        carriers.send(Order::Resume(2));
        assert!(eventually(LONG, || notes.received(2) == 10 << 20), "{mode}: {}", notes.received(2));
        assert_eq!(notes.sum(|news| if let News::Sent(2, count) = news { *count } else { 0 }), 10 << 20, "{mode}");
        assert!(notes.has(News::Closed(1, Some(Failure::Lost))), "{mode}: no proxy was set for the first stream");
        carriers.send(Order::Write(2, b"bye!".to_vec()));
        assert!(eventually(LONG, || notes.has(News::Closed(2, None))), "{mode}: the end of the backend is a clean end");
        assert_eq!(notes.received(2), (10 << 20) + 4, "{mode}: nothing is lost before it");
        thread::sleep(Duration::from_millis(200));
        let polls = relay.stats().polls;
        thread::sleep(Duration::from_millis(500));
        assert!(relay.stats().polls <= polls + 2, "{mode}: a finished lane is not asked for more");
        assert_eq!(relay.stats().violations, Vec::<String>::new(), "{mode}");
    }
}

#[test]
fn another_relay_or_network_gets_a_new_connection_at_once() {
    let patient = Pace { push: LONG * 3, poll: LONG * 3, silence: LONG * 3, ..pace() };
    for mode in MODES {
        let [first, second] = [(); 2].map(|()| TestRelay::start(mode, "/", CAPABILITY, echo()));
        let (places, notes) = (Places::default(), Arc::new(Notes::default()));
        let carriers = start(places.network(), patient, notes.clone()).unwrap();
        carriers.send(Order::Want(true));
        for (stream, name, relay) in [(1, NAME, &first), (2, "other.web.test", &second)] {
            places.set(name, relay.address);
            carriers.send(Order::Aim(Door::new(&format!("https://{name}/?bridge={CAPABILITY}"))));
            carriers.send(Order::Carry(stream));
            carriers.send(Order::Write(stream, vec![1; 1000]));
            assert!(eventually(LONG, || notes.received(stream) == 1000), "{mode}: {stream} {:?}", relay.stats());
        }
        assert!(notes.has(News::Closed(1, Some(Failure::Lost))), "{mode}");
        assert!(mode == "websocket" || eventually(LONG, || first.stats().deleted == 1), "{mode}: {:?}", first.stats());
        assert!(!notes.has(News::Closed(2, Some(Failure::Lost))), "{mode}");
        second.switches.deaf.fetch_add(1, Ordering::Relaxed);
        carriers.send(Order::Renew);
        carriers.send(Order::Carry(3));
        carriers.send(Order::Write(3, vec![1; 1000]));
        assert!(eventually(Duration::from_secs(5), || notes.received(3) == 1000), "{mode}: another network {:?}", second.stats());
        assert!(notes.has(News::Closed(2, Some(Failure::Lost))), "{mode}");
        assert_eq!(second.stats().violations, Vec::<String>::new(), "{mode}");
        carriers.send(Order::Want(false));
    }
}

#[test]
fn a_stream_waits_for_the_relay_only_so_long() {
    let relay = TestRelay::start("https", "/", CAPABILITY, echo());
    relay.switches.silent.store(true, Ordering::Relaxed);
    let places = Places::default();
    places.set(NAME, relay.address);
    let (notes, carriers) = noted(&places);
    carriers.send(Order::Aim(Some(door("/"))));
    carriers.send(Order::Carry(1));
    thread::sleep(Duration::from_millis(2500));
    assert!(!notes.has(News::Closed(1, Some(Failure::Silent))));
    assert!(eventually(Duration::from_secs(2), || notes.has(News::Closed(1, Some(Failure::Silent)))), "nobody wanted the relay, so it was never asked");
    assert_eq!(relay.stats().pages, 0);
    carriers.send(Order::Want(true));
    carriers.send(Order::Carry(2));
    assert!(eventually(Duration::from_secs(3), || notes.has(News::Closed(2, Some(Failure::Silent)))), "a silent relay is given up");
}

#[test]
fn a_direct_stream_reads_only_while_there_is_room_and_tells_why_it_ends() {
    let (places, silent, relay) = (Places::default(), Blackhole::start(), TestRelay::start("https", "/", CAPABILITY, echo()));
    for (name, address) in [("echo", echo()), ("silent", silent.address), ("relay", relay.address)] {
        places.set(name, address);
    }
    let (notes, carriers) = noted(&places);
    *notes.full.lock().unwrap() = true;
    let open = |stream: u64, host: &str, name: Option<&str>| carriers.send(Order::Open { stream, host: host.into(), port: 443, name: name.map(str::to_owned) });
    open(1, "echo", None);
    carriers.send(Order::Write(1, vec![1; 3 << 20]));
    assert!(eventually(LONG, || notes.received(1) > 0));
    let first = notes.received(1);
    assert!(!eventually(Duration::from_secs(1), || notes.received(1) > first), "a full reader gets nothing more");
    *notes.full.lock().unwrap() = false;
    carriers.send(Order::Resume(1));
    assert!(eventually(LONG, || notes.received(1) == 3 << 20), "{}", notes.received(1));
    for (stream, host, name, failure) in [(2, "silent", NAME, Failure::Silent), (3, "nowhere", NAME, Failure::Name), (4, "relay", "relay.other.test", Failure::Certificate), (5, "echo", NAME, Failure::Secure)] {
        open(stream, host, Some(name));
        assert!(eventually(LONG, || notes.has(News::Closed(stream, Some(failure)))), "{host}: {failure:?}");
    }
}

#[test]
fn a_dead_relay_is_asked_more_and_more_rarely_until_the_network_is_back() {
    let (calls, notes) = (Arc::new(AtomicUsize::new(0)), Arc::new(Notes::default()));
    let counted = calls.clone();
    let dial = move |_: &str, _: u16, _: Instant| {
        counted.fetch_add(1, Ordering::Relaxed);
        Err(Failure::Unreachable)
    };
    let network = Network { dial: Arc::new(dial), ..Places::default().network() };
    let carriers = start(network, Pace { rest: Duration::from_millis(20), ..pace() }, notes).unwrap();
    carriers.send(Order::Aim(Some(door("/"))));
    carriers.send(Order::Want(true));
    thread::sleep(Duration::from_millis(1200));
    let before = calls.load(Ordering::Relaxed);
    assert!((2..=7).contains(&before), "{before}");
    carriers.send(Order::Renew);
    assert!(eventually(Duration::from_millis(600), || calls.load(Ordering::Relaxed) > before + 2), "{before} {calls:?}");
    carriers.send(Order::Want(false));
}
