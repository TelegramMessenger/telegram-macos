use crate::poll::Poll;

const POLL_STEPS: usize = 1 << 16;

pub struct PackBitsReader<'a> {
    source: &'a [u8],
    run: &'a [u8],
    repeats: usize,
    steps: usize,
    poll: &'a Poll<'a>,
}

impl<'a> PackBitsReader<'a> {
    pub fn new(source: &'a [u8], poll: &'a Poll<'a>) -> Self {
        Self { source, run: &[], repeats: 0, steps: 0, poll }
    }

    pub fn read(&mut self, output: &mut [u8]) -> usize {
        let mut filled = 0;
        while filled < output.len() {
            let room = output.len() - filled;
            if self.repeats > 0 {
                let count = self.repeats.min(room);
                output[filled..filled + count].fill(self.run[0]);
                self.repeats -= count;
                filled += count;
                continue;
            }
            if !self.run.is_empty() {
                let (run, rest) = self.run.split_at(self.run.len().min(room));
                output[filled..filled + run.len()].copy_from_slice(run);
                filled += run.len();
                self.run = rest;
                continue;
            }
            self.steps += 1;
            if self.steps.is_multiple_of(POLL_STEPS) && self.poll.is_stopped() {
                self.source = &[];
            }
            let Some((header, rest)) = self.source.split_first() else {
                break;
            };
            let header = usize::from(*header);
            let count = match header {
                0..128 => header + 1,
                128 => 0,
                _ => 1,
            };
            let Some((run, rest)) = rest.split_at_checked(count) else {
                self.source = &[];
                break;
            };
            (self.run, self.source) = (run, rest);
            self.repeats = 256usize.saturating_sub(header) * usize::from(header > 128);
        }
        filled
    }
}
