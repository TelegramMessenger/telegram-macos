use std::{
    io::{ErrorKind, Read, Write},
    net::{SocketAddr, TcpStream},
    sync::{Arc, Mutex, PoisonError},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

use mtproto_core::{
    crypto::{OsRandom, SecureRandom},
    message::{decode_plain_message, encode_plain_message},
    msg_id::msg_id_for_time,
    tl::{TlWrite, Writer, ids::RES_PQ, mtproto::ReqPqMulti},
    transport::{Framing, Incoming, InputBuffer, ProxySecret, Socks5Auth, Socks5Error, Socks5Handshake, Socks5Progress, Socks5Target, TransportConfig, TransportError, TransportStream},
};

use super::{Door, Failure, Network, Pace, Relay, Sink, Wire};

pub enum Proxy {
    Socks5 { host: String, port: u16, login: Option<Socks5Auth> },
    Mtp { host: String, port: u16, secret: Vec<u8> },
    Web { door: Door, secret: Vec<u8> },
}

pub struct Datacenter {
    pub id: i16,
    pub address: SocketAddr,
}

struct Question {
    transport: TransportStream,
    nonce: [u8; 16],
}

impl Question {
    fn new(datacenter: i16, secret: Option<&[u8]>) -> Result<Self, Failure> {
        let secret = secret.map(|secret| ProxySecret::from_binary(secret, true)).transpose().map_err(|_| Failure::Secret)?;
        let time = SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default();
        let (mut rng, mut body) = (OsRandom::new(), Writer::with_capacity(20));
        let nonce = rng.array();
        ReqPqMulti { nonce }.write_to(&mut body);
        let mut transport = TransportStream::new(&TransportConfig { framing: Framing::Abridged, dc_id: datacenter, secret, unix_time: time.as_secs() as i32 }, &mut rng);
        transport.send_packet(&encode_plain_message(msg_id_for_time(time.as_secs_f64()) & !3, &body.into_inner()), false, &mut rng);
        Ok(Self { transport, nonce })
    }

    fn feed(&mut self, bytes: &[u8]) -> Result<bool, Failure> {
        self.transport.receive(bytes).map_err(|error| match error {
            TransportError::Tls(mtproto_core::transport::TlsHelloError::HashMismatch) => Failure::Secret,
            _ => Failure::Protocol,
        })?;
        while let Some(incoming) = self.transport.next_incoming().map_err(|_| Failure::Protocol)? {
            match incoming {
                Incoming::Packet(packet) => {
                    let answers = decode_plain_message(&packet).is_ok_and(|message| {
                        message.body.strip_prefix(&RES_PQ.to_le_bytes()).is_some_and(|rest| rest.starts_with(&self.nonce))
                    });
                    return if answers { Ok(true) } else { Err(Failure::Protocol) };
                }
                Incoming::TransportError(_) => return Err(Failure::Telegram),
                _ => {}
            }
        }
        Ok(false)
    }
}

pub fn check(network: &Network, proxy: &Proxy, datacenter: &Datacenter, limit: Duration) -> Result<Duration, Failure> {
    let start = Instant::now();
    let until = start + limit;
    let answered = match proxy {
        Proxy::Socks5 { host, port, login } => {
            let mut socket = (network.dial)(host, *port, until)?;
            tunnel(&mut socket, login.clone(), datacenter.address, until)?;
            ask(&mut socket, Question::new(datacenter.id, None)?, until, Failure::Telegram)
        }
        Proxy::Mtp { host, port, secret } => {
            let question = Question::new(datacenter.id, Some(secret))?;
            ask(&mut (network.dial)(host, *port, until)?, question, until, Failure::Secret)
        }
        Proxy::Web { door, secret } => carry(network, door, Question::new(datacenter.id, Some(secret))?, until),
    };
    answered.map(|at| at - start)
}

fn read_into<'a>(socket: &mut TcpStream, buffer: &'a mut [u8], until: Instant, closed: Failure) -> Result<&'a [u8], Failure> {
    loop {
        let left = until.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Err(Failure::Silent);
        }
        if socket.set_read_timeout(Some(left.max(Duration::from_millis(1)))).is_err() {
            return Err(Failure::Silent);
        }
        match socket.read(buffer) {
            Ok(0) => return Err(closed),
            Ok(count) => return Ok(&buffer[..count]),
            Err(error) if error.kind() == ErrorKind::Interrupted => {}
            Err(error) if matches!(error.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {
                if Instant::now() >= until {
                    return Err(Failure::Silent);
                }
            }
            Err(_) => return Err(closed),
        }
    }
}

