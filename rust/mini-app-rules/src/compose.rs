use std::collections::HashMap;
use std::sync::OnceLock;
use telegram_characters::{canonical, combining_class};

const LAST_WITH_A_DECOMPOSITION: u32 = 0x2_fa1d;

fn is_excluded(c: char) -> bool {
    matches!(
        c,
        '\u{958}'..='\u{95f}'
            | '\u{9dc}'..='\u{9df}'
            | '\u{a33}'..='\u{a5e}'
            | '\u{b5c}'..='\u{b5d}'
            | '\u{f43}'..='\u{fb9}'
            | '\u{2adc}'
            | '\u{fb1d}'..='\u{fb4e}'
            | '\u{1d15e}'..='\u{1d1c0}'
    )
}

fn pairs() -> &'static HashMap<(char, char), char> {
    static PAIRS: OnceLock<HashMap<(char, char), char>> = OnceLock::new();
    PAIRS.get_or_init(|| {
        let mut split: Vec<(Vec<char>, char)> = (0xc0..=LAST_WITH_A_DECOMPOSITION)
            .filter(|code| !(0xac00..=0xd7a3).contains(code))
            .filter_map(char::from_u32)
            .filter(|c| !is_excluded(*c))
            .map(|c| (canonical(c.encode_utf8(&mut [0; 4])).chars().collect::<Vec<_>>(), c))
            .filter(|(parts, _)| parts.len() > 1)
            .collect();
        split.sort_by_key(|(parts, _)| parts.len());
        let mut pairs = HashMap::new();
        for (parts, whole) in split {
            let Some((&last, head)) = parts.split_last() else { continue };
            let first = head.iter().skip(1).fold(head.first().copied(), |first, &next| {
                first.map(|first| pairs.get(&(first, next)).copied().unwrap_or(first))
            });
            if let Some(first) = first {
                pairs.entry((first, last)).or_insert(whole);
            }
        }
        pairs
    })
}

fn hangul(first: char, second: char) -> Option<char> {
    let (first, second) = (u32::from(first), u32::from(second));
    if (0x1100..0x1113).contains(&first) && (0x1161..0x1176).contains(&second) {
        return char::from_u32(0xac00 + ((first - 0x1100) * 21 + second - 0x1161) * 28);
    }
    let open = (0xac00..=0xd7a3).contains(&first) && (first - 0xac00).checked_rem(28) == Some(0);
    (open && (0x11a8..0x11c3).contains(&second)).then(|| char::from_u32(first + second - 0x11a7)).flatten()
}

pub fn composed(value: &str) -> String {
    if value.is_ascii() {
        return value.to_owned();
    }
    let mut out: Vec<char> = Vec::with_capacity(value.len());
    let mut starter = None;
    let mut highest = 0;
    for c in canonical(value).chars() {
        let class = combining_class(c);
        if let Some(at) = starter {
            let adjacent = at + 1 == out.len();
            if adjacent || highest < class {
                let first = out.get(at).copied().unwrap_or(c);
                if let Some(whole) = hangul(first, c).or_else(|| pairs().get(&(first, c)).copied()) {
                    if let Some(place) = out.get_mut(at) {
                        *place = whole;
                    }
                    continue;
                }
            }
        }
        if class == 0 {
            starter = Some(out.len());
            highest = 0;
        } else {
            highest = class;
        }
        out.push(c);
    }
    out.into_iter().collect()
}
