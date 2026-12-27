mod blocks;
mod matches;

use blocks::{Bits, Block, SYMBOLS_PER_BLOCK};
use matches::{Input, Links, State, WINDOW};
use std::ops::Range;
use std::sync::mpsc::{Receiver, SyncSender, sync_channel};
use std::sync::{Mutex, PoisonError};

const SEGMENT: usize = 1 << 16;
const WORTH_A_THREAD: usize = 1 << 15;
const TRACED_STEPS: usize = 4096;

pub struct Stream {
    pub output: Bits,
    pub is_text: Option<bool>,
    number: u64,
    origin: usize,
    state: State,
    block_start: usize,
    symbols: Vec<u32>,
}

impl Stream {
    pub fn new(number: u64) -> Self {
        Self {
            output: Bits::default(),
            is_text: None,
            number,
            origin: 0,
            state: State::new(0),
            block_start: 0,
            symbols: Vec::new(),
        }
    }

    pub fn drop_used(&mut self) -> usize {
        let used = self.state.place.saturating_sub(2 * WINDOW);
        self.origin += used;
        self.state.place -= used;
        used
    }
}

pub struct Part<'a> {
    pub stream: &'a mut Stream,
    pub bytes: &'a [u8],
    pub is_whole: bool,
}

struct Segment<'a> {
    input: Input<'a>,
    start: State,
    stop: usize,
    before: Option<Receiver<State>>,
    after: Option<SyncSender<State>>,
    joined: Vec<u32>,
    symbols: Vec<u32>,
    used: usize,
    end: State,
    is_final: bool,
}

struct Piece {
    part: usize,
    is_last: bool,
    symbols: Range<usize>,
    size: usize,
    output: Vec<u8>,
    block: Option<Block>,
}

pub struct Deflater {
    threads: usize,
    links: Vec<Links>,
    symbols: Vec<u32>,
    buffers: Vec<Vec<u32>>,
    outputs: Vec<Vec<u8>>,
}

impl Deflater {
    pub fn new(threads: usize) -> Self {
        Self {
            threads: threads.max(1),
            links: Vec::new(),
            symbols: Vec::new(),
            buffers: Vec::new(),
            outputs: Vec::new(),
        }
    }

    pub fn batch_size(&self) -> usize {
        self.threads * SEGMENT * 2
    }

    pub fn run(&mut self, parts: &mut [Part]) {
        let work: usize = parts.iter().map(|part| part.bytes.len()).sum();
        let threads = (work / WORTH_A_THREAD).clamp(1, self.threads);
        if self.links.len() < threads {
            self.links.resize_with(threads, Links::new);
        }
        let mut segments = Vec::new();
        for part in parts.iter() {
            split(part, threads, &mut self.buffers, &mut segments);
        }
        in_parallel(
            &mut self.links[..threads],
            &mut segments,
            |links, segment| {
                segment.parse(links);
            },
        );

        self.symbols.clear();
        let mut segments = segments.into_iter();
        let mut pieces = Vec::new();
        for (index, part) in parts.iter_mut().enumerate() {
            let stream = &mut *part.stream;
            let mut start = self.symbols.len();
            self.symbols.append(&mut stream.symbols);
            for mut segment in segments.by_ref() {
                self.symbols.append(&mut segment.joined);
                self.symbols
                    .extend_from_slice(&segment.symbols[segment.used..]);
                if segment.symbols.capacity() >= SEGMENT {
                    segment.symbols.clear();
                    self.buffers.push(segment.symbols);
                }
                stream.state = segment.end;
                if segment.is_final {
                    break;
                }
            }
            let mut cut = |symbols: &[u32], range: Range<usize>, is_last: bool| {
                pieces.push(Piece {
                    part: index,
                    is_last,
                    size: symbols[range.clone()].iter().map(size).sum(),
                    symbols: range,
                    output: self.outputs.pop().unwrap_or_default(),
                    block: None,
                });
            };
            while self.symbols.len() - start >= SYMBOLS_PER_BLOCK {
                cut(&self.symbols, start..start + SYMBOLS_PER_BLOCK, false);
                start += SYMBOLS_PER_BLOCK;
            }
            if part.is_whole {
                stream.state.finish(part.bytes, &mut self.symbols);
                cut(&self.symbols, start..self.symbols.len(), true);
            } else {
                stream.symbols.extend_from_slice(&self.symbols[start..]);
            }
        }

        let symbols = &self.symbols;
        in_parallel(&mut self.links[..threads], &mut pieces, |_, piece| {
            piece.block = Some(Block::new(
                &symbols[piece.symbols.clone()],
                piece.size,
                std::mem::take(&mut piece.output),
            ));
        });

        for piece in pieces {
            let Some(mut block) = piece.block else {
                continue;
            };
            let part = &mut parts[piece.part];
            let stream = &mut *part.stream;
            stream.is_text.get_or_insert(block.is_text);
            let start = stream.block_start.checked_sub(stream.origin);
            let bytes = start.map_or(&[][..], |start| &part.bytes[start..start + piece.size]);
            stream.output.append(&block, bytes, piece.is_last);
            stream.block_start += piece.size;
            self.outputs.push(block.take_buffer());
            if piece.is_last {
                stream.output.align();
            }
        }
    }
}

