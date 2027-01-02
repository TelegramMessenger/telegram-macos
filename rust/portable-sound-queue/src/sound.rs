use crate::{CopySpan, Follow, Output, Queue, Render};
use std::collections::VecDeque;

pub struct Sound {
    queue: Queue<u64>,
    chunks: Chunks,
    next: u64,
    frame: usize,
}

#[derive(Default)]
struct Chunks {
    first: u64,
    bytes: VecDeque<Vec<u8>>,
}

struct Target<'a> {
    chunks: &'a mut Chunks,
    bytes: &'a mut [u8],
    frame: usize,
    covered: usize,
}

impl Output for Target<'_> {
    type Token = u64;

    fn copy(&mut self, span: CopySpan<u64>) {
        let length = span.frames * self.frame;
        let (source, target) = (span.source_frame * self.frame, span.destination_frame * self.frame);
        let chunk = &self.chunks.bytes[(span.token - self.chunks.first) as usize];
        self.bytes[self.covered..target].fill(0);
        self.covered = target + length;
        self.bytes[target..self.covered].copy_from_slice(&chunk[source..source + length]);
    }

    fn retire(&mut self, _: u64) {
        self.chunks.bytes.pop_front();
        self.chunks.first += 1;
    }
}

impl Sound {
    pub fn new(sample_rate: i64, frame: usize) -> Option<Self> {
        let queue = Queue::new(sample_rate).filter(|_| frame > 0)?;
        Some(Self { queue, chunks: Chunks::default(), next: 0, frame })
    }

    pub fn queue(&self) -> &Queue<u64> {
        &self.queue
    }

    pub fn control(&mut self) -> &mut Queue<u64> {
        &mut self.queue
    }

    pub fn append(&mut self, bytes: &[u8], at: f64) {
        if self.queue.append(self.next, bytes.len() / self.frame, at) {
            self.chunks.bytes.push_back(bytes.to_vec());
            self.next += 1;
        }
    }

    pub fn render(&mut self, bytes: &mut [u8], now: f64, rate: f64, played: f64) -> Render {
        let wanted = bytes.len() / self.frame;
        let mut target = Target { chunks: &mut self.chunks, bytes, frame: self.frame, covered: 0 };
        let render = self.queue.render(wanted, now, rate, || played, &mut target);
        target.bytes[target.covered..].fill(0);
        render
    }

    pub fn finish_follow(&mut self, follow: Follow, estimate: f64) -> f64 {
        self.queue.finish_follow(follow, estimate)
    }

    pub fn finish_tick(&mut self, played: f64) {
        self.queue.finish_tick(played, &mut Self::silent(&mut self.chunks, self.frame));
    }

    pub fn flush(&mut self, rate: f64, now: f64) -> bool {
        let holds = self.queue.flush(rate, || now, &mut Self::silent(&mut self.chunks, self.frame));
        self.chunks.bytes = VecDeque::new();
        holds
    }

    pub fn close(&mut self) {
        self.queue.close(&mut Self::silent(&mut self.chunks, self.frame));
        self.chunks.bytes = VecDeque::new();
    }

    fn silent(chunks: &mut Chunks, frame: usize) -> Target<'_> {
        Target { chunks, bytes: &mut [], frame, covered: 0 }
    }
}
