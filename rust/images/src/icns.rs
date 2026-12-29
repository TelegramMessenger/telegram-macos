use std::ops::Range;

const SIZES: [(&[u8; 4], usize); 11] = [
    (b"icp4", 16),
    (b"icp5", 32),
    (b"icp6", 64),
    (b"ic07", 128),
    (b"ic08", 256),
    (b"ic09", 512),
    (b"ic10", 1024),
    (b"ic11", 32),
    (b"ic12", 64),
    (b"ic13", 256),
    (b"ic14", 512),
];

pub fn reads_elements(data: &[u8], mut body: impl FnMut([u8; 4], Range<usize>) -> bool) -> bool {
    if data.len() < 8 || !data.starts_with(b"icns") {
        return false;
    }
    let mut offset = 8;
    while data.len() - offset >= 8 {
        let kind = [data[offset], data[offset + 1], data[offset + 2], data[offset + 3]];
        let length =
            u32::from_be_bytes([data[offset + 4], data[offset + 5], data[offset + 6], data[offset + 7]]) as usize;
        if length < 8 || length > data.len() - offset || !body(kind, offset + 8..offset + length) {
            return false;
        }
        offset += length;
    }
    offset == data.len()
}

pub fn representation(data: &[u8], pixels: usize) -> Option<Range<usize>> {
    let mut best: Option<(usize, Range<usize>)> = None;
    reads_elements(data, |kind, payload| {
        if !payload.is_empty()
            && let Some(&(_, size)) = SIZES.iter().find(|(name, _)| **name == kind)
            && size >= pixels
            && best.as_ref().is_none_or(|(smallest, _)| size < *smallest)
        {
            best = Some((size, payload));
        }
        true
    });
    best.map(|(_, payload)| payload)
}

pub enum Coding {
    PlainRgb,
    PackedRgb,
    PackedArgb,
}

fn unpack(mut input: &[u8], planes: &mut [u8], count: usize) -> Option<()> {
    for mut plane in planes.chunks_exact_mut(count) {
        while !plane.is_empty() {
            let (&control, rest) = input.split_first()?;
            if control < 128 {
                let (literal, tail) = rest.split_at_checked(usize::from(control) + 1)?;
                let (dest, next) = plane.split_at_mut_checked(literal.len())?;
                dest.copy_from_slice(literal);
                (input, plane) = (tail, next);
            } else {
                let (&value, tail) = rest.split_first()?;
                let (dest, next) = plane.split_at_mut_checked(usize::from(control) - 125)?;
                dest.fill(value);
                (input, plane) = (tail, next);
            }
        }
    }
    input.is_empty().then_some(())
}

pub fn pixels(coding: Coding, payload: &[u8], mask: &[u8], rgba: &mut [u8]) -> bool {
    let count = rgba.len() / 4;
    if !(1..=128 * 128).contains(&count) || rgba.len() != count * 4 {
        return false;
    }
    let mut planes = vec![0; rgba.len()];
    let (alpha, rgb) = planes.split_at_mut(count);
    if matches!(coding, Coding::PackedArgb) {
        if !mask.is_empty() || unpack(payload, &mut planes, count).is_none() {
            return false;
        }
    } else {
        match mask.len() {
            0 => alpha.fill(255),
            n if n == count => alpha.copy_from_slice(mask),
            n if count.is_multiple_of(8) && n == count / 8 => {
                for (i, a) in alpha.iter_mut().enumerate() {
                    *a = if mask[i / 8] & (0x80 >> (i % 8)) == 0 { 0 } else { 255 };
                }
            }
            _ => return false,
        }
        if matches!(coding, Coding::PlainRgb) {
            if payload.len() != rgba.len() {
                return false;
            }
            for (i, &[_, r, g, b]) in payload.as_chunks::<4>().0.iter().enumerate() {
                rgb[i] = r;
                rgb[count + i] = g;
                rgb[2 * count + i] = b;
            }
        } else if unpack(payload, rgb, count).is_none() {
            return false;
        }
    }
    for (i, pixel) in rgba.as_chunks_mut::<4>().0.iter_mut().enumerate() {
        let alpha = planes[i];
        for channel in 0..3 {
            let color = planes[(channel + 1) * count + i];
            pixel[channel] = ((u16::from(color) * u16::from(alpha) + 127) / 255) as u8;
        }
        pixel[3] = alpha;
    }
    true
}
