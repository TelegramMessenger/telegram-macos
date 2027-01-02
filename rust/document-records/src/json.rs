use std::borrow::Cow;
use std::fmt::Write;
use std::str;

const DEPTH: usize = 512;
const LEAST_PLAIN: f64 = 1e-4;
const LO: u64 = 0x0101_0101_0101_0101;
const HI: u64 = 0x8080_8080_8080_8080;
const QUOTE: u64 = b'"' as u64 * LO;
const SLASH: u64 = b'\\' as u64 * LO;
const FWD_SLASH: u64 = b'/' as u64 * LO;
const MAX_EXACT_MANTISSA: u64 = (1u64 << 53) - 1;
const POW10: [f64; 23] = [
    1e0, 1e1, 1e2, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15, 1e16, 1e17, 1e18, 1e19,
    1e20, 1e21, 1e22,
];
const POW5_HI: [u64; 45] = [
    0xf1c90080baf72cb1, 0x971da05074da7bee, 0xbce5086492111aea,
    0xec1e4a7db69561a5, 0x9392ee8e921d5d07, 0xb877aa3236a4b449,
    0xe69594bec44de15b, 0x901d7cf73ab0acd9, 0xb424dc35095cd80f,
    0xe12e13424bb40e13, 0x8cbccc096f5088cb, 0xafebff0bcb24aafe,
    0xdbe6fecebdedd5be, 0x89705f4136b4a597, 0xabcc77118461cefc,
    0xd6bf94d5e57a42bc, 0x8637bd05af6c69b5, 0xa7c5ac471b478423,
    0xd1b71758e219652b, 0x83126e978d4fdf3b, 0xa3d70a3d70a3d70a,
    0xcccccccccccccccc, 0x8000000000000000, 0xa000000000000000,
    0xc800000000000000, 0xfa00000000000000, 0x9c40000000000000,
    0xc350000000000000, 0xf424000000000000, 0x9896800000000000,
    0xbebc200000000000, 0xee6b280000000000, 0x9502f90000000000,
    0xba43b74000000000, 0xe8d4a51000000000, 0x9184e72a00000000,
    0xb5e620f480000000, 0xe35fa931a0000000, 0x8e1bc9bf04000000,
    0xb1a2bc2ec5000000, 0xde0b6b3a76400000, 0x8ac7230489e80000,
    0xad78ebc5ac620000, 0xd8d726b7177a8000, 0x878678326eac9000,
];
const POW5_LO: [u64; 45] = [
    0x5324c68b12dd6339, 0xd3f6fc16ebca5e04, 0x88f4bb1ca6bcf585,
    0x2b31e9e3d06c32e6, 0x3aff322e62439fd0, 0x09befeb9fad487c3,
    0x4c2ebe687989a9b4, 0x0f9d37014bf60a11, 0x538484c19ef38c95,
    0x2865a5f206b06fba, 0xf93f87b7442e45d4, 0xf78f69a51539d749,
    0xb573440e5a884d1c, 0x31680a88f8953031, 0xfdc20d2b36ba7c3e,
    0x3d32907604691b4d, 0xa63f9a49c2c1b110, 0x0fcf80dc33721d54,
    0xd3c36113404ea4a9, 0x645a1cac083126ea, 0x3d70a3d70a3d70a4,
    0xcccccccccccccccd, 0x0000000000000000, 0x0000000000000000,
    0x0000000000000000, 0x0000000000000000, 0x0000000000000000,
    0x0000000000000000, 0x0000000000000000, 0x0000000000000000,
    0x0000000000000000, 0x0000000000000000, 0x0000000000000000,
    0x0000000000000000, 0x0000000000000000, 0x0000000000000000,
    0x0000000000000000, 0x0000000000000000, 0x0000000000000000,
    0x0000000000000000, 0x0000000000000000, 0x0000000000000000,
    0x0000000000000000, 0x0000000000000000, 0x0000000000000000,
];
const POW5_EXP: [i32; 45] = [
    -11, -7, -4, -1, 3, 6, 9, 13, 16, 19,
    23, 26, 29, 33, 36, 39, 43, 46, 49, 53,
    56, 59, 63, 66, 69, 72, 76, 79, 82, 86,
    89, 92, 96, 99, 102, 106, 109, 112, 116, 119,
    122, 126, 129, 132, 136,
];

