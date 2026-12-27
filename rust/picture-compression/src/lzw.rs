const CLEAR: usize = 256;
const END: usize = 257;
const FIRST: usize = 258;
const NONE: usize = CLEAR;
const CODES: usize = 4096;
const ROOM: usize = CODES + 8;
const SMALLEST_BUFFER: usize = 1 << 16;
const POLL_STEPS: usize = 1 << 16;

#[derive(Clone, Copy)]
pub enum Codes {
    Early,
    Late,
    Reversed,
}

#[derive(Clone, Copy, Default)]
struct Text {
    tail: u64,
    head: u64,
}

impl Text {
    fn new(byte: usize) -> Self {
        Self { tail: byte as u64, head: (byte as u64) << 32 | 1 }
    }

    fn length(self) -> usize {
        self.head as usize & 0xffff
    }

    fn up(self) -> usize {
        (self.head >> 16) as usize & (CODES - 1)
    }

    fn first(self) -> u64 {
        self.head >> 32
    }

    fn with(self, byte: u64, code: usize) -> Self {
        let place = self.head & 7;
        if place == 0 {
            Self { tail: byte, head: self.head & !0xffff_0000 | (code as u64) << 16 | 1 }
        } else {
            Self { tail: self.tail | byte << (place * 8), head: self.head + 1 }
        }
    }
}

pub const MAXIMUM_OUTPUT: usize = 512 << 20;

pub struct LzwReader<S, Stop> {
    source: S,
    position: usize,
    held: u64,
    held_count: usize,
    codes: Codes,
    texts: Box<[Text; CODES]>,
    next: usize,
    width: usize,
    last: usize,
    steps: usize,
    buffer: Vec<u8>,
    start: usize,
    end: usize,
    is_finished: bool,
    is_stopped: Stop,
}

impl<S: AsRef<[u8]>, Stop: FnMut() -> bool> LzwReader<S, Stop> {
    pub fn new(source: S, codes: Codes, is_stopped: Stop) -> Self {
        let mut texts = Box::new([Text::default(); CODES]);
        for (value, text) in texts[..CLEAR].iter_mut().enumerate() {
            *text = Text::new(value);
        }
        Self {
            source,
            position: 0,
            held: 0,
            held_count: 0,
            codes,
            texts,
            next: FIRST,
            width: 9,
            last: NONE,
            steps: 0,
            buffer: Vec::new(),
            start: 0,
            end: 0,
            is_finished: false,
            is_stopped,
        }
    }

    pub fn open(&mut self, source: S, codes: Codes) {
        (self.source, self.codes) = (source, codes);
        (self.position, self.held, self.held_count) = (0, 0, 0);
        (self.next, self.width, self.last, self.steps) = (FIRST, 9, NONE, 0);
        (self.start, self.end, self.is_finished) = (0, 0, false);
    }

    pub fn take(&mut self, count: usize) -> &[u8] {
        if self.end - self.start < count && !self.is_finished && !(self.is_stopped)() {
            let size = SMALLEST_BUFFER.max(count.saturating_mul(2)).saturating_add(ROOM);
            if self.buffer.len() < size {
                self.buffer.resize(size, 0);
            }
            self.buffer.copy_within(self.start..self.end, 0);
            (self.start, self.end) = (0, self.end - self.start);
            self.expand();
        }
        let start = self.start;
        self.start = self.end.min(start + count);
        &self.buffer[start..self.start]
    }

    pub fn read_all(mut self, size: usize) -> Vec<u8> {
        let size = size.min(MAXIMUM_OUTPUT);
        let mut room = size.min(SMALLEST_BUFFER.max(self.source.as_ref().len().saturating_mul(4)));
        while !self.is_finished && self.end < size {
            self.buffer.resize(room + ROOM, 0);
            self.expand();
            room = size.min(room.saturating_mul(2));
        }
        self.buffer.truncate(self.end.min(size));
        self.buffer
    }

