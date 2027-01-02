use crate::table::*;

const BLOCK: usize = 32;
const HELD: [usize; 16] = [2, 3, 4, 4, 4, 4, 4, 2, 2, 2, 2, 4, 0, 0, 0, 0];
const FARTHEST: usize = 4;
const NON_JOINER: char = '\u{200C}';

#[inline(always)]
fn ascii_bits(byte: u8) -> u16 {
    if byte <= 0x20 || byte == 0x7F {
        HIDDEN
    } else if byte.is_ascii_alphabetic() {
        LETTER
    } else {
        0
    }
}

#[derive(Clone, Copy)]
pub(crate) struct Letter {
    pub value: char,
    pub bits: u16,
    pub end: usize,
}

impl Letter {
    fn has(self, bits: u16) -> bool {
        self.bits & bits != 0
    }

    fn held(self) -> usize {
        if self.has(HOLDER) { HELD[self.value as usize % HELD.len()] } else { 0 }
    }

    fn joins_korean(self, next: Self) -> bool {
        if self.bits & next.bits & KOREAN == 0 {
            return false;
        }
        let part = |value: u32, syllable: u32| match value {
            0..0x1160 => 0,
            0x1160..0x11A8 => 1,
            0x11A8..0xAC00 => 2,
            _ => syllable,
        };
        let value = self.value as u32;
        let left = part(value, if value % 28 == 0xAC00 % 28 { 1 } else { 2 });
        let right = part(next.value as u32, 0);
        right == left || right == left + 1
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Scene {
    Sign,
    Ahead,
    Near,
    Picture,
    Joined,
    Tail,
}

impl Scene {
    fn start(bits: u16) -> Option<Self> {
        match bits & (SIGN | PICTURE) {
            0 => None,
            SIGN => Some(Self::Sign),
            _ => Some(Self::Picture),
        }
    }

    fn next(self, bits: u16) -> Option<Self> {
        use Scene::*;
        let is = |wanted: u16| bits & wanted != 0;
        match self {
            Sign if is(SIGN) => Some(Sign),
            Sign | Ahead if is(PASSES) => Some(Ahead),
            Sign | Ahead if is(JOINER) => Some(Near),
            Sign | Ahead | Near | Joined if is(PICTURE) => Some(Picture),
            Picture if is(PASSES) => Some(Picture),
            Picture if is(JOINER) => Some(Joined),
            Picture | Joined | Tail if is(TRAILS | JOINER) => Some(Tail),
            _ => None,
        }
    }

    fn has_picture(self) -> bool {
        matches!(self, Self::Picture | Self::Joined | Self::Tail)
    }
}

struct Before {
    letter: Letter,
    first: Letter,
    chain: usize,
    bound: bool,
    bridged: bool,
    odd_flag: bool,
    scene: Option<(Scene, usize)>,
}

pub(crate) struct Walk<'a> {
    text: &'a str,
    pub at: usize,
    pub unit: usize,
    before: Option<Before>,
    held: usize,
    no_scene: usize,
}

fn plain_blocks(text: &[u8], room: usize) -> (usize, usize) {
    let (mut length, mut shown) = (0, 0);
    while let Some(block) = text.get(length..=length + BLOCK) {
        let mut not_ascii = block[BLOCK] >= 0x80;
        let mut count = 0u8;
        for &byte in &block[..BLOCK] {
            not_ascii |= byte >= 0x80;
            count += u8::from(byte.is_ascii_graphic());
        }
        let count = usize::from(count);
        if not_ascii || shown + count >= room {
            break;
        }
        length += BLOCK;
        shown += count;
    }
    let len = text.len();
    while length < len && shown < room {
        let byte = text[length];
        if byte >= 0x80 || (length + 1 < len && text[length + 1] >= 0x80) {
            break;
        }
        shown += usize::from(byte.is_ascii_graphic());
        length += 1;
    }
    (length, shown)
}

impl<'a> Walk<'a> {
    pub fn new(text: &'a str) -> Self {
        Self { text, at: 0, unit: 0, before: None, held: 0, no_scene: 0 }
    }

    pub fn letter(&self, at: usize) -> Option<Letter> {
        let value = self.text[at..].chars().next()?;
        Some(Letter { value, bits: bits(value), end: at + value.len_utf8() })
    }

