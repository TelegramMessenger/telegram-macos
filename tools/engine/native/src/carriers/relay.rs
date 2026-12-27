use std::{
    collections::BTreeMap,
    sync::Arc,
    time::{Duration, Instant},
};

use base64::{Engine, engine::general_purpose::STANDARD};
use mtproto_core::{
    crypto::{OsRandom, SecureRandom},
    transport::InputBuffer,
};

use super::{
    Sink,
    frames::{self, CHUNK, CREDIT, FrameRef, HEADER, Kind},
    web::{self, Answer, Exchange, MessageRef, Socket},
    wire::{ByteQueue, Event, Failure, Wire},
};

const PORT: u16 = 443;
const BATCH: usize = 256 << 10;
const TRIES: u32 = 9;
const LONGEST_REST: Duration = Duration::from_secs(30);
const TOKEN: usize = 43;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Door {
    host: String,
    base: String,
    page: String,
    origin: String,
}

impl Door {
    pub fn new(url: &str) -> Option<Self> {
        let (host, page) = url.strip_prefix("https://")?.split_once('/')?;
        let (base, _) = page.split_once('?')?;
        Some(Self { host: host.into(), base: format!("/{base}"), page: format!("/{page}"), origin: format!("https://{host}") })
    }

    fn request(&self, method: &str, path: &str, fields: &[(&str, &str)], body: Option<&[u8]>) -> Vec<u8> {
        web::request_parts(method, &self.host, &self.base, path, Some(&self.origin), fields, body)
    }
}

#[derive(Clone, Copy)]
pub struct Pace {
    pub connect: Duration,
    pub greet: Duration,
    pub open: Duration,
    pub push: Duration,
    pub poll: Duration,
    pub silence: Duration,
    pub rest: Duration,
    pub steady: Duration,
}

impl Default for Pace {
    fn default() -> Self {
        let [connect, greet, open, push, poll, silence, rest, steady] = [15, 25, 12, 30, 90, 20, 1, 30].map(Duration::from_secs);
        Self { connect, greet, open, push, poll, silence, rest, steady }
    }
}

struct Call {
    request: Vec<u8>,
    exchange: Exchange,
    limit: Duration,
    until: Instant,
    patience: Instant,
    tries: u32,
    rest: Duration,
    resting: bool,
}

struct Pipe {
    door: Arc<Door>,
    pace: Pace,
    link: Option<usize>,
    call: Option<Call>,
}

impl Pipe {
    fn new(door: &Arc<Door>, pace: Pace) -> Self {
        Self { door: door.clone(), pace, link: None, call: None }
    }

    fn send<O: Send + 'static>(&mut self, wire: &mut Wire<O>, request: Vec<u8>, limit: Duration, tries: u32) {
        self.plan(request, limit, tries, Duration::ZERO);
        self.start(wire);
    }

    fn plan(&mut self, request: Vec<u8>, limit: Duration, tries: u32, wait: Duration) {
        let until = Instant::now() + wait;
        self.call = Some(Call { request, exchange: Exchange::new(), limit, until, patience: until + self.pace.poll, tries, rest: self.pace.rest / 4, resting: true });
    }

    fn start<O: Send + 'static>(&mut self, wire: &mut Wire<O>) {
        let Some(call) = &mut self.call else { return };
        let link = *self.link.get_or_insert_with(|| wire.open(&self.door.host, PORT, Some(&self.door.host), self.pace.connect));
        (call.exchange, call.until, call.resting) = (Exchange::new(), Instant::now() + call.limit, false);
        wire.write(link, &call.request);
    }

    fn close<O: Send + 'static>(&mut self, wire: &mut Wire<O>) {
        if let Some(link) = self.link.take() {
            wire.close(link);
        }
    }

    fn handle<O: Send + 'static>(&mut self, wire: &mut Wire<O>, event: Event<O>) -> Option<Result<Answer, Failure>> {
        let call = self.call.as_mut().filter(|call| !call.resting);
        match event {
            Event::Data(_, bytes) => match call.map(|call| call.exchange.feed(&bytes)) {
                Some(Ok(None)) => None,
                Some(Ok(Some(answer))) => self.answered(wire, answer),
                Some(Err(failure)) => self.failed(wire, failure),
                None => {
                    self.close(wire);
                    None
                }
            },
            Event::End(_, failure) => {
                self.link = None;
                match call?.exchange.end() {
                    Ok(Some(answer)) => self.answered(wire, answer),
                    _ => self.failed(wire, failure.unwrap_or(Failure::Lost)),
                }
            }
            _ => None,
        }
    }

    fn answered<O: Send + 'static>(&mut self, wire: &mut Wire<O>, answer: Answer) -> Option<Result<Answer, Failure>> {
        if !answer.keeps {
            self.close(wire);
        }
        let now = Instant::now();
        if let Some(call) = self.call.as_mut().filter(|call| answer.head.status == 503 && now < call.patience) {
            let wait = answer.head.field("Retry-After").and_then(|value| value.parse().ok()).map_or(call.rest, Duration::from_secs);
            (call.resting, call.until) = (true, now + wait.min(LONGEST_REST));
            return None;
        }
        self.call = None;
        Some(Ok(answer))
    }

    fn failed<O: Send + 'static>(&mut self, wire: &mut Wire<O>, failure: Failure) -> Option<Result<Answer, Failure>> {
        self.close(wire);
        let call = self.call.as_mut()?;
        call.tries -= 1;
        if call.tries == 0 {
            self.call = None;
            return Some(Err(failure));
        }
        (call.resting, call.until) = (true, Instant::now() + call.rest);
        call.rest = (call.rest * 2).min(self.pace.rest * 5);
        None
    }

    fn tick<O: Send + 'static>(&mut self, wire: &mut Wire<O>, now: Instant) -> Option<Result<Answer, Failure>> {
        let call = self.call.as_ref().filter(|call| call.until <= now)?;
        if !call.resting {
            return self.failed(wire, Failure::Silent);
        }
        self.start(wire);
        None
    }

    fn due(&self) -> Option<Instant> {
        self.call.as_ref().map(|call| call.until)
    }
}