#[inline(always)]
fn lemire_f64(w: u64, q: i32) -> Option<f64> {
    let idx = (q + 22) as usize;
    let lz = w.leading_zeros();
    let wn = w << lz;
    let hi = POW5_HI[idx];
    let lo = POW5_LO[idx];
    let prod = u128::from(wn) * u128::from(hi);
    let mut hi_p = (prod >> 64) as u64;
    let mut lo_p = prod as u64;
    if lo != 0 && (hi_p & 0x1FF) == 0x1FF {
        let extra = (u128::from(wn) * u128::from(lo)) >> 64;
        let (sum, carry) = lo_p.overflowing_add(extra as u64);
        lo_p = sum;
        hi_p = hi_p.wrapping_add(u64::from(carry));
    }
    let upper = hi_p >> 63;
    let mask_bits = 10 + upper;
    let mask = (1u64 << mask_bits) - 1;
    let half = 1u64 << (mask_bits - 1);
    let rem = hi_p & mask;
    if lo != 0 {
        if (rem == half || rem == 0) && lo_p < wn {
            return None;
        }
        if (rem == half - 1 || rem == mask) && lo_p.checked_add(wn).is_none() {
            return None;
        }
    }
    if rem == half && lo_p == 0 {
        return None;
    }
    let mut mant = (hi_p >> mask_bits) + u64::from(rem >= half);
    let mut exp_unb = POW5_EXP[idx] - lz as i32 + upper as i32;
    if mant >= (1u64 << 53) {
        mant >>= 1;
        exp_unb += 1;
    }
    let exp_biased = exp_unb + 1023;
    if !(1..=2046).contains(&exp_biased) {
        return None;
    }
    Some(f64::from_bits(((exp_biased as u64) << 52) | (mant & ((1u64 << 52) - 1))))
}
const POW5_17: u128 = 762_939_453_125;
const POW5_21: u128 = 476_837_158_203_125;
const DIGITS_2: &[u8; 200] = b"\
0001020304050607080910111213141516171819\
2021222324252627282930313233343536373839\
4041424344454647484950515253545556575859\
6061626364656667686970717273747576777879\
8081828384858687888990919293949596979899";

#[inline(always)]
fn has_zero(word: u64) -> u64 {
    word.wrapping_sub(LO) & !word & HI
}

#[inline(always)]
fn find_quote_or_slash(bytes: &[u8]) -> usize {
    let mut at = 0;
    while let Some(chunk) = bytes.get(at..at + 8) {
        let word = u64::from_le_bytes(chunk.try_into().unwrap());
        let mask = has_zero(word ^ QUOTE) | has_zero(word ^ SLASH);
        if mask != 0 {
            return at + (mask.trailing_zeros() as usize >> 3);
        }
        at += 8;
    }
    while let Some(&byte) = bytes.get(at) {
        if byte == b'"' || byte == b'\\' {
            return at;
        }
        at += 1;
    }
    bytes.len()
}

#[inline(always)]
fn find_string_special(bytes: &[u8]) -> usize {
    let mut at = 0;
    while let Some(chunk) = bytes.get(at..at + 8) {
        let word = u64::from_le_bytes(chunk.try_into().unwrap());
        let mask = has_zero(word ^ QUOTE) | has_zero(word ^ SLASH) | (word.wrapping_sub(0x20 * LO) & !word & HI);
        if mask != 0 {
            return at + (mask.trailing_zeros() as usize >> 3);
        }
        at += 8;
    }
    while let Some(&byte) = bytes.get(at) {
        if byte == b'"' || byte == b'\\' || byte < 0x20 {
            return at;
        }
        at += 1;
    }
    bytes.len()
}

