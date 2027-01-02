use crate::colors::Colors;
use crate::cut::Links;
use crate::grid::Regions;
use crate::patches::Patches;
use crate::picture::Picture;
use crate::saliency::{PARTS, Prepared, Saliency, threshold};
use crate::{Stop, cut, work};
use std::sync::atomic::{AtomicBool, Ordering};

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

pub struct Search {
    layers: Vec<Saliency>,
    links: Vec<Links>,
    labels: Vec<u32>,
    pub is_exact: bool,
}

impl Search {
    pub fn new(picture: &Picture, has_points: bool, stop: Stop) -> Option<Self> {
        let mut planes = [
            Vec::with_capacity(picture.labs.len()),
            Vec::with_capacity(picture.labs.len()),
            Vec::with_capacity(picture.labs.len()),
        ];
        for &[l, a, b] in &picture.labs {
            planes[0].push(l);
            planes[1].push(a);
            planes[2].push(b);
        }
        let mut prepared: [Option<Option<Prepared>>; 3] = [None, None, None];
        work::each(prepared.iter_mut().zip(PATCHES), |(slot, wanted)| {
            if stop() {
                return;
            }
            let patches = Patches::new(picture, &planes, wanted);
            *slot = if patches.count() < FEWEST_PATCHES { Some(None) } else { Some(Some(Saliency::prepare(patches))) };
        });
        drop(planes);
        let prepared = prepared.into_iter().collect::<Option<Option<Vec<_>>>>()?;
        let mut search =
            Self { layers: Vec::new(), links: Vec::new(), labels: vec![0; picture.grid.count()], is_exact: false };
        let Some(prepared) = prepared else { return Some(search) };
        let mut part_results: [[Option<Vec<f32>>; PARTS]; 3] = [const { [const { None }; PARTS] }; 3];
        let tasks: Vec<(usize, usize, &mut Option<Vec<f32>>)> = part_results
            .iter_mut()
            .enumerate()
            .rev()
            .flat_map(|(layer, slots)| slots.iter_mut().enumerate().map(move |(part, slot)| (layer, part, slot)))
            .collect();
        work::each(tasks, |(layer, part, slot)| {
            if stop() {
                return;
            }
            *slot = prepared[layer].paths_part(part, stop);
        });
        let part_results: Vec<[Vec<f32>; PARTS]> = part_results
            .into_iter()
            .map(|slots| {
                let v: Option<Vec<Vec<f32>>> = slots.into_iter().collect();
                v.and_then(|v| v.try_into().ok())
            })
            .collect::<Option<Vec<_>>>()?;
        let mut layers: [Option<Saliency>; 3] = [None, None, None];
        work::each(layers.iter_mut().zip(prepared.into_iter().zip(&part_results)), |(slot, (prep, parts))| {
            *slot = Some(Saliency::finish(prep, parts, &picture.is_clear));
        });
        let layers: Vec<Saliency> = layers.into_iter().collect::<Option<Vec<_>>>()?;
        if picture.has_clear_ground {
            let opaque: Vec<bool> = picture.is_clear.iter().map(|&is_clear| !is_clear).collect();
            let labels = parts(picture, &opaque, |_, _| true);
            if labels.iter().any(|&label| label > 0) {
                search.labels = labels;
                search.is_exact = true;
                if has_points {
                    search.links = cut::links(picture);
                    search.layers = layers;
                }
                return Some(search);
            }
        }
        let hint = mean(&layers, |layer| layer.values(None));
        if has_points {
            search.layers = layers;
        }
        search.links = cut::links(picture);
        let labels = regions(picture, &search.links, &hint, ANYWHERE.contact, stop)?;
        if confidence(picture, &labels, &hint) >= ANYWHERE.confidence {
            search.labels = labels;
        }
        Some(search)
    }