enum Way {
    Poll { up: Box<Pipe>, down: Box<Pipe>, sequence: u64, cursor: String, asked: Instant },
    Socket { link: usize, socket: Socket, open: bool, input: InputBuffer, heard: Instant, asked: bool },
}

struct Lane {
    control: Vec<u8>,
    way: Way,
}

impl Lane {
    fn holds(&self, id: usize) -> bool {
        match &self.way {
            Way::Poll { up, down, .. } => up.link == Some(id) || down.link == Some(id),
            Way::Socket { link, .. } => *link == id,
        }
    }

    fn close<O: Send + 'static>(self, wire: &mut Wire<O>) {
        match self.way {
            Way::Poll { mut up, mut down, .. } => {
                up.close(wire);
                down.close(wire);
            }
            Way::Socket { link, .. } => wire.close(link),
        }
    }
}

struct Stream {
    owner: u64,
    until: Option<Instant>,
    output: ByteQueue,
    credit: usize,
    room: usize,
    eaten: usize,
    held: usize,
    paused: bool,
}

struct Session {
    token: String,
    bearer: String,
    sockets: bool,
    lanes: bool,
}

enum Step {
    Rest,
    Page(Pipe),
    Login(Pipe),
    Upgrade,
    Ready,
}

pub struct Relay {
    sink: Arc<dyn Sink>,
    pace: Pace,
    door: Option<Arc<Door>>,
    wanted: bool,
    step: Step,
    session: Option<Session>,
    lanes: BTreeMap<u32, Lane>,
    streams: BTreeMap<u32, Stream>,
    next: u32,
    turn: u32,
    limit: Option<Instant>,
    again: Option<Instant>,
    steady: Option<Instant>,
    attempts: u32,
    leaving: Vec<Pipe>,
    mask_scratch: Vec<u8>,
    ids: Vec<u32>,
}

impl Relay {
    pub fn new(sink: Arc<dyn Sink>, pace: Pace) -> Self {
        Self {
            sink,
            pace,
            door: None,
            wanted: false,
            step: Step::Rest,
            session: None,
            lanes: BTreeMap::new(),
            streams: BTreeMap::new(),
            next: 1,
            turn: 0,
            limit: None,
            again: None,
            steady: None,
            attempts: 0,
            leaving: Vec::new(),
            mask_scratch: Vec::new(),
            ids: Vec::new(),
        }
    }

    pub fn is_leaving(&self) -> bool {
        !self.leaving.is_empty()
    }