    fn next_with(&self, at: usize, bits: u16) -> Option<Letter> {
        self.letter(at).filter(|letter| letter.has(bits))
    }

    fn leads_to_mark(&self, letter: Letter) -> bool {
        letter.value == NON_JOINER && self.next_with(letter.end, COMBINING).is_some()
    }

    fn with_joiner(&self, end: usize) -> usize {
        self.next_with(end, JOINER).map_or(end, |joiner| joiner.end)
    }

    fn first(&self, letter: Letter) -> Letter {
        self.before
            .as_ref()
            .filter(|before| letter.has(MARK) || before.letter.joins_korean(letter))
            .map_or(letter, |before| before.first)
    }

    fn chain(&self, letter: Letter) -> usize {
        let goes_on = |before: &&Before| {
            letter.has(MARK)
                || letter.has(LETTER) && (before.bound || before.bridged)
                || before.letter.joins_korean(letter)
        };
        self.before.as_ref().filter(goes_on).map_or(self.at, |before| before.chain)
    }

    fn scene(&self, letter: Letter) -> Option<(Scene, usize)> {
        let known = self.before.as_ref().and_then(|before| before.scene);
        known
            .and_then(|(scene, start)| Some((scene.next(letter.bits)?, start)))
            .or_else(|| Some((Scene::start(letter.bits)?, self.at)))
    }

    pub fn pass(&mut self, letter: Letter) {
        let first = self.first(letter);
        self.before = Some(Before {
            letter,
            first,
            chain: self.chain(letter),
            bound: letter.has(BINDER)
                && self.before.is_some()
                && first.bits & (LETTER | JOINER) == LETTER
                && first.value <= '\u{FFFF}',
            bridged: letter.has(JOINER) && self.before.as_ref().is_some_and(|before| before.bound),
            odd_flag: letter.has(FLAG) && !self.before.as_ref().is_some_and(|before| before.odd_flag),
            scene: self.scene(letter),
        });
        self.unit += letter.value.len_utf16();
        self.at = letter.end;
        if letter.has(HOLDER) {
            self.held = self.held.max(self.unit + letter.held());
        }
    }

    pub fn plain(&mut self, room: usize) -> usize {
        if self.unit < self.held {
            return 0;
        }
        let bytes = self.text.as_bytes();
        let (start, mut shown, mut last) = (self.at, 0, None);
        if bytes.get(start).is_some_and(|&b| b < 0x80) {
            let (length, count) = plain_blocks(&bytes[start..], room);
            if length > 0 {
                let last_at = start + length - 1;
                let last_byte = bytes[last_at];
                self.at = start + length;
                self.unit += length;
                shown = count;
                last = Some(Letter { value: char::from(last_byte), bits: ascii_bits(last_byte), end: self.at });
            }
        }
        if shown < room
            && let Some(mut letter) = self.letter(self.at)
        {
            while shown < room && !letter.has(!(LETTER | HIDDEN | KOREAN)) {
                let mut next = self.letter(letter.end);
                if let Some(next) = next
                    && next.has(MARK | JOINER | COMBINING | KOREAN | HIDDEN)
                    && (next.has(MARK | JOINER | COMBINING) || letter.joins_korean(next) || self.leads_to_mark(next))
                {
                    break;
                }
                if letter.value.is_ascii() && next.is_some_and(|next| next.value.is_ascii()) {
                    let (length, count) = plain_blocks(&bytes[self.at..], room - shown);
                    if length > 0 {
                        let last_at = self.at + length - 1;
                        let last_byte = bytes[last_at];
                        self.at += length;
                        self.unit += length;
                        shown += count;
                        last = Some(Letter { value: char::from(last_byte), bits: ascii_bits(last_byte), end: self.at });
                        if shown >= room {
                            break;
                        }
                        let Some(after) = self.letter(self.at) else { break };
                        letter = after;
                        continue;
                    }
                }
                shown += usize::from(!letter.has(HIDDEN));
                self.at = letter.end;
                self.unit += letter.value.len_utf16();
                last = Some(letter);
                let Some(next_letter) = next.take() else { break };
                letter = next_letter;
            }
        }
        if let Some(last) = last {
            self.unit -= last.value.len_utf16();
            self.at -= last.value.len_utf8();
            if self.at > start {
                self.before = None;
            }
            self.pass(last);
        }
        shown
    }

