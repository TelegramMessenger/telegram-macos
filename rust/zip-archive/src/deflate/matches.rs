pub const WINDOW: usize = 32768;
pub const LOOKAHEAD: usize = 262;

const FARTHEST: usize = WINDOW - LOOKAHEAD;
const SLIDE: usize = 2 * WINDOW - LOOKAHEAD;
const LONGEST: usize = 258;
const FARTHEST_SHORT: usize = 4096;
const TRIES: u16 = 4096;
const TRIES_AFTER_GOOD: u16 = 1024;
const GOOD: usize = 32;
const NONE: u16 = u16::MAX;
const QUAD_BITS: u32 = 17;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct State {
    pub place: usize,
    has_literal: bool,
    length: u16,
    distance: u16,
}

impl State {
    pub fn new(place: usize) -> Self {
        Self {
            place,
            has_literal: false,
            length: 2,
            distance: 0,
        }
    }

    pub fn finish(&self, bytes: &[u8], symbols: &mut Vec<u32>) {
        if self.has_literal {
            symbols.push(u32::from(bytes[self.place - 1]));
        }
    }
}

pub struct Input<'a> {
    pub bytes: &'a [u8],
    pub stream: u64,
    pub origin: usize,
    pub is_whole: bool,
}

impl Input<'_> {
    pub fn stop(&self) -> usize {
        if self.is_whole {
            self.bytes.len()
        } else {
            (self.bytes.len() + 1).saturating_sub(LOOKAHEAD)
        }
    }
}

pub struct Links {
    triple_heads: Vec<(u32, u16)>,
    quad_heads: Vec<u32>,
    clock: usize,
    stream: u64,
    end: usize,
    start: usize,
    triples: Vec<u16>,
    ranks: Vec<u16>,
    quads: Vec<u16>,
}

impl Links {
    pub fn new() -> Self {
        Self {
            triple_heads: vec![(0, 0); 1 << 15],
            quad_heads: vec![0; 1 << QUAD_BITS],
            clock: 1,
            stream: u64::MAX,
            end: 0,
            start: 0,
            triples: Vec::new(),
            ranks: Vec::new(),
            quads: Vec::new(),
        }
    }

    pub fn fill(&mut self, input: &Input, from: usize, to: usize) {
        let bytes = input.bytes;
        let to = (to + LONGEST).min(bytes.len());
        self.start = from.saturating_sub(WINDOW);
        let mut kept = 0;
        if self.stream == input.stream
            && (input.origin + from..=input.origin + to).contains(&self.end)
        {
            kept = self.end - input.origin - self.start;
        }
        if self.clock + to > i32::MAX as usize {
            self.triple_heads.fill((0, 0));
            self.quad_heads.fill(0);
            self.clock = 1;
            kept = 0;
        }
        for links in [&mut self.triples, &mut self.ranks, &mut self.quads] {
            links.drain(..links.len() - kept);
            links.resize(to - self.start, NONE);
        }
        self.stream = input.stream;
        self.end = input.origin + to;

        let next = self.start + kept;
        let places = self.triples[kept..]
            .iter_mut()
            .zip(&mut self.ranks[kept..])
            .zip(&mut self.quads[kept..]);
        let mut now = self.clock as u32;
        let (mut triple, mut fourfold) = (0, 0);
        let (mut head, mut uses) = (0, 0u16);
        let mut before = None;
        for (quad, ((triple_link, rank), quad_link)) in bytes[next..].windows(4).zip(places) {
            let word = u32::from_le_bytes([quad[0], quad[1], quad[2], quad[3]]);
            if before == Some(word) {
                *triple_link = 1;
                *quad_link = 1;
            } else {
                if before.is_some() {
                    self.triple_heads[triple] = (head, uses);
                    self.quad_heads[fourfold] = head;
                }
                before = Some(word);
                triple = triple_slot(quad[0], quad[1], quad[2]);
                fourfold = (word.wrapping_mul(0x9E37_79B1) >> (32 - QUAD_BITS)) as usize;
                (head, uses) = self.triple_heads[triple];
                *triple_link = link(head, now);
                *quad_link = link(self.quad_heads[fourfold], now);
            }
            uses = uses.wrapping_add(1);
            *rank = uses;
            head = now;
            now += 1;
        }
        if before.is_some() {
            self.triple_heads[triple] = (head, uses);
            self.quad_heads[fourfold] = head;
        }
        if to == bytes.len() && to >= next + 3 {
            let last = to - 3;
            let slot = triple_slot(bytes[last], bytes[last + 1], bytes[last + 2]);
            let (head, uses) = self.triple_heads[slot];
            self.triple_heads[slot] = (now, uses.wrapping_add(1));
            self.triples[last - self.start] = link(head, now);
            self.ranks[last - self.start] = uses.wrapping_add(1);
        }
        self.clock += to - next;
    }

