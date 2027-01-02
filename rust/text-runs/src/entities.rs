use std::borrow::Cow;
use std::ops::Range;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Punctuation {
    Unicode15,
    Unicode16,
}

#[derive(Debug, Eq, PartialEq)]
pub struct Timecode {
    pub range: Range<usize>,
    pub seconds: u32,
}

pub fn parse_timecode(text: &[u16]) -> Option<u32> {
    let mut seconds = 0;
    let mut count = 0;
    for part in text.split(|&unit| unit == 58) {
        if part.is_empty() || count == 3 || (count == 2 && seconds >= 48 * 60) {
            return None;
        }
        let mut value = 0;
        for &unit in part {
            let digit = unit.wrapping_sub(48);
            if digit > 9 {
                return None;
            }
            value = value * 10 + u32::from(digit);
            if value >= 60 {
                return None;
            }
        }
        seconds = seconds * 60 + value;
        count += 1;
    }
    (count >= 2).then_some(seconds)
}

pub fn timecodes(text: &[u16], existing: &[Range<usize>], duration: f64, punctuation: Punctuation) -> Vec<Timecode> {
    let mut result = Vec::new();
    if duration.is_nan() || duration < 0.0 || !text.contains(&58) {
        return result;
    }

    let mut ordered = Cow::Borrowed(existing);
    if !existing.is_sorted_by_key(|r| r.start) {
        ordered.to_mut().sort_unstable_by_key(|r| r.start);
    }
    let mut pending = ordered.iter().filter(|r| !r.is_empty()).peekable();
    let mut next_chapter = None;
    let mut active: Option<Range<usize>> = None;
    for (i, &unit) in text.iter().chain([&32]).enumerate() {
        if matches!(unit, 48..=58) {
            if keycap_digit(&text[i..]) {
                continue;
            }
            if let Some(range) = &mut active {
                range.end = i + 1;
            } else if i == 0 || next_chapter == Some(i) || valid_before_timecode(text[i - 1]) {
                active = Some(i..i);
            }
        } else if (surrogate(unit) || symbol(unit) || delimiter(unit, punctuation) || chapter_mark(unit))
            && let Some(range) = active.take()
        {
            let candidate = &text[range.clone()];
            let marked = range.start > 0 && (quote(text[range.start - 1]) || symbol(text[range.start - 1]));
            if (marked || next_chapter == Some(range.start)) && !matches!(candidate, [.., 58, 48..=57, 48..=57]) {
                continue;
            }
            let Some(seconds) = parse_timecode(candidate) else { continue };
            if chapter_mark(unit) {
                next_chapter = Some(i + 1);
            }
            if f64::from(seconds) > duration {
                continue;
            }
            while pending.peek().is_some_and(|r| r.end <= range.start) {
                pending.next();
            }
            if pending.peek().is_none_or(|r| r.start >= range.end) {
                result.push(Timecode { range, seconds });
            }
        }
    }
    result
}

pub fn mentions(text: &[u16], punctuation: Punctuation) -> Vec<Range<usize>> {
    let mut result = Vec::new();
    let mut active: Option<Range<usize>> = None;
    let mut command = false;
    for (i, &unit) in text.iter().chain([&32]).enumerate() {
        match unit {
            47 => {
                command =
                    i == 0 || surrogate(text[i - 1]) || symbol(text[i - 1]) || delimiter(text[i - 1], punctuation);
                if !command {
                    active = None;
                }
            }
            64 if command => continue,
            64 => {}
            48..=57 if keycap_digit(&text[i..]) => continue,
            48..=57 | 65..=90 | 95 | 97..=122 => {
                if let Some(range) = &mut active {
                    range.end = i + 1;
                }
                continue;
            }
            _ if surrogate(unit) || symbol(unit) || delimiter(unit, punctuation) => command = false,
            _ => continue,
        }
        if let Some(range) = active.take() {
            result.push(range);
        }
        if unit == 64 {
            active = Some(i..i);
        }
    }
    result
}

fn chapter_mark(unit: u16) -> bool {
    matches!(unit, 44 | 45 | 126 | 0x60c | 0x2010..=0x2015 | 0x3001 | 0x301c | 0xff0c | 0xff5e)
}

fn valid_before_timecode(unit: u16) -> bool {
    matches!(
        unit,
        40 | 91
            | 0x3008
            | 0x300a
            | 0x300c
            | 0x300e
            | 0x3010
            | 0x3014
            | 0x3016
            | 0x3018
            | 0xff08
            | 0xff3b
            | 0xff5b
            | 0xff62
    ) || quote(unit)
        || symbol(unit)
        || surrogate(unit)
        || space(unit)
}