fn size(symbol: &u32) -> usize {
    match symbol >> 16 {
        0 => 1,
        _ => (*symbol as usize & 0xff) + 3,
    }
}

fn split<'a>(
    part: &Part<'a>,
    threads: usize,
    buffers: &mut Vec<Vec<u32>>,
    segments: &mut Vec<Segment<'a>>,
) {
    let input = || Input {
        bytes: part.bytes,
        stream: part.stream.number,
        origin: part.stream.origin,
        is_whole: part.is_whole,
    };
    let stop = input().stop();
    let mut start = part.stream.state;
    let mut before = None;
    loop {
        let left = stop.saturating_sub(start.place);
        let is_final = threads == 1 || left < 2 * SEGMENT;
        let stop = if is_final {
            stop
        } else {
            start.place + SEGMENT
        };
        let (after, next) = if is_final {
            (None, None)
        } else {
            let (after, next) = sync_channel(1);
            (Some(after), Some(next))
        };
        segments.push(Segment {
            input: input(),
            start,
            stop,
            before,
            after,
            joined: Vec::new(),
            symbols: buffers.pop().unwrap_or_default(),
            used: 0,
            end: start,
            is_final,
        });
        if is_final {
            return;
        }
        start = State::new(stop);
        before = next;
    }
}

impl Segment<'_> {
    fn parse(&mut self, links: &mut Links) {
        let after = self.after.take();
        let mut state = self.start;
        if state.place < self.stop {
            links.fill(&self.input, state.place, self.stop);
        }
        self.symbols
            .reserve(self.stop.saturating_sub(state.place) + 1);
        let mut trace = Vec::new();
        let is_first = self.before.is_none();
        links.parse(
            &self.input,
            &mut state,
            self.stop,
            &mut self.symbols,
            |state, count| {
                if !is_first && trace.len() < TRACED_STEPS {
                    trace.push((*state, count));
                }
                false
            },
        );
        if let Some(Ok(mut before)) = self.before.take().map(|before| before.recv()) {
            let mut trace = trace.into_iter().peekable();
            let mut used = None;
            links.parse(
                &self.input,
                &mut before,
                self.stop,
                &mut self.joined,
                |state, _| {
                    while trace
                        .next_if(|(traced, _)| traced.place < state.place)
                        .is_some()
                    {}
                    used = trace
                        .peek()
                        .filter(|(traced, _)| traced == state)
                        .map(|(_, count)| *count);
                    used.is_some()
                },
            );
            self.used = used.unwrap_or(self.symbols.len());
            if used.is_none() {
                state = before;
            }
        }
        if let Some(after) = after {
            let _ = after.send(state);
        }
        self.end = state;
    }
}

fn in_parallel<Space: Send, Item: Send>(
    spaces: &mut [Space],
    items: &mut [Item],
    work: impl Fn(&mut Space, &mut Item) + Sync,
) {
    let queue = Mutex::new(items.iter_mut());
    let run = |space: &mut Space| {
        loop {
            let next = queue.lock().unwrap_or_else(PoisonError::into_inner).next();
            let Some(item) = next else { break };
            work(space, item);
        }
    };
    std::thread::scope(|scope| {
        let Some((first, others)) = spaces.split_first_mut() else {
            return;
        };
        for space in others {
            let _ = std::thread::Builder::new().spawn_scoped(scope, || run(space));
        }
        run(first);
    });
}
