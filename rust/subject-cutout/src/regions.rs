use crate::colors::Colors;
use crate::patches::Patches;
use crate::picture::Picture;
use crate::saliency::{Saliency, threshold};
use crate::{Stop, cut, work};

const PATCHES: [usize; 3] = [180, 280, 420];
const FEWEST_PATCHES: usize = 8;
const SMALLEST_SHARE: f64 = 0.004;
const SMALLEST_PART: f64 = 0.12;
const LARGEST_SHARE: f64 = 0.9;
const LEAST_CONTRAST: f32 = 7.0;
const TONE_STEP: f32 = 8.0;

#[derive(Clone, Copy)]
struct Limits {
    contact: f64,
    confidence: f32,
}

const ANYWHERE: Limits = Limits { contact: 0.6, confidence: 0.95 };
const AT_POINT: Limits = Limits { contact: 0.1, confidence: 0.6 };

pub fn objects(picture: &Picture, place: Option<usize>, stop: Stop) -> Option<Vec<u32>> {
    let nothing = || vec![0; picture.grid.count()];
    let mut layers: [Option<Option<Saliency>>; 3] = [None, None, None];
    work::each(layers.iter_mut().zip(PATCHES), |(layer, wanted)| {
        if stop() {
            return;
        }
        let patches = Patches::new(picture, wanted);
        *layer = if patches.count() < FEWEST_PATCHES {
            Some(None)
        } else {
            Saliency::new(patches, &picture.is_clear, stop).map(Some)
        };
    });
    let mut whole = Vec::with_capacity(layers.len());
    for layer in layers {
        match layer? {
            Some(layer) => whole.push(layer),
            None => return Some(nothing()),
        }
    }
    let hint = mean(&whole, |layer| layer.values(None));
    if place.is_none() {
        whole.clear();
    }
    let mut labels = regions(picture, &hint, ANYWHERE.contact, stop)?;
    if confidence(picture, &labels, &hint) < ANYWHERE.confidence {
        labels = nothing();
    }
    let Some(place) = place.filter(|&place| labels[place] == 0) else { return Some(labels) };
    for is_near in [false, true] {
        let hint = mean(&whole, |layer| if is_near { layer.near(place) } else { layer.values(Some(place)) });
        let nearby = regions(picture, &hint, AT_POINT.contact, stop)?;
        if nearby[place] > 0 && confidence(picture, &nearby, &hint) >= AT_POINT.confidence {
            let label = labels.iter().max().map_or(0, |&last| last) + 1;
            for (own, _) in labels.iter_mut().zip(&nearby).filter(|(_, near)| **near == nearby[place]) {
                *own = label;
            }
            break;
        }
    }
    Some(labels)
}

fn mean(layers: &[Saliency], values: impl Fn(&Saliency) -> Vec<f32> + Sync) -> Vec<f32> {
    let mut hint = vec![0.0_f32; layers.first().map_or(0, |layer| layer.labels().len())];
    let mut shares = vec![Vec::new(); layers.len()];
    work::each(shares.iter_mut().zip(layers), |(shares, layer)| {
        *shares = values(layer);
        shares.iter_mut().for_each(|value| *value /= PATCHES.len() as f32);
    });
    for (values, layer) in shares.iter().zip(layers) {
        for (hint, &label) in hint.iter_mut().zip(layer.labels()) {
            *hint += values[label as usize];
        }
    }
    hint
}

fn confidence(picture: &Picture, labels: &[u32], hint: &[f32]) -> f32 {
    if labels.iter().all(|&label| label == 0) {
        return f32::NEG_INFINITY;
    }
    let threshold = threshold(hint);
    let (mut both, mut either) = (0_u32, 0_u32);
    for (&label, &value) in labels.iter().zip(hint) {
        either += u32::from(label > 0 || value > threshold);
        both += u32::from(label > 0 && value > threshold);
    }
    let share = both as f32 / either.max(1) as f32;
    let inside = picture.samples(|index| labels[index] > 0);
    let outside = picture.samples(|index| labels[index] == 0 && !picture.is_clear[index]);
    let (Some(front), Some(behind)) = (Colors::new(&inside), Colors::new(&outside)) else { return share + 1.0 };
    let costs =
        inside.blocks().flat_map(|(block, count)| behind.costs(block).into_iter().zip(front.costs(block)).take(count));
    share
        + costs.fold(0.0_f32, |sum, (behind, front)| sum + (behind - front).clamp(-6.0, 6.0))
            / inside.count() as f32
            / 8.0
}

fn regions(picture: &Picture, hint: &[f32], largest_contact: f64, stop: Stop) -> Option<Vec<u32>> {
    let grid = picture.grid;
    let plane = hint.iter().map(|&value| [value]).collect();
    let smooth: Vec<f32> = grid.smoothed(plane, 2).into_iter().map(|[value]| value).collect();
    let cut = cut::mask(picture, &smooth, stop)?;
    let mask = filled(&grid.closed(&cut, (grid.width.max(grid.height) / 100).max(1)), picture);
    let regions = grid.regions(&picture.open, &mask);
    let kept: Vec<&[u32]> = (regions.iter().enumerate())
        .filter(|(region, places)| {
            let contact = places.iter().filter(|&&place| grid.is_edge(place as usize)).count();
            mask[places[0] as usize]
                && (SMALLEST_SHARE..=LARGEST_SHARE).contains(&(places.len() as f64 / grid.count() as f64))
                && contact as f64 / (2 * (grid.width + grid.height)) as f64 <= largest_contact
                && picture.contrast(&regions, *region) >= LEAST_CONTRAST
        })
        .map(|(_, places)| places)
        .collect();
    let largest = kept.iter().map(|places| places.len()).max().unwrap_or(0) as f64;
    let mut labels = vec![0; grid.count()];
    for (places, label) in kept.iter().filter(|places| places.len() as f64 >= largest * SMALLEST_PART).zip(1..) {
        places.iter().for_each(|&place| labels[place as usize] = label);
    }
    Some(labels)
}

fn filled(mask: &[bool], picture: &Picture) -> Vec<bool> {
    let regions = picture.grid.regions(&picture.open, mask);
    let (outside, holes): (Vec<&[u32]>, Vec<&[u32]>) = (regions.iter().filter(|places| !mask[places[0] as usize]))
        .partition(|places| places.iter().any(|&place| picture.grid.is_edge(place as usize)));
    let mut result = mask.to_vec();
    let mut tones = vec![0_usize; 1 << 15];
    let tone = |place: u32| {
        let steps = picture.labs[place as usize].map(|value| ((value / TONE_STEP).floor() as i32 + 16) & 31);
        (steps[0] << 10 | steps[1] << 5 | steps[2]) as usize
    };
    outside.iter().copied().flatten().for_each(|&place| tones[tone(place)] += 1);
    let total: usize = outside.iter().map(|places| places.len()).sum();
    for places in holes {
        let alike = places.iter().filter(|&&place| tones[tone(place)] * 300 > total).count();
        if places.len() * 1500 < mask.len() || alike * 2 < places.len() {
            places.iter().for_each(|&place| result[place as usize] = true);
        }
    }
    result
}
