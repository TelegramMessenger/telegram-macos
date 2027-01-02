use crate::colors::{Block, Colors, LANES, blocks_of};
use crate::flow::{Flow, HALF};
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
const PIECE_BLOCKS: usize = PIECE / LANES;

pub type Links = [f32; HALF];

pub fn mask(picture: &Picture, links: &[Links], hint: &[f32], stop: Stop) -> Option<Vec<bool>> {
    let threshold = threshold(hint).clamp(0.25, 0.7);
    let trusts: Vec<f32> = (hint.iter())
        .map(|&value| {
            let above = 0.5 + (value - threshold) / (1.0 - threshold) / 2.0;
            let part = if value <= threshold { value / threshold / 2.0 } else { above }.clamp(0.02, 0.98);
            TRUST * ln(part / (1.0 - part))
        })
        .collect();
    let mut mask: Vec<bool> = hint.iter().map(|&value| value > threshold).collect();
    let lab_blocks: Vec<Block> = blocks_of(&picture.labs);
    let mut flow = Flow::new(&picture.open, picture.grid.offsets());
    let mut terminals = vec![0.0; mask.len()];
    for _ in 0..ROUNDS {
        if stop() {
            return None;
        }
        let (mut front, mut behind) = (None, None);
        work::each([(&mut front, true), (&mut behind, false)], |(colors, is_front)| {
            *colors = Colors::new(
                &picture.samples(|index| mask[index] == is_front && (is_front || !picture.is_clear[index])),
            );
        });
        let Some(front) = front else { return Some(vec![false; mask.len()]) };
        let Some(behind) = behind else { return Some(mask) };
        let pieces = terminals.chunks_mut(PIECE).zip(lab_blocks.chunks(PIECE_BLOCKS)).zip(trusts.chunks(PIECE));
        work::each(pieces.zip(picture.is_clear.chunks(PIECE)), |(((ends, blocks), trusts), is_clear)| {
            for (((ends, labs), trusts), is_clear) in
                ends.chunks_mut(LANES).zip(blocks).zip(trusts.chunks(LANES)).zip(is_clear.chunks(LANES))
            {
                let behind_costs = behind.costs(labs);
                let front_costs = front.costs(labs);
                for (lane, ((end, &trust), &is_clear)) in ends.iter_mut().zip(trusts).zip(is_clear).enumerate() {
                    *end = if is_clear {
                        -CERTAIN
                    } else {
                        (behind_costs[lane] - front_costs[lane]).clamp(-12.0, 12.0) + trust
                    };
                }
            }
        });
        let next = flow.cut(&terminals, links, stop)?;
        if next == mask {
            break;
        }
        mask = next;
    }
    Some(mask)
}

pub fn links(picture: &Picture) -> Vec<Links> {
    let offsets = picture.grid.offsets();
    let [o0, o1, o2, o3] = [offsets[0], offsets[1], offsets[2], offsets[3]];
    let mut links = vec![[0.0_f32; HALF]; picture.grid.count()];
    let (mut total, mut count) = (0.0_f32, 0.0_f32);
    for (index, (links, &open)) in links.iter_mut().zip(&picture.open).enumerate() {
        let own = picture.labs[index];
        if open == u8::MAX {
            for (direction, offset) in [o0, o1, o2, o3].into_iter().enumerate() {
                let s = step(own, picture.labs[index.wrapping_add_signed(offset)]);
                let d = dot(s, s);
                links[direction] = d;
                total += d;
                count += 1.0;
            }
        } else {
            for (direction, offset) in [o0, o1, o2, o3].into_iter().enumerate() {
                if open >> direction & 1 == 1 {
                    let s = step(own, picture.labs[index.wrapping_add_signed(offset)]);
                    let d = dot(s, s);
                    links[direction] = d;
                    total += d;
                    count += 1.0;
                }
            }
        }
    }
    let sharpness = count / (2.0 * total).max(1e-6);
    work::each(links.chunks_mut(PIECE).zip(picture.open.chunks(PIECE)), |(links, open)| {
        for (links, &open) in links.iter_mut().zip(open) {
            if open == u8::MAX {
                for direction in 0..HALF {
                    links[direction] = (SMOOTHNESS * exp(-links[direction] * sharpness) + 0.5) / STEPS[direction].2;
                }
            } else {
                for direction in 0..HALF {
                    if open >> direction & 1 == 1 {
                        links[direction] = (SMOOTHNESS * exp(-links[direction] * sharpness) + 0.5) / STEPS[direction].2;
                    }
                }
            }
        }
    });
    links
}
