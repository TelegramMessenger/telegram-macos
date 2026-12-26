use std::{
    collections::HashMap,
    io::{self, ErrorKind, Read, Write},
    net::{SocketAddr, TcpStream, ToSocketAddrs},
    sync::{
        Arc, OnceLock,
        mpsc::{Receiver, Sender, channel},
    },
    thread,
    time::{Duration, Instant},
};

use mio::{Events, Interest, Poll, Registry, Token, Waker};
use rustls::{ClientConfig, ClientConnection, pki_types::ServerName};
#[cfg(not(target_os = "android"))]
use rustls_platform_verifier::BuilderVerifierExt;

const WAKE: usize = 0;
const TURN: usize = 256 << 10;
const ONE_ADDRESS: Duration = Duration::from_secs(5);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
#[repr(i32)]
pub enum Failure {
    Name = 1,
    Unreachable,
    Silent,
    Certificate,
    Secure,
    Login,
    Secret,
    Protocol,
    Lost,
    Telegram,
}

impl Failure {
    pub fn name(self) -> &'static str {
        match self {
            Failure::Name => "unknown host",
            Failure::Unreachable => "unreachable",
            Failure::Silent => "no answer in time",
            Failure::Certificate => "invalid certificate",
            Failure::Secure => "tls handshake failed",
            Failure::Login => "credentials refused",
            Failure::Secret => "secret refused",
            Failure::Protocol => "unexpected answer",
            Failure::Lost => "connection lost",
            Failure::Telegram => "telegram is unreachable",
        }
    }
}

pub type Trust = Arc<dyn Fn() -> Option<Arc<ClientConfig>> + Send + Sync>;
pub type Dial = Arc<dyn Fn(&str, u16, Instant) -> Result<TcpStream, Failure> + Send + Sync>;

#[derive(Clone)]
pub struct Network {
    pub trust: Trust,
    pub dial: Dial,
}

impl Network {
    pub fn system() -> Self {
        Self { trust: Arc::new(system_trust), dial: Arc::new(dial) }
    }

    fn secure(&self, name: &str) -> Result<ClientConnection, Failure> {
        let config = (self.trust)().ok_or(Failure::Certificate)?;
        let name = ServerName::try_from(name.to_owned()).map_err(|_| Failure::Name)?;
        ClientConnection::new_with_alpn(config, name, vec![b"http/1.1".to_vec()]).map_err(|_| Failure::Secure)
    }
}

fn system_trust() -> Option<Arc<ClientConfig>> {
    static CONFIG: OnceLock<Arc<ClientConfig>> = OnceLock::new();
    if CONFIG.get().is_none() {
        let provider = Arc::new(rustls::crypto::ring::default_provider());
        let builder = ClientConfig::builder_with_provider(provider).with_safe_default_protocol_versions().ok()?;
        #[cfg(target_os = "android")]
        let builder = builder.with_root_certificates(super::android_roots::system()?);
        #[cfg(not(target_os = "android"))]
        let builder = builder.with_platform_verifier().ok()?;
        let _ = CONFIG.set(Arc::new(builder.with_no_client_auth()));
    }
    CONFIG.get().cloned()
}

fn dial(host: &str, port: u16, until: Instant) -> Result<TcpStream, Failure> {
    if host.trim_end_matches('.').rsplit('.').next().is_some_and(|label| label.eq_ignore_ascii_case("invalid")) {
        return Err(Failure::Name);
    }
    let mut addresses: Vec<SocketAddr> = (host, port).to_socket_addrs().map_err(|_| Failure::Name)?.collect();
    addresses.sort_by_key(SocketAddr::is_ipv6);
    let mut failure = Failure::Name;
    for address in addresses {
        let left = until.saturating_duration_since(Instant::now()).min(ONE_ADDRESS);
        if left.is_zero() {
            return Err(Failure::Silent);
        }
        failure = match TcpStream::connect_timeout(&address, left) {
            Ok(socket) => return Ok(socket),
            Err(error) if matches!(error.kind(), ErrorKind::TimedOut | ErrorKind::WouldBlock) => Failure::Silent,
            Err(_) => Failure::Unreachable,
        };
    }
    Err(failure)
}