#[inline(always)]
fn find_print_escape(bytes: &[u8]) -> usize {
    let mut at = 0;
    while let Some(chunk) = bytes.get(at..at + 8) {
        let word = u64::from_le_bytes(chunk.try_into().unwrap());
        let mask = has_zero(word ^ QUOTE)
            | has_zero(word ^ SLASH)
            | has_zero(word ^ FWD_SLASH)
            | (word.wrapping_sub(0x20 * LO) & !word & HI);
        if mask != 0 {
            return at + (mask.trailing_zeros() as usize >> 3);
        }
        at += 8;
    }
    while let Some(&byte) = bytes.get(at) {
        if byte == b'"' || byte == b'\\' || byte == b'/' || byte < 0x20 {
            return at;
        }
        at += 1;
    }
    bytes.len()
}

pub(crate) fn utf16(bytes: &[u8], read: fn([u8; 2]) -> u16) -> Option<String> {
    char::decode_utf16(bytes.as_chunks().0.iter().map(|&unit| read(unit))).map(Result::ok).collect()
}

fn utf32(bytes: &[u8], read: fn([u8; 4]) -> u32) -> Option<String> {
    bytes.as_chunks().0.iter().map(|&value| char::from_u32(read(value))).collect()
}

pub(crate) fn utf8(bytes: &[u8]) -> Option<Cow<'_, [u8]>> {
    let text = match *bytes {
        [0, 0, 0xFE, 0xFF, ref rest @ ..] => utf32(rest, u32::from_be_bytes),
        [0xFE, 0xFF, 0, 0, ref rest @ ..] => utf32(rest, u32::from_le_bytes),
        [0xFE, 0xFF, ref rest @ ..] => utf16(rest, u16::from_be_bytes),
        [0xFF, 0xFE, ref rest @ ..] => utf16(rest, u16::from_le_bytes),
        [0xEF, 0xBB, 0xBF, ref rest @ ..] => return Some(rest.into()),
        [0, 0, 0, last, ..] if last != 0 => utf32(bytes, u32::from_be_bytes),
        [first, 0, 0, 0, ..] if first != 0 => utf32(bytes, u32::from_le_bytes),
        [0, first, 0, second, ..] if first != 0 && second != 0 => utf16(bytes, u16::from_be_bytes),
        [first, 0, second, 0, ..] if first != 0 && second != 0 => utf16(bytes, u16::from_le_bytes),
        _ => return Some(bytes.into()),
    };
    text.map(|text| Cow::Owned(text.into_bytes()))
}

pub struct Json<'a> {
    bytes: &'a [u8],
    at: usize,
    depth: usize,
}

impl<'a> Json<'a> {
    pub fn read<T>(bytes: &'a [u8], value: impl FnOnce(&mut Self) -> Option<T>) -> Option<T> {
        let mut json = Self { bytes, at: 0, depth: 0 };
        let value = value(&mut json)?;
        json.next().is_none().then_some(value)
    }

    #[inline(always)]
    fn next(&mut self) -> Option<u8> {
        let rest = &self.bytes[self.at..];
        let &byte = rest.first()?;
        if byte > b' ' {
            return Some(byte);
        }
        self.next_slow()
    }

    #[cold]
    fn next_slow(&mut self) -> Option<u8> {
        while let Some(&byte) = self.bytes.get(self.at) {
            if !matches!(byte, b' ' | b'\t' | b'\n' | b'\r') {
                return Some(byte);
            }
            self.at += 1;
        }
        None
    }

    #[inline(always)]
    fn expect(&mut self, byte: u8) -> Option<()> {
        (self.next()? == byte).then(|| self.at += 1)
    }

    fn list(&mut self, start: u8, end: u8, mut item: impl FnMut(&mut Self) -> Option<()>) -> Option<()> {
        self.expect(start)?;
        self.depth += 1;
        if self.depth > DEPTH {
            return None;
        }
        while self.next()? != end {
            item(self)?;
            match self.next()? {
                b',' => self.at += 1,
                byte if byte == end => break,
                _ => return None,
            }
        }
        self.depth -= 1;
        self.at += 1;
        Some(())
    }

