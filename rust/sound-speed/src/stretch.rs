use crate::Progress;
use crate::gain::{UNIT, narrow, widen};
use crate::place::{Place, Shape};
use crate::search::Search;
use std::f64::consts::PI;

const ROOM: usize = 8;

type Bytes<const CHANNELS: usize> = [[u8; 2]; CHANNELS];

#[derive(Clone, Debug)]
pub struct Stretch<const CHANNELS: usize> {
    shape: Shape,
    place: Place,
    rise: Vec<f32>,
    fall: Vec<f32>,
    input: Vec<[i16; CHANNELS]>,
    start: usize,
    tail: Vec<[i16; CHANNELS]>,
    faded: usize,
    grain: Vec<[i16; CHANNELS]>,
    played: usize,
    search: Search,
}

impl<const CHANNELS: usize> Stretch<CHANNELS> {
    pub fn new(sample_rate: usize) -> Self {
        let shape = Shape { hop: (sample_rate / 100).max(32), reach: (sample_rate / 200).max(16) };
        let mut window = (0..2 * shape.hop).map(|index| {
            let turn = 2.0 * PI * index as f64 / (2 * shape.hop) as f64;
            (0.5 * (1.0 - turn.cos())) as f32 * UNIT
        });
        Self {
            shape,
            place: Place::default(),
            rise: window.by_ref().take(shape.hop).collect(),
            fall: window.collect(),
            input: vec![[0; CHANNELS]; ROOM * shape.hop + shape.reach],
            start: 0,
            tail: vec![[0; CHANNELS]; shape.hop],
            faded: shape.hop,
            grain: vec![[0; CHANNELS]; shape.hop],
            played: shape.hop,
            search: Search::new(shape),
        }
    }

    pub fn reset(&mut self) {
        self.place = Place::default();
        self.start = 0;
        self.faded = self.tail.len();
        self.played = self.grain.len();
    }

    pub fn input_len(&self, output_len: usize, rate: Option<f64>) -> usize {
        let wanted = output_len / size_of::<Bytes<CHANNELS>>();
        let mut missing = wanted.saturating_sub(self.grain.len() - self.played);
        let mut place = self.place;
        let mut pulled = 0;
        if let Some(rate) = rate {
            while missing > 0 {
                pulled += place.next(self.shape, rate).pulled;
                missing = missing.saturating_sub(self.shape.hop);
            }
        } else if wanted > 0 {
            place.stop();
            pulled = missing.saturating_sub(place.stored);
        }
        pulled * size_of::<Bytes<CHANNELS>>()
    }

    pub fn render(&mut self, input: &[u8], output: &mut [u8], rate: Option<f64>) -> Progress {
        let mut input = input.as_chunks().0.as_chunks().0;
        let mut output = output.as_chunks_mut().0.as_chunks_mut().0;
        let (given, wanted) = (input.len(), output.len());
        if wanted > 0 {
            self.played += write(&self.grain[self.played..], &mut output);
            if let Some(rate) = rate {
                while !output.is_empty() && self.make(&mut input, rate) {
                    self.played = write(&self.grain, &mut output);
                }
            } else {
                self.pass(&mut input, &mut output);
            }
        }
        let frame = size_of::<Bytes<CHANNELS>>();
        Progress { taken: (given - input.len()) * frame, made: (wanted - output.len()) * frame }
    }

    fn pass(&mut self, input: &mut &[Bytes<CHANNELS>], output: &mut &mut [Bytes<CHANNELS>]) {
        if self.place.overlaps {
            self.faded = 0;
        }
        self.start += self.place.stop();
        let stored = self.place.stored.min(output.len());
        let count = input.len().min(output.len() - stored);
        let made = output.split_off_mut(..stored + count).unwrap_or_default();
        let (kept, passed) = made.split_at_mut(stored);
        write(&self.input[self.start..][..stored], &mut &mut *kept);
        passed.copy_from_slice(input.split_off(..count).unwrap_or_default());
        self.start += stored;
        self.place.stored -= stored;
        let fades = self.tail.iter().zip(self.fall.iter().zip(&self.rise)).skip(self.faded);
        for (frame, (old, (fall, rise))) in made.iter_mut().zip(fades) {
            for (new, old) in frame.iter_mut().zip(old) {
                *new = narrow(widen(*old) * fall + widen(i16::from_le_bytes(*new)) * rise).to_le_bytes();
            }
        }
        self.faded = (self.faded + made.len()).min(self.tail.len());
    }

    fn make(&mut self, input: &mut &[Bytes<CHANNELS>], rate: f64) -> bool {
        let Place { stored, overlaps, .. } = self.place;
        let mut place = self.place;
        let grain = place.next(self.shape, rate);
        let Some(pulled) = input.split_off(..grain.pulled) else { return false };
        self.place = place;
        if self.start + stored + pulled.len() > self.input.len() {
            self.input.copy_within(self.start..self.start + stored, 0);
            self.start = 0;
        }
        let sound = &mut self.input[self.start..][..stored + pulled.len()];
        read(pulled, &mut sound[stored..]);
        let hop = self.shape.hop;
        let chosen = if overlaps { self.search.best(sound, grain.nominal) } else { 0 };
        if overlaps {
            let parts = self.tail.iter().zip(&sound[chosen..][..hop]);
            let fades = self.fall.iter().zip(&self.rise);
            for ((made, (old, new)), (fall, rise)) in self.grain.iter_mut().zip(parts).zip(fades) {
                for ((made, old), new) in made.iter_mut().zip(old).zip(new) {
                    *made = narrow(widen(*old) * fall + widen(*new) * rise);
                }
            }
        } else {
            self.grain.copy_from_slice(&sound[..hop]);
        }
        self.tail.copy_from_slice(&sound[chosen + hop..][..hop]);
        self.search.remember(&self.tail, overlaps);
        self.start += grain.dropped;
        true
    }
}

fn read<const CHANNELS: usize>(bytes: &[Bytes<CHANNELS>], sound: &mut [[i16; CHANNELS]]) {
    for (sample, pair) in sound.as_flattened_mut().iter_mut().zip(bytes.as_flattened()) {
        *sample = i16::from_le_bytes(*pair);
    }
}

fn write<const CHANNELS: usize>(sound: &[[i16; CHANNELS]], output: &mut &mut [Bytes<CHANNELS>]) -> usize {
    let count = sound.len().min(output.len());
    let target = output.split_off_mut(..count).unwrap_or_default();
    for (pair, sample) in target.as_flattened_mut().iter_mut().zip(sound.as_flattened()) {
        *pair = sample.to_le_bytes();
    }
    count
}
