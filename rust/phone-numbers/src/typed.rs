use telegram_characters::extends_the_last;

const LIMIT: usize = 249;
const CONTEXT: &str = ";phone-context=";
const SUBADDRESS: &str = ";isub=";
const SCHEME: &str = "tel:";
const EXTENSION: &str = ";ext=";
const KEYPAD: &[u8; 26] = b"22233344455566677778889999";
const WORD_MARKS: [u16; 5] = [0x23, 0x7E, 0xFF03, 0xFF58, 0xFF5E];
const WORDS: [&str; 23] = [
    "ext",
    "extn",
    "extensio",
    "extension",
    "extensio\u{301}",
    "extensio\u{301}n",
    "extensi\u{F3}",
    "extensi\u{F3}n",
    "xt",
    "xtn",
    "xtensio",
    "xtension",
    "xtensio\u{301}",
    "xtensio\u{301}n",
    "xtensi\u{F3}",
    "xtensi\u{F3}n",
    "\u{FF45}\u{FF58}\u{FF54}",
    "\u{FF45}\u{FF58}\u{FF54}\u{FF4E}",
    "\u{FF58}\u{FF54}",
    "\u{FF58}\u{FF54}\u{FF4E}",
    "\u{FF49}\u{FF4E}\u{FF54}",
    "int",
    "anexo",
];

pub(crate) struct Typed {
    pub(crate) digits: String,
    pub(crate) extension: Option<String>,
}

impl Typed {
    pub(crate) fn new(text: &str) -> Option<Self> {
        if text.encode_utf16().nth(LIMIT).is_some() {
            return None;
        }
        let units: Vec<u16> = std::iter::once(b'+'.into())
            .chain(text.encode_utf16())
            .map(|unit| if unit == 0xA0 { b' '.into() } else { unit })
            .collect();
        let number = candidate(&units);
        if !is_viable(&number) {
            return None;
        }
        let (number, extension) = split_extension(&number);
        Some(Self {
            digits: normalized(number),
            extension: extension.and_then(|digits| String::from_utf16(digits).ok()),
        })
    }
}

fn candidate(text: &[u16]) -> Vec<u16> {
    let mut number = match find(text, CONTEXT) {
        Some(context) => number_before(text, context),
        None => first_number(text).to_vec(),
    };
    if let Some(end) = find(&number, SUBADDRESS) {
        number.truncate(end);
    }
    number
}

fn first_number(text: &[u16]) -> &[u16] {
    let Some(last) = text.iter().rposition(|&unit| digit(unit).is_some() || is_letter(unit) || is(unit, b'#')) else {
        return &[];
    };
    let second = (1..text.len()).find(|&place| {
        let spaces = text[place + 1..].iter().take_while(|&&unit| is(unit, b' ')).count();
        (is(text[place], b'\\') || is(text[place], b'/'))
            && text.get(place + 1 + spaces).is_some_and(|&unit| is(unit, b'x'))
    });
    &text[..second.map_or(last + 1, |place| place - 1)]
}

fn number_before(text: &[u16], context: usize) -> Vec<u16> {
    let start = find(text, SCHEME).map_or(SCHEME.len() - 1, |scheme| scheme + SCHEME.len());
    let Some(number) = text.get(start..context) else { return Vec::new() };
    let prefix = text[context + CONTEXT.len()..].split(|&unit| is(unit, b';')).next().unwrap_or_default();
    if prefix.first().is_some_and(|&unit| is(unit, b'+')) { [prefix, number].concat() } else { number.to_vec() }
}

fn find(text: &[u16], label: &str) -> Option<usize> {
    let same = |unit: u16, byte: u8| is(unit, byte) || (byte == b';' && unit == 0x37E);
    (0..text.len()).find(|&place| {
        let end = place + label.len();
        text.get(place..end).is_some_and(|part| part.iter().zip(label.bytes()).all(|(&unit, byte)| same(unit, byte)))
            && !char::decode_utf16(text[end..].iter().copied())
                .next()
                .is_some_and(|next| next.is_ok_and(extends_the_last))
    })
}

fn is(unit: u16, byte: u8) -> bool {
    unit == u16::from(byte)
}

fn is_letter(unit: u16) -> bool {
    u8::try_from(unit).is_ok_and(|byte| byte.is_ascii_alphabetic())
}

fn digit(unit: u16) -> Option<u8> {
    let zero = match unit {
        0x30..=0x39 => 0x30,
        0x660..=0x669 => 0x660,
        0x6F0..=0x6F9 => 0x6F0,
        0xFF10..=0xFF19 => 0xFF10,
        _ => return None,
    };
    u8::try_from(unit - zero).ok()
}

