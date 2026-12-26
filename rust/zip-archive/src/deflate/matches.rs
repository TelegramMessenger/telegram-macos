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
const QUAD_BITS: u32 = 15;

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
}

pub struct Input<'a> {
    pub bytes: &'a [u8],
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
    triple_heads: Vec<u32>,
    triple_uses: Vec<u16>,
    quad_heads: Vec<u32>,
    clock: usize,
    start: usize,
    triples: Vec<u16>,
    ranks: Vec<u16>,
    quads: Vec<u16>,
}

impl Links {
    pub fn new() -> Self {
        Self {
            triple_heads: vec![0; 1 << 15],
            triple_uses: vec![0; 1 << 15],
            quad_heads: vec![0; 1 << QUAD_BITS],
            clock: usize::from(NONE),
            start: 0,
            triples: Vec::new(),
            ranks: Vec::new(),
            quads: Vec::new(),
        }
    }

    pub fn fill(&mut self, bytes: &[u8], from: usize, to: usize) {
        let start = from.saturating_sub(WINDOW);
        let to = (to + LONGEST).min(bytes.len());
        let count = to - start;
        if self.clock + count + usize::from(NONE) > u32::MAX as usize {
            self.triple_heads.fill(0);
            self.quad_heads.fill(0);
            self.clock = usize::from(NONE);
        }
        self.start = start;
        for links in [&mut self.triples, &mut self.ranks, &mut self.quads] {
            links.clear();
            links.resize(count, NONE);
        }
        let mut now = self.clock as u32;
        let places = self
            .triples
            .iter_mut()
            .zip(&mut self.ranks)
            .zip(&mut self.quads);
        for (quad, ((triple_link, rank), quad_link)) in bytes[start..].windows(4).zip(places) {
            let word = u32::from_le_bytes([quad[0], quad[1], quad[2], quad[3]]);
            let slot = triple_slot(quad[0], quad[1], quad[2]);
            *triple_link = link(&mut self.triple_heads[slot], now);
            self.triple_uses[slot] = self.triple_uses[slot].wrapping_add(1);
            *rank = self.triple_uses[slot];
            let slot = (word.wrapping_mul(0x9E37_79B1) >> (32 - QUAD_BITS)) as usize;
            *quad_link = link(&mut self.quad_heads[slot], now);
            now += 1;
        }
        if count >= 3 && to == bytes.len() {
            let last = bytes.len() - 3;
            let slot = triple_slot(bytes[last], bytes[last + 1], bytes[last + 2]);
            now = (self.clock + last - start) as u32;
            self.triples[last - start] = link(&mut self.triple_heads[slot], now);
            self.triple_uses[slot] = self.triple_uses[slot].wrapping_add(1);
            self.ranks[last - start] = self.triple_uses[slot];
        }
        self.clock += count + usize::from(NONE);
    }

    fn search(&self, input: &Input, place: usize, before: usize) -> Option<(usize, usize)> {
        let bytes = input.bytes;
        let longest = LONGEST.min(bytes.len() - place);
        if before >= longest {
            return None;
        }
        let tries = if before >= GOOD {
            TRIES_AFTER_GOOD
        } else {
            TRIES
        };
        let here = place - self.start;
        let rank = self.ranks[here];
        let mut best = before;
        let mut found = 0;
        let mut offset = self.rarest(here, best.saturating_sub(2).max(1));
        let mut cursor = here + offset;
        let mut steps = 0;
        if longest >= 4 {
            loop {
                let farther = cursor.checked_sub(usize::from(self.quads[cursor]));
                let Some(candidate) = farther.and_then(|cursor| cursor.checked_sub(offset)) else {
                    break;
                };
                cursor = candidate + offset;
                let distance = here - candidate;
                if distance > FARTHEST || input.origin + self.start + candidate == 0 {
                    break;
                }
                steps += 1;
                if steps > 2 * TRIES {
                    return self.search_slowly(input, place, before, tries);
                }
                let there = place - distance;
                let need = (best + 1).max(4);
                if bytes[there + need - 4..there + need] != bytes[place + need - 4..place + need] {
                    continue;
                }
                let length = same(
                    &bytes[there..there + longest],
                    &bytes[place..place + longest],
                );
                if length < need {
                    continue;
                }
                let tried = rank.wrapping_sub(self.ranks[candidate]);
                if tried > tries || (distance == FARTHEST && !self.reaches(input, place, tried)) {
                    break;
                }
                best = length;
                found = distance;
                if length >= longest {
                    break;
                }
                offset = self.rarest(candidate, length - 3);
                cursor = candidate + offset;
            }
        }
        if found > 0 {
            return Some((best, found));
        }
        if before > 2 {
            return None;
        }
        self.search_short(bytes, input.origin, place)
    }

    fn search_short(&self, bytes: &[u8], origin: usize, place: usize) -> Option<(usize, usize)> {
        let here = place - self.start;
        let mut candidate = here;
        loop {
            candidate = candidate.checked_sub(usize::from(self.triples[candidate]))?;
            let distance = here - candidate;
            let there = place - distance;
            if distance > FARTHEST_SHORT || origin + there == 0 {
                return None;
            }
            if bytes[there..there + 3] == bytes[place..place + 3] {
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
        let bytes = input.bytes;
        let longest = LONGEST.min(bytes.len() - place);
        let here = place - self.start;
        let mut candidate = here;
        let mut best = before;
        let mut found = 0;
        for tried in 1..=tries {
            let Some(farther) = candidate.checked_sub(usize::from(self.triples[candidate])) else {
                break;
            };
            candidate = farther;
            let distance = here - candidate;
            let there = place - distance;
            if distance > FARTHEST
                || input.origin + there == 0
                || (distance == FARTHEST && !self.reaches(input, place, tried))
            {
                break;
            }
            let length = same(
                &bytes[there..there + longest],
                &bytes[place..place + longest],
            );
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

    pub fn finish(input: &Input, state: &State, symbols: &mut Vec<u32>) {
        if state.has_literal {
            symbols.push(u32::from(input.bytes[state.place - 1]));
        }
    }
}

fn link(head: &mut u32, now: u32) -> u16 {
    let distance = now - *head;
    *head = now;
    distance.min(u32::from(NONE)) as u16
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
