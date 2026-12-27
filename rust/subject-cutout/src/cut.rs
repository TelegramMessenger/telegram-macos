use crate::colors::Colors;
use crate::flow::Flow;
use crate::grid::STEPS;
use crate::number::{exp, ln};
use crate::picture::{Picture, dot, step};
use crate::saliency::threshold;
use crate::{Stop, work};

const ROUNDS: usize = 4;
const SMOOTHNESS: f32 = 12.0;
const TRUST: f32 = 1.2;
const CERTAIN: f32 = 1e6;
const PIECE: usize = 4096;

pub fn mask(picture: &Picture, hint: &[f32], stop: Stop) -> Option<Vec<bool>> {
    let threshold = threshold(hint).clamp(0.25, 0.7);
    let links = links(picture);
    let trusts: Vec<f32> = (hint.iter())
        .map(|&value| {
            let above = 0.5 + (value - threshold) / (1.0 - threshold) / 2.0;
            let part = if value <= threshold { value / threshold / 2.0 } else { above }.clamp(0.02, 0.98);
            TRUST * ln(part / (1.0 - part))
        })
        .collect();
    let mut mask: Vec<bool> = hint.iter().map(|&value| value > threshold).collect();
    let mut flow = Flow::new(&picture.open, picture.grid.offsets());
    let mut terminals = vec![0.0; mask.len()];
    for _ in 0..ROUNDS {
        if stop() {
            return None;
        }
        let (mut front, mut behind) = (None, None);
        work::each([(&mut front, true), (&mut behind, false)], |(colors, is_front)| {
            *colors = Colors::new(
                &picture.labs_where(|index| mask[index] == is_front && (is_front || !picture.is_clear[index])),
            );
        });
        let Some(front) = front else { return Some(vec![false; mask.len()]) };
        let Some(behind) = behind else { return Some(mask) };
        let pieces = terminals.chunks_mut(PIECE).zip(picture.labs.chunks(PIECE)).zip(trusts.chunks(PIECE));
        work::each(pieces.zip(picture.is_clear.chunks(PIECE)), |(((ends, labs), trusts), is_clear)| {
            let costs = behind.costs(labs).into_iter().zip(front.costs(labs));
            for (((end, (behind, front)), trust), &is_clear) in ends.iter_mut().zip(costs).zip(trusts).zip(is_clear) {
                *end = if is_clear { -CERTAIN } else { (behind - front).clamp(-12.0, 12.0) + trust };
            }
        });
        let next = flow.cut(&terminals, &links, stop)?;
        if next == mask {
            break;
        }
        mask = next;
    }
    Some(mask)
}

fn links(picture: &Picture) -> Vec<f32> {
    let offsets = picture.grid.offsets();
    let mut links = vec![0.0_f32; picture.grid.count() * 8];
    let (mut total, mut count) = (0.0_f32, 0.0_f32);
    for (index, (links, open)) in links.as_chunks_mut::<8>().0.iter_mut().zip(&picture.open).enumerate() {
        for direction in (0..4).filter(|direction| open >> direction & 1 == 1) {
            let other = index.wrapping_add_signed(offsets[direction]);
            let step = step(picture.labs[index], picture.labs[other]);
            links[direction] = dot(step, step);
            total += links[direction];
            count += 1.0;
        }
    }
    let sharpness = count / (2.0 * total).max(1e-6);
    work::each(links.chunks_mut(PIECE * 8).zip(picture.open.chunks(PIECE)), |(links, open)| {
        for (links, open) in links.as_chunks_mut::<8>().0.iter_mut().zip(open) {
            for direction in (0..4).filter(|direction| open >> direction & 1 == 1) {
                links[direction] = (SMOOTHNESS * exp(-links[direction] * sharpness) + 0.5) / STEPS[direction].2;
            }
        }
    });
    for (index, open) in picture.open.iter().enumerate() {
        for direction in (0..4).filter(|direction| open >> direction & 1 == 1) {
            let other = index.wrapping_add_signed(offsets[direction]);
            links[other * 8 + (direction ^ 4)] = links[index * 8 + direction];
        }
    }
    links
}
