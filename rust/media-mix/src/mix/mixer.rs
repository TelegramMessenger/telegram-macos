use super::Track;
use crate::film::{Film, SECOND, Segment, Tone};
use std::{collections::VecDeque, ops::Range};

const LONGEST_BLOCK: usize = 64 * 1024 * 1024;

type Wanted = Option<(Option<i64>, usize)>;

struct Window {
    segment: usize,
    first: i64,
    samples: Vec<f32>,
    later: VecDeque<(i64, Vec<f32>)>,
    is_open: bool,
    has_ended: bool,
}

struct Voice {
    segments: Vec<Segment<Tone>>,
    window: Option<Window>,
    filter: Option<Track>,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Want {
    pub voice: usize,
    pub segment: usize,
    pub seek: Option<i64>,
    pub frames: usize,
}

#[derive(Debug, PartialEq)]
pub enum Mix<'a> {
    Ready(&'a [f32]),
    Wants(Want),
}

pub struct Mixer {
    rate: u32,
    channels: usize,
    voices: Vec<Voice>,
    mixed: Vec<f32>,
    block: Range<i64>,
    next: (usize, usize),
    goes_on: bool,
}

pub fn frame_at(time: i64, rate: u32) -> i64 {
    (time as f64 / SECOND as f64 * f64::from(rate) + 0.000_01).round() as i64
}

impl Window {
    fn open(segment: usize) -> Self {
        Self { segment, first: 0, samples: Vec::new(), later: VecDeque::new(), is_open: false, has_ended: false }
    }

    fn load(&mut self, range: &Range<i64>, tone: &Tone) -> Wanted {
        let channels = tone.channels;
        let end = |first: i64, samples: &[f32]| first + (samples.len() / channels) as i64;
        let farthest = end(self.first, &self.samples) + i64::from(tone.rate);
        if !self.is_open || range.start < self.first || range.start > farthest {
            *self = Self { first: range.start, ..Self::open(self.segment) };
            let start = range.start.max(0);
            let seconds = start as f64 / f64::from(tone.rate);
            return Some((Some((seconds * SECOND as f64) as i64), (range.end - start).max(1) as usize));
        }
        let spare = ((range.start - self.first) as usize * channels).min(self.samples.len());
        self.samples.drain(..spare);
        self.first = range.start;
        loop {
            let end = end(self.first, &self.samples);
            if end >= range.end {
                return None;
            }
            let Some((start, part)) = self.later.pop_front() else {
                if !self.has_ended {
                    return Some((None, (range.end - end.max(0)).max(1) as usize));
                }
                self.silence(range.end, channels);
                return None;
            };
            self.silence(start.min(range.end), channels);
            if start < range.end {
                let heard = usize::try_from(end - start).unwrap_or(0).saturating_mul(channels);
                self.samples.extend_from_slice(part.get(heard..).unwrap_or_default());
            } else {
                self.later.push_front((start, part));
            }
        }
    }

