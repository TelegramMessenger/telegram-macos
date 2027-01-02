#![forbid(unsafe_code)]

fn units<'a>(stream: &'a [u8], mut visit: impl FnMut(&'a [u8]) -> bool) {
    let mut start = None;
    let mut zeros = 0;
    let mut read = |index: usize, byte: u8, zeros: &mut usize| -> bool {
        if byte == 0 {
            *zeros += 1;
            return true;
        }
        if byte == 1 && *zeros >= 2 {
            if let Some(first) = start {
                let end = index - *zeros;
                if first < end && !visit(&stream[first..end]) {
                    return false;
                }
            }
            start = Some(index + 1);
        }
        *zeros = 0;
        true
    };
    let mut chunks = stream.chunks_exact(8);
    for (block, bytes) in chunks.by_ref().enumerate() {
        let word = u64::from_ne_bytes(bytes.try_into().unwrap());
        if zeros == 0
            && (word.wrapping_sub(0x0101_0101_0101_0101) & !word & 0x8080_8080_8080_8080) == 0
        {
            continue;
        }
        for (i, &byte) in bytes.iter().enumerate() {
            if !read(block * 8 + i, byte, &mut zeros) {
                return;
            }
        }
    }
    let tail = chunks.remainder();
    for (i, &byte) in tail.iter().enumerate() {
        if !read(stream.len() - tail.len() + i, byte, &mut zeros) {
            return;
        }
    }
    if let Some(first) = start {
        let end = stream.len() - zeros;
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
    let mut out = Vec::new();
    units(stream, |unit| {
        if !matches!(kind(unit), 7..=9) {
            out.extend_from_slice(&(unit.len() as u32).to_be_bytes());
            out.extend_from_slice(unit);
        }
        true
    });
    out
}
