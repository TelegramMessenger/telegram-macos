use crate::place::Shape;

const STEP: usize = 4;
const FINE: usize = 3;
const NEAR: usize = 8;
const LANES: usize = 28;
const POINTS: usize = 96;
const ENTER_LEFT: f32 = 1_000.0;
const KEEP_LEFT: f32 = 64.0;

type Block = [f32; LANES];

#[derive(Clone, Debug)]
pub struct Search {
    shape: Shape,
    stride: usize,
    common: usize,
    loud: bool,
    left_only: bool,
    reference: Vec<f32>,
    width: usize,
    decks: Vec<f32>,
    rows: Vec<usize>,
    near: Vec<f32>,
    dots: Vec<f32>,
    energies: Vec<f32>,
    scores: Vec<f32>,
    sums: Vec<f64>,
    margin: f32,
}

impl Search {
    pub fn new(shape: Shape) -> Self {
        let stride = (shape.hop / POINTS).max(1);
        let points = shape.hop.div_ceil(stride);
        let places = (2 * shape.reach / STEP + 1).next_multiple_of(LANES);
        let width = places + points * stride / STEP + 1;
        let rows = (0..points).map(|point| point * stride).map(|frame| frame % STEP * width + frame / STEP);
        Self {
            shape,
            stride,
            common: if stride.is_multiple_of(STEP) { STEP } else { 2 - stride % 2 },
            loud: false,
            left_only: false,
            reference: vec![0.0; points],
            width,
            decks: vec![0.0; STEP * width],
            rows: rows.collect(),
            near: vec![0.0; points * stride + NEAR],
            dots: vec![0.0; places],
            energies: vec![0.0; places],
            scores: vec![0.0; places],
            sums: vec![0.0; if stride == STEP { width.next_multiple_of(2) } else { 0 }],
            margin: 3.0 * (points + 8) as f32 * (f32::EPSILON / 2.0),
        }
    }

    pub fn remember<const CHANNELS: usize>(&mut self, tail: &[[i16; CHANNELS]], overlaps: bool) {
        gather(tail, self.stride, &mut self.reference, false);
        if let (Some(point), Some(frame)) = (self.reference.last_mut(), tail.iter().step_by(self.stride).next_back()) {
            *point = mono(frame);
        }
        if CHANNELS == 2 {
            let mid: f32 = self.reference.iter().map(|point| point * point).sum();
            let left: f32 = tail.iter().step_by(self.stride).map(|frame| f32::from(frame[0]).powi(2)).sum();
            let factor = if overlaps && self.left_only { KEEP_LEFT } else { ENTER_LEFT };
            self.left_only = mid * factor < left;
        }
        if self.left_only {
            gather(tail, self.stride, &mut self.reference, true);
        }
        let mut energy = 0.0;
        self.loud = self.reference.iter().any(|point| {
            energy += point * point;
            energy > 1.0
        });
    }

    pub fn best<const CHANNELS: usize>(&mut self, sound: &[[i16; CHANNELS]], nominal: usize) -> usize {
        if !self.loud {
            return nominal;
        }
        let back = self.shape.reach.min(nominal);
        let last = back + self.shape.reach;
        let first = nominal - back;
        let sound = &sound[first..][..last + 2 * self.shape.hop];
        let coarse = self.coarse(sound, back, last);
        let (score, place) = self.fine(sound, coarse, last);
        if !back.is_multiple_of(STEP) {
            let (middle, near) = self.fine(sound, back, last);
            if score <= middle {
                return first + near;
            }
        }
        first + place
    }

    fn coarse<const CHANNELS: usize>(&mut self, sound: &[[i16; CHANNELS]], back: usize, last: usize) -> usize {
        for (phase, deck) in self.decks.chunks_exact_mut(self.width).enumerate().step_by(self.common) {
            gather(&sound[phase..last + self.shape.hop + STEP], STEP, deck, self.left_only);
        }
        let places = last / STEP + 1;
        for (block, dots) in self.dots[..places.next_multiple_of(LANES)].as_chunks_mut().0.iter_mut().enumerate() {
            *dots = sums(&self.reference, &self.rows, &self.decks[block * LANES..], |point, sample| point * sample);
        }
        let largest = self.quick(places).unwrap_or_else(|| self.exact(places));
        let scores = &self.scores[..places];
        if back.is_multiple_of(STEP) && scores[back / STEP] == largest {
            return back;
        }
        scores.iter().position(|score| *score == largest).unwrap_or_default() * STEP
    }

