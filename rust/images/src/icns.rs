use std::cmp::Reverse;
use std::ops::Range;

use crate::limits::MAXIMUM_FRAMES;
use crate::picture_header::{FileHeader, Kind};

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

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Coding {
    PlainRgb,
    PackedRgb,
    PackedArgb,
    Png,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Picture {
    pub width: i64,
    pub height: i64,
    pub coding: Coding,
    pub has_alpha: bool,
    pub payload: Range<usize>,
    pub mask: Range<usize>,
}

const PNG: [&[u8; 4]; 10] = [b"icp4", b"icp5", b"icp6", b"ic04", b"ic05", b"ic07", b"ic08", b"ic09", b"icsb", b"sb24"];
const RETINA_PNG: [&[u8; 4]; 7] = [b"ic10", b"ic11", b"ic12", b"ic13", b"ic14", b"icsB", b"SB24"];
const ARGB: [(&[u8; 4], usize); 6] =
    [(b"ic04", 16), (b"icp4", 16), (b"icsb", 18), (b"sb24", 24), (b"ic05", 32), (b"icp5", 32)];
const RGB: [(&[u8; 4], usize); 6] =
    [(b"is32", 16), (b"icp4", 16), (b"il32", 32), (b"icp5", 32), (b"ih32", 48), (b"it32", 128)];
const BYTE_MASKS: [(&[u8; 4], usize); 4] = [(b"s8mk", 16), (b"l8mk", 32), (b"h8mk", 48), (b"t8mk", 128)];
const BIT_MASKS: [(&[u8; 4], usize); 3] = [(b"ics#", 16), (b"ICN#", 32), (b"ich#", 48)];
const JPEG_2000: [&[u8]; 2] = [&[0, 0, 0, 0x0c, 0x6a, 0x50, 0x20, 0x20], &[0xff, 0x4f, 0xff, 0x51]];

fn side(sizes: &[(&[u8; 4], usize)], kind: [u8; 4]) -> Option<usize> {
    sizes.iter().find(|(name, _)| **name == kind).map(|&(_, side)| side)
}

fn packed_minimum(planes: usize, side: usize) -> usize {
    planes * (side * side).div_ceil(130) * 2
}

fn picture(data: &[u8], kind: [u8; 4], payload: Range<usize>, maximum_pixels: i64) -> Option<Picture> {
    let bytes = &data[payload.clone()];
    let square = |side: usize, coding, skipped| Picture {
        width: side as i64,
        height: side as i64,
        coding,
        has_alpha: coding == Coding::PackedArgb,
        payload: payload.start + skipped..payload.end,
        mask: 0..0,
    };
    if (PNG.contains(&&kind) || RETINA_PNG.contains(&&kind))
        && let Some(header) = FileHeader::parse(bytes)
        && header.kind == Kind::Png
    {
        return (!header.is_animated && header.width * header.height <= maximum_pixels).then_some(Picture {
            width: header.width,
            height: header.height,
            coding: Coding::Png,
            has_alpha: header.has_alpha,
            payload,
            mask: 0..0,
        });
    }
    if let Some(side) = side(&ARGB, kind).filter(|_| bytes.starts_with(b"ARGB")) {
        return (bytes.len() >= 4 + packed_minimum(4, side)).then(|| square(side, Coding::PackedArgb, 4));
    }
    let side = side(&RGB, kind)?;
    if JPEG_2000.iter().any(|start| bytes.starts_with(start)) {
        return None;
    }
    if bytes.len() == side * side * 4 {
        return Some(square(side, Coding::PlainRgb, 0));
    }
    let zeros = if &kind == b"it32" { 4 } else { 0 };
    (bytes.len() >= zeros + packed_minimum(3, side) && bytes[..zeros].iter().all(|&byte| byte == 0))
        .then(|| square(side, Coding::PackedRgb, zeros))
}

pub fn pictures(data: &[u8], maximum_pixels: i64) -> Option<Vec<Picture>> {
    let size = u32::from_be_bytes(*data.get(4..)?.first_chunk()?) as usize;
    let data = data.get(..size)?;
    let mut elements = 0;
    let mut pictures: Vec<(bool, Picture)> = Vec::new();
    let mut byte_masks: Vec<(usize, Range<usize>)> = Vec::new();
    let mut bit_masks: Vec<(usize, Range<usize>)> = Vec::new();
    let is_whole = reads_elements(data, |kind, payload| {
        elements += 1;
        if let Some(side) = side(&BYTE_MASKS, kind) {
            if payload.len() == side * side && byte_masks.iter().all(|mask| mask.0 != side) {
                byte_masks.push((side, payload));
            }
        } else if let Some(side) = side(&BIT_MASKS, kind) {
            if payload.len() == side * side / 4 && bit_masks.iter().all(|mask| mask.0 != side) {
                bit_masks.push((side, payload.end - side * side / 8..payload.end));
            }
        } else if let Some(picture) = picture(data, kind, payload, maximum_pixels) {
            pictures.push((RETINA_PNG.contains(&&kind), picture));
        }
        elements <= MAXIMUM_FRAMES * 4 && pictures.len() <= MAXIMUM_FRAMES
    });
    if !is_whole || pictures.is_empty() {
        return None;
    }
    pictures.sort_by_key(|(is_retina, picture)| Reverse((picture.width * picture.height, *is_retina)));
    let with_mask = |(_, mut picture): (bool, Picture)| {
        if matches!(picture.coding, Coding::PlainRgb | Coding::PackedRgb) {
            let mut masks = byte_masks.iter().chain(&bit_masks);
            if let Some((_, mask)) = masks.find(|(side, _)| *side as i64 == picture.width) {
                picture.mask = mask.clone();
                picture.has_alpha = true;
            }
        }
        picture
    };
    Some(pictures.into_iter().map(with_mask).collect())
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
    if coding == Coding::Png || !(1..=128 * 128).contains(&count) || rgba.len() != count * 4 {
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
