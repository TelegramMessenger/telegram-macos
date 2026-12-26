mod blocks;
mod matches;

use blocks::{Bits, Block, SYMBOLS_PER_BLOCK};
use matches::{Input, Links, State, WINDOW};
use std::ops::Range;
use std::sync::mpsc::{Receiver, SyncSender, sync_channel};
use std::sync::{Mutex, PoisonError};

const SEGMENT: usize = 1 << 17;
const WORTH_A_THREAD: usize = 1 << 15;
const TRACED_STEPS: usize = 4096;

pub struct Stream {
    pub output: Bits,
    pub is_text: Option<bool>,
    origin: usize,
    state: State,
    block_start: usize,
    symbols: Vec<u32>,
}

impl Default for Stream {
    fn default() -> Self {
        Self {
            output: Bits::default(),
            is_text: None,
            origin: 0,
            state: State::new(0),
            block_start: 0,
            symbols: Vec::new(),
        }
    }
}

impl Stream {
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
    symbols: Vec<u32>,
    end: State,
}

struct Piece {
    symbols: Range<usize>,
    size: usize,
    block: Option<Block>,
}

pub struct Deflater {
    links: Vec<Links>,
    symbols: Vec<u32>,
}

impl Deflater {
    pub fn new(threads: usize) -> Self {
        Self {
            links: (0..threads.max(1)).map(|_| Links::new()).collect(),
            symbols: Vec::new(),
        }
    }

    pub fn batch_size(&self) -> usize {
        self.links.len() * SEGMENT * 2
    }

    pub fn run(&mut self, parts: &mut [Part]) {
        let work: usize = parts.iter().map(|part| part.bytes.len()).sum();
        let threads = (work / WORTH_A_THREAD).clamp(1, self.links.len());
        let mut segments = Vec::new();
        for part in parts.iter() {
            split(part, &mut segments);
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
        let mut ends = Vec::with_capacity(parts.len());
        for part in parts.iter_mut() {
            let stream = &mut *part.stream;
            let first = self.symbols.len();
            self.symbols.append(&mut stream.symbols);
            loop {
                let Some(segment) = segments.next() else {
                    break;
                };
                self.symbols.extend_from_slice(&segment.symbols);
                stream.state = segment.end;
                if segment.is_final() {
                    break;
                }
            }
            let mut start = first;
            while self.symbols.len() - start >= SYMBOLS_PER_BLOCK {
                pieces.push(Piece::new(&self.symbols, start..start + SYMBOLS_PER_BLOCK));
                start += SYMBOLS_PER_BLOCK;
            }
            if part.is_whole {
                let input = Input {
                    bytes: part.bytes,
                    origin: stream.origin,
                    is_whole: true,
                };
                Links::finish(&input, &stream.state, &mut self.symbols);
                pieces.push(Piece::new(&self.symbols, start..self.symbols.len()));
            } else {
                stream.symbols.extend_from_slice(&self.symbols[start..]);
            }
            ends.push(pieces.len());
        }

        let symbols = &self.symbols;
        in_parallel(&mut self.links[..threads], &mut pieces, |_, piece| {
            piece.block = Some(Block::new(&symbols[piece.symbols.clone()], piece.size));
        });

        let mut pieces = pieces.into_iter();
        let mut done = 0;
        for (part, end) in parts.iter_mut().zip(ends) {
            let stream = &mut *part.stream;
            for (index, piece) in pieces.by_ref().take(end - done).enumerate() {
                let Some(block) = piece.block else { continue };
                stream.is_text.get_or_insert(block.is_text);
                let start = stream.block_start.checked_sub(stream.origin);
                let bytes = start.map_or(&[][..], |start| &part.bytes[start..start + piece.size]);
                stream
                    .output
                    .append(&block, bytes, part.is_whole && done + index + 1 == end);
                stream.block_start += piece.size;
            }
            done = end;
            if part.is_whole {
                stream.output.align();
            }
        }
    }
}

impl Piece {
    fn new(all: &[u32], symbols: Range<usize>) -> Self {
        let size = all[symbols.clone()]
            .iter()
            .map(|symbol| {
                if *symbol < 256 {
                    1
                } else {
                    (*symbol as usize & 0xff) + 3
                }
            })
            .sum();
        Self {
            symbols,
            size,
            block: None,
        }
    }
}

fn split<'a>(part: &Part<'a>, segments: &mut Vec<Segment<'a>>) {
    let input = || Input {
        bytes: part.bytes,
        origin: part.stream.origin,
        is_whole: part.is_whole,
    };
    let stop = input().stop();
    let mut start = part.stream.state;
    let mut before = None;
    loop {
        let left = stop.saturating_sub(start.place);
        let is_final = left < 2 * SEGMENT;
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
            symbols: Vec::new(),
            end: start,
        });
        if is_final {
            return;
        }
        start = State::new(stop);
        before = next;
    }
}

impl Segment<'_> {
    fn is_final(&self) -> bool {
        self.after.is_none()
    }

    fn parse(&mut self, links: &mut Links) {
        let mut state = self.start;
        if state.place < self.stop {
            links.fill(self.input.bytes, state.place, self.stop);
        }
        let mut symbols = Vec::new();
        let mut trace = Vec::new();
        let is_first = self.before.is_none();
        links.parse(
            &self.input,
            &mut state,
            self.stop,
            &mut symbols,
            |state, count| {
                if !is_first && trace.len() < TRACED_STEPS {
                    trace.push((*state, count));
                }
                false
            },
        );
        if let Some(Ok(mut before)) = self.before.take().map(|before| before.recv()) {
            let mut joined = Vec::with_capacity(symbols.len() + TRACED_STEPS);
            let mut trace = trace.into_iter().peekable();
            let mut kept = None;
            links.parse(
                &self.input,
                &mut before,
                self.stop,
                &mut joined,
                |state, _| {
                    while trace
                        .next_if(|(traced, _)| traced.place < state.place)
                        .is_some()
                    {}
                    kept = trace
                        .peek()
                        .filter(|(traced, _)| traced == state)
                        .map(|(_, count)| *count);
                    kept.is_some()
                },
            );
            match kept {
                Some(count) => joined.extend_from_slice(&symbols[count..]),
                None => state = before,
            }
            symbols = joined;
        }
        if let Some(after) = self.after.as_ref() {
            let _ = after.send(state);
        }
        self.symbols = symbols;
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
            scope.spawn(|| run(space));
        }
        run(first);
    });
}
