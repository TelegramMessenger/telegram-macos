use super::{Frequencies, Token, distance_code, prefix};
use std::array;

const LONGEST: usize = 4096;
const WINDOW: usize = 1 << 20;

struct Nearby {
    distances: [usize; 4],
    lengths: [usize; 4],
}

impl Nearby {
    fn new(width: usize) -> Self {
        let mut distances = [1, width, width + 1, width.saturating_sub(1).max(1)];
        for i in 1..4 {
            if distances[..i].contains(&distances[i]) {
                distances[i] = 0
            }
        }
        Self { distances, lengths: [0; 4] }
    }

    #[inline]
    fn advance(&mut self, values: &[u8], index: usize) {
        for (len, distance) in self.lengths.iter_mut().zip(self.distances) {
            if distance == 0 || distance > index {
                continue;
            }
            if *len > 0 && *len < LONGEST {
                *len -= 1;
                continue;
            }
            let mut n = len.saturating_sub(1);
            let limit = (values.len() - index).min(LONGEST);
            while n < limit && values[index + n] == values[index + n - distance] {
                n += 1
            }
            *len = n;
        }
    }
}

struct History {
    heads: Vec<u32>,
    previous: Vec<u32>,
    flat: usize,
}

impl History {
    fn new(len: usize) -> Self {
        Self { heads: vec![u32::MAX; 1 << 14], previous: vec![u32::MAX; len.min(WINDOW)], flat: 0 }
    }

    fn find(&mut self, values: &[u8], index: usize, nearby: &Nearby) -> Token {
        let mut found = Token::default();
        let limit = (values.len() - index).min(256);
        if limit < 4 {
            return found;
        }
        let word = u32::from_le_bytes(array::from_fn(|i| values[index + i]));
        let slot = (word.wrapping_mul(0x9e37_79b1) >> 18) as usize;
        let mut candidate = self.heads[slot] as usize;
        self.previous[index & (WINDOW - 1)] = candidate as u32;
        self.heads[slot] = index as u32;
        let inside = self.flat >= 8 && nearby.lengths[0] >= 4;
        self.flat = if index > 0 && values[index] == values[index - 1] { self.flat + 1 } else { 1 };
        let mut best = nearby.lengths.into_iter().max().unwrap_or(0).max(3);
        if best >= limit || inside {
            return found;
        }
        for _ in 0..8 {
            if candidate >= index || index - candidate > WINDOW - 120 {
                break;
            }
            if values[candidate + best] == values[index + best] && values[candidate] == values[index] {
                let mut length = 1;
                while length < limit && values[candidate + length] == values[index + length] {
                    length += 1
                }
                if length > best {
                    best = length;
                    found = Token::copy(length, index - candidate);
                    if best == limit {
                        break;
                    }
                }
            }
            candidate = self.previous[candidate & (WINDOW - 1)] as usize;
        }
        found
    }
}

fn greedy(values: &[u8], width: usize) -> (Vec<Token>, Frequencies) {
    let mut counts = Frequencies::new();
    let mut near = Nearby::new(width);
    let mut history = History::new(values.len());
    let mut far = Vec::with_capacity(values.len());
    let mut next = 0;
    for (i, &byte) in values.iter().enumerate() {
        near.advance(values, i);
        let copy = history.find(values, i, &near);
        far.push(copy);
        if i == next {
            let mut token = Token::literal(byte);
            for (length, distance) in near.lengths.into_iter().zip(near.distances) {
                if length > 2 && length > token.len() {
                    token = Token::copy(length, distance)
                }
            }
            if copy.len() > token.len() {
                token = copy
            }
            counts.add(token, width);
            next += token.len();
        }
    }
    (far, counts)
}

fn prices<const N: usize>(counts: [u32; N]) -> [f32; N] {
    let total = (counts.iter().sum::<u32>().max(1) as f32).log2();
    counts.map(|n| if n == 0 { total + 2. } else { total - (n as f32).log2() })
}

struct Path {
    distance: [f32; 40],
    lengths: Vec<f32>,
    parts: [usize; 23],
    costs: Vec<f32>,
    pending: Vec<Token>,
}

impl Path {
    fn new(len: usize, literals: &[f32; 280], distance: [f32; 40]) -> Self {
        let lengths = (0..=len.min(LONGEST))
            .map(|n| {
                let (code, bits, _) = prefix(n.max(1));
                literals[256 + code] + bits as f32
            })
            .collect();
        let parts = array::from_fn(|i| {
            let code = i + 1;
            if code < 4 { code + 1 } else { (3 + code % 2) << ((code - 2) / 2) }
        });
        let mut costs = vec![f32::INFINITY; len.min(LONGEST) + 1];
        costs[0] = 0.;
        Self { distance, lengths, parts, costs, pending: vec![Token::default(); len.min(LONGEST) + 1] }
    }

    fn price(&self, distance: usize, width: usize) -> f32 {
        let (code, bits, _) = prefix(distance_code(distance, width));
        self.distance[code] + bits as f32
    }

    #[inline]
    fn improve(&mut self, index: usize, cost: f32, token: Token) {
        let slot = index % (LONGEST + 1);
        if cost < self.costs[slot] {
            self.costs[slot] = cost;
            self.pending[slot] = token;
        }
    }

    #[inline(always)]
    fn copy(&mut self, i: usize, start: f32, token: Token, previous: usize) {
        let length = token.len();
        self.improve(i + length, start + self.lengths[length], token);
        if previous < length {
            for part in self.parts {
                if part >= length {
                    break;
                }
                self.improve(i + part, start + self.lengths[part], Token::copy(part, token.distance()));
            }
        }
    }

    fn take(&mut self, index: usize) -> (f32, Token) {
        let slot = index % (LONGEST + 1);
        let total = self.costs[slot];
        self.costs[slot] = f32::INFINITY;
        (total, self.pending[slot])
    }
}

fn finish(mut steps: Vec<Token>) -> Vec<Token> {
    let mut index = steps.len();
    let mut start = index;
    while index > 0 {
        let token = steps[index - 1];
        index -= token.len();
        start -= 1;
        steps[start] = token;
    }
    steps.drain(..start);
    steps
}

pub(super) fn tokens(values: &[u8], width: usize) -> Vec<Token> {
    let (mut steps, counts) = greedy(values, width);
    let literals = prices(counts.literals);
    let mut path = Path::new(values.len(), &literals, prices(counts.distances));
    let mut near = Nearby::new(width);
    let distance_prices = near.distances.map(|d| path.price(d.max(1), width));
    let mut previous_far = 0;
    for (i, &value) in values.iter().enumerate() {
        let copy = steps[i];
        let (total, previous_step) = path.take(i);
        if i > 0 {
            steps[i - 1] = previous_step
        }
        let previous = near.lengths;
        near.advance(values, i);
        path.improve(i + 1, total + literals[value as usize], Token::literal(value));
        for place in 0..4 {
            let length = near.lengths[place];
            if length > 1 {
                let token = Token::copy(length, near.distances[place]);
                path.copy(i, total + distance_prices[place], token, previous[place]);
            }
        }
        if copy.len() > 1 {
            let price = path.price(copy.distance(), width);
            path.copy(i, total + price, copy, previous_far);
        }
        previous_far = copy.len();
    }
    let end = values.len();
    steps[end - 1] = path.take(end).1;
    finish(steps)
}