    pub fn aim<O: Send + 'static>(&mut self, wire: &mut Wire<O>, door: Option<Door>) {
        if self.door.as_deref() == door.as_ref() {
            return;
        }
        self.stop(wire, Failure::Lost);
        self.door = door.map(Arc::new);
        self.attempts = 0;
        self.settle(wire);
    }

    pub fn renew<O: Send + 'static>(&mut self, wire: &mut Wire<O>) {
        self.stop(wire, Failure::Lost);
        self.attempts = 0;
        self.settle(wire);
    }

    pub fn want<O: Send + 'static>(&mut self, wire: &mut Wire<O>, wanted: bool) {
        if self.wanted != wanted {
            (self.wanted, self.attempts) = (wanted, 0);
            self.settle(wire);
        }
    }

    fn settle<O: Send + 'static>(&mut self, wire: &mut Wire<O>) {
        if !self.wanted || self.door.is_none() {
            self.stop(wire, Failure::Lost);
        } else if matches!(self.step, Step::Rest) && self.again.is_none() {
            self.start(wire);
        }
    }

    fn start<O: Send + 'static>(&mut self, wire: &mut Wire<O>) {
        let Some(door) = &self.door else { return };
        let mut pipe = Pipe::new(door, self.pace);
        pipe.send(wire, web::request("GET", &door.host, &door.page, &[], None), self.pace.greet, 1);
        (self.step, self.limit) = (Step::Page(pipe), Some(Instant::now() + self.pace.greet));
    }

    fn stop<O: Send + 'static>(&mut self, wire: &mut Wire<O>, failure: Failure) {
        if let (Some(door), Some(session)) = (&self.door, self.session.take())
            && (session.lanes || !session.sockets)
        {
            let mut pipe = Pipe::new(door, self.pace);
            pipe.send(wire, door.request("DELETE", "api/v1/session", &[("Authorization", &session.bearer)], None), self.pace.connect, 1);
            self.leaving.push(pipe);
        }
        if let Step::Page(mut pipe) | Step::Login(mut pipe) = std::mem::replace(&mut self.step, Step::Rest) {
            pipe.close(wire);
        }
        for lane in std::mem::take(&mut self.lanes).into_values() {
            lane.close(wire);
        }
        for stream in std::mem::take(&mut self.streams).into_values() {
            self.sink.closed(stream.owner, Some(failure));
        }
        (self.limit, self.again, self.steady, self.next, self.turn) = (None, None, None, 1, 0);
    }

    fn fail<O: Send + 'static>(&mut self, wire: &mut Wire<O>, failure: Failure) {
        self.stop(wire, failure);
        let rest = (self.pace.rest * (1 << self.attempts)).min(LONGEST_REST);
        self.again = Some(Instant::now() + rest.mul_f64(1. + f64::from(random::<1>()[0]) / 1275.));
        self.attempts = (self.attempts + 1).min(5);
    }

    pub fn open<O: Send + 'static>(&mut self, wire: &mut Wire<O>, owner: u64) {
        if self.next > frames::LAST_STREAM {
            self.fail(wire, Failure::Lost);
        }
        let stream = Stream { owner, until: Some(Instant::now() + self.pace.open), output: ByteQueue::new(), credit: CREDIT, room: CREDIT, eaten: 0, held: 0, paused: false };
        self.streams.insert(self.next, stream);
        self.next += 1;
    }

    fn find(&mut self, owner: u64) -> Option<(u32, &mut Stream)> {
        self.streams.iter_mut().find(|(_, stream)| stream.owner == owner).map(|(id, stream)| (*id, stream))
    }

    pub fn write(&mut self, owner: u64, bytes: &[u8]) {
        if let Some((_, stream)) = self.find(owner) {
            stream.output.extend_from_slice(bytes);
        }
    }

    pub fn resume(&mut self, owner: u64) {
        if let Some((id, stream)) = self.find(owner) {
            stream.paused = false;
            let held = std::mem::take(&mut stream.held);
            self.eat(id, held);
        }
    }

    pub fn close<O: Send + 'static>(&mut self, wire: &mut Wire<O>, owner: u64) {
        if let Some((id, stream)) = self.find(owner) {
            let waits = stream.until.is_some();
            self.streams.remove(&id);
            if !waits {
                self.hang_up(wire, id);
            }
        }
    }

    fn hang_up<O: Send + 'static>(&mut self, wire: &mut Wire<O>, id: u32) {
        if self.has_lanes() && self.has_sockets() {
            if let Some(lane) = self.lanes.remove(&id) {
                lane.close(wire);
            }
        } else {
            self.control(id, Kind::Close, &[]);
        }
    }

    fn has_lanes(&self) -> bool {
        self.session.as_ref().is_some_and(|session| session.lanes)
    }

    fn has_sockets(&self) -> bool {
        self.session.as_ref().is_some_and(|session| session.sockets)
    }

    fn control(&mut self, id: u32, kind: Kind, payload: &[u8]) {
        let lane = if self.has_lanes() { id } else { 0 };
        if let Some(lane) = self.lanes.get_mut(&lane) {
            frames::put(kind, id, payload, &mut lane.control);
        }
    }

    fn eat(&mut self, id: u32, count: usize) {
        let Some(stream) = self.streams.get_mut(&id) else { return };
        stream.eaten += count;
        if stream.eaten >= CREDIT / 4 {
            let eaten = std::mem::take(&mut stream.eaten);
            stream.room += eaten;
            self.control(id, Kind::Window, &(eaten as u32).to_be_bytes());
        }
    }

    pub fn handle<O: Send + 'static>(&mut self, wire: &mut Wire<O>, event: Event<O>) {
        let Some(link) = event.link() else { return };
        if let Step::Page(pipe) | Step::Login(pipe) = &mut self.step
            && pipe.link == Some(link)
        {
            if let Some(answer) = pipe.handle(wire, event) {
                self.greeted(wire, answer);
            }
        } else if let Some((&id, lane)) = self.lanes.iter_mut().find(|(_, lane)| lane.holds(link)) {
            match &mut lane.way {
                Way::Poll { up, .. } if up.link == Some(link) => {
                    if let Some(answer) = up.handle(wire, event) {
                        self.pushed(wire, id, answer);
                    }
                }
                Way::Poll { down, .. } => {
                    if let Some(answer) = down.handle(wire, event) {
                        self.polled(wire, id, answer);
                    }
                }
                Way::Socket { .. } => self.heard(wire, id, event),
            }
        } else if let Some(at) = self.leaving.iter().position(|pipe| pipe.link == Some(link))
            && self.leaving[at].handle(wire, event).is_some()
        {
            self.leaving.swap_remove(at).close(wire);
        }
    }

    fn greeted<O: Send + 'static>(&mut self, wire: &mut Wire<O>, answer: Result<Answer, Failure>) {
        let done = answer.and_then(|answer| match std::mem::replace(&mut self.step, Step::Rest) {
            Step::Page(pipe) => self.login(wire, pipe, &answer),
            Step::Login(pipe) => self.begin(wire, pipe, &answer),
            _ => Ok(()),
        });
        if let Err(failure) = done {
            self.fail(wire, failure);
        }
    }

    fn login<O: Send + 'static>(&mut self, wire: &mut Wire<O>, mut pipe: Pipe, answer: &Answer) -> Result<(), Failure> {
        let token = match answer.head.status {
            200 => token(&answer.body).ok_or(Failure::Secret),
            500.. => Err(Failure::Protocol),
            _ => Err(Failure::Secret),
        };
        let token = token.inspect_err(|_| pipe.close(wire))?;
        let mut hello = Vec::new();
        frames::put(Kind::Hello, 0, &[1], &mut hello);
        let request = pipe.door.request("POST", "api/v1/session", &[("Authorization", &bearer(&token)), BINARY], Some(&hello));
        pipe.send(wire, request, self.pace.greet, 3);
        self.step = Step::Login(pipe);
        Ok(())
    }

    fn begin<O: Send + 'static>(&mut self, wire: &mut Wire<O>, mut pipe: Pipe, answer: &Answer) -> Result<(), Failure> {
        let head = &answer.head;
        let modes = [("https", (false, false)), ("https-lanes", (false, true)), ("websocket", (true, false)), ("websocket-lanes", (true, true))];
        let mode = head.field("X-Carrier-Mode").and_then(|name| modes.iter().find(|(mode, _)| *mode == name));
        let (Some((_, (sockets, lanes))), Some(token), 200, Ok(Some((FrameRef::Welcome, _)))) = (mode, head.field("X-Session-Token").filter(|token| is_token(token)), head.status, frames::parse(&answer.body)) else {
            pipe.close(wire);
            return Err(Failure::Protocol);
        };
        let session = self.session.insert(Session { token: token.into(), bearer: bearer(token), sockets: *sockets, lanes: *lanes });
        if !session.sockets {
            let down = Box::new(Pipe::new(&pipe.door, self.pace));
            self.lanes.insert(0, Lane { control: Vec::new(), way: Way::Poll { up: Box::new(pipe), down, sequence: 1, cursor: "0".into(), asked: Instant::now() } });
            self.poll(0, Duration::ZERO);
        } else {
            pipe.close(wire);
            if !session.lanes {
                self.step = Step::Upgrade;
                self.connect(wire, 0);
                return Ok(());
            }
        }
        self.ready();
        Ok(())
    }

    fn ready(&mut self) {
        (self.step, self.limit, self.steady) = (Step::Ready, None, Some(Instant::now() + self.pace.steady));
    }

    fn launch<O: Send + 'static>(&mut self, wire: &mut Wire<O>, id: u32) {
        let (Some(stream), Some(session), Some(door)) = (self.streams.get_mut(&id), &self.session, &self.door) else { return };
        stream.until = None;
        self.sink.opened(stream.owner);
        if session.lanes {
            if session.sockets {
                self.connect(wire, id);
            } else {
                let [up, down] = [(); 2].map(|()| Box::new(Pipe::new(door, self.pace)));
                self.lanes.insert(id, Lane { control: Vec::new(), way: Way::Poll { up, down, sequence: 1, cursor: "0".into(), asked: Instant::now() } });
            }
        }
        self.control(id, Kind::Open, &[]);
    }

    fn connect<O: Send + 'static>(&mut self, wire: &mut Wire<O>, id: u32) {
        let (Some(session), Some(door)) = (&self.session, &self.door) else { return };
        let (key, link) = (STANDARD.encode(random::<16>()), wire.open(&door.host, PORT, Some(&door.host), self.pace.connect));
        let protocol = if id == 0 { format!("tproxy-v1.{}", session.token) } else { format!("tproxy-lane-v1.{}.{id}", session.token) };
        let fields = [("Connection", "Upgrade"), ("Upgrade", "websocket"), ("Sec-WebSocket-Version", "13"), ("Sec-WebSocket-Key", &key), ("Sec-WebSocket-Protocol", &protocol)];
        wire.write(link, &door.request("GET", "api/v1/ws", &fields, None));
        let way = Way::Socket { link, socket: Socket::new(&key, &protocol), open: false, input: InputBuffer::new(), heard: Instant::now(), asked: false };
        self.lanes.insert(id, Lane { control: Vec::new(), way });
    }

    fn poll(&mut self, id: u32, wait: Duration) {
        let (Some(session), Some(door), Some(Lane { way: Way::Poll { down, cursor, asked, .. }, .. })) = (&self.session, &self.door, self.lanes.get_mut(&id)) else { return };
        let mut lane_buf = [0u8; 20];
        let lane = fmt_u64(u64::from(id), &mut lane_buf);
        let fields = [("Authorization", session.bearer.as_str()), ("X-Down-Cursor", cursor.as_str()), ("X-Lane-ID", lane)];
        *asked = Instant::now();
        down.plan(door.request("POST", "api/v1/down", &fields[..if session.lanes { 3 } else { 2 }], Some(&[])), self.pace.poll, TRIES, wait);
    }

    fn pushed<O: Send + 'static>(&mut self, wire: &mut Wire<O>, id: u32, answer: Result<Answer, Failure>) {
        let Some(Lane { way: Way::Poll { down, sequence, .. }, .. }) = self.lanes.get_mut(&id) else { return };
        let mut seq_buf = [0u8; 20];
        match answer {
            Ok(answer) if answer.head.status == 204 && answer.head.field("X-Up-Ack") == Some(fmt_u64(*sequence, &mut seq_buf)) => {
                *sequence += 1;
                if down.call.is_none() {
                    self.poll(id, Duration::ZERO);
                }
            }
            Ok(_) => self.fail(wire, Failure::Lost),
            Err(failure) => self.fail(wire, failure),
        }
    }

    fn polled<O: Send + 'static>(&mut self, wire: &mut Wire<O>, id: u32, answer: Result<Answer, Failure>) {
        let Some(Lane { way: Way::Poll { cursor, asked, .. }, .. }) = self.lanes.get_mut(&id) else { return };
        let is_quick = asked.elapsed() < self.pace.rest;
        if let Some(next) = answer.as_ref().ok().and_then(|answer| answer.head.field("X-Down-Cursor")) {
            next.clone_into(cursor);
        }
        let done = answer.and_then(|answer| match answer.head.status {
            200 if answer.head.field("X-Down-Cursor").is_some() => {
                let mut offset = 0usize;
                while let Some((frame, used)) = frames::parse(&answer.body[offset..])? {
                    self.dispatch(wire, id, frame)?;
                    offset += used;
                }
                if offset == answer.body.len() { Ok(Some(Duration::ZERO)) } else { Err(Failure::Protocol) }
            }
            204 if id != 0 && answer.head.field("X-Lane-Closed") == Some("1") => Ok(None),
            204 => Ok(Some(if is_quick { self.pace.rest } else { Duration::ZERO })),
            _ => Err(Failure::Lost),
        });
        match done {
            Ok(Some(wait)) => self.poll(id, wait),
            Ok(None) => self.drop_lane(wire, id, None),
            Err(failure) => self.fail(wire, failure),
        }
    }

    fn drop_lane<O: Send + 'static>(&mut self, wire: &mut Wire<O>, id: u32, failure: Option<Failure>) {
        if let Some(lane) = self.lanes.remove(&id) {
            lane.close(wire);
        }
        if let Some(stream) = self.streams.remove(&id) {
            self.sink.closed(stream.owner, failure);
        }
    }

    fn heard<O: Send + 'static>(&mut self, wire: &mut Wire<O>, id: u32, event: Event<O>) {
        let Some(Lane { way: Way::Socket { link, socket, open, input, heard, asked }, .. }) = self.lanes.get_mut(&id) else { return };
        let bytes = match event {
            Event::Data(_, bytes) => bytes,
            Event::End(_, failure) => {
                let failure = failure.unwrap_or(if *open { Failure::Lost } else { Failure::Protocol });
                return if *open && id != 0 { self.drop_lane(wire, id, Some(failure)) } else { self.fail(wire, failure) };
            }
            _ => return,
        };
        (*heard, *asked) = (Instant::now(), false);
        let (opened, link) = (*open, *link);
        let mut unread = std::mem::take(input);
        let pong = &mut self.mask_scratch;
        let end = socket.feed_with(&bytes, |message| match message {
            MessageRef::Open => *open = true,
            MessageRef::Data(data) => unread.extend(data),
            MessageRef::Ping(payload) => {
                pong.clear();
                web::mask(web::PONG, payload, random(), pong);
                wire.write(link, pong);
            }
            MessageRef::Pong => {}
        });
        if !opened && *open && id == 0 {
            self.ready();
        }
        let done = self.receive(wire, id, &mut unread).and(end);
        if let Some(Lane { way: Way::Socket { input, .. }, .. }) = self.lanes.get_mut(&id) {
            *input = unread;
        }
        if let Err(failure) = done {
            if failure == Failure::Lost && id != 0 { self.drop_lane(wire, id, Some(failure)) } else { self.fail(wire, failure) }
        }
    }

    fn receive<O: Send + 'static>(&mut self, wire: &mut Wire<O>, lane: u32, input: &mut InputBuffer) -> Result<(), Failure> {
        loop {
            let used = match frames::parse(input.as_slice())? {
                Some((frame, used)) => {
                    self.dispatch(wire, lane, frame)?;
                    used
                }
                None => break,
            };
            input.consume(used);
        }
        Ok(())
    }

    fn dispatch<O: Send + 'static>(&mut self, wire: &mut Wire<O>, lane: u32, frame: FrameRef<'_>) -> Result<(), Failure> {
        let id = match frame {
            FrameRef::Data(id, _) | FrameRef::Window(id, _) | FrameRef::Close(id) if id < self.next && (lane == 0) != self.has_lanes() && (lane == 0 || lane == id) => id,
            FrameRef::Ping(token) if lane == 0 => {
                self.control(0, Kind::Pong, token);
                return Ok(());
            }
            FrameRef::Pong => return Ok(()),
            FrameRef::Bye => return Err(Failure::Lost),
            _ => return Err(Failure::Protocol),
        };
        let Some(stream) = self.streams.get_mut(&id) else { return Ok(()) };
        let sound = match frame {
            FrameRef::Data(_, payload) => {
                let fits = payload.len() <= stream.room;
                if fits {
                    stream.room -= payload.len();
                    stream.paused |= !self.sink.received(stream.owner, payload);
                    if stream.paused { stream.held += payload.len() } else { self.eat(id, payload.len()) }
                }
                fits
            }
            FrameRef::Window(_, credit) => {
                stream.credit += credit;
                stream.credit <= u32::MAX as usize
            }
            _ => {
                let owner = stream.owner;
                self.streams.remove(&id);
                self.sink.closed(owner, None);
                if self.has_lanes() && self.has_sockets() {
                    self.drop_lane(wire, id, None);
                }
                true
            }
        };
        if !sound && let Some(stream) = self.streams.remove(&id) {
            self.sink.closed(stream.owner, Some(Failure::Protocol));
            self.hang_up(wire, id);
        }
        Ok(())
    }

    pub fn pump<O: Send + 'static>(&mut self, wire: &mut Wire<O>) {
        if matches!(self.step, Step::Ready) {
            let mut ids = std::mem::take(&mut self.ids);
            ids.clear();
            ids.extend(self.streams.iter().filter(|(_, stream)| stream.until.is_some()).map(|(id, _)| *id));
            for &id in &ids {
                self.launch(wire, id);
            }
            ids.clear();
            ids.extend(self.lanes.keys().copied());
            for &id in &ids {
                while self.push(wire, id) {}
            }
            self.ids = ids;
        }
    }

    fn push<O: Send + 'static>(&mut self, wire: &mut Wire<O>, id: u32) -> bool {
        let limit = match self.lanes.get(&id).map(|lane| &lane.way) {
            Some(Way::Poll { up, .. }) if up.call.is_none() => BATCH,
            Some(Way::Socket { link, open: true, .. }) if wire.waiting(*link) < CHUNK => CHUNK,
            _ => return false,
        };
        let batch = self.batch(id, limit);
        let (Some(lane), Some(session), Some(door), false) = (self.lanes.get_mut(&id), &self.session, &self.door, batch.is_empty()) else { return false };
        match &mut lane.way {
            Way::Poll { up, sequence, .. } => {
                let (mut seq_buf, mut lane_buf) = ([0u8; 20], [0u8; 20]);
                let sequence = fmt_u64(*sequence, &mut seq_buf);
                let lane = fmt_u64(u64::from(id), &mut lane_buf);
                let fields = [("Authorization", session.bearer.as_str()), BINARY, ("X-Up-Seq", sequence), ("X-Lane-ID", lane)];
                up.send(wire, door.request("POST", "api/v1/up", &fields[..if session.lanes { 4 } else { 3 }], Some(&batch)), self.pace.push, TRIES);
            }
            Way::Socket { link, .. } => {
                self.mask_scratch.clear();
                web::mask(web::BINARY, &batch, random(), &mut self.mask_scratch);
                wire.write(*link, &self.mask_scratch);
            }
        }
        true
    }

    fn batch(&mut self, lane: u32, limit: usize) -> Vec<u8> {
        let lanes = self.has_lanes();
        let mut batch = self.lanes.get_mut(&lane).map(|lane| std::mem::take(&mut lane.control)).unwrap_or_default();
        loop {
            let ready = |(_, stream): &(&u32, &Stream)| stream.until.is_none() && !stream.output.is_empty() && stream.credit > 0;
            let next = if lanes { self.streams.get_key_value(&lane).filter(ready) } else { self.streams.range(self.turn + 1..).chain(self.streams.range(..=self.turn)).find(ready) };
            let (Some((&id, _)), Some(space @ 1..)) = (next, limit.checked_sub(batch.len() + HEADER)) else { break };
            let Some(stream) = self.streams.get_mut(&id) else { break };
            let count = stream.output.len().min(stream.credit).min(CHUNK).min(space);
            frames::put(Kind::Data, id, &stream.output.as_slice()[..count], &mut batch);
            stream.output.consume(count);
            stream.credit -= count;
            self.turn = id;
            self.sink.sent(stream.owner, count);
        }
        batch
    }

    pub fn tick<O: Send + 'static>(&mut self, wire: &mut Wire<O>) {
        let now = Instant::now();
        let is_due = |at: Option<Instant>| at.is_some_and(|at| at <= now);
        if is_due(self.limit) {
            return self.fail(wire, Failure::Silent);
        }
        if is_due(self.steady) {
            (self.steady, self.attempts) = (None, 0);
        }
        if is_due(self.again) {
            self.again = None;
            self.settle(wire);
        }
        let mut ids = std::mem::take(&mut self.ids);
        ids.clear();
        ids.extend(self.streams.iter().filter(|(_, stream)| is_due(stream.until)).map(|(id, _)| *id));
        for &id in &ids {
            if let Some(stream) = self.streams.remove(&id) {
                self.sink.closed(stream.owner, Some(Failure::Silent));
            }
        }
        if let Step::Page(pipe) | Step::Login(pipe) = &mut self.step
            && let Some(answer) = pipe.tick(wire, now)
        {
            self.greeted(wire, answer);
        }
        let mut index = 0;
        while index < self.leaving.len() {
            if self.leaving[index].tick(wire, now).is_some() {
                self.leaving.swap_remove(index);
            } else {
                index += 1;
            }
        }
        ids.clear();
        ids.extend(self.lanes.keys().copied());
        for &id in &ids {
            let answers = match self.lanes.get_mut(&id).map(|lane| &mut lane.way) {
                Some(Way::Poll { up, down, .. }) => (up.tick(wire, now), down.tick(wire, now)),
                Some(Way::Socket { link, open, heard, asked, .. }) if *heard + self.pace.silence <= now => {
                    if *asked || !*open {
                        let link = *link;
                        wire.close(link);
                        self.heard(wire, id, Event::End(link, Some(Failure::Lost)));
                    } else {
                        self.mask_scratch.clear();
                        web::mask(web::PING, &[], random(), &mut self.mask_scratch);
                        wire.write(*link, &self.mask_scratch);
                        (*heard, *asked) = (now, true);
                    }
                    continue;
                }
                _ => continue,
            };
            if let Some(answer) = answers.0 {
                self.pushed(wire, id, answer);
            }
            if let Some(answer) = answers.1 {
                self.polled(wire, id, answer);
            }
        }
        self.ids = ids;
    }

    pub fn due(&self) -> Option<Instant> {
        let step = match &self.step {
            Step::Page(pipe) | Step::Login(pipe) => pipe.due(),
            _ => None,
        };
        let lanes = self.lanes.values().flat_map(|lane| match &lane.way {
            Way::Poll { up, down, .. } => [up.due(), down.due()],
            Way::Socket { heard, .. } => [Some(*heard + self.pace.silence), None],
        });
        let streams = self.streams.values().map(|stream| stream.until);
        [self.limit, self.again, self.steady, step].into_iter().chain(self.leaving.iter().map(Pipe::due)).chain(lanes).chain(streams).flatten().min()
    }
}

