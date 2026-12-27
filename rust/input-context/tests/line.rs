use telegram_input_context::{Platform, has_non_letter, query_at};

/// The three character sets as `compare.py` recorded them from Foundation, one line each.
pub struct Recorded(Vec<Vec<(u32, u32)>>);

impl Recorded {
    pub fn read(sets: &str) -> Self {
        let range = |word: &str| {
            let (low, high) = word.split_once('-')?;
            Some((u32::from_str_radix(low, 16).ok()?, u32::from_str_radix(high, 16).ok()?))
        };
        Self(sets.lines().map(|line| line.split(',').filter_map(range).collect()).collect())
    }

    fn has(&self, set: usize, character: char) -> bool {
        let value = u32::from(character);
        let at = self.0[set].partition_point(|range| range.1 < value);
        self.0[set].get(at).is_some_and(|range| range.0 <= value)
    }
}

impl Platform for Recorded {
    fn is_letter(&self, character: char) -> bool {
        self.has(0, character)
    }

    fn is_alphanumeric(&self, character: char) -> bool {
        self.has(1, character)
    }

    fn takes_the_underscore(&self, character: char) -> bool {
        self.has(2, character)
    }

    fn is_one_glyph(&self, piece: &str) -> bool {
        piece.chars().count() <= 2
    }
}

fn text_of(word: &str) -> String {
    let digit = |at: usize| word.get(at..at + 2).and_then(|pair| u8::from_str_radix(pair, 16).ok());
    let bytes: Vec<u8> = (0..word.len() / 2).filter_map(|at| digit(2 * at)).collect();
    String::from_utf8(bytes).unwrap_or_default()
}

/// The byte of a UTF-16 offset, as the caller finds it; an offset inside a pair gives no scalar boundary.
fn byte_of(text: &str, units: i64) -> usize {
    let mut left = usize::try_from(units).unwrap_or(0);
    for (at, character) in text.char_indices() {
        if left == 0 {
            return at;
        }
        match left.checked_sub(character.len_utf16()) {
            Some(rest) => left = rest,
            None => return at + 1,
        }
    }
    text.len()
}

pub fn answer(line: &str, repeat: u32, platform: &Recorded) -> String {
    let words: Vec<&str> = line.split(' ').collect();
    let text = text_of(words[0]);
    let offset = |word: &str| byte_of(&text, word.parse().unwrap_or(0));
    let selection = offset(words[1])..offset(words[2]);
    let context = words[3] == "1";
    let run = || query_at(&text, selection.clone(), context, platform);
    if repeat > 0 {
        let start = std::time::Instant::now();
        for _ in 0..repeat {
            std::hint::black_box(run());
        }
        return format!("{:.2} us", start.elapsed().as_secs_f64() * 1e6 / f64::from(repeat));
    }
    let found = run().map_or("nil".into(), |found| {
        let query = found.query.map_or("-".into(), |query| format!("{}-{}", query.start, query.end));
        format!("{} {}-{} {query}", found.kinds, found.range.start, found.range.end)
    });
    format!("{found} {}", u8::from(has_non_letter(&text, platform)))
}