#[derive(Debug)]
pub enum Event<O> {
    Order(O),
    Open(usize),
    Data(usize, Vec<u8>),
    Sent(usize, usize),
    End(usize, Option<Failure>),
}

impl<O> Event<O> {
    pub fn link(&self) -> Option<usize> {
        match self {
            Event::Open(link) | Event::Data(link, _) | Event::Sent(link, _) | Event::End(link, _) => Some(*link),
            Event::Order(_) => None,
        }
    }
}

enum Message<O> {
    Order(O),
    Socket(usize, Result<TcpStream, Failure>),
}

pub struct Handle<O> {
    outbox: Sender<Message<O>>,
    waker: Arc<Waker>,
}

impl<O> Handle<O> {
    pub fn send(&self, order: O) {
        self.post(Message::Order(order));
    }

    fn post(&self, message: Message<O>) {
        if self.outbox.send(message).is_ok() {
            let _ = self.waker.wake();
        }
    }
}

impl<O> Clone for Handle<O> {
    fn clone(&self) -> Self {
        Self { outbox: self.outbox.clone(), waker: self.waker.clone() }
    }
}

pub(super) struct ByteQueue {
    data: Vec<u8>,
    head: usize,
}

impl ByteQueue {
    pub(super) fn new() -> Self {
        Self { data: Vec::new(), head: 0 }
    }

    pub(super) fn len(&self) -> usize {
        self.data.len() - self.head
    }

    pub(super) fn is_empty(&self) -> bool {
        self.head == self.data.len()
    }

    pub(super) fn as_slice(&self) -> &[u8] {
        &self.data[self.head..]
    }

    pub(super) fn extend_from_slice(&mut self, bytes: &[u8]) {
        if bytes.is_empty() {
            return;
        }
        if self.head == self.data.len() {
            self.data.clear();
            self.head = 0;
        } else if self.head > 0
            && self.data.capacity() - self.data.len() < bytes.len()
            && self.head * 2 >= self.data.len()
        {
            let rest = self.data.len() - self.head;
            self.data.copy_within(self.head.., 0);
            self.data.truncate(rest);
            self.head = 0;
        }
        self.data.extend_from_slice(bytes);
    }

    pub(super) fn consume(&mut self, count: usize) {
        self.head += count;
        if self.head >= self.data.len() {
            self.data.clear();
            self.head = 0;
            if self.data.capacity() > (256 << 10) {
                self.data.shrink_to(256 << 10);
            }
        } else if self.head >= (64 << 10) && self.head * 2 >= self.data.len() {
            let rest = self.data.len() - self.head;
            self.data.copy_within(self.head.., 0);
            self.data.truncate(rest);
            self.head = 0;
        }
    }
}

struct Link {
    socket: Option<mio::net::TcpStream>,
    tls: Option<ClientConnection>,
    until: Option<Instant>,
    output: ByteQueue,
    paused: bool,
    unread: bool,
    blocked: bool,
    awaits_room: bool,
}

struct Turn {
    opened: bool,
    sent: usize,
    data: Vec<u8>,
    end: Option<Option<Failure>>,
}

impl Link {
    fn turn(&mut self) -> Turn {
        let mut turn = Turn { opened: false, sent: 0, data: Vec::new(), end: None };
        if let Err(failure) = self.write(&mut turn.sent) {
            turn.end = Some(Some(failure));
        } else if !self.paused {
            turn.end = match self.read(&mut turn.data) {
                Ok(false) => None,
                Ok(true) if self.is_opening() => Some(Some(Failure::Secure)),
                Ok(true) => Some(None),
                Err(failure) => Some(Some(failure)),
            };
        }
        if !self.is_opening() && self.until.take().is_some() {
            turn.opened = true;
        }
        if let (None, Err(failure)) = (turn.end, self.write(&mut turn.sent)) {
            turn.end = Some(Some(failure));
        }
        turn
    }

    fn is_opening(&self) -> bool {
        self.socket.is_none() || self.tls.as_ref().is_some_and(|tls| tls.is_handshaking())
    }

