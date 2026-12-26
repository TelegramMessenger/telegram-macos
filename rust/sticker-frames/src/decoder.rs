use std::hint::select_unpredictable as pick;

use crate::PADDING;
use crate::color::{scaled, shifted};

type Pixel = [u8; 4];

const BLOCK: usize = 16;

#[derive(Clone, Copy)]
struct State {
    at: usize,
    done: usize,
    last: usize,
    opaque: u32,
}

pub fn decode(bytes: &[u8], pixels: &mut [Pixel]) -> Option<()> {
    let end = bytes.len().checked_sub(PADDING).filter(|&end| end >= 4)?;
    if bytes[end..] != [0; PADDING] {
        return None;
    }
    let first = u32::from_le_bytes(*bytes.first_chunk()?);
    *pixels.first_mut()? = first.to_le_bytes();
    let mut state = State { at: 4, done: 1, last: 1, opaque: if first >> 24 == 255 { first } else { u32::MAX } };
    while state.done < pixels.len() {
        while let Some(next) = quick(bytes, pixels, state) {
            state = next;
        }
        state = careful(bytes, pixels, state)?;
    }
    (state.at == end).then_some(())
}

#[inline(always)]
fn chunk<const SIZE: usize>(bytes: &[u8], at: usize) -> Option<&[u8; SIZE]> {
    bytes.get(at..)?.first_chunk()
}

#[inline(always)]
fn quick(bytes: &[u8], pixels: &mut [Pixel], state: State) -> Option<State> {
    let token = usize::from(*bytes.get(state.at)?);
    macro_rules! steps {
        ($(($top:literal, $count:literal, $kind:literal))*) => {
            match (token >> 4, token & 15 == 15) {
                $(
                    ($top, false) => step::<$count, $kind, false>(bytes, pixels, state, token),
                    ($top, true) => step::<$count, $kind, true>(bytes, pixels, state, token),
                )*
                _ => None,
            }
        };
    }
    steps! {
        (0, 0, 0) (1, 1, 0) (2, 2, 0) (3, 3, 0)
        (4, 0, 1) (5, 1, 1) (6, 2, 1) (7, 3, 1)
        (8, 0, 2) (9, 1, 2) (10, 2, 2) (11, 3, 2)
        (12, 0, 3) (13, 1, 3) (14, 2, 3) (15, 3, 3)
    }
}

#[inline(always)]
fn step<const COUNT: usize, const KIND: usize, const LONG: bool>(
    bytes: &[u8],
    pixels: &mut [Pixel],
    state: State,
    token: usize,
) -> Option<State> {
    let State { mut at, mut done, mut last, mut opaque } = state;
    at += 1;
    let mut left = u32::from_le_bytes(*pixels.get(done - 1)?);
    let mut count = COUNT;
    if COUNT == 3 {
        let more = usize::from(*bytes.get(at)?);
        if more == 255 {
            return None;
        }
        count += more;
        at += 1;
    }
    for group in pixels.get_mut(done..done + count)?.chunks_mut(4) {
        let head: &[u8; 20] = chunk(bytes, at)?;
        let mut control = usize::from(head[0]);
        if control == 0 {
            left = faded(group, head, opaque);
            at += group.len() + 1;
            continue;
        }
        if group.len() == 4 && control == 0x55 {
            for (pixel, code) in group.iter_mut().zip(head[1..9].as_chunks().0) {
                left = shifted(left, u16::from_le_bytes(*code).into());
                *pixel = left.to_le_bytes();
            }
            at += 9;
            continue;
        }
        let mut inner = 1;
        for pixel in group {
            let kind = control & 3;
            let word = u32::from_le_bytes(*head[inner & 15..].first_chunk()?);
            [left, opaque] = literal(word, kind, left, opaque);
            *pixel = left.to_le_bytes();
            control >>= 2;
            inner += kind + 1;
        }
        at += inner;
    }
    done += count;
    let head: &[u8; 4] = chunk(bytes, at)?;
    let skip = KIND.max(1) - 1;
    let more = if LONG { usize::from(head[skip]) } else { 0 };
    at += skip + usize::from(LONG);
    let stop = done + (token & 15) + 1 + more;
    if more == 255 || stop + BLOCK > pixels.len() {
        return None;
    }
    if KIND == 0 || KIND == 2 && head[0] == 0 {
        let block = [if KIND == 0 { left.to_le_bytes() } else { [0; 4] }; BLOCK];
        loop {
            *pixels.get_mut(done..)?.first_chunk_mut()? = block;
            done += BLOCK;
            if !LONG || done >= stop {
                break;
            }
        }
        return Some(State { at, done: stop, last, opaque });
    }
    match KIND {
        3 => last = usize::from(u16::from_le_bytes([head[0], head[1]])),
        2 => last = (last + usize::from(head[0])).wrapping_sub(128),
        _ => {}
    }
    if last.wrapping_sub(1) >= done || last < BLOCK {
        return None;
    }
    loop {
        let block: [Pixel; BLOCK] = *pixels.get(done - last..)?.first_chunk()?;
        *pixels.get_mut(done..)?.first_chunk_mut()? = block;
        done += BLOCK;
        if !LONG || done >= stop {
            break;
        }
    }
    Some(State { at, done: stop, last, opaque })
}