fn is_separator(unit: u16) -> bool {
    match unit {
        0x2010..=0x2015 | 0x2212 | 0x30FC | 0xFF0D..=0xFF0F | 0xAD | 0x200B | 0x2060 | 0x3000 => true,
        0xFF08 | 0xFF09 | 0xFF3B | 0xFF3D | 0x2053 | 0x223C | 0xFF5E => true,
        _ => u8::try_from(unit).is_ok_and(|byte| b"-x ().[]/~*".contains(&byte)),
    }
}

fn is_viable(number: &[u16]) -> bool {
    let mut place = number.iter().take_while(|&&unit| is(unit, b'+') || unit == 0xFF0B).count();
    if place == 0 {
        return false;
    }
    for _ in 0..3 {
        place += number[place..].iter().take_while(|&&unit| is_separator(unit)).count();
        if number.get(place).is_none_or(|&unit| digit(unit).is_none()) {
            return false;
        }
        place += 1;
    }
    let fits = |&&unit: &&u16| is_separator(unit) || is_letter(unit) || digit(unit).is_some();
    let end = place + number[place..].iter().take_while(fits).count();
    end == number.len()
        || Extension::new(number)
            .is_some_and(|extension| extension.start(place, b"x").is_some_and(|start| start <= end))
}

fn split_extension(number: &[u16]) -> (&[u16], Option<&[u16]>) {
    let Some(extension) = Extension::new(number) else { return (number, None) };
    match extension.start(0, b"xX") {
        Some(start) if is_viable(&number[..start]) => (&number[..start], Some(extension.digits)),
        _ => (number, None),
    }
}

struct Extension<'a> {
    label: &'a [u16],
    digits: &'a [u16],
    has_hash: bool,
}

impl<'a> Extension<'a> {
    fn new(number: &'a [u16]) -> Option<Self> {
        let has_hash = number.last().is_some_and(|&unit| is(unit, b'#'));
        let number = &number[..number.len() - usize::from(has_hash)];
        let count = number.iter().rev().take_while(|&&unit| digit(unit).is_some()).count();
        let (label, digits) = number.split_at(number.len() - count);
        (1..=7).contains(&count).then_some(Self { label, digits, has_hash })
    }

    fn start(&self, from: usize, marks: &[u8]) -> Option<usize> {
        let label = self.label.get(from..)?;
        let tail = start_of_run(label, b" \t,-");
        let point = tail.checked_sub(1).filter(|&place| matches!(label[place], 0x2E | 0x3A | 0xFF0E));
        let before_point = &label[..point.unwrap_or(tail)];
        let word = word_length(before_point, marks);
        let comma = label[tail..].iter().position(|&unit| is(unit, b','));
        let has_comma_and_point = point.is_some() && before_point.last().is_some_and(|&unit| is(unit, b','));
        let is_address = !self.has_hash && ends(label, EXTENSION);
        let dash = start_of_run(label, b"- ");
        let is_dash = self.has_hash && self.digits.len() <= 5 && dash < label.len();
        let starts = [
            word.map(|length| start_of_run(&before_point[..before_point.len() - length], b" \t,")),
            comma.map(|comma| start_of_run(&label[..tail + comma], b" \t")),
            has_comma_and_point.then(|| start_of_run(before_point, b" \t,")),
            is_address.then(|| label.len() - EXTENSION.len()),
            is_dash.then_some(dash),
        ];
        starts.into_iter().flatten().min().map(|start| from + start)
    }
}

fn start_of_run(text: &[u16], among: &[u8]) -> usize {
    text.iter().rposition(|&unit| !among.iter().any(|&byte| is(unit, byte))).map_or(0, |last| last + 1)
}

fn ends(text: &[u16], word: &str) -> bool {
    let mut units = text.iter().rev();
    word.chars().rev().all(|character| units.next().is_some_and(|&unit| u32::from(unit) == character.into()))
}

fn word_length(text: &[u16], marks: &[u8]) -> Option<usize> {
    let last = *text.last()?;
    let word = WORDS.iter().filter(|word| ends(text, word)).map(|word| word.chars().count()).max();
    word.or_else(|| (WORD_MARKS.contains(&last) || marks.iter().any(|&mark| is(last, mark))).then_some(1))
}

fn normalized(number: &[u16]) -> String {
    let key = |unit: u16| {
        let letter = u8::try_from(unit).ok().filter(u8::is_ascii_alphabetic)?.to_ascii_lowercase();
        KEYPAD.get(usize::from(letter - b'a')).copied()
    };
    let is_vanity = number.iter().filter(|&&unit| key(unit).is_some()).count() > 2;
    let digits = number
        .iter()
        .filter_map(|&unit| digit(unit).map(|digit| digit + b'0').or_else(|| key(unit).filter(|_| is_vanity)));
    digits.map(char::from).collect()
}