fn quote(unit: u16) -> bool {
    matches!(unit, 34 | 39 | 0xab | 0xbb | 0x2018..=0x201f | 0x2039 | 0x203a)
}

fn keycap_digit(text: &[u16]) -> bool {
    matches!(text, [48..=57, 0x20e3, ..] | [48..=57, 0xfe0f, 0x20e3, ..])
}

fn symbol(unit: u16) -> bool {
    matches!(unit, 0x20e3 | 0x2190..=0x21ff | 0x2300..=0x23ff | 0x25a0..=0x27bf | 0x2b00..=0x2bff | 0xfe0f)
}

fn surrogate(unit: u16) -> bool {
    (0xd800..=0xdfff).contains(&unit)
}

fn space(unit: u16) -> bool {
    matches!(unit, 9..=13 | 32 | 133 | 160 | 5760 | 8192..=8203 | 8232 | 8233 | 8239 | 8287 | 12288)
}

fn delimiter(unit: u16, punctuation: Punctuation) -> bool {
    if unit < 128 {
        return matches!(unit, 9..=13 | 32..=35 | 37..=42 | 44..=47 | 58..=59 | 63..=64 | 91..=93 | 95 | 123 | 125);
    }
    wide_delimiter(unit, punctuation)
}

#[inline(never)]
fn wide_delimiter(unit: u16, punctuation: Punctuation) -> bool {
    space(unit)
        || (punctuation == Punctuation::Unicode16 && matches!(unit, 0x1b4e | 0x1b4f | 0x1b7f))
        || PUNCTUATION_BITS[usize::from(unit) / 64] >> (unit % 64) & 1 != 0
}

static PUNCTUATION_BITS: [u64; 1024] = {
    let mut bits = [0; 1024];
    let mut pair = 0;
    while pair * 2 < PUNCTUATION.len() {
        let mut unit = PUNCTUATION[pair * 2] as usize;
        let end = if pair * 2 + 1 < PUNCTUATION.len() { PUNCTUATION[pair * 2 + 1] as usize } else { 0x10000 };
        while unit < end {
            bits[unit / 64] |= 1 << (unit % 64);
            unit += 1;
        }
        pair += 1;
    }
    bits
};

const PUNCTUATION: &[u16] = &[
    161, 162, 167, 168, 171, 172, 182, 184, 187, 188, 191, 192, 894, 895, 903, 904, 1370, 1376, 1417, 1419, 1470, 1471,
    1472, 1473, 1475, 1476, 1478, 1479, 1523, 1525, 1545, 1547, 1548, 1550, 1563, 1564, 1565, 1568, 1642, 1646, 1748,
    1749, 1792, 1806, 2039, 2042, 2096, 2111, 2142, 2143, 2404, 2406, 2416, 2417, 2557, 2558, 2678, 2679, 2800, 2801,
    3191, 3192, 3204, 3205, 3572, 3573, 3663, 3664, 3674, 3676, 3844, 3859, 3860, 3861, 3898, 3902, 3973, 3974, 4048,
    4053, 4057, 4059, 4170, 4176, 4347, 4348, 4960, 4969, 5120, 5121, 5742, 5743, 5787, 5789, 5867, 5870, 5941, 5943,
    6100, 6103, 6104, 6107, 6144, 6155, 6468, 6470, 6686, 6688, 6816, 6823, 6824, 6830, 7002, 7009, 7037, 7039, 7164,
    7168, 7227, 7232, 7294, 7296, 7360, 7368, 7379, 7380, 8208, 8232, 8240, 8260, 8261, 8274, 8275, 8287, 8317, 8319,
    8333, 8335, 8968, 8972, 9001, 9003, 10088, 10102, 10181, 10183, 10214, 10224, 10627, 10649, 10712, 10716, 10748,
    10750, 11513, 11517, 11518, 11520, 11632, 11633, 11776, 11823, 11824, 11856, 11858, 11870, 12289, 12292, 12296,
    12306, 12308, 12320, 12336, 12337, 12349, 12350, 12448, 12449, 12539, 12540, 42238, 42240, 42509, 42512, 42611,
    42612, 42622, 42623, 42738, 42744, 43124, 43128, 43214, 43216, 43256, 43259, 43260, 43261, 43310, 43312, 43359,
    43360, 43457, 43470, 43486, 43488, 43612, 43616, 43742, 43744, 43760, 43762, 44011, 44012, 64830, 64832, 65040,
    65050, 65072, 65107, 65108, 65122, 65123, 65124, 65128, 65129, 65130, 65132, 65281, 65284, 65285, 65291, 65292,
    65296, 65306, 65308, 65311, 65313, 65339, 65342, 65343, 65344, 65371, 65372, 65373, 65374, 65375, 65382,
];