#[inline(always)]
fn faded(group: &mut [Pixel], head: &[u8; 20], opaque: u32) -> u32 {
    group.iter_mut().zip(&head[1..]).fold(0, |_, (pixel, &alpha)| {
        let color = scaled(opaque, alpha.into());
        *pixel = color.to_le_bytes();
        color
    })
}

#[inline(never)]
fn careful(bytes: &[u8], pixels: &mut [Pixel], mut state: State) -> Option<State> {
    let token = byte(bytes, &mut state.at)?;
    let mut count = token >> 4 & 3;
    if count > 0 {
        if count == 3 {
            count += extended(bytes, &mut state.at, pixels.len())?;
        }
        let mut left = u32::from_le_bytes(pixels[state.done - 1]);
        let mut control = 0;
        for (index, pixel) in pixels.get_mut(state.done..state.done + count)?.iter_mut().enumerate() {
            if index & 3 == 0 {
                control = byte(bytes, &mut state.at)?;
            }
            let kind = control & 3;
            [left, state.opaque] = literal(word(bytes, state.at)?, kind, left, state.opaque);
            *pixel = left.to_le_bytes();
            state.at += kind + 1;
            control >>= 2;
        }
        state.done += count;
        if state.done == pixels.len() {
            return (token & 0xCF == 0).then_some(state);
        }
    }
    let kind = token >> 6;
    let mut blank = false;
    if kind >= 2 {
        let code = word(bytes, state.at)? as usize & 0xFFFF;
        blank = kind == 2 && code & 255 == 0;
        state.at += kind - 1;
        if !blank {
            state.last = if kind == 3 { code } else { (state.last + (code & 255)).wrapping_sub(128) };
        }
    }
    let fill = match kind {
        0 => Some(u32::from_le_bytes(pixels[state.done - 1])),
        _ if blank => Some(0),
        _ if state.last.wrapping_sub(1) >= state.done => return None,
        _ => None,
    };
    long(bytes, pixels, state, token & 15, fill)
}

#[inline(never)]
fn long(bytes: &[u8], pixels: &mut [Pixel], state: State, length: usize, fill: Option<u32>) -> Option<State> {
    let State { mut at, done, last, .. } = state;
    let mut stop = done + length + 1;
    if length == 15 {
        stop += extended(bytes, &mut at, pixels.len())?;
    }
    if stop > pixels.len() {
        return None;
    }
    if let Some(pixel) = fill {
        pixels[done..stop].fill(pixel.to_le_bytes());
    } else {
        let mut from = done;
        while from < stop {
            let count = (from - (done - last)).min(stop - from);
            pixels.copy_within(done - last..done - last + count, from);
            from += count;
        }
    }
    Some(State { at, done: stop, ..state })
}

#[inline(always)]
fn word(bytes: &[u8], at: usize) -> Option<u32> {
    if at + PADDING >= bytes.len() {
        return None;
    }
    bytes.get(at..)?.first_chunk().map(|&word| u32::from_le_bytes(word))
}

#[inline(always)]
fn byte(bytes: &[u8], at: &mut usize) -> Option<usize> {
    if *at + PADDING >= bytes.len() {
        return None;
    }
    *at += 1;
    Some(usize::from(bytes[*at - 1]))
}

#[inline(always)]
fn extended(bytes: &[u8], at: &mut usize, limit: usize) -> Option<usize> {
    let mut count = 0;
    while count <= limit {
        let more = byte(bytes, at)?;
        count += more;
        if more < 255 {
            return Some(count);
        }
    }
    None
}

#[inline(always)]
fn literal(word: u32, kind: usize, left: u32, opaque: u32) -> [u32; 2] {
    let pixel = match kind {
        0 => return [scaled(opaque, word & 255), opaque],
        1 => return [shifted(left, word & 0xFFFF), opaque],
        _ => pick(kind == 2, word & 0xFF_FFFF | left & 0xFF00_0000, word),
    };
    [pixel, pick(pixel >> 24 == 255, pixel, opaque)]
}
