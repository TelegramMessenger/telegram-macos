use crate::Order;
use crate::block::{Block, SIDE, woven};

pub type Pixels = [[u8; 4]; SIDE];

#[derive(Clone, Copy, Default)]
pub struct Tint {
    up: [Block; 3],
    down: [Block; 3],
}

#[inline(never)]
pub fn paint(luma: &[Block], tints: &[Tint], pixels: &mut [Pixels]) {
    for ((luma, tint), pixels) in luma.iter().zip(tints).zip(pixels) {
        for at in 0..SIDE {
            let byte =
                |channel: usize| luma[at].saturating_add(tint.up[channel][at]).saturating_sub(tint.down[channel][at]);
            pixels[at] = [byte(0), byte(1), byte(2), 255];
        }
    }
}

pub fn tint(u: &[Block], v: &[Block], order: Order, tints: &mut [Tint]) {
    let (red_place, blue_place) = match order {
        Order::Bgra => (2, 0),
        Order::Rgba => (0, 2),
    };
    for ((u, v), tints) in u.iter().zip(v).zip(tints.as_chunks_mut().0) {
        shift(v, u, 179, |v, _| red(v), red_place, tints);
        shift(u, v, 136, green, 1, tints);
        shift(u, v, 226, |u, _| blue(u), blue_place, tints);
    }
}

#[inline(never)]
fn shift(
    first: &Block,
    second: &Block,
    middle: u16,
    value: impl Fn(u16, u16) -> u16,
    place: usize,
    tints: &mut [Tint; 2],
) {
    let (mut up, mut down) = (Block::default(), Block::default());
    for at in 0..SIDE {
        let value = value(u16::from(first[at]), u16::from(second[at]));
        up[at] = value.saturating_sub(middle) as u8;
        down[at] = middle.saturating_sub(value) as u8;
    }
    [tints[0].up[place], tints[1].up[place]] = woven(&up, &up);
    [tints[0].down[place], tints[1].down[place]] = woven(&down, &down);
}

fn red(v: u16) -> u16 {
    v + (50 * v + (3 * v + 617) / 8) / 125
}

fn green(u: u16, v: u16) -> u16 {
    (33_860 + (257 - v) / 4 - 89 * v - 43 * u) / 125
}

fn blue(u: u16) -> u16 {
    u + (77 * u + 82) / 100
}

#[cfg(test)]
mod tests {
    use std::array::from_fn;

    use super::*;

    fn formula(value: f32) -> i64 {
        (value + 256.0 + 0.5) as i64 - 256
    }

    #[test]
    fn whole_numbers_give_the_shifts_of_the_formula() {
        for u in 0..=255u16 {
            for v in 0..=255u16 {
                let (blueness, redness) = (f32::from(u) - 127.5, f32::from(v) - 127.5);
                let shifts = [i64::from(blue(u)) - 226, i64::from(green(u, v)) - 136, i64::from(red(v)) - 179];
                assert_eq!(
                    shifts,
                    [1.770 * blueness, -(0.344 * blueness) - 0.714 * redness, 1.403 * redness].map(formula)
                );
            }
        }
    }

    #[test]
    fn colours_stop_at_black_and_white() {
        let luma: [Block; SIDE] = from_fn(|block| from_fn(|at| (block * SIDE + at) as u8));
        for chroma in 0..=255u8 {
            let (u, v) = (u16::from(chroma), u16::from(255 - chroma));
            let shifts = [red(v) as i32 - 179, green(u, v) as i32 - 136, blue(u) as i32 - 226];
            for (order, places) in [(Order::Bgra, [2, 1, 0]), (Order::Rgba, [0, 1, 2])] {
                let mut tints = [Tint::default(); SIDE];
                tint(&[[chroma; SIDE]; SIDE / 2], &[[255 - chroma; SIDE]; SIDE / 2], order, &mut tints);
                let mut pixels = [Pixels::default(); SIDE];
                paint(&luma, &tints, &mut pixels);
                for (luma, pixel) in pixels.as_flattened().iter().enumerate() {
                    let color = places.map(|place: usize| (luma as i32 + shifts[place]).clamp(0, 255) as u8);
                    assert_eq!(*pixel, [color[0], color[1], color[2], 255], "{luma} {chroma}");
                }
            }
        }
    }
}