    pub fn labels(&self, picture: &Picture, place: Option<usize>, stop: Stop) -> Option<Vec<u32>> {
        let mut labels = self.labels.clone();
        let Some(place) = place.filter(|&place| labels[place] == 0 && !self.layers.is_empty()) else {
            return Some(labels);
        };
        let is_found = AtomicBool::new(false);
        let mut tries = [None, None];
        work::each(tries.iter_mut().zip([false, true]), |(answer, is_near)| {
            let stop = || stop() || is_near && is_found.load(Ordering::Relaxed);
            let hint = mean(&self.layers, |layer| if is_near { layer.near(place) } else { layer.values(Some(place)) });
            *answer = regions(picture, &self.links, &hint, AT_POINT.contact, &stop).map(|nearby| {
                let is_good = nearby[place] > 0 && confidence(picture, &nearby, &hint) >= AT_POINT.confidence;
                is_found.fetch_or(is_good, Ordering::Relaxed);
                is_good.then_some(nearby)
            });
        });
        let [at, near] = tries;
        let nearby = match at? {
            Some(nearby) => Some(nearby),
            None => near?,
        };
        if let Some(nearby) = nearby {
            let label = labels.iter().max().map_or(0, |&last| last) + 1;
            for (own, _) in labels.iter_mut().zip(&nearby).filter(|(_, near)| **near == nearby[place]) {
                *own = label;
            }
        }
        Some(labels)
    }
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
    let (mut front, mut behind) = (None, None);
    work::each([(&mut front, true), (&mut behind, false)], |(colors, is_front)| {
        *colors = if is_front {
            Colors::new(&inside)
        } else {
            Colors::new(&picture.samples(|index| labels[index] == 0 && !picture.is_clear[index]))
        };
    });
    let (Some(front), Some(behind)) = (front, behind) else { return share + 1.0 };
    let costs =
        inside.blocks().flat_map(|(block, count)| behind.costs(block).into_iter().zip(front.costs(block)).take(count));
    share
        + costs.fold(0.0_f32, |sum, (behind, front)| sum + (behind - front).clamp(-6.0, 6.0))
            / inside.count() as f32
            / 8.0
}

fn regions(picture: &Picture, links: &[Links], hint: &[f32], largest_contact: f64, stop: Stop) -> Option<Vec<u32>> {
    let grid = picture.grid;
    let plane = hint.iter().map(|&value| [value]).collect();
    let smooth: Vec<f32> = grid.smoothed(plane, 2).into_iter().map(|[value]| value).collect();
    let cut = cut::mask(picture, links, &smooth, stop)?;
    let mask = filled(&grid.closed(&cut, (grid.width.max(grid.height) / 100).max(1)), picture);
    Some(parts(picture, &mask, |regions, region| {
        let contact = regions.places(region).iter().filter(|&&place| grid.is_edge(place as usize)).count();
        contact as f64 / (2 * (grid.width + grid.height)) as f64 <= largest_contact
            && picture.contrast(regions, region) >= LEAST_CONTRAST
    }))
}

fn parts(picture: &Picture, mask: &[bool], is_good: impl Fn(&Regions, usize) -> bool) -> Vec<u32> {
    let grid = picture.grid;
    let regions = grid.regions(&picture.open, mask);
    let kept: Vec<&[u32]> = (regions.iter().enumerate())
        .filter(|(region, places)| {
            mask[places[0] as usize]
                && (SMALLEST_SHARE..=LARGEST_SHARE).contains(&(places.len() as f64 / grid.count() as f64))
                && is_good(&regions, *region)
        })
        .map(|(_, places)| places)
        .collect();
    let largest = kept.iter().map(|places| places.len()).max().unwrap_or(0) as f64;
    let mut labels = vec![0; grid.count()];
    for (places, label) in kept.iter().filter(|places| places.len() as f64 >= largest * SMALLEST_PART).zip(1..) {
        places.iter().for_each(|&place| labels[place as usize] = label);
    }
    labels
}

fn filled(mask: &[bool], picture: &Picture) -> Vec<bool> {
    let regions = picture.grid.regions(&picture.open, mask);
    let (outside, holes): (Vec<&[u32]>, Vec<&[u32]>) = (regions.iter().filter(|places| !mask[places[0] as usize]))
        .partition(|places| places.iter().any(|&place| picture.grid.is_edge(place as usize)));
    let mut result = mask.to_vec();
    if holes.is_empty() {
        return result;
    }
    if !holes.iter().any(|places| places.len() * 1500 >= mask.len()) {
        for places in holes {
            places.iter().for_each(|&place| result[place as usize] = true);
        }
        return result;
    }
    let mut tones = vec![0_u32; 1 << 15];
    let tone = |place: u32| {
        let steps = picture.labs[place as usize].map(|value| ((value / TONE_STEP).floor() as i32 + 16) & 31);
        (steps[0] << 10 | steps[1] << 5 | steps[2]) as usize
    };
    outside.iter().copied().flatten().for_each(|&place| tones[tone(place)] += 1);
    let total: usize = outside.iter().map(|places| places.len()).sum();
    for places in holes {
        if places.len() * 1500 < mask.len() {
            places.iter().for_each(|&place| result[place as usize] = true);
            continue;
        }
        let alike = places.iter().filter(|&&place| (tones[tone(place)] as usize) * 300 > total).count();
        if alike * 2 < places.len() {
            places.iter().for_each(|&place| result[place as usize] = true);
        }
    }
    result
}
