use telegram_music_beats::{Beats, Features, Frame, HOP, Pulse};

const FNV: u64 = 0x100_0000_01b3;

struct Random(u64);

impl Random {
    fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }

    fn pick(&mut self, count: usize) -> usize {
        ((self.next() >> 20) % count as u64) as usize
    }
}

struct Song {
    rate: usize,
    channels: usize,
    block: usize,
    seconds: usize,
    tempos: [usize; 2],
    drum: usize,
    noise: usize,
}

impl Song {
    fn new(random: &mut Random) -> Song {
        Song {
            rate: [44100, 44100, 44100, 48000, 22050, 8000, 96000][random.pick(7)],
            channels: 1 + random.pick(3),
            block: [1, 1000, 4096, 4096, 20000][random.pick(5)] + random.pick(100),
            seconds: 4 + random.pick(26),
            tempos: [60 + random.pick(130), 60 + random.pick(130)],
            drum: [0, 6000, 14000, 24000][random.pick(4)],
            noise: [1, 40, 1000, 8000][random.pick(4)],
        }
    }

    fn sound(&self, random: &mut Random) -> Vec<i16> {
        let count = self.seconds * self.rate;
        let mut sound = Vec::with_capacity(count * self.channels);
        for index in 0..count {
            let beat = self.rate * 60 / self.tempos[usize::from(index > count / 2)];
            let (since, bar) = (index % beat, index / beat % 4);
            let left = beat.saturating_sub(since * 4) * self.drum / beat / if bar == 0 { 1 } else { 2 };
            let wave = (index * 220 / self.rate % 2 * 2) as i32 - 1;
            for channel in 0..self.channels {
                let hiss = random.pick(self.noise) as i32 - self.noise as i32 / 2;
                sound.push((wave * left as i32 / (channel as i32 + 1) + hiss) as i16);
            }
        }
        sound
    }
}

struct Answer {
    digest: u64,
    sums: [f64; 6],
    counts: [usize; 2],
}

impl Answer {
    fn number(&mut self, bits: u64) {
        self.digest = (self.digest ^ bits).wrapping_mul(FNV);
    }

    fn frame(&mut self, frame: &Frame) {
        self.number(frame.time.to_bits());
        for (place, value) in [frame.bass, frame.level, frame.flux].into_iter().enumerate() {
            self.number(value.to_bits().into());
            self.sums[place] += f64::from(value);
        }
        self.counts[0] += 1;
    }

    fn pulse(&mut self, pulse: &Pulse) {
        let Pulse { beat, surge, bass, energy, since, accent, step, recent } = *pulse;
        for value in [beat, surge, bass, energy, since, accent, step] {
            self.number(value.to_bits());
        }
        for hit in recent.into_iter().flatten() {
            self.number(hit.since.to_bits());
            self.number(hit.accent.to_bits());
        }
        self.sums[3] += bass;
        self.sums[4] += energy;
        self.counts[1] += 1;
    }
}

fn answer(random: &mut Random) -> Answer {
    let song = Song::new(random);
    let sound = song.sound(random);
    let mut features = Features::new(song.rate as f64).unwrap();
    let mut beats = Beats::new(song.rate as f64 / HOP as f64);
    let mut answer = Answer { digest: 0xcbf2_9ce4_8422_2325, sums: [0.0; 6], counts: [0; 2] };
    let jump = (random.pick(4) == 0).then_some(sound.len() / 2);
    for (index, block) in sound.chunks(song.block * song.channels).enumerate() {
        let is_jump = jump.is_some_and(|jump| jump / (song.block * song.channels) == index);
        if is_jump {
            features.reset(100.0);
        }
        let frames = features.append_whole(block, song.channels);
        frames.iter().for_each(|frame| answer.frame(frame));
        beats.append(&frames);
        for (index, frame) in frames.iter().enumerate().step_by(4) {
            let ahead = [2.0, 0.3, 0.011, -0.1][index / 4 % 4];
            if let Some(pulse) = beats.sample(frame.time - ahead) {
                answer.pulse(&pulse);
            }
        }
    }
    answer.sums[5] = beats.tempo().unwrap_or(0.0);
    answer.number(answer.sums[5].to_bits());
    answer
}

#[test]
fn same_beats_as_swift() {
    let mut random = Random(4493);
    let (mut with_tempo, mut pulses) = (0, 0);
    let mut same = [true; 2];
    for (line, expected) in include_str!("swift.txt").lines().enumerate() {
        let answer = answer(&mut random);
        let mut words = expected.split(' ');
        let digest = format!("{:016x}", answer.digest);
        same = same.map(|same| words.next().unwrap() == digest && same);
        if cfg!(all(target_os = "linux", target_arch = "x86_64")) {
            assert!(same.contains(&true), "line {}: {digest}", line + 1);
        }
        for count in answer.counts {
            assert_eq!(count.to_string(), words.next().unwrap(), "line {}", line + 1);
        }
        for sum in answer.sums {
            let swift: f64 = words.next().unwrap().parse().unwrap();
            assert!((sum - swift).abs() <= swift.abs() * 1e-3 + 1e-3, "line {}: {sum} and {swift}", line + 1);
        }
        with_tempo += usize::from(answer.sums[5] > 0.0);
        pulses += answer.counts[1];
    }
    assert!(with_tempo > 20 && pulses > 5000, "{with_tempo} {pulses}");
}