    fn search(&self, input: &Input, place: usize, before: usize) -> Option<(usize, usize)> {
        let found = if before > 3 {
            self.search_long(input, place, before, None)
        } else {
            let here = place - self.start;
            let first = usize::from(self.quads[here]);
            if first <= self.farthest(input, here, FARTHEST) && input.bytes.len() - place >= 4 {
                self.search_long(input, place, before, Some(first))
            } else {
                None
            }
        };
        if found.is_none() && before < 3 {
            self.search_short(input, place)
        } else {
            found
        }
    }

    fn search_long(
        &self,
        input: &Input,
        place: usize,
        before: usize,
        first_step: Option<usize>,
    ) -> Option<(usize, usize)> {
        let here = place - self.start;
        let bytes = &input.bytes[self.start..];
        let longest = LONGEST.min(bytes.len() - here);
        if before >= longest {
            return None;
        }
        let farthest = self.farthest(input, here, FARTHEST);
        let tries = if before >= GOOD {
            TRIES_AFTER_GOOD
        } else {
            TRIES
        };
        let ours = &bytes[here..here + longest];
        let mut best = before.max(3);
        let mut found = 0;
        let (mut offset, mut distance) = match first_step {
            Some(first) => (0, first),
            None => {
                let offset = self.rarest(here, best - 2);
                (offset, usize::from(self.quads[here + offset]))
            }
        };
        let mut end = word(ours, best - 3);
        let mut steps = 0;
        let rank_here = self.ranks[here];
        let mut quads = &self.quads[offset..];
        while distance <= farthest {
            steps += 1;
            if steps > 2 * TRIES {
                return self.search_slowly(input, place, before, tries);
            }
            let candidate = here - distance;
            if word(bytes, candidate + best - 3) == end {
                let length = same(&bytes[candidate..candidate + longest], ours);
                if length > best || (distance > usize::from(tries) && length >= 3) {
                    let tried = rank_here.wrapping_sub(self.ranks[candidate]);
                    if tried > tries || (distance == FARTHEST && !self.reaches(input, place, tried)) {
                        break;
                    }
                    if length > best {
                        best = length;
                        found = distance;
                        if length >= longest {
                            break;
                        }
                        offset = self.rarest(candidate, length - 3);
                        end = word(ours, best - 3);
                        quads = &self.quads[offset..];
                    }
                }
            }
            distance += usize::from(quads[candidate]);
        }
        (found > 0).then_some((best, found))
    }

    fn farthest(&self, input: &Input, here: usize, limit: usize) -> usize {
        let first = usize::from(input.origin + self.start == 0);
        limit.min(here.saturating_sub(first))
    }

    fn search_short(&self, input: &Input, place: usize) -> Option<(usize, usize)> {
        let here = place - self.start;
        let farthest = self.farthest(input, here, FARTHEST_SHORT);
        let bytes = &input.bytes[self.start..];
        let ours = bytes[here..].first_chunk::<3>()?;
        let mut distance = 0;
        loop {
            distance += usize::from(self.triples[here - distance]);
            if distance > farthest {
                return None;
            }
            if bytes[here - distance..].first_chunk() == Some(ours) {
                return Some((3, distance));
            }
        }
    }

