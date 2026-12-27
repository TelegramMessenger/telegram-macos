use crate::boxes::{Boxes, child};

const AAC_RATES: [u32; 13] = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350];

pub fn plain_aac_rate(entries: &[u8]) -> Option<u32> {
    let (_, entry) = Boxes::all(entries)?.next()?;
    if entry.get(8..10)? != [0, 0] {
        return None;
    }
    let stream = descriptor(3, child(entry.get(28..)?, b"esds")?.get(4..)?)?;
    let flags = *stream.get(2)?;
    let mut start = 3;
    if flags & 0x80 != 0 {
        start += 2;
    }
    if flags & 0x40 != 0 {
        start += 1 + usize::from(*stream.get(start)?);
    }
    if flags & 0x20 != 0 {
        start += 2;
    }
    let decoder = descriptor(4, stream.get(start..)?)?;
    let (decoder, rest) = decoder.split_at_checked(13)?;
    if decoder[0] != 0x40 {
        return None;
    }
    let (config, extension) = descriptor(5, rest)?.split_first_chunk()?;
    let config = u16::from_be_bytes(*config);
    let has_plain_layout = config >> 11 == 2 && (1..=7).contains(&(config >> 3 & 0xf)) && config & 3 == 0;
    let has_no_extension = match extension {
        [] => true,
        [0x56, 0xe5, rest @ ..] => !rest.is_empty() && rest.iter().all(|&byte| byte == 0),
        _ => false,
    };
    let rate = AAC_RATES.get(usize::from(config >> 7 & 0xf)).copied();
    rate.filter(|_| has_plain_layout && has_no_extension)
}

fn descriptor(tag: u8, bytes: &[u8]) -> Option<&[u8]> {
    let (&first, mut rest) = bytes.split_first()?;
    if first != tag {
        return None;
    }
    let mut size = 0;
    for _ in 0..4 {
        let (&byte, tail) = rest.split_first()?;
        rest = tail;
        size = size << 7 | usize::from(byte & 0x7f);
        if byte & 0x80 == 0 {
            return rest.get(..size);
        }
    }
    None
}
