#![forbid(unsafe_code)]

fn units<'a>(stream: &'a [u8], mut visit: impl FnMut(&'a [u8]) -> bool) {
    const LOW: u64 = 0x7f7f_7f7f_7f7f_7f7f;
    const ONES: u64 = 0x0101_0101_0101_0101;
    // 0x80 in every byte of the word that is zero, with no carry from a neighbour.
    let zero_bytes = |word: u64| !(((word & LOW) + LOW) | word | LOW);
    let mut start: Option<usize> = None;
    let mut before = 0u64;
    let mut base = 0;
    let mut chunks = stream.chunks_exact(8);
    let mut boundary = |index: usize, start: &mut Option<usize>| -> bool {
        let mut zeros = 2;
        while zeros < index && stream[index - zeros - 1] == 0 {
            zeros += 1;
        }
        if let Some(first) = *start {
            let end = index - zeros;
            if first < end && !visit(&stream[first..end]) {
                return false;
            }
        }
        *start = Some(index + 1);
        true
    };
    for bytes in chunks.by_ref() {
        let word = u64::from_le_bytes(bytes.try_into().unwrap());
        let zeros = zero_bytes(word);
        let mut found = zero_bytes(word ^ ONES)
            & ((zeros << 8) | (before >> 56))
            & ((zeros << 16) | (before >> 48));
        before = zeros;
        while found != 0 {
            let index = base + found.trailing_zeros() as usize / 8;
            found &= found - 1;
            if !boundary(index, &mut start) {
                return;
            }
        }
        base += 8;
    }
    let tail = chunks.remainder();
    for (i, &byte) in tail.iter().enumerate() {
        let index = base + i;
        if byte == 1
            && index >= 2
            && stream[index - 1] == 0
            && stream[index - 2] == 0
            && !boundary(index, &mut start)
        {
            return;
        }
    }
    if let Some(first) = start {
        let mut end = stream.len();
        while end > first && stream[end - 1] == 0 {
            end -= 1;
        }
        if first < end {
            visit(&stream[first..end]);
        }
    }
}

fn kind(unit: &[u8]) -> u8 {
    unit[0] & 31
}

pub fn decoder_configuration(stream: &[u8]) -> Option<Vec<u8>> {
    let mut sequence = None;
    let mut picture = None;
    units(stream, |unit| {
        match kind(unit) {
            7 if sequence.is_none() => sequence = Some(unit),
            8 if picture.is_none() => picture = Some(unit),
            _ => {}
        }
        sequence.is_none() || picture.is_none()
    });
    let sequence = sequence?;
    let picture = picture?;
    if sequence.len() <= 4 || sequence.len().max(picture.len()) > u16::MAX as usize {
        return None;
    }
    let mut result = Vec::with_capacity(15 + sequence.len() + picture.len());
    result.extend_from_slice(&[1, sequence[1], sequence[2], sequence[3], 0xff, 0xe1]);
    result.extend_from_slice(&(sequence.len() as u16).to_be_bytes());
    result.extend_from_slice(sequence);
    result.push(1);
    result.extend_from_slice(&(picture.len() as u16).to_be_bytes());
    result.extend_from_slice(picture);
    // ISO/IEC 14496-15, 5.3.3.1.2: the profiles whose SPS carries chroma_format_idc and the bit depths (H.264, 7.3.2.1.1).
    if matches!(sequence[1], 100 | 110 | 122 | 144 | 244 | 44 | 83 | 86 | 118 | 128 | 138 | 139 | 134 | 135) {
        let (chroma, luma, chroma_depth) = format_of(sequence).unwrap_or((1, 0, 0));
        result.extend_from_slice(&[0xfc | chroma, 0xf8 | luma, 0xf8 | chroma_depth, 0]);
    }
    Some(result)
}

struct Bits {
    bytes: Vec<u8>,
    at: usize,
}

impl Bits {
    fn bit(&mut self) -> Option<u8> {
        let byte = *self.bytes.get(self.at / 8)?;
        self.at += 1;
        Some(byte >> (7 - (self.at - 1) % 8) & 1)
    }

    fn unsigned(&mut self) -> Option<u32> {
        let mut zeros = 0;
        while self.bit()? == 0 {
            zeros += 1;
            if zeros > 31 {
                return None;
            }
        }
        let mut rest = 0u64;
        for _ in 0..zeros {
            rest = rest << 1 | u64::from(self.bit()?);
        }
        u32::try_from((1u64 << zeros) - 1 + rest).ok()
    }
}

/// chroma_format_idc and the two bit depths (minus 8) from a sequence parameter set of a high profile, or None when
/// the set is too short or says something the standard does not allow.
fn format_of(sequence: &[u8]) -> Option<(u8, u8, u8)> {
    let mut bytes = Vec::with_capacity(sequence.len());
    let mut zeros = 0;
    for &byte in &sequence[4..] {
        if zeros >= 2 && byte == 3 {
            zeros = 0;
            continue;
        }
        zeros = if byte == 0 { zeros + 1 } else { 0 };
        bytes.push(byte);
    }
    let mut bits = Bits { bytes, at: 0 };
    bits.unsigned()?;
    let chroma = bits.unsigned()?;
    if chroma == 3 {
        bits.bit()?;
    }
    let luma = bits.unsigned()?;
    let chroma_depth = bits.unsigned()?;
    (chroma <= 3 && luma <= 6 && chroma_depth <= 6).then_some((chroma as u8, luma as u8, chroma_depth as u8))
}

pub fn sample(stream: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(stream.len() + 16);
    units(stream, |unit| {
        if !matches!(kind(unit), 7..=9) {
            out.extend_from_slice(&(unit.len() as u32).to_be_bytes());
            out.extend_from_slice(unit);
        }
        true
    });
    out
}