fn write_all_until(socket: &mut TcpStream, mut bytes: &[u8], until: Instant, closed: Failure) -> Result<(), Failure> {
    while !bytes.is_empty() {
        let left = until.saturating_duration_since(Instant::now());
        if left.is_zero() {
            return Err(Failure::Silent);
        }
        if socket.set_write_timeout(Some(left.max(Duration::from_millis(1)))).is_err() {
            return Err(Failure::Silent);
        }
        match socket.write(bytes) {
            Ok(0) => return Err(closed),
            Ok(count) => bytes = &bytes[count..],
            Err(error) if error.kind() == ErrorKind::Interrupted => {}
            Err(error) if matches!(error.kind(), ErrorKind::WouldBlock | ErrorKind::TimedOut) => {
                if Instant::now() >= until {
                    return Err(Failure::Silent);
                }
            }
            Err(_) => return Err(closed),
        }
    }
    Ok(())
}

fn tunnel(socket: &mut TcpStream, login: Option<Socks5Auth>, address: SocketAddr, until: Instant) -> Result<(), Failure> {
    let reason = |error| match error {
        Socks5Error::AuthenticationFailed | Socks5Error::UnsupportedMethod(_) | Socks5Error::CredentialsTooLong => Failure::Login,
        Socks5Error::ConnectFailed(_) => Failure::Telegram,
        _ => Failure::Protocol,
    };
    let target = match address {
        SocketAddr::V4(address) => Socks5Target::Ipv4(address.ip().octets(), address.port()),
        SocketAddr::V6(address) => Socks5Target::Ipv6(address.ip().octets(), address.port()),
    };
    let (mut handshake, mut output) = Socks5Handshake::new(target, login).map_err(reason)?;
    let mut input = InputBuffer::new();
    let mut buffer = [0u8; 4 << 10];
    loop {
        write_all_until(socket, &output, until, Failure::Protocol)?;
        output = loop {
            match handshake.feed(&mut input).map_err(reason)? {
                Socks5Progress::NeedMore => input.extend(read_into(socket, &mut buffer, until, Failure::Protocol)?),
                Socks5Progress::Send(bytes) => break bytes,
                Socks5Progress::Connected => return Ok(()),
            }
        };
    }
}

fn ask(socket: &mut TcpStream, mut question: Question, until: Instant, closed: Failure) -> Result<Instant, Failure> {
    let mut buffer = [0u8; 4 << 10];
    loop {
        write_all_until(socket, &question.transport.take_outgoing(), until, closed)?;
        if question.feed(read_into(socket, &mut buffer, until, closed)?)? {
            return Ok(Instant::now());
        }
    }
}

#[derive(Default)]
struct Tray(Mutex<Tidings>);

#[derive(Default)]
struct Tidings {
    received: Vec<u8>,
    closed: Option<Option<Failure>>,
}

impl Tray {
    fn change<R>(&self, body: impl FnOnce(&mut Tidings) -> R) -> R {
        body(&mut self.0.lock().unwrap_or_else(PoisonError::into_inner))
    }
}

impl Sink for Tray {
    fn opened(&self, _: u64) {}

    fn received(&self, _: u64, bytes: &[u8]) -> bool {
        self.change(|tidings| tidings.received.extend_from_slice(bytes));
        true
    }

    fn sent(&self, _: u64, _: usize) {}

    fn closed(&self, _: u64, failure: Option<Failure>) {
        self.change(|tidings| tidings.closed = Some(failure));
    }
}

fn carry(network: &Network, door: &Door, mut question: Question, until: Instant) -> Result<Instant, Failure> {
    let mut wire = Wire::<()>::new(network.clone()).map_err(|_| Failure::Lost)?;
    let tray = Arc::new(Tray::default());
    let mut relay = Relay::new(tray.clone(), Pace::default());
    relay.aim(&mut wire, Some(door.clone()));
    relay.want(&mut wire, true);
    relay.open(&mut wire, 1);
    let result = loop {
        let now = Instant::now();
        if now >= until {
            break Err(Failure::Silent);
        }
        for event in wire.wait(relay.due().into_iter().chain([until]).min()) {
            relay.handle(&mut wire, event);
        }
        relay.tick(&mut wire);
        let news = tray.change(std::mem::take);
        if !news.received.is_empty() {
            match question.feed(&news.received) {
                Ok(false) => {}
                result => break result.map(|_| Instant::now()),
            }
        }
        if let Some(end) = news.closed {
            break Err(end.unwrap_or(Failure::Telegram));
        }
        relay.write(1, &question.transport.take_outgoing());
        relay.pump(&mut wire);
    };
    relay.want(&mut wire, false);
    let farewell = Instant::now() + Duration::from_secs(1);
    while relay.is_leaving() && Instant::now() < farewell {
        for event in wire.wait(Some(farewell)) {
            relay.handle(&mut wire, event);
        }
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::TcpListener;

    #[test]
    fn write_all_until_times_out_when_peer_stops_reading() {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let addr = listener.local_addr().unwrap();
        let mut client = TcpStream::connect(addr).unwrap();
        let _stalled_peer = listener.accept().unwrap().0;
        let payload = vec![0x5au8; 8 << 20];
        let until = Instant::now() + Duration::from_millis(60);
        let result = write_all_until(&mut client, &payload, until, Failure::Protocol);
        assert_eq!(result, Err(Failure::Silent));
    }
}
