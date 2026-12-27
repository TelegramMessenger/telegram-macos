use crate::BLOCK;
use crate::matrix::{Matrix, Shift};
use std::ops::Range;

const WHOLE: f32 = 12_582_912.0;
const ALMOST_HALF: f32 = 0.5 - 1.0 / 512.0;
const RUN: usize = 16;

pub fn keep(matrix: &Matrix, shifts: &[Shift; 3], luma: &[u8], alpha: &[u8], target: &mut [[u8; 4]]) {
    paint(matrix, shifts, 0..BLOCK, luma, alpha, target, |_| |value| value as u8);
}

pub fn multiply(matrix: &Matrix, shifts: &[Shift; 3], luma: &[u8], alpha: &[u8], target: &mut [[u8; 4]]) {
    in_runs(matrix, shifts, luma, alpha, target, |alpha| {
        move |value| {
            let product = value * u16::from(alpha) + 127;
            ((product + 1 + (product >> 8)) >> 8) as u8
        }
    });
}

pub fn divide(matrix: &Matrix, shifts: &[Shift; 3], luma: &[u8], alpha: &[u8], target: &mut [[u8; 4]]) {
    in_runs(matrix, shifts, luma, alpha, target, |alpha| {
        let share = if alpha == 0 { 0.0 } else { 1.0 / f32::from(alpha) };
        move |value| {
            let value = (f32::from(value * 255 + u16::from(alpha / 2)) * share).min(255.0);
            (value - ALMOST_HALF + WHOLE).to_bits() as u8
        }
    });
}

#[inline(always)]
fn in_runs<Blend: Fn(u16) -> u8>(
    matrix: &Matrix,
    shifts: &[Shift; 3],
    luma: &[u8],
    alpha: &[u8],
    target: &mut [[u8; 4]],
    blend: impl Fn(u8) -> Blend,
) {
    let (lumas, last_luma) = luma.as_chunks::<RUN>();
    let (alphas, last_alpha) = alpha.as_chunks::<RUN>();
    let (targets, last_target) = target.as_chunks_mut::<RUN>();
    for (index, ((luma, alpha), target)) in lumas.iter().zip(alphas).zip(targets).enumerate() {
        paint_run(matrix, shifts, index, luma, alpha, target, &blend);
    }
    if !last_target.is_empty() {
        let (mut luma, mut alpha, mut target) = ([0; RUN], [0; RUN], [[0; 4]; RUN]);
        luma[..last_luma.len()].copy_from_slice(last_luma);
        alpha[..last_alpha.len()].copy_from_slice(last_alpha);
        paint_run(matrix, shifts, lumas.len(), &luma, &alpha, &mut target, &blend);
        last_target.copy_from_slice(&target[..last_target.len()]);
    }
}

#[inline(always)]
fn paint_run<Blend: Fn(u16) -> u8>(
    matrix: &Matrix,
    shifts: &[Shift; 3],
    index: usize,
    luma: &[u8; RUN],
    alpha: &[u8; RUN],
    target: &mut [[u8; 4]; RUN],
    blend: impl Fn(u8) -> Blend,
) {
    let start = index * RUN % BLOCK;
    let places = start..start + RUN;
    if *alpha == [0; RUN] {
        *target = [[0; 4]; RUN];
    } else if *alpha == [255; RUN] {
        paint(matrix, shifts, places, luma, alpha, target, |_| |value| value as u8);
    } else {
        paint(matrix, shifts, places, luma, alpha, target, blend);
    }
}

#[inline(always)]
fn paint<Blend: Fn(u16) -> u8>(
    matrix: &Matrix,
    [blue, green, red]: &[Shift; 3],
    places: Range<usize>,
    luma: &[u8],
    alpha: &[u8],
    target: &mut [[u8; 4]],
    blend: impl Fn(u8) -> Blend,
) {
    for (((x, luma), alpha), target) in places.zip(luma).zip(alpha).zip(target) {
        let light = matrix.light(*luma);
        let blend = blend(*alpha);
        let part = |shift: &Shift| blend(shift.level(x, light).clamp(0, 255) as u16);
        *target = [part(blue), part(green), part(red), *alpha];
    }
}