    pub fn array(&mut self, item: impl FnMut(&mut Self) -> Option<()>) -> Option<()> {
        self.list(b'[', b']', item)
    }

    pub fn object(&mut self, mut field: impl FnMut(&mut Self, &str) -> Option<()>) -> Option<()> {
        self.list(b'{', b'}', |json| {
            let key = json.string()?;
            json.expect(b':')?;
            field(json, &key)
        })
    }

    pub fn field<T>(&mut self, slot: &mut Option<T>, read: impl FnOnce(&mut Self) -> Option<T>) -> Option<()> {
        if slot.is_some() {
            return self.skip();
        }
        *slot = Some(read(self)?);
        Some(())
    }

    fn quoted(&mut self) -> Option<&'a [u8]> {
        self.expect(b'"')?;
        let start = self.at;
        let mut at = start;
        loop {
            let rest = &self.bytes[at..];
            at += find_quote_or_slash(rest);
            match *self.bytes.get(at)? {
                b'"' => break,
                b'\\' if self.bytes.get(at + 1) == Some(&b'u') => {
                    let digits = self.bytes.get(at + 2..at + 6)?;
                    if digits.contains(&b'"') {
                        return None;
                    }
                    at += 6;
                }
                b'\\' => at += 2,
                _ => unreachable!(),
            }
        }
        self.at = at + 1;
        Some(&self.bytes[start..at])
    }

    pub(crate) fn string(&mut self) -> Option<Cow<'a, str>> {
        self.expect(b'"')?;
        let rest = &self.bytes[self.at..];
        let first_end = find_string_special(rest);
        match *rest.get(first_end)? {
            b'"' => {
                self.at += first_end + 1;
                Some(Cow::Borrowed(str::from_utf8(&rest[..first_end]).ok()?))
            }
            b'\\' => {
                let first = str::from_utf8(&rest[..first_end]).ok()?;
                let mut text = String::with_capacity(rest.len().min(first_end + 128));
                text.push_str(first);
                let mut tail = &rest[first_end + 1..];
                loop {
                    text.push(escaped(&mut tail)?);
                    let end = find_string_special(tail);
                    match *tail.get(end)? {
                        b'"' => {
                            text.push_str(str::from_utf8(&tail[..end]).ok()?);
                            let consumed = rest.len() - tail.len() + end + 1;
                            self.at += consumed;
                            return Some(Cow::Owned(text));
                        }
                        b'\\' => {
                            text.push_str(str::from_utf8(&tail[..end]).ok()?);
                            tail = &tail[end + 1..];
                        }
                        _ => return None,
                    }
                }
            }
            _ => None,
        }
    }

    pub(crate) fn base64(&mut self, decode: impl FnOnce(&[u8]) -> Option<Vec<u8>>) -> Option<Vec<u8>> {
        self.expect(b'"')?;
        let rest = &self.bytes[self.at..];
        let first = find_quote_or_slash(rest);
        match *rest.get(first)? {
            b'"' => {
                self.at += first + 1;
                decode(&rest[..first])
            }
            b'\\' => {
                let end = first + 1 + rest[first + 1..].iter().position(|&b| b == b'"')?;
                self.at += end + 1;
                let data = &rest[..end];
                let mut bytes = Vec::with_capacity(data.len());
                let mut parts = data.split(|&v| v == b'\\');
                bytes.extend_from_slice(parts.next()?);
                for part in parts {
                    if part.first() != Some(&b'/') {
                        return None;
                    }
                    bytes.extend_from_slice(part);
                }
                decode(&bytes)
            }
            _ => unreachable!(),
        }
    }

    fn digits(&mut self) -> &'a [u8] {
        let start = self.at;
        let rest = &self.bytes[start..];
        let len = rest
            .iter()
            .position(|&byte| !matches!(byte, b'0'..=b'9' | b'.' | b'+' | b'-' | b'e' | b'E'))
            .unwrap_or(rest.len());
        self.at = start + len;
        &rest[..len]
    }

    fn fast_number(&mut self) -> Option<f64> {
        let rest = &self.bytes[self.at..];
        if rest.is_empty() {
            return None;
        }
        let mut at = 0usize;
        let negative = rest[at] == b'-';
        if negative {
            at += 1;
        }
        let first = *rest.get(at)?;
        if !first.is_ascii_digit() {
            return None;
        }
        let mut mantissa = u64::from(first - b'0');
        let mut sig = usize::from(mantissa != 0);
        at += 1;
        if first == b'0' {
            if rest.get(at).is_some_and(u8::is_ascii_digit) {
                return None;
            }
        } else {
            while let Some(&b) = rest.get(at) {
                if !b.is_ascii_digit() {
                    break;
                }
                sig += 1;
                if sig > 19 {
                    return None;
                }
                mantissa = mantissa * 10 + u64::from(b - b'0');
                at += 1;
            }
        }
        let mut exp10: i32 = 0;
        if rest.get(at) == Some(&b'.') {
            at += 1;
            let frac_start = at;
            while let Some(&b) = rest.get(at) {
                if !b.is_ascii_digit() {
                    break;
                }
                let d = u64::from(b - b'0');
                if mantissa != 0 || d != 0 {
                    sig += 1;
                    if sig > 19 {
                        return None;
                    }
                    mantissa = mantissa * 10 + d;
                }
                exp10 -= 1;
                at += 1;
            }
            if at == frac_start {
                return None;
            }
        }
        if rest.get(at).is_some_and(|&b| matches!(b, b'.' | b'+' | b'-' | b'e' | b'E')) {
            return None;
        }
        if !(-22..=22).contains(&exp10) {
            return None;
        }
        let value = if mantissa == 0 {
            0.0
        } else if mantissa <= MAX_EXACT_MANTISSA {
            if exp10 == 0 {
                mantissa as f64
            } else if exp10 > 0 {
                (mantissa as f64) * POW10[exp10 as usize]
            } else {
                (mantissa as f64) / POW10[(-exp10) as usize]
            }
        } else {
            lemire_f64(mantissa, exp10)?
        };
        self.at += at;
        Some(if negative { -value } else { value })
    }

    fn value(&mut self) -> Option<(&'a [u8], f64)> {
        self.next()?;
        let number = self.digits();
        let digits = number.strip_prefix(b"-").unwrap_or(number);
        let is_whole = |byte: &u8| byte.is_ascii_digit();
        let is_valid = match digits {
            [b'0', next, ..] if is_whole(next) => false,
            [first, .., last] => {
                is_whole(first) && is_whole(last) && !has_pair(digits, b'.', |next| next | 0x20 == b'e')
            }
            [only] => is_whole(only),
            [] => false,
        };
        let value = str::from_utf8(number).ok().filter(|_| is_valid)?.parse().ok()?;
        Some((number, value))
    }

    pub fn number(&mut self) -> Option<f64> {
        self.next()?;
        if let Some(value) = self.fast_number() {
            return Some(value);
        }
        let (digits, value) = self.value()?;
        let (fours, rest) = digits.as_chunks::<4>();
        let mut signs = fours.iter().flatten().chain(rest.iter().rev());
        let first = signs.find(|sign| matches!(sign, b'1'..=b'9' | b'e' | b'E'));
        let is_zero = !first.is_some_and(u8::is_ascii_digit);
        (value.is_finite() && (value != 0.0 || is_zero)).then_some(value)
    }

    pub(crate) fn integer(&mut self) -> Option<u32> {
        self.next()?;
        let rest = &self.bytes[self.at..];
        if let Some(&first) = rest.first()
            && first.is_ascii_digit()
        {
            let mut at = 1usize;
            let mut value = u64::from(first - b'0');
            let mut ok = true;
            if first == b'0' {
                ok = !rest.get(at).is_some_and(u8::is_ascii_digit);
            } else {
                while let Some(&b) = rest.get(at) {
                    if !b.is_ascii_digit() {
                        break;
                    }
                    value = value * 10 + u64::from(b - b'0');
                    if value > u64::from(u32::MAX) {
                        ok = false;
                        break;
                    }
                    at += 1;
                }
            }
            if ok && !rest.get(at).is_some_and(|&b| matches!(b, b'.' | b'+' | b'-' | b'e' | b'E')) {
                self.at += at;
                return Some(value as u32);
            }
        }
        let value = self.value()?.1;
        (value.fract() == 0.0 && (0.0..=f64::from(u32::MAX)).contains(&value)).then_some(value as u32)
    }

    fn two<T: Copy + Default>(&mut self, mut read: impl FnMut(&mut Self) -> Option<T>) -> Option<[T; 2]> {
        let (mut values, mut count) = ([T::default(); 2], 0);
        self.array(|json| {
            match values.get_mut(count) {
                Some(value) => *value = read(json)?,
                None => json.skip()?,
            }
            count += 1;
            Some(())
        })?;
        (count >= 2).then_some(values)
    }

    pub(crate) fn pair(&mut self) -> Option<[f64; 2]> {
        self.two(Self::number)
    }

    pub(crate) fn rect(&mut self) -> Option<[f64; 4]> {
        let [[x, y], [width, height]] = self.two(Self::pair)?;
        Some([x, y, width, height])
    }

    pub fn nullable<T>(&mut self, read: impl FnOnce(&mut Self) -> Option<T>) -> Option<Option<T>> {
        if self.next()? == b'n' { self.skip().map(|()| None) } else { read(self).map(Some) }
    }

    pub fn skip(&mut self) -> Option<()> {
        match self.next()? {
            b'"' => self.quoted().map(|_| ()),
            b'{' => self.list(b'{', b'}', |json| {
                json.next()?;
                json.quoted()?;
                json.expect(b':')?;
                json.skip()
            }),
            b'[' => self.list(b'[', b']', Self::skip),
            b'-' | b'0'..=b'9' => {
                self.digits();
                Some(())
            }
            _ => {
                let word = [&b"true"[..], b"false", b"null"]
                    .into_iter()
                    .find(|word| self.bytes[self.at..].starts_with(word))?;
                self.at += word.len();
                Some(())
            }
        }
    }
}

