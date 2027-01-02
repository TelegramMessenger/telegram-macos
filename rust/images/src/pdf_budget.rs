use std::collections::HashSet;
use std::future::{Future, poll_fn};
use std::pin::Pin;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};
use std::task::{Context, Poll, Waker};

use crate::pdf_scan::{Filter, PdfStreamScan, encoded_after};

pub const MAXIMUM_BYTES: i64 = 512 * 1024 * 1024;
pub const MAXIMUM_OBJECTS: usize = 16384;
pub const MAXIMUM_DEPTH: usize = 64;
pub const LIST_PART: usize = 256;
const FLATE_FACTOR: i64 = 1032;
pub const PARSED_OBJECT_FACTOR: i64 = 256;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Refusal {
    Limit,
    Busy,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Object {
    pub identity: u64,
    pub count: usize,
    pub handle: u64,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Value {
    Dictionary(Object),
    Array(Object),
    Stream(Object),
    Name(Vec<u8>),
    Other,
    Integer(i64),
    Boolean(bool),
    Null,
    Missing,
    Unreadable,
    Absent,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Key {
    Other,
    Content,
    Parent,
}

pub type Entry = (Key, Value);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Ask {
    Done,
    Refuse,
    Reserve(i64),
    Content(u64),
    Dictionary(u64),
    List(u64, usize),
    Names(u64),
    Stream(u64),
    Parameters(u64),
    Ancestor(u64),
    Measure(u64),
    Image(u64),
    Inflate(usize, usize),
}

#[derive(Debug)]
pub enum Message {
    Page(Value),
    InlineImage(Value, i64),
    Structures(Option<(PdfStreamScan, Vec<usize>)>),
    Reply(Vec<Entry>),
}

impl Message {
    pub fn structures(data: &[u8]) -> Self {
        Self::Structures(PdfStreamScan::parse(data).map(|scan| {
            let mut terminator = 0;
            let encoded = scan.structures.iter().map(|&structure| encoded_after(structure, data, &mut terminator));
            let encoded = encoded.collect();
            (scan, encoded)
        }))
    }
}

#[derive(Clone, Copy, Debug)]
pub struct Measured {
    pub length: i64,
    pub consumed: i64,
    pub complete: bool,
}

pub struct WorkingSet<'a> {
    maximum: i64,
    bytes: i64,
    grant: Box<dyn FnMut(i64) -> bool + 'a>,
}

impl<'a> WorkingSet<'a> {
    pub fn new(maximum: i64, grant: impl FnMut(i64) -> bool + 'a) -> Self {
        Self { maximum, bytes: 0, grant: Box::new(grant) }
    }

    pub fn bytes(&self) -> i64 {
        self.bytes
    }

    pub fn reserve(&mut self, more: i64) -> Result<(), Refusal> {
        if more < 0 || more > self.maximum - self.bytes {
            return Err(Refusal::Limit);
        }
        if more == 0 {
            return Ok(());
        }
        if !(self.grant)(more) {
            return Err(Refusal::Busy);
        }
        self.bytes += more;
        Ok(())
    }

    pub fn measure(&self, factor: i64, inflate: impl FnOnce(i64) -> Measured) -> Result<Measured, Refusal> {
        let limit = (self.maximum - self.bytes) / factor;
        let measured = inflate(limit);
        if measured.complete && measured.length > limit {
            return Err(Refusal::Limit);
        }
        Ok(measured)
    }
}

fn raster_bytes(width: i64, height: i64, bits_per_component: i64) -> i64 {
    width * height * ((bits_per_component + 7) / 8 * 8).max(8)
}

#[derive(Default)]
struct Mail {
    asks: Vec<Ask>,
    reply: Option<Vec<Entry>>,
}

#[derive(Clone, Default)]
struct Host(Arc<Mutex<Mail>>);

impl Host {
    fn mail(&self) -> MutexGuard<'_, Mail> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn tell(&self, ask: Ask) {
        self.mail().asks.push(ask);
    }

    async fn ask(&self, ask: Ask) -> Vec<Entry> {
        self.tell(ask);
        poll_fn(|_| self.mail().reply.take().map_or(Poll::Pending, Poll::Ready)).await
    }

    async fn values<const N: usize>(&self, ask: Ask) -> Result<[Value; N], Refusal> {
        let values: Vec<Value> = self.ask(ask).await.into_iter().map(|(_, value)| value).collect();
        values.try_into().map_err(|_| Refusal::Limit)
    }
}

type Work<'a, T> = Pin<Box<dyn Future<Output = T> + Send + 'a>>;

enum State {
    Idle(Budget),
    Running(Work<'static, Result<Budget, Refusal>>),
    Ended,
}

pub struct PdfBudget {
    host: Host,
    state: State,
}

impl PdfBudget {
    pub fn new(input_bytes: i64) -> Self {
        let host = Host::default();
        let budget = Budget {
            host: host.clone(),
            input_bytes,
            dictionaries: HashSet::new(),
            content_dictionaries: HashSet::new(),
            content_identities: HashSet::new(),
            streams: HashSet::new(),
            visited: 0,
            waiting: 0,
            scan: PdfStreamScan::default(),
        };
        Self { host, state: State::Idle(budget) }
    }

    pub fn filter_names(&self) -> Option<&[usize]> {
        let State::Idle(budget) = &self.state else { return None };
        Some(budget.scan.filter_names())
    }

    pub fn step(&mut self, message: Message) -> Option<Vec<Ask>> {
        let mut work: Work<_> = match (std::mem::replace(&mut self.state, State::Ended), message) {
            (State::Idle(mut budget), Message::Page(Value::Dictionary(page))) => {
                Box::pin(async move { budget.page(page).await.map(|()| budget) })
            }
            (State::Idle(mut budget), Message::InlineImage(Value::Stream(stream), bytes)) => {
                Box::pin(async move { budget.stream(stream, 0, false, Some(bytes)).await.map(|()| budget) })
            }
            (State::Idle(mut budget), Message::Structures(Some((scan, encoded)))) => {
                Box::pin(async move { budget.structures(scan, encoded).await.map(|()| budget) })
            }
            (State::Idle(_), Message::Structures(None)) => {
                self.host.tell(Ask::Refuse);
                return Some(std::mem::take(&mut self.host.mail().asks));
            }
            (State::Running(work), Message::Reply(entries)) => {
                self.host.mail().reply = Some(entries);
                work
            }
            _ => return None,
        };
        match work.as_mut().poll(&mut Context::from_waker(Waker::noop())) {
            Poll::Pending => self.state = State::Running(work),
            Poll::Ready(Ok(budget)) => {
                self.state = State::Idle(budget);
                self.host.tell(Ask::Done);
            }
            Poll::Ready(Err(_)) => self.host.tell(Ask::Refuse),
        }
        Some(std::mem::take(&mut self.host.mail().asks))
    }
}

struct Budget {
    host: Host,
    input_bytes: i64,
    dictionaries: HashSet<u64>,
    content_dictionaries: HashSet<u64>,
    content_identities: HashSet<u64>,
    streams: HashSet<u64>,
    visited: usize,
    waiting: usize,
    scan: PdfStreamScan,
}

impl Budget {
    fn has_room(&self, count: usize) -> bool {
        count <= MAXIMUM_OBJECTS.saturating_sub(self.visited + self.waiting)
    }

    fn reserve(&self, bytes: i64) {
        self.host.tell(Ask::Reserve(bytes));
    }

    async fn structures(&mut self, scan: PdfStreamScan, encoded: Vec<usize>) -> Result<(), Refusal> {
        self.scan = scan;
        let mut end = 0;
        for (&structure, encoded) in self.scan.structures.iter().zip(encoded) {
            if structure.start < end {
                return Err(Refusal::Limit);
            }
            match structure.filter {
                Filter::None => continue,
                Filter::Other => return Err(Refusal::Limit),
                Filter::Flate => {}
            }
            let measured = self.host.values(Ask::Inflate(structure.start, structure.start + encoded)).await?;
            let [Value::Integer(length), Value::Integer(consumed), Value::Boolean(complete)] = measured else {
                return Err(Refusal::Limit);
            };
            let consumed = usize::try_from(consumed).map_err(|_| Refusal::Limit)?;
            end = structure.start.checked_add(consumed).ok_or(Refusal::Limit)?;
            if self.scan.hides(structure.start..end) {
                return Err(Refusal::Limit);
            }
            let expanded = if complete { length } else { length.max((encoded as i64).saturating_mul(FLATE_FACTOR)) };
            self.reserve(expanded.saturating_mul(PARSED_OBJECT_FACTOR).saturating_add(4096));
        }
        Ok(())
    }

    async fn page(&mut self, page: Object) -> Result<(), Refusal> {
        self.dictionary(page, 0, false, true).await?;
        let mut ancestor = page;
        let mut inherited = HashSet::new();
        while inherited.insert(ancestor.identity) {
            let [resources, parent] = self.host.values(Ask::Ancestor(ancestor.handle)).await?;
            if let Value::Dictionary(resources) = resources {
                self.dictionary(resources, 0, false, false).await?;
            }
            if inherited.len() > MAXIMUM_DEPTH {
                return Err(Refusal::Limit);
            }
            let Value::Dictionary(parent) = parent else { break };
            ancestor = parent;
        }
        Ok(())
    }

    async fn walk(&mut self, entries: Vec<Entry>, depth: usize, content: bool) -> Result<(), Refusal> {
        for (key, value) in entries {
            self.waiting = self.waiting.saturating_sub(1);
            self.visited += 1;
            if self.visited > MAXIMUM_OBJECTS || depth > MAXIMUM_DEPTH {
                return Err(Refusal::Limit);
            }
            match value {
                Value::Dictionary(_) | Value::Stream(_) | Value::Array(_) => {
                    self.open(value, depth, content || key == Key::Content).await?;
                }
                Value::Missing | Value::Unreadable | Value::Absent => return Err(Refusal::Limit),
                _ => {}
            }
        }
        Ok(())
    }

    fn open(&mut self, value: Value, depth: usize, content: bool) -> Work<'_, Result<(), Refusal>> {
        Box::pin(async move {
            match value {
                Value::Dictionary(dictionary) => self.dictionary(dictionary, depth, content, false).await,
                Value::Stream(stream) => self.stream(stream, depth, content, None).await,
                Value::Array(list) => {
                    if !self.has_room(list.count) {
                        return Err(Refusal::Limit);
                    }
                    self.waiting += list.count;
                    for start in (0..list.count).step_by(LIST_PART) {
                        let items = self.host.ask(Ask::List(list.handle, start)).await;
                        self.walk(items, depth + 1, content).await?;
                    }
                    Ok(())
                }
                _ => Err(Refusal::Limit),
            }
        })
    }

    async fn dictionary(
        &mut self,
        dictionary: Object,
        depth: usize,
        content: bool,
        skip_parent: bool,
    ) -> Result<(), Refusal> {
        if content {
            if !self.content_dictionaries.insert(dictionary.identity) {
                return Ok(());
            }
            self.dictionaries.insert(dictionary.identity);
        } else if !self.dictionaries.insert(dictionary.identity) {
            return Ok(());
        }
        if depth > MAXIMUM_DEPTH || !self.has_room(dictionary.count) {
            return Err(Refusal::Limit);
        }
        let mut entries = self.host.ask(Ask::Dictionary(dictionary.handle)).await;
        entries.retain(|(key, _)| !skip_parent || *key != Key::Parent);
        self.waiting += entries.len();
        self.walk(entries, depth + 1, content).await
    }

    async fn stream(
        &mut self,
        stream: Object,
        depth: usize,
        content: bool,
        inline_bytes: Option<i64>,
    ) -> Result<(), Refusal> {
        let [dictionary, encoded, subtype, pattern, width, height, bits, filter, parameters] =
            self.host.values(Ask::Stream(stream.handle)).await?;
        let Value::Dictionary(dictionary) = dictionary else { return Err(Refusal::Limit) };
        let (is_image, is_form) = match subtype {
            Value::Name(name) => (name == b"Image", name == b"Form"),
            _ => (false, false),
        };
        let image = inline_bytes.is_some() || is_image;
        if inline_bytes.is_none()
            && (content || is_form || pattern == Value::Integer(1))
            && self.content_identities.insert(stream.identity)
        {
            self.host.tell(Ask::Content(stream.handle));
        }
        if inline_bytes.is_none() && !self.streams.insert(stream.identity) {
            return Ok(());
        }
        let size = (width, height);
        let mut raster = 0;
        if image {
            let (Value::Integer(width @ 1..=65536), Value::Integer(height @ 1..=65536)) = size else {
                return Err(Refusal::Limit);
            };
            let bits = match bits {
                Value::Integer(bits @ 1..=32) => bits,
                Value::Absent => 8,
                _ => return Err(Refusal::Limit),
            };
            raster = raster_bytes(width, height, bits);
            self.reserve(raster);
        }
        let encoded = match encoded {
            Value::Integer(encoded) if inline_bytes.is_none() => Some(encoded),
            _ => None,
        };
        let mut expanded = inline_bytes.or(encoded).unwrap_or(self.input_bytes);
        if !(0..=MAXIMUM_BYTES / 2).contains(&expanded) {
            return Err(Refusal::Limit);
        }
        let filters = self.filters(filter).await?;
        let parameters = match parameters {
            Value::Array(list) if !filters.is_empty() && list.count <= 8 => {
                self.host.ask(Ask::List(list.handle, 0)).await.into_iter().map(|(_, value)| value).collect()
            }
            Value::Null | Value::Missing | Value::Absent => vec![Value::Null; filters.len()],
            Value::Dictionary(parameters) => vec![Value::Dictionary(parameters)],
            _ => Vec::new(),
        };
        let mut has_header = false;
        for (index, filter) in filters.iter().enumerate() {
            let parameters = self.parameters(parameters.get(index)).await?;
            let last = image && index + 1 == filters.len();
            let factor = match filter.as_slice() {
                b"FlateDecode" | b"Fl" => match encoded.filter(|_| index == 0) {
                    Some(encoded) => {
                        let measured: Result<[Value; 2], _> = self.host.values(Ask::Measure(stream.handle)).await;
                        if let Ok([Value::Integer(length), Value::Integer(consumed)]) = measured {
                            let rest = encoded.saturating_sub(consumed);
                            expanded = length.saturating_add(rest.saturating_mul(FLATE_FACTOR));
                            1
                        } else {
                            FLATE_FACTOR
                        }
                    }
                    None => FLATE_FACTOR,
                },
                b"LZWDecode" | b"LZW" => 4096,
                b"RunLengthDecode" | b"RL" => 128,
                b"ASCIIHexDecode" | b"AHx" | b"ASCII85Decode" | b"A85" => 1,
                b"DCTDecode" | b"DCT" | b"JPXDecode" if last => {
                    has_header = true;
                    1
                }
                b"CCITTFaxDecode" | b"CCF" if last => {
                    let (Value::Integer(width), Value::Integer(height)) = size else { return Err(Refusal::Limit) };
                    match parameters {
                        Some(Parameters {
                            columns: Value::Integer(columns),
                            rows: Value::Integer(rows),
                            end_of_block: Value::Boolean(false),
                        }) if (1..=width).contains(&columns) && (1..=height).contains(&rows) => {}
                        _ => return Err(Refusal::Limit),
                    }
                    expanded = expanded.max(raster);
                    1
                }
                _ => return Err(Refusal::Limit),
            };
            if expanded > MAXIMUM_BYTES / factor {
                return Err(Refusal::Limit);
            }
            expanded *= factor;
        }
        if expanded > MAXIMUM_BYTES / 2 {
            return Err(Refusal::Limit);
        }
        self.reserve(expanded.saturating_mul(2));
        self.dictionary(dictionary, depth + 1, false, false).await?;
        if has_header {
            let header = self.host.values(Ask::Image(stream.handle)).await?;
            let [Value::Integer(width), Value::Integer(height), Value::Integer(bits)] = header else {
                return Err(Refusal::Limit);
            };
            self.reserve((raster_bytes(width, height, bits) - raster).max(0));
        }
        Ok(())
    }

    async fn filters(&self, value: Value) -> Result<Vec<Vec<u8>>, Refusal> {
        let names = match value {
            Value::Absent => return Ok(Vec::new()),
            Value::Name(name) => return Ok(vec![name]),
            Value::Array(list) if list.count <= 8 => self.host.ask(Ask::Names(list.handle)).await,
            _ => return Err(Refusal::Limit),
        };
        let name = |(_, value)| if let Value::Name(name) = value { Ok(name) } else { Err(Refusal::Limit) };
        names.into_iter().map(name).collect()
    }

    async fn parameters(&self, value: Option<&Value>) -> Result<Option<Parameters>, Refusal> {
        let dictionary = match value {
            Some(Value::Null) => return Ok(None),
            Some(Value::Dictionary(dictionary)) => dictionary,
            _ => return Err(Refusal::Limit),
        };
        let [predictor, columns, colors, bits, rows, end_of_block] =
            self.host.values(Ask::Parameters(dictionary.handle)).await?;
        let integer = |value: &Value, usual| if let &Value::Integer(value) = value { value } else { usual };
        let predictor = integer(&predictor, 1);
        if !matches!(predictor, 1 | 2 | 10..=15) {
            return Err(Refusal::Limit);
        }
        let (width, colors, bits) = (integer(&columns, 1), integer(&colors, 1), integer(&bits, 8));
        if !(1..=65536).contains(&width) || !(1..=32).contains(&colors) || !matches!(bits, 1 | 2 | 4 | 8 | 16) {
            return Err(Refusal::Limit);
        }
        if predictor != 1 {
            self.reserve((width * colors * bits + 7) / 8 * 4);
        }
        Ok(Some(Parameters { columns, rows, end_of_block }))
    }
}

struct Parameters {
    columns: Value,
    rows: Value,
    end_of_block: Value,
}
