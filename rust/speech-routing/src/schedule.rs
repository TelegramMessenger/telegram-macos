const CHECKPOINTS: [u64; 4] = [16_000, 32_000, 80_000, 160_000];
const AFTER_PAUSE: u64 = 8_000;
const FRAME: usize = 480;
const PAUSE_FRAMES: u64 = 10;
const QUIETEST: f32 = -80.0;

/// When to ask which language is spoken: after enough speech, and after each pause.
pub struct Schedule {
    checkpoint: usize,
    next_inspection: u64,
    frame: u64,
    heard: usize,
    squares: f32,
    energies: [u64; 81],
    last_voice: Option<u64>,
    is_paused: bool,
}

impl Default for Schedule {
    fn default() -> Self {
        Self {
            checkpoint: 0,
            next_inspection: CHECKPOINTS[0],
            frame: 0,
            heard: 0,
            squares: 0.0,
            energies: [0; 81],
            last_voice: None,
            is_paused: false,
        }
    }
}

impl Schedule {
    pub fn hear(&mut self, samples: impl IntoIterator<Item = f32, IntoIter: ExactSizeIterator>) {
        let mut samples = samples.into_iter();
        while samples.len() > 0 {
            let count = samples.len().min(FRAME - self.heard);
            self.squares = samples.by_ref().take(count).fold(self.squares, |sum, sample| sum + sample * sample);
            self.heard += count;
            if self.heard == FRAME {
                self.end_frame();
            }
        }
    }

    fn end_frame(&mut self) {
        let energy = 10.0 * (self.squares / FRAME as f32 + 1e-12).log10();
        (self.heard, self.squares) = (0, 0.0);
        self.energies[(energy.floor() - QUIETEST).clamp(0.0, 80.0) as usize] += 1;
        let mut quieter = 0;
        let noise = self.energies.iter().position(|count| {
            quieter += count;
            quieter > self.frame / 10
        });
        let noise = noise.unwrap_or(80) as f32 + QUIETEST;
        if energy > (noise + 12.0).max(-55.0) {
            self.last_voice = Some(self.frame);
        } else if self.last_voice.is_some_and(|last| self.frame - last >= PAUSE_FRAMES) {
            self.is_paused = true;
            self.last_voice = None;
        }
        self.frame += 1;
    }

    /// How much speech is needed to ask now, when it is time to ask.
    pub fn wanted(&mut self, observed: u64) -> Option<u64> {
        if std::mem::take(&mut self.is_paused) {
            return Some(AFTER_PAUSE);
        }
        let checkpoint = CHECKPOINTS.get(self.checkpoint).copied()?;
        (self.last_voice.is_some() && observed >= self.next_inspection).then_some(checkpoint)
    }

    pub fn inspected(&mut self, speech: u64, observed: u64) {
        let passed = CHECKPOINTS.iter().skip(self.checkpoint).take_while(|checkpoint| speech >= **checkpoint).count();
        self.checkpoint += passed;
        if let Some(checkpoint) = CHECKPOINTS.get(self.checkpoint) {
            self.next_inspection = observed + (checkpoint - speech).max(FRAME as u64);
        }
    }
}