fn has_pair(bytes: &[u8], first: u8, second: impl Fn(u8) -> bool) -> bool {
    bytes.windows(2).any(|pair| pair[0] == first && second(pair[1]))
}

fn hex(bytes: &mut &[u8]) -> Option<u32> {
    let (digits, rest) = bytes.split_first_chunk::<4>()?;
    *bytes = rest;
    digits.iter().try_fold(0, |value, &digit| Some(value << 4 | char::from(digit).to_digit(16)?))
}

fn escaped(rest: &mut &[u8]) -> Option<char> {
    let (&byte, after) = rest.split_first()?;
    *rest = after;
    Some(match byte {
        b'"' | b'\\' | b'/' => char::from(byte),
        b'b' => '\u{8}',
        b'f' => '\u{C}',
        b'n' => '\n',
        b'r' => '\r',
        b't' => '\t',
        b'u' => {
            let value = hex(rest)?;
            if value & 0xFC00 != 0xD800 {
                return char::from_u32(value);
            }
            *rest = rest.strip_prefix(b"\\u")?;
            let low = hex(rest)?.checked_sub(0xDC00).filter(|&low| low < 0x400)?;
            char::from_u32(0x10000 + ((value - 0xD800) << 10) + low)?
        }
        _ => return None,
    })
}