const BINARY: (&str, &str) = ("Content-Type", "application/octet-stream");

fn fmt_u64(mut value: u64, buf: &mut [u8; 20]) -> &str {
    let mut at = buf.len();
    loop {
        at -= 1;
        buf[at] = b'0' + (value % 10) as u8;
        value /= 10;
        if value == 0 {
            break;
        }
    }
    std::str::from_utf8(&buf[at..]).unwrap()
}

fn bearer(token: &str) -> String {
    format!("Bearer {token}")
}

fn random<const N: usize>() -> [u8; N] {
    OsRandom::new().array()
}

fn is_token(text: &str) -> bool {
    text.len() == TOKEN && text.bytes().all(|byte| byte.is_ascii_alphanumeric() || byte == b'-' || byte == b'_')
}

fn token(page: &[u8]) -> Option<String> {
    let text = String::from_utf8_lossy(page);
    let mut tokens = text.split('"').filter(|part| is_token(part));
    tokens.next().filter(|token| tokens.all(|other| other == *token)).map(str::to_owned)
}

#[cfg(test)]
mod tests {
    use std::sync::Mutex;

    use super::*;
    use crate::carriers::Network;

    #[test]
    fn a_door_is_read_from_the_bridge_address() {
        let door = Door::new("https://proxy.example.com/my/app/?bridge=abc").unwrap();
        assert_eq!((&door.host[..], &door.base[..], &door.page[..]), ("proxy.example.com", "/my/app/", "/my/app/?bridge=abc"));
        assert_eq!(Door::new("https://proxy.example.com/?bridge=abc").unwrap().base, "/");
        for url in ["", "http://proxy.example.com/?bridge=abc", "https://proxy.example.com", "https://proxy.example.com/"] {
            assert_eq!(Door::new(url), None, "{url}");
        }
    }

