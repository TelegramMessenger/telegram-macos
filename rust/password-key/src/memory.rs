use crate::{Parameters, block::Block, clear, expand, wipe};

pub(crate) struct Memory {
    blocks: Vec<Block>,
    segment: usize,
    lanes: usize,
    passes: usize,
}

impl Drop for Memory {
    fn drop(&mut self) {
        clear(&mut self.blocks, Block::ZERO);
    }
}

impl Memory {
    pub fn new(parameters: Parameters, seed: &[u8; 64]) -> Result<Self, crate::Error> {
        let lanes = parameters.lanes as usize;
        let segment = parameters.memory_kib as usize / (4 * lanes);
        let width = 4 * segment;
        let count = width * lanes;
        let mut blocks = Vec::new();
        blocks.try_reserve_exact(count).map_err(|_| crate::Error::Allocation)?;
        blocks.resize(count, Block::ZERO);
        let mut input = [0; 72];
        input[..64].copy_from_slice(seed);
        let mut bytes = [0; 1024];
        for (lane, row) in blocks[..segment * lanes].chunks_exact_mut(segment).enumerate() {
            input[68..].copy_from_slice(&(lane as u32).to_le_bytes());
            for (index, block) in row[..2].iter_mut().enumerate() {
                input[64..68].copy_from_slice(&(index as u32).to_le_bytes());
                expand(&input, &mut bytes);
                block.load(&bytes);
            }
        }
        wipe(&mut bytes);
        wipe(&mut input);
        Ok(Self { blocks, segment, lanes, passes: parameters.iterations as usize })
    }

    pub fn fill(&mut self, last: &mut [u8; 1024]) {
        let stride = self.segment * self.lanes;
        let workers = if self.lanes > 1 && stride >= 1024 {
            self.lanes.min(4).min(std::thread::available_parallelism().map_or(1, usize::from))
        } else {
            1
        };
        for pass in 0..self.passes {
            for slice in 0..4 {
                let (before, tail) = self.blocks.split_at_mut(slice * stride);
                let (current, after) = tail.split_at_mut(stride);
                let history = History { before, after, slice, lanes: self.lanes, passes: self.passes };
                history.fill(current, pass, workers);
            }
        }
        let mut result = Block::ZERO;
        for row in self.blocks[3 * stride..].chunks_exact(self.segment) {
            result.xor(&row[self.segment - 1]);
        }
        result.store(last);
        clear(&mut result.0, 0);
    }
}

struct History<'a> {
    before: &'a [Block],
    after: &'a [Block],
    slice: usize,
    lanes: usize,
    passes: usize,
}

impl History<'_> {
    fn fill(&self, current: &mut [Block], pass: usize, workers: usize) {
        let segments = current.chunks_exact_mut(current.len() / self.lanes).enumerate();
        if workers == 1 {
            for (lane, row) in segments {
                self.fill_segment(row, pass, lane);
            }
            return;
        }
        let pending = std::sync::Mutex::new(segments);
        let work = || loop {
            let item = pending.lock().unwrap_or_else(|e| e.into_inner()).next();
            let Some((lane, row)) = item else { break };
            self.fill_segment(row, pass, lane);
        };
        std::thread::scope(|scope| {
            for _ in 1..workers {
                if std::thread::Builder::new().spawn_scoped(scope, work).is_err() {
                    break;
                }
            }
            work();
        });
    }

    fn block<'a>(&'a self, row: &'a [Block], segment: usize, lane: usize, position: usize) -> &'a Block {
        let mut offset = position;
        let mut slice = 0;
        if offset >= segment {
            slice += 1;
            offset -= segment;
        }
        if offset >= segment {
            slice += 1;
            offset -= segment;
        }
        if offset >= segment {
            slice += 1;
            offset -= segment;
        }
        let index = (slice * self.lanes + lane) * segment + offset;
        if slice < self.slice {
            &self.before[index]
        } else if slice > self.slice {
            &self.after[index - self.before.len() - self.lanes * segment]
        } else {
            &row[offset]
        }
    }

    fn fill_segment(&self, row: &mut [Block], pass: usize, lane: usize) {
        let segment = row.len();
        let width = segment * 4;
        let slice = self.slice;
        let first = pass == 0 && slice == 0;
        let independent = pass == 0 && slice < 2;
        let mut input = Block::ZERO;
        input.0[..6].copy_from_slice(&[
            pass as u64,
            lane as u64,
            slice as u64,
            (width * self.lanes) as u64,
            self.passes as u64,
            2,
        ]);
        let mut addresses = Block::ZERO;
        let start = if first { 2 } else { 0 };
        let finished = if pass == 0 { slice * segment } else { width - segment };
        let oldest = if pass == 0 { 0 } else { (slice + 1) * segment };
        let mut work = Block::ZERO;
        for index in start..segment {
            let current = slice * segment + index;
            let (done, rest) = row.split_at_mut(index);
            let dst = &mut rest[0];
            let previous = if index > 0 {
                &done[index - 1]
            } else {
                self.block(done, segment, lane, if current == 0 { width - 1 } else { current - 1 })
            };
            let random = if independent {
                if index == start || index % 128 == 0 {
                    input.0[6] += 1;
                    addresses = input;
                    addresses.mix(&Block::ZERO);
                    addresses.mix(&Block::ZERO);
                }
                addresses.0[index % 128]
            } else {
                previous.0[0]
            };
            let other = if first || self.lanes == 1 { lane } else { (random >> 32) as usize % self.lanes };
            let candidates = if other == lane { finished + index - 1 } else { finished - usize::from(index == 0) };
            let low = random & 0xffff_ffff;
            let distance = ((candidates as u64 * ((low * low) >> 32)) >> 32) as usize;
            let reference = (oldest + candidates - 1 - distance) % width;
            let ref_block = self.block(done, segment, other, reference);
            dst.fill_from(previous, ref_block, &mut work, pass != 0);
        }
        clear(&mut work.0, 0);
    }
}