    fn write(&mut self, sent: &mut usize) -> Result<(), Failure> {
        let Some(socket) = &mut self.socket else { return Ok(()) };
        self.blocked = false;
        let mut taken = 0;
        let result = loop {
            let pending = self.output.as_slice();
            let (step, advancing_tls) = match &mut self.tls {
                Some(tls) if tls.wants_write() => (tls.write_tls(socket), true),
                Some(tls) if tls.is_handshaking() => break Ok(()),
                _ if taken == pending.len() => break Ok(()),
                Some(tls) => (tls.writer().write(&pending[taken..]), false),
                None => (socket.write(&pending[taken..]), false),
            };
            match step {
                Ok(0) => break Err(Failure::Lost),
                Ok(count) => {
                    if !advancing_tls {
                        taken += count;
                    }
                }
                Err(error) if error.kind() == ErrorKind::WouldBlock => {
                    self.blocked = true;
                    break Ok(());
                }
                Err(error) if error.kind() == ErrorKind::Interrupted => {}
                Err(_) => break Err(Failure::Lost),
            }
        };
        self.output.consume(taken);
        *sent += taken;
        result
    }

    fn read(&mut self, data: &mut Vec<u8>) -> Result<bool, Failure> {
        let Some(socket) = &mut self.socket else { return Ok(false) };
        let mut buffer = [0u8; 16 << 10];
        self.unread = false;
        while data.len() < TURN {
            let step = match &mut self.tls {
                Some(tls) => tls.read_tls(socket),
                None => socket.read(&mut buffer).inspect(|count| data.extend_from_slice(&buffer[..*count])),
            };
            match step {
                Ok(0) => return Ok(true),
                Ok(_) => {}
                Err(error) if error.kind() == ErrorKind::WouldBlock => return Ok(false),
                Err(error) if error.kind() == ErrorKind::Interrupted => continue,
                Err(_) => return Err(Failure::Lost),
            }
            if let Some(tls) = &mut self.tls {
                let greeting = tls.is_handshaking();
                let state = tls.process_new_packets().map_err(|error| {
                    let _ = tls.write_tls(socket);
                    match error {
                        rustls::Error::InvalidCertificate(_) => Failure::Certificate,
                        _ if greeting => Failure::Secure,
                        _ => Failure::Lost,
                    }
                })?;
                while let Ok(count @ 1..) = tls.reader().read(&mut buffer) {
                    data.extend_from_slice(&buffer[..count]);
                }
                if state.peer_has_closed() {
                    return Ok(true);
                }
            }
        }
        self.unread = true;
        Ok(false)
    }

    fn listen(&mut self, registry: &Registry, id: usize) -> io::Result<()> {
        let Some(socket) = self.socket.as_mut().filter(|_| self.blocked != self.awaits_room) else { return Ok(()) };
        self.awaits_room = self.blocked;
        let interest = if self.blocked { Interest::READABLE | Interest::WRITABLE } else { Interest::READABLE };
        registry.reregister(socket, Token(id), interest)
    }
}

pub struct Wire<O> {
    network: Network,
    poll: Poll,
    events: Events,
    inbox: Receiver<Message<O>>,
    handle: Handle<O>,
    links: HashMap<usize, Link>,
    ready: Vec<Event<O>>,
    last: usize,
}