    fn quick(&mut self, places: usize) -> Option<f32> {
        if self.stride != STEP {
            return None;
        }
        let mut sum = 0.0;
        for (sums, points) in self.sums.as_chunks_mut().0.iter_mut().zip(self.decks.as_chunks().0) {
            let [first, second] = points.map(|point: f32| f64::from(point) * f64::from(point));
            *sums = [sum, sum + first];
            sum += first + second;
        }
        let ahead = &self.sums[self.reference.len()..];
        for ((energy, behind), ahead) in self.energies[..places].iter_mut().zip(&self.sums).zip(ahead) {
            *energy = (ahead - behind) as f32;
        }
        let largest = self.rate(places, |dot, energy| dot * dot.abs() / energy);
        let least = largest - self.margin * largest.abs();
        (self.scores[..places].iter().filter(|score| **score >= least).count() == 1).then_some(largest)
    }

    fn exact(&mut self, places: usize) -> f32 {
        for (block, energies) in
            self.energies[..places.next_multiple_of(LANES)].as_chunks_mut().0.iter_mut().enumerate()
        {
            *energies = sums(&self.reference, &self.rows, &self.decks[block * LANES..], |_, sample| sample * sample);
        }
        self.rate(places, |dot, energy| dot / energy.sqrt())
    }

    fn rate(&mut self, places: usize, rate: impl Fn(f32, f32) -> f32) -> f32 {
        let scores = &mut self.scores[..places];
        for ((score, dot), energy) in scores.iter_mut().zip(&self.dots).zip(&self.energies) {
            *score = rate(*dot, energy.max(1.0));
        }
        for (score, energy) in scores.iter_mut().zip(&self.energies) {
            *score = if *energy > 1.0 { *score } else { f32::MIN };
        }
        scores.iter().copied().fold(f32::MIN, f32::max)
    }

    fn fine<const CHANNELS: usize>(&mut self, sound: &[[i16; CHANNELS]], coarse: usize, last: usize) -> (f32, usize) {
        let from = coarse.saturating_sub(FINE);
        gather(&sound[from..], 1, &mut self.near, self.left_only);
        let (mut dots, mut energies) = ([0.0; NEAR], [0.0; NEAR]);
        for (point, row) in self.reference.iter().zip(self.near.windows(NEAR).step_by(self.stride)) {
            for ((dot, energy), sample) in dots.iter_mut().zip(&mut energies).zip(row) {
                *dot += point * sample;
                *energy += sample * sample;
            }
        }
        let mut scores = [f32::MIN; NEAR];
        for ((score, dot), energy) in scores.iter_mut().zip(dots).zip(energies) {
            if energy > 1.0 {
                *score = dot / energy.sqrt();
            }
        }
        let own = scores[coarse - from];
        let mut best = (own, coarse);
        for (place, score) in (from..=last.min(coarse + FINE)).zip(scores) {
            if score > best.0 {
                best = (score, place);
            }
        }
        (own, best.1)
    }
}

fn mono<const CHANNELS: usize>(frame: &[i16; CHANNELS]) -> f32 {
    frame.iter().map(|sample| i32::from(*sample)).sum::<i32>() as f32 * (1.0 / CHANNELS as f32)
}

fn gather<const CHANNELS: usize>(sound: &[[i16; CHANNELS]], step: usize, points: &mut [f32], left_only: bool) {
    if left_only {
        for (point, frame) in points.iter_mut().zip(sound.iter().step_by(step)) {
            *point = f32::from(frame[0]);
        }
        return;
    }
    match step {
        1 => points.iter_mut().zip(sound).for_each(|(point, frame)| *point = mono(frame)),
        STEP => {
            points.iter_mut().zip(sound.as_chunks::<STEP>().0).for_each(|(point, [frame, ..])| *point = mono(frame))
        }
        _ => points.iter_mut().zip(sound.iter().step_by(step)).for_each(|(point, frame)| *point = mono(frame)),
    }
}

#[test]
fn a_surround_passage_does_not_switch_back_and_forth_at_the_threshold() {
    let mut search = Search::new(Shape { hop: 441, reach: 220 });
    let mut left_only = |right, overlaps| {
        search.remember(&[[10_000, right]; 441], overlaps);
        search.left_only
    };
    assert!(!left_only(10_000, false));
    assert!(!left_only(-9_000, true));
    assert!(left_only(-9_999, true));
    assert!(left_only(-9_000, true));
    assert!(left_only(-9_500, true));
    assert!(left_only(-9_000, true));
    assert!(left_only(-7_900, true));
    assert!(!left_only(-7_500, true));
    assert!(left_only(-9_999, true));
    assert!(!left_only(-9_000, false));
}

#[inline(always)]
fn sums(reference: &[f32], rows: &[usize], decks: &[f32], term: impl Fn(f32, f32) -> f32) -> Block {
    let mut sums = [0.0; LANES];
    for (point, row) in reference.iter().zip(rows) {
        for (sum, sample) in sums.iter_mut().zip(&decks[*row..][..LANES]) {
            *sum += term(*point, *sample);
        }
    }
    sums
}
