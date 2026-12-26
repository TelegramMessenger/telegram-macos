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