    fn silence(&mut self, until: i64, channels: usize) {
        let frames = usize::try_from(until - self.first).unwrap_or(0);
        if self.samples.len() < frames * channels {
            self.samples.resize(frames * channels, 0.0);
        }
    }
}

impl Voice {
    fn play(
        &mut self,
        index: usize,
        part: &Range<i64>,
        (rate, channels): (u32, usize),
        volume: f32,
        mixed: &mut [f32],
    ) -> Option<Wanted> {
        let segment = self.segments.get(index)?;
        let tone = segment.part;
        if self.filter.as_ref().is_none_or(|filter| (filter.input, filter.source) != (tone.rate, tone.channels)) {
            self.filter = Some(Track::new(tone.rate, rate, tone.channels, channels)?);
        }
        let filter = self.filter.as_ref()?;
        let seconds = |time: i64| time as f64 / SECOND as f64;
        let half = filter.half as i64;
        let (range, first, start, offset) = if half == 0 {
            let skipped = part.start - frame_at(segment.span.start, rate);
            let first = (seconds(segment.source) * f64::from(rate) + 0.000_01).floor() as i64 + skipped;
            (first..first + (part.end - part.start), 0, 0, 0.0)
        } else {
            let offset = seconds(segment.source - segment.span.start) * f64::from(tone.rate);
            let middle = |frame: i64| (frame as f64 * filter.step + offset).max(0.0) as i64;
            let first = middle(part.start) + 1 - half;
            (first..middle(part.end - 1) + half + 1, first, usize::try_from(part.start).ok()?, offset)
        };
        let window = match &mut self.window {
            Some(window) if window.segment == index => window,
            slot => slot.insert(Window::open(index)),
        };
        let wanted = window.load(&range, &tone);
        if wanted.is_none() && !filter.add(&window.samples, first, start, offset, volume, mixed) {
            return None;
        }
        Some(wanted)
    }
}

impl Mixer {
    pub fn new(film: &Film, rate: u32, channels: usize) -> Option<Self> {
        let voice = |segments: &Vec<Segment<Tone>>| Voice { segments: segments.clone(), window: None, filter: None };
        ((1..=2).contains(&channels) && rate > 0).then(|| Self {
            rate,
            channels,
            voices: film.sounds.iter().map(|track| voice(&track.segments)).collect(),
            mixed: Vec::new(),
            block: 0..0,
            next: (0, 0),
            goes_on: false,
        })
    }

    pub fn voices(&self) -> usize {
        self.voices.len()
    }

    pub fn channels(&self) -> usize {
        self.channels
    }

    pub fn add(&mut self, part: Option<(i64, impl ExactSizeIterator<Item = f32>)>) -> Option<()> {
        let voice = self.voices.get_mut(self.next.0)?;
        let window = voice.window.as_mut()?;
        let tone = voice.segments.get(window.segment)?.part;
        match part {
            None => window.has_ended = true,
            Some((time, samples)) if samples.len().is_multiple_of(tone.channels) => {
                let start = (time as f64 / SECOND as f64 * f64::from(tone.rate)).round() as i64;
                let end = window.first + (window.samples.len() / tone.channels) as i64;
                if window.later.is_empty() && start == end {
                    window.samples.extend(samples);
                } else {
                    window.later.push_back((start, samples.collect()));
                }
            }
            Some(_) => return None,
        }
        window.is_open = true;
        self.goes_on = true;
        Some(())
    }

    pub fn hold(&mut self) {
        self.goes_on = true;
    }

    pub fn mix(&mut self, start: i64, frames: usize, volumes: &[f32]) -> Option<Mix<'_>> {
        let count = frames.checked_mul(self.channels).filter(|count| *count <= LONGEST_BLOCK)?;
        if volumes.len() != self.voices.len() {
            return None;
        }
        let block = start..start.checked_add(i64::try_from(frames).ok()?)?;
        if !self.goes_on || self.block != block {
            self.mixed.clear();
            self.mixed.resize(count, 0.0);
            self.next = (0, 0);
            self.block = block.clone();
        }
        self.goes_on = false;
        while let Some(voice) = self.voices.get_mut(self.next.0) {
            let volume = volumes[self.next.0];
            while let Some(segment) = voice.segments.get(self.next.1).filter(|_| volume != 0.0) {
                let from = frame_at(segment.span.start, self.rate).max(block.start);
                let part = from..frame_at(segment.span.end, self.rate).min(block.end);
                if !part.is_empty() {
                    let target = (from - start) as usize * self.channels..(part.end - start) as usize * self.channels;
                    let output = (self.rate, self.channels);
                    let wanted = voice.play(self.next.1, &part, output, volume, self.mixed.get_mut(target)?)?;
                    if let Some((seek, frames)) = wanted {
                        return Some(Mix::Wants(Want { voice: self.next.0, segment: self.next.1, seek, frames }));
                    }
                }
                self.next.1 += 1;
            }
            self.next = (self.next.0 + 1, 0);
        }
        Some(Mix::Ready(&self.mixed))
    }
}