    pub fn step_chunk(&mut self, size: usize) -> bool {
        let size = size.min(MAXIMUM_OUTPUT);
        let mut room = if self.buffer.is_empty() {
            size.min(SMALLEST_BUFFER.max(self.source.as_ref().len().saturating_mul(4)))
        } else {
            size.min(self.buffer.len().saturating_sub(ROOM).max(SMALLEST_BUFFER))
        };
        while !self.is_finished && self.end < size {
            if self.buffer.len() < room + ROOM {
                self.buffer.resize(room + ROOM, 0);
            }
            self.expand();
            room = size.min(room.saturating_mul(2));
        }
        self.end >= size
    }

    pub fn resume(&mut self) {
        self.is_finished = false;
    }

    pub fn is_finished(&self) -> bool {
        self.is_finished
    }

    pub fn take_output(&mut self, size: usize) -> Vec<u8> {
        let limit = self.end.min(size.min(MAXIMUM_OUTPUT));
        self.buffer.truncate(limit);
        std::mem::take(&mut self.buffer)
    }

    fn expand(&mut self) {
        match self.codes {
            Codes::Early => self.read_codes::<false, true>(),
            Codes::Late => self.read_codes::<false, false>(),
            Codes::Reversed => self.read_codes::<true, false>(),
        }
    }

    fn read_codes<const IS_REVERSED: bool, const IS_EARLY: bool>(&mut self) {
        let early = usize::from(IS_EARLY);
        let source = self.source.as_ref();
        let limit = self.buffer.len() - ROOM;
        let buffer = self.buffer.as_mut_slice();
        let texts = &mut *self.texts;
        let (mut position, mut held, mut held_count) = (self.position, self.held, self.held_count);
        let (mut next, mut width, mut last, mut end) = (self.next, self.width, self.last, self.end);
        let mut steps = self.steps;
        let mut last_text = texts[last];
        while end < limit {
            steps += 1;
            if steps == POLL_STEPS {
                steps = 0;
                if (self.is_stopped)() {
                    self.is_finished = true;
                    break;
                }
            }
            if held_count < width {
                if let Some(word) = source[position..].first_chunk() {
                    let count = (63 - held_count) / 8;
                    held |= if IS_REVERSED {
                        u64::from_le_bytes(*word) << held_count
                    } else {
                        u64::from_be_bytes(*word) >> held_count
                    };
                    position += count;
                    held_count += count * 8;
                } else {
                    while held_count <= 48 && position < source.len() {
                        let byte = u64::from(source[position]);
                        held |= if IS_REVERSED { byte << held_count } else { byte << (56 - held_count) };
                        position += 1;
                        held_count += 8;
                    }
                    if held_count < width {
                        self.is_finished = true;
                        break;
                    }
                }
            }
            let code = if IS_REVERSED {
                let code = held as usize & ((1 << width) - 1);
                held >>= width;
                code
            } else {
                let code = (held >> (64 - width)) as usize;
                held <<= width;
                code
            };
            held_count -= width;
            if code == CLEAR {
                (next, width, last) = (FIRST, 9, NONE);
                continue;
            }
            if code == END || code > next || code == next && last == NONE {
                self.is_finished = true;
                break;
            }
            let mut text = if code == next { last_text } else { texts[code & (CODES - 1)] };
            if last != NONE && next < CODES {
                let new = last_text.with(text.first(), last);
                texts[next] = new;
                if code == next {
                    text = new;
                }
                next += 1;
                if next == (1 << width) - early && width < 12 {
                    width += 1;
                }
            }
            (last, last_text) = (code, text);
            let Some(target) = buffer[end..].first_chunk_mut::<ROOM>() else {
                break;
            };
            end += text.length();
            let mut place = (text.length() - 1) & (CODES - 8);
            loop {
                target[place..place + 8].copy_from_slice(&text.tail.to_le_bytes());
                if place == 0 {
                    break;
                }
                place -= 8;
                text = texts[text.up()];
            }
        }
        (self.position, self.held, self.held_count) = (position, held, held_count);
        (self.next, self.width, self.last, self.end) = (next, width, last, end);
        self.steps = steps;
    }
}