    fn search_slowly(
        &self,
        input: &Input,
        place: usize,
        before: usize,
        tries: u16,
    ) -> Option<(usize, usize)> {
        let here = place - self.start;
        let farthest = self.farthest(input, here, FARTHEST);
        let bytes = &input.bytes[self.start..];
        let longest = LONGEST.min(bytes.len() - here);
        let ours = &bytes[here..here + longest];
        let mut best = before;
        let mut found = 0;
        let mut distance = 0;
        for tried in 1..=tries {
            let candidate = here - distance;
            distance += usize::from(self.triples[candidate]);
            if distance > farthest || (distance == FARTHEST && !self.reaches(input, place, tried)) {
                break;
            }
            let candidate = here - distance;
            let length = same(&bytes[candidate..candidate + longest], ours);
            if length > best {
                best = length;
                found = distance;
                if length >= longest {
                    break;
                }
            }
        }
        (found > 0 && (best > 3 || found <= FARTHEST_SHORT)).then_some((best, found))
    }

    fn reaches(&self, input: &Input, place: usize, tried: u16) -> bool {
        let absolute = input.origin + place;
        let is_slid = absolute >= SLIDE
            && (absolute - SLIDE).is_multiple_of(WINDOW)
            && input.bytes.len() - place < LOOKAHEAD;
        tried == 1 && !is_slid
    }

    fn rarest(&self, from: usize, count: usize) -> usize {
        let links = &self.quads[from..(from + count).min(self.quads.len())];
        let farthest = links.iter().fold(0, |farthest, link| farthest.max(*link));
        links.iter().position(|link| *link == farthest).unwrap_or(0)
    }

    pub fn parse(
        &self,
        input: &Input,
        state: &mut State,
        stop: usize,
        symbols: &mut Vec<u32>,
        mut visit: impl FnMut(&State, usize) -> bool,
    ) {
        let bytes = input.bytes;
        while state.place < stop && !visit(state, symbols.len()) {
            let place = state.place;
            let before = usize::from(state.length);
            let found = if bytes.len() - place >= 3 && before < LONGEST {
                self.search(input, place, before)
            } else {
                None
            };
            if before >= 3 && found.is_none() {
                symbols.push(u32::from(state.distance) << 16 | 0x100 | (before as u32 - 3));
                *state = State::new(place + before - 1);
                continue;
            }
            let (length, distance) = found.unwrap_or((2, 0));
            if state.has_literal {
                symbols.push(u32::from(bytes[place - 1]));
            }
            *state = State {
                place: place + 1,
                has_literal: true,
                length: length as u16,
                distance: distance as u16,
            };
        }
    }
}

fn link(head: u32, now: u32) -> u16 {
    (now - head).min(u32::from(NONE)) as u16
}

fn word(bytes: &[u8], place: usize) -> u32 {
    match bytes[place..].first_chunk() {
        Some(word) => u32::from_le_bytes(*word),
        None => 0,
    }
}

fn triple_slot(first: u8, second: u8, third: u8) -> usize {
    (usize::from(first) << 10 ^ usize::from(second) << 5 ^ usize::from(third)) & 0x7fff
}

fn same(first: &[u8], second: &[u8]) -> usize {
    let (first_words, first_tail) = first.as_chunks::<8>();
    let (second_words, second_tail) = second.as_chunks::<8>();
    let mut count = 0;
    for (one, other) in first_words.iter().zip(second_words) {
        let difference = u64::from_le_bytes(*one) ^ u64::from_le_bytes(*other);
        if difference != 0 {
            return count + difference.trailing_zeros() as usize / 8;
        }
        count += 8;
    }
    count
        + first_tail
            .iter()
            .zip(second_tail)
            .take_while(|(one, other)| one == other)
            .count()
}
