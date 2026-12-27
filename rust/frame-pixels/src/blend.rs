use crate::BLOCK;
use crate::matrix::{Matrix, Shift};

const WHOLE: f32 = 12_582_912.0;
const ALMOST_HALF: f32 = 0.5 - 1.0 / 512.0;

pub fn keep(matrix: &Matrix, shifts: &[Shift; 3], luma: &[u8], alpha: &[u8], target: &mut [[u8; 4]]) {
    paint(matrix, shifts, luma, alpha, target, |_| |value| value as u8);
}

pub fn multiply(matrix: &Matrix, shifts: &[Shift; 3], luma: &[u8], alpha: &[u8], target: &mut [[u8; 4]]) {
    paint(matrix, shifts, luma, alpha, target, |alpha| {
        move |value| {
            let product = value * u16::from(alpha) + 127;
            ((product + 1 + (product >> 8)) >> 8) as u8
        }
    });
}

pub fn divide(matrix: &Matrix, shifts: &[Shift; 3], luma: &[u8], alpha: &[u8], target: &mut [[u8; 4]]) {
    paint(matrix, shifts, luma, alpha, target, |alpha| {
        let share = if alpha == 0 { 0.0 } else { 1.0 / f32::from(alpha) };
        move |value| {
            let value = (f32::from(value * 255 + u16::from(alpha / 2)) * share).min(255.0);
            (value - ALMOST_HALF + WHOLE).to_bits() as u8
        }
    });
}

#[inline(always)]
fn paint<Blend: Fn(u16) -> u8>(
    matrix: &Matrix,
    [blue, green, red]: &[Shift; 3],
    luma: &[u8],
    alpha: &[u8],
    target: &mut [[u8; 4]],
    blend: impl Fn(u8) -> Blend,
) {
    for (((x, luma), alpha), target) in (0..BLOCK).zip(luma).zip(alpha).zip(target) {
        let light = matrix.light(*luma);
        let blend = blend(*alpha);
        let part = |shift: &Shift| blend(shift.level(x, light).clamp(0, 255) as u16);
        *target = [part(blue), part(green), part(red), *alpha];
    }
}
