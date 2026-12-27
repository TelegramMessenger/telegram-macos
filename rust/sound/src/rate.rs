use crate::RATE;

const OUTPUT: i64 = RATE as i64;
const ALWAYS_ALLOWED: u64 = 1 << 20;
const MOST_TIMES: u64 = 6;

#[derive(Clone, Copy, Debug)]
enum Way {
    Double,
    Triple,
    Straight(i64),
}

#[derive(Clone, Debug)]
pub struct Rate {
    way: Way,
    phase: i64,
    previous: Option<i16>,
}

fn sample(bytes: &[u8; 2]) -> i16 {
    i16::from_le_bytes(*bytes)
}

impl Rate {
    pub fn new(input: i64) -> Option<Self> {
        let way = match input {
            16_000 => Way::Triple,
            24_000 => Way::Double,
            1..=0x7fff_ffff => Way::Straight(input),
            _ => return None,
        };
        Some(Self { way, phase: 0, previous: None })
    }

    pub fn room(&self, sound: &[u8]) -> usize {
        self.count(sound).unwrap_or(0)
    }

    fn count(&self, sound: &[u8]) -> Option<usize> {
        let steps = (sound.len() / 2).saturating_sub(usize::from(self.previous.is_none()));
        let Way::Straight(input) = self.way else {
            return Some(steps * if matches!(self.way, Way::Double) { 2 } else { 3 });
        };
        let steps = steps as u64;
        let count = steps.saturating_mul(OUTPUT as u64).saturating_sub(self.phase as u64).div_ceil(input as u64);
        (count <= ALWAYS_ALLOWED.max(steps.saturating_mul(MOST_TIMES))).then_some(count as usize)
    }

    pub fn convert(&mut self, sound: &[u8], output: &mut [i16]) -> Option<usize> {
        let count = self.count(sound)?;
        let output = output.get_mut(..count)?;
        let (sound, _) = sound.as_chunks::<2>();
        let Some((first, others)) = sound.split_first() else { return Some(0) };
        let (from, rest) = self.previous.map_or((sample(first), others), |from| (from, sound));
        match self.way {
            Way::Double => double(from, rest, output),
            Way::Triple => triple(from, rest, output),
            Way::Straight(input) => self.phase = straight(input, self.phase, from, rest, output),
        }
        self.previous = Some(rest.last().map_or(from, sample));
        Some(count)
    }

    pub fn finish(&mut self) -> ([i16; 3], usize) {
        let count = match self.way {
            Way::Double => 2,
            Way::Triple => 3,
            Way::Straight(_) => return ([0; 3], 0),
        };
        self.previous.take().map_or(([0; 3], 0), |last| ([last; 3], count))
    }
}

fn double(mut from: i16, rest: &[[u8; 2]], output: &mut [i16]) {
    for (next, group) in rest.iter().zip(output.as_chunks_mut::<2>().0) {
        let next = sample(next);
        *group = [from, ((i32::from(from) + i32::from(next)) / 2) as i16];
        from = next;
    }
}

fn triple(mut from: i16, rest: &[[u8; 2]], output: &mut [i16]) {
    for (next, group) in rest.iter().zip(output.as_chunks_mut::<3>().0) {
        let next = sample(next);
        let (near, far) = (i32::from(from), i32::from(next));
        *group = [from, ((2 * near + far) / 3) as i16, ((near + 2 * far) / 3) as i16];
        from = next;
    }
}

fn between(from: i16, to: i16, phase: i32) -> i16 {
    let output = OUTPUT as i32;
    let value = i32::from(from) * (output - phase) + i32::from(to) * phase;
    ((value + if value < 0 { -output / 2 } else { output / 2 }) / output) as i16
}

fn straight(input: i64, phase: i64, first: i16, rest: &[[u8; 2]], output: &mut [i16]) -> i64 {
    let (mut place, mut phase) = ((phase / OUTPUT) as usize, (phase % OUTPUT) as i32);
    let (whole, part) = ((input / OUTPUT) as usize, (input % OUTPUT) as i32);
    for output in output {
        let from = if place == 0 { first } else { sample(&rest[place - 1]) };
        *output = between(from, sample(&rest[place]), phase);
        phase += part;
        let steps = phase >= OUTPUT as i32;
        phase -= if steps { OUTPUT as i32 } else { 0 };
        place += whole + usize::from(steps);
    }
    i64::from(phase) + (place as i64 - rest.len() as i64) * OUTPUT
}
