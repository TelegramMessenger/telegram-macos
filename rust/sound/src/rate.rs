use crate::{RATE, period::Period};

const OUTPUT: i64 = RATE as i64;
const ALWAYS_ALLOWED: u64 = 1 << 20;
const MOST_TIMES: u64 = 6;

#[derive(Clone, Debug)]
enum Way {
    Double,
    Triple,
    Equal,
    Straight(i64, Option<Period>),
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
            OUTPUT => Way::Equal,
            1..=0x7fff_ffff => Way::Straight(input, Period::new(input as usize)),
            _ => return None,
        };
        Some(Self { way, phase: 0, previous: None })
    }

    pub fn room(&self, sound: &[u8]) -> usize {
        self.count(sound).unwrap_or(0)
    }

    fn count(&self, sound: &[u8]) -> Option<usize> {
        let steps = (sound.len() / 2).saturating_sub(usize::from(self.previous.is_none()));
        let input = match self.way {
            Way::Double => return Some(steps * 2),
            Way::Triple => return Some(steps * 3),
            Way::Equal => return Some(steps),
            Way::Straight(input, _) => input,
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
        match &self.way {
            Way::Double => double(from, rest, output),
            Way::Triple => triple(from, rest, output),
            Way::Equal => equal(from, rest, output),
            Way::Straight(input, period) => {
                self.phase = straight(*input, period.as_ref(), self.phase, from, rest, output);
            }
        }
        self.previous = Some(rest.last().map_or(from, sample));
        Some(count)
    }

    pub fn finish(&mut self) -> ([i16; 3], usize) {
        let count = match self.way {
            Way::Double => 2,
            Way::Triple => 3,
            Way::Equal | Way::Straight(..) => return ([0; 3], 0),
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

fn equal(from: i16, rest: &[[u8; 2]], output: &mut [i16]) {
    if let Some((first, others)) = output.split_first_mut() {
        *first = from;
        others.iter_mut().zip(rest).for_each(|(output, next)| *output = sample(next));
    }
}

fn between(from: i16, to: i16, phase: i32) -> i16 {
    let output = OUTPUT as i32;
    let value = i32::from(from) * (output - phase) + i32::from(to) * phase;
    ((value + if value < 0 { -output / 2 } else { output / 2 }) / output) as i16
}

fn straight(input: i64, period: Option<&Period>, phase: i64, first: i16, rest: &[[u8; 2]], output: &mut [i16]) -> i64 {
    let one_by_one = |phase: i64, output: &mut [i16]| {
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
        place as i64 * OUTPUT + i64::from(phase)
    };
    let Some(period) = period else { return one_by_one(phase, output) - rest.len() as i64 * OUTPUT };
    let before = (OUTPUT - phase).max(0) as u64;
    let (start, output) = output.split_at_mut(output.len().min(before.div_ceil(input as u64) as usize));
    let phase = one_by_one(phase, start);
    if !output.is_empty() {
        let place = (phase / OUTPUT) as usize;
        period.convert((phase % OUTPUT) as usize, rest[place - 1..].as_flattened(), output);
    }
    phase + (output.len() as i64) * input - rest.len() as i64 * OUTPUT
}