    #[test]
    fn the_page_holds_one_token() {
        let (one, two) = ("A".repeat(TOKEN), format!("{}-_", "b".repeat(TOKEN - 2)));
        let page = |text: String| token(text.as_bytes());
        assert_eq!(page(format!(r#"<script nonce="abc">const base="https://a.b/",bootstrap="{two}",mode="https";"#)), Some(two.clone()));
        assert_eq!(page(format!(r#"a="{one}",b="{two}""#)), None);
        assert_eq!(page(format!(r#"a="{one}x",b="{}""#, "ü".repeat(20))), None);
        assert_eq!(page("<h1>Our site</h1>".into()), None);
    }

    #[derive(Default)]
    struct Full(Mutex<Vec<(u64, Option<Failure>)>>);

    impl Sink for Full {
        fn opened(&self, _: u64) {}

        fn received(&self, _: u64, _: &[u8]) -> bool {
            false
        }

        fn sent(&self, _: u64, _: usize) {}

        fn closed(&self, stream: u64, failure: Option<Failure>) {
            self.0.lock().unwrap().push((stream, failure));
        }
    }

    #[test]
    fn a_relay_may_send_only_what_was_asked_for() {
        let (sink, mut wire) = (Arc::new(Full::default()), Wire::<()>::new(Network::system()).unwrap());
        let mut relay = Relay::new(sink.clone(), Pace::default());
        relay.aim(&mut wire, Door::new("https://proxy.example.com/?bridge=abc"));
        relay.open(&mut wire, 7);
        relay.open(&mut wire, 8);
        let mut send = |stream: u32, size: usize| {
            let (mut bytes, mut input) = (Vec::new(), InputBuffer::new());
            frames::put(Kind::Data, stream, &vec![0; size], &mut bytes);
            input.extend(&bytes);
            relay.receive(&mut wire, 0, &mut input)
        };
        for _ in 0..4 {
            assert_eq!(send(1, CREDIT / 4), Ok(()));
        }
        assert_eq!(*sink.0.lock().unwrap(), []);
        assert_eq!(send(1, 1), Ok(()));
        assert_eq!(*sink.0.lock().unwrap(), [(7, Some(Failure::Protocol))]);
        assert_eq!(send(1, 1), Ok(()), "what was on its way when the stream ended");
        assert_eq!(send(3, 1), Err(Failure::Protocol), "a stream nobody opened");
    }

    #[test]
    fn stack_integer_formatter_matches_to_string() {
        let mut buf = [0u8; 20];
        for value in [0u64, 1, 9, 10, 42, 999, u32::MAX as u64, u64::MAX] {
            assert_eq!(fmt_u64(value, &mut buf), value.to_string());
        }
    }
}