fn is_between(value: f64, places: usize) -> bool {
    let exponent = (value.to_bits() >> 52 & 0x7FF) as usize;
    let binary_places = 1075_usize.saturating_sub(exponent + (value.to_bits() | 1 << 52).trailing_zeros() as usize);
    binary_places == places + 1
}

#[inline(always)]
fn push_u64(buf: &mut [u8; 32], mut n: u64) -> usize {
    let mut pos = buf.len();
    while n >= 100 {
        let rem = ((n % 100) * 2) as usize;
        n /= 100;
        pos -= 2;
        buf[pos] = DIGITS_2[rem];
        buf[pos + 1] = DIGITS_2[rem + 1];
    }
    if n >= 10 {
        let rem = (n * 2) as usize;
        pos -= 2;
        buf[pos] = DIGITS_2[rem];
        buf[pos + 1] = DIGITS_2[rem + 1];
    } else {
        pos -= 1;
        buf[pos] = b'0' + n as u8;
    }
    pos
}

#[inline(always)]
fn format_decimal(value: f64, out: &mut [u8; 40]) -> Option<(usize, usize)> {
    let bits = value.to_bits();
    let sign = bits >> 63 != 0;
    let abs_bits = bits & !(1u64 << 63);
    let exp_biased = (abs_bits >> 52) as i32;
    if exp_biased == 0 || exp_biased == 0x7FF {
        return None;
    }
    let exp = exp_biased - 1075;
    if !(-66..=-36).contains(&exp) {
        return None;
    }
    let mant = (abs_bits & ((1u64 << 52) - 1)) | (1u64 << 52);
    let even = (mant & 1) == 0;
    let step = if mant == (1u64 << 52) { 1u128 } else { 2u128 };
    let (p, p5) = if exp < -52 { (21i32, POW5_21) } else { (17i32, POW5_17) };
    let s = -(exp - 2 + p) as u32;
    let m4 = u128::from(mant) * 4;
    let vm = m4 * p5;
    let vl = (m4 - step) * p5;
    let vh = (m4 + 2) * p5;
    let mask = (1u128 << s) - 1;
    let mut a = (vl >> s) + u128::from(!(even && (vl & mask) == 0));
    let mut c = (vh >> s) - u128::from(!(even || (vh & mask) != 0));
    let mut b = vm >> s;
    if a > c {
        return None;
    }
    let mut vr_trailing_zeros = (vm & mask) == 0;
    let mut last_removed = 0u64;
    let mut scale = p as usize;
    let mut prev_trailing_zeros = vr_trailing_zeros;
    while c > u64::MAX as u128 - 9 {
        let a_next = (a + 9) / 10;
        let c_next = c / 10;
        if a_next > c_next {
            return None;
        }
        prev_trailing_zeros = vr_trailing_zeros;
        last_removed = (b % 10) as u64;
        if last_removed != 0 {
            vr_trailing_zeros = false;
        }
        b /= 10;
        a = a_next;
        c = c_next;
        scale -= 1;
    }
    let (mut a, mut b, mut c) = (a as u64, b as u64, c as u64);
    let mut a_next = (a + 9) / 10;
    let mut c_next = c / 10;
    while scale > 0 && a_next <= c_next {
        prev_trailing_zeros = vr_trailing_zeros;
        last_removed = b % 10;
        if last_removed != 0 {
            vr_trailing_zeros = false;
        }
        b /= 10;
        a = a_next;
        c = c_next;
        scale -= 1;
        a_next = (a + 9) / 10;
        c_next = c / 10;
    }
    if b < a {
        b = a;
    } else if b > c {
        b = c;
    } else if scale == p as usize {
        let rem = vm & mask;
        let half = 1u128 << (s - 1);
        if (rem > half || (rem == half && (b & 1) == 1)) && b + 1 <= c {
            b += 1;
        }
    } else if (last_removed > 5 || (last_removed == 5 && (!prev_trailing_zeros || (b & 1) == 1))) && b + 1 <= c {
        b += 1;
    }
    let mut digits = [0u8; 32];
    let d_start = push_u64(&mut digits, b);
    let d = &digits[d_start..];
    let mut pos = 0usize;
    if sign {
        out[pos] = b'-';
        pos += 1;
    }
    let places = if scale == 0 {
        out[pos..pos + d.len()].copy_from_slice(d);
        pos += d.len();
        0
    } else if d.len() <= scale {
        out[pos] = b'0';
        out[pos + 1] = b'.';
        pos += 2;
        let zeros = scale - d.len();
        out[pos..pos + zeros].fill(b'0');
        pos += zeros;
        out[pos..pos + d.len()].copy_from_slice(d);
        pos += d.len();
        scale
    } else {
        let int_len = d.len() - scale;
        out[pos..pos + int_len].copy_from_slice(&d[..int_len]);
        pos += int_len;
        out[pos] = b'.';
        pos += 1;
        out[pos..pos + scale].copy_from_slice(&d[int_len..]);
        pos += scale;
        scale
    };
    Some((pos, places))
}