    fn cell(&self, first: Letter) -> Letter {
        let mut last = first;
        while let Some(next) = self.next_with(last.end, KOREAN)
            && last.joins_korean(next)
        {
            last = next;
        }
        while let Some(next) = self.next_with(last.end, MARK) {
            last = next;
        }
        last
    }

    fn holding(&self, holder: Letter) -> Option<usize> {
        let mut left = holder.held();
        let (mut end, mut next) = (holder.end, holder.end);
        let mut cell = self.cell(holder).end;
        loop {
            let units = self.text[next..cell].encode_utf16().count();
            if units > left {
                return Some(self.with_joiner(end));
            }
            left -= units;
            (end, next) = (cell, cell);
            if left == 0 {
                return Some(end);
            }
            cell = self.cell(self.letter(end)?).end;
        }
    }

    fn held_end(&self, first: Letter, bound: usize) -> Option<usize> {
        if self.unit >= self.held && first.held() == 0 {
            return None;
        }
        let mut holders = [None; FARTHEST + 1];
        holders[0] = Some(first).filter(|first| first.held() > 0);
        let (mut distance, mut at) = (0, self.at);
        for value in self.text[..self.at].chars().rev() {
            distance += value.len_utf16();
            if distance > FARTHEST {
                break;
            }
            let letter = Letter { value, bits: bits(value), end: at };
            if letter.held() >= distance {
                holders[distance] = Some(letter);
            }
            at -= value.len_utf8();
        }
        for holder in holders.into_iter().rev().flatten() {
            let end = self.holding(holder)?;
            if end > self.at && end >= bound {
                return Some(end);
            }
        }
        None
    }

    fn scene_end(&mut self, first: Letter) -> Option<usize> {
        let (mut scene, start) = self.scene(first)?;
        if start > self.chain(first) || !scene.has_picture() && (scene != Scene::Sign || self.at < self.no_scene) {
            return None;
        }
        let mut end = first.end;
        while let Some(next) = self.letter(end)
            && let Some(following) = scene.next(next.bits)
        {
            (end, scene) = (next.end, following);
        }
        if !scene.has_picture() {
            self.no_scene = end;
            return None;
        }
        Some(end)
    }

    fn bound_end(&self, first: Letter) -> usize {
        let mut last = self.cell(first);
        let inside = self.before.is_some() && first.has(MARK);
        let mut bound = self.first(first).has(LETTER) && last.has(BINDER) && (inside || last.end > first.end);
        let mut bridged =
            first.has(JOINER) && last.end == first.end && self.before.as_ref().is_some_and(|before| before.bridged);
        while (bound || bridged)
            && let Some(mut next) = self.next_with(last.end, LETTER)
        {
            if next.has(JOINER)
                && let Some(after) = self.letter(next.end)
            {
                if after.has(MARK) && !after.has(LETTER) {
                    return next.end;
                }
                if after.has(LETTER) && !after.has(MARK | JOINER) {
                    next = after;
                }
            }
            last = self.cell(next);
            bound = last.has(BINDER) && last.end > next.end;
            bridged = false;
        }
        last.end
    }

    fn natural_end(&mut self, first: Letter, bound: usize) -> usize {
        if first.has(FLAG)
            && !self.before.as_ref().is_some_and(|before| before.odd_flag)
            && let Some(second) = self.next_with(first.end, FLAG)
        {
            return second.end;
        }
        bound.max(self.scene_end(first).unwrap_or(0))
    }

    pub fn end_with_mark(&mut self, next: Letter) -> Option<usize> {
        if !next.has(MARK | JOINER | COMBINING | HIDDEN) {
            return None;
        }
        let last = self.before.as_ref()?.letter;
        let joined = matches!(last.value, NON_JOINER | '\u{200D}') && next.has(MARK | JOINER);
        let unknown = next.has(COMBINING) && !next.has(MARK);
        if joined || unknown || self.leads_to_mark(next) { self.end() } else { None }
    }

    pub fn end(&mut self) -> Option<usize> {
        let first = self.letter(self.at)?;
        let bound = self.bound_end(first);
        let end = self.held_end(first, bound).unwrap_or_else(|| self.natural_end(first, bound));
        Some(self.with_joiner(end))
    }
}