impl<O: Send + 'static> Wire<O> {
    pub fn new(network: Network) -> io::Result<Self> {
        let poll = Poll::new()?;
        let waker = Arc::new(Waker::new(poll.registry(), Token(WAKE))?);
        let (outbox, inbox) = channel();
        Ok(Self { network, poll, events: Events::with_capacity(64), inbox, handle: Handle { outbox, waker }, links: HashMap::new(), ready: Vec::new(), last: WAKE })
    }

    pub fn handle(&self) -> Handle<O> {
        self.handle.clone()
    }

    pub fn open(&mut self, host: &str, port: u16, name: Option<&str>, limit: Duration) -> usize {
        self.last += 1;
        let (id, until) = (self.last, Instant::now() + limit);
        let tls = match name.map(|name| self.network.secure(name)).transpose() {
            Ok(tls) => tls,
            Err(failure) => {
                self.ready.push(Event::End(id, Some(failure)));
                return id;
            }
        };
        let (dial, handle, host) = (self.network.dial.clone(), self.handle.clone(), host.to_owned());
        let search = move || handle.post(Message::Socket(id, dial(&host, port, until)));
        if thread::Builder::new().name("dial".into()).spawn(search).is_err() {
            self.ready.push(Event::End(id, Some(Failure::Unreachable)));
            return id;
        }
        self.links.insert(id, Link { socket: None, tls, until: Some(until), output: ByteQueue::new(), paused: false, unread: false, blocked: false, awaits_room: false });
        id
    }

    pub fn write(&mut self, id: usize, bytes: &[u8]) {
        if let Some(link) = self.links.get_mut(&id) {
            link.output.extend_from_slice(bytes);
            self.turn(id);
        }
    }

    pub fn waiting(&self, id: usize) -> usize {
        self.links.get(&id).map_or(0, |link| link.output.len())
    }

    pub fn pause(&mut self, id: usize, paused: bool) {
        if let Some(link) = self.links.get_mut(&id) {
            if !paused && link.paused {
                link.unread = true;
            }
            link.paused = paused;
        }
    }

    pub fn close(&mut self, id: usize) {
        if let Some(mut link) = self.links.remove(&id)
            && let (Some(mut socket), Some(mut tls)) = (link.socket.take(), link.tls.take())
        {
            tls.send_close_notify();
            let _ = tls.write_tls(&mut socket);
        }
    }

    pub fn wait(&mut self, until: Option<Instant>) -> Vec<Event<O>> {
        let unread = |link: &Link| link.unread && !link.paused;
        let timeout = if self.ready.is_empty() && !self.links.values().any(unread) {
            self.links.values().filter_map(|link| link.until).chain(until).min().map(|at| at.saturating_duration_since(Instant::now()))
        } else {
            Some(Duration::ZERO)
        };
        if self.poll.poll(&mut self.events, timeout).is_err() {
            self.events.clear();
        }
        let mut turns: Vec<usize> = self.events.iter().map(|event| event.token().0).collect();
        turns.extend(self.links.iter().filter(|(_, link)| unread(link)).map(|(id, _)| *id));
        while let Ok(message) = self.inbox.try_recv() {
            match message {
                Message::Order(order) => self.ready.push(Event::Order(order)),
                Message::Socket(id, Ok(socket)) => self.connect(id, socket),
                Message::Socket(id, Err(failure)) => self.end(id, Some(failure)),
            }
        }
        turns.sort_unstable();
        turns.dedup();
        for id in turns {
            self.turn(id);
        }
        let now = Instant::now();
        let late: Vec<usize> = self.links.iter().filter(|(_, link)| link.until.is_some_and(|at| at <= now)).map(|(id, _)| *id).collect();
        for id in late {
            self.end(id, Some(Failure::Silent));
        }
        std::mem::take(&mut self.ready)
    }

    fn connect(&mut self, id: usize, socket: TcpStream) {
        let Some(link) = self.links.get_mut(&id) else { return };
        let _ = socket.set_nodelay(true);
        let ready = socket.set_nonblocking(true).and_then(|()| {
            let mut socket = mio::net::TcpStream::from_std(socket);
            self.poll.registry().register(&mut socket, Token(id), Interest::READABLE)?;
            Ok(socket)
        });
        match ready {
            Ok(socket) => {
                link.socket = Some(socket);
                self.turn(id);
            }
            Err(_) => self.end(id, Some(Failure::Unreachable)),
        }
    }

    fn turn(&mut self, id: usize) {
        let Some(link) = self.links.get_mut(&id) else { return };
        let mut turn = link.turn();
        if turn.end.is_none() && link.listen(self.poll.registry(), id).is_err() {
            turn.end = Some(Some(Failure::Lost));
        }
        if turn.opened {
            self.ready.push(Event::Open(id));
        }
        if turn.sent > 0 {
            self.ready.push(Event::Sent(id, turn.sent));
        }
        if !turn.data.is_empty() {
            self.ready.push(Event::Data(id, turn.data));
        }
        if let Some(end) = turn.end {
            self.end(id, end);
        }
    }

    fn end(&mut self, id: usize, failure: Option<Failure>) {
        if self.links.remove(&id).is_some() {
            self.ready.push(Event::End(id, failure));
        }
    }
}