#[derive(Default)]
pub(crate) struct Printer {
    text: String,
}

impl Printer {
    pub(crate) fn reserve(&mut self, bytes: usize) {
        self.text.reserve(bytes);
    }

    pub(crate) fn raw(&mut self, text: &str) {
        self.text.push_str(text);
    }

    pub(crate) fn list<T>(&mut self, items: impl IntoIterator<Item = T>, mut print: impl FnMut(&mut Self, T)) {
        self.raw("[");
        for (index, item) in items.into_iter().enumerate() {
            if index > 0 {
                self.raw(",");
            }
            print(self, item);
        }
        self.raw("]");
    }

    pub(crate) fn number(&mut self, value: f64) {
        if !value.is_sign_negative() && value <= f64::from(u32::MAX) && value.fract() == 0.0 {
            let mut buf = [0u8; 32];
            let pos = push_u64(&mut buf, value as u64);
            if let Ok(text) = str::from_utf8(&buf[pos..]) {
                self.text.push_str(text);
            }
            return;
        }
        let abs = value.abs();
        if abs >= LEAST_PLAIN {
            let mut buf = [0u8; 40];
            if let Some((len, places)) = format_decimal(value, &mut buf) {
                if !is_between(value, places) {
                    if let Ok(text) = str::from_utf8(&buf[..len]) {
                        self.text.push_str(text);
                    }
                    return;
                }
                let _ = write!(self.text, "{value:.places$}");
                return;
            }
        }
        let start = self.text.len();
        if value == 0.0 || abs >= LEAST_PLAIN {
            let _ = write!(self.text, "{value}");
            let places = self.text[start..].split_once('.').map_or(0, |(_, places)| places.len());
            if is_between(value, places) {
                self.text.truncate(start);
                let _ = write!(self.text, "{value:.places$}");
            }
            return;
        }
        let _ = write!(self.text, "{value:e}");
        let Some((digits, power)) = self.text[start..].split_once("e-") else { return };
        let (count, power) = (digits.len(), power.parse().unwrap_or(0));
        let places = digits.split_once('.').map_or(0, |(_, places)| places.len());
        if is_between(value, places + power) {
            self.text.truncate(start);
            let _ = write!(self.text, "{value:.places$e}");
        }
        self.text.truncate(start + count);
        let _ = write!(self.text, "e-{power:02}");
    }

    pub(crate) fn pair(&mut self, [first, second]: [f64; 2]) {
        self.list([first, second], Self::number);
    }

    pub(crate) fn rect(&mut self, [x, y, width, height]: [f64; 4]) {
        self.list([[x, y], [width, height]], Self::pair);
    }

    pub(crate) fn string(&mut self, text: &str) {
        self.raw("\"");
        let bytes = text.as_bytes();
        let mut start = 0;
        while start < bytes.len() {
            let offset = find_print_escape(&bytes[start..]);
            let index = start + offset;
            if offset > 0 {
                self.raw(&text[start..index]);
            }
            let Some(&byte) = bytes.get(index) else { break };
            start = index + 1;
            let escape = match byte {
                b'"' => "\\\"",
                b'\\' => "\\\\",
                b'/' => "\\/",
                0x8 => "\\b",
                0xC => "\\f",
                b'\n' => "\\n",
                b'\r' => "\\r",
                b'\t' => "\\t",
                0..0x20 => "",
                _ => continue,
            };
            match escape {
                "" => drop(write!(self.text, "\\u{byte:04x}")),
                _ => self.raw(escape),
            }
        }
        self.raw("\"");
    }

    pub(crate) fn finish(self, limit: usize) -> Option<Vec<u8>> {
        (self.text.len() <= limit).then(|| self.text.into_bytes())
    }
}