#[cfg(test)]
mod tests {
    use std::{
        io::{Read, Write},
        net::{TcpListener, TcpStream},
        sync::Arc,
        time::{Duration, Instant},
    };

    use super::{ByteQueue, Event, Network, Wire};

    fn connected() -> (Wire<()>, usize, TcpStream) {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let address = listener.local_addr().unwrap();
        let network = Network { trust: Arc::new(|| None), dial: Arc::new(move |_, _, _| Ok(TcpStream::connect(address).unwrap())) };
        let mut wire = Wire::new(network).unwrap();
        let link = wire.open("server", 443, None, Duration::from_secs(5));
        let (server, _) = listener.accept().unwrap();
        while !wire.wait(None).iter().any(|event| matches!(event, Event::Open(_))) {}
        (wire, link, server)
    }

    fn assert_rests(wire: &mut Wire<()>, time: Duration) {
        let (until, mut turns) = (Instant::now() + time, 0);
        while Instant::now() < until {
            wire.wait(Some(until));
            turns += 1;
        }
        assert!(turns < 10, "{turns} turns in {time:?}");
    }

    #[test]
    fn a_link_at_rest_leaves_the_thread_asleep() {
        let (mut wire, link, mut server) = connected();
        assert_rests(&mut wire, Duration::from_millis(300));
        wire.write(link, b"ping");
        let mut asked = [0; 4];
        server.read_exact(&mut asked).unwrap();
        server.write_all(b"pong").unwrap();
        while !wire.wait(None).iter().any(|event| matches!(event, Event::Data(_, bytes) if bytes == b"pong")) {}
        assert_rests(&mut wire, Duration::from_millis(300));
    }

    #[test]
    fn a_link_that_waits_for_room_sends_everything() {
        let (mut wire, link, mut server) = connected();
        let (chunk, mut size) = (vec![7; 1 << 20], 0);
        while wire.waiting(link) == 0 {
            wire.write(link, &chunk);
            size += chunk.len();
        }
        assert_rests(&mut wire, Duration::from_millis(200));
        let reader = std::thread::spawn(move || {
            let (mut buffer, mut count) = (vec![0; 1 << 20], 0);
            while count < size {
                count += server.read(&mut buffer).unwrap();
            }
            server
        });
        let until = Instant::now() + Duration::from_secs(20);
        while wire.waiting(link) > 0 && Instant::now() < until {
            wire.wait(Some(until));
        }
        assert_eq!(wire.waiting(link), 0);
        let _server = reader.join().unwrap();
        assert_rests(&mut wire, Duration::from_millis(300));
    }

    #[test]
    fn byte_queue_matches_vec_drain_across_compactions() {
        let mut queue = ByteQueue::new();
        let mut reference = Vec::new();
        let mut seed = 0x1234_5678u64;
        let mut next = || {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (seed >> 33) as usize
        };
        for step in 0..400 {
            if step % 3 != 2 {
                let len = if step % 37 == 0 { 96 << 10 } else { next() % 4096 };
                let chunk: Vec<u8> = (0..len).map(|i| ((step + i) & 0xff) as u8).collect();
                queue.extend_from_slice(&chunk);
                reference.extend_from_slice(&chunk);
            }
            let take = if step % 29 == 0 {
                reference.len()
            } else {
                (next() % 16_384).min(reference.len())
            };
            assert_eq!(queue.len(), reference.len());
            assert_eq!(queue.is_empty(), reference.is_empty());
            assert_eq!(&queue.as_slice()[..take], &reference[..take]);
            queue.consume(take);
            reference.drain(..take);
            assert_eq!(queue.as_slice(), reference.as_slice());
        }
    }
}
