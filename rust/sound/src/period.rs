use crate::RATE;

const BLOCK: usize = 32;
const MOST: usize = 640;
const PLACES: usize = BLOCK * 8;
const WINDOW: usize = PLACES + 4;
const WHOLE: f32 = 12_582_912.0;

#[derive(Clone, Debug)]
pub struct Period {
    unit: usize,
    shift: u32,
    part: f32,
    order: Vec<usize>,
    places: Vec<usize>,
    shares: Vec<[i16; 2]>,
}

impl Period {
    pub fn new(input: usize) -> Option<Self> {
        let (mut unit, mut left) = (RATE, input);
        while left > 0 {
            (unit, left) = (left, unit % left);
        }
        let (length, sounds) = (RATE / unit, input / unit);
        if length > MOST || sounds * BLOCK * 2 > length * PLACES {
            return None;
        }
        let shift = length.trailing_zeros();
        let mut order = vec![0; length];
        (0..length).for_each(|index| order[index * sounds % length] = index);
        let steps = (0..=length + BLOCK).map(|index| index * sounds);
        let share = |far: usize| [(length - far) as i16, far as i16];
        Some(Self {
            unit,
            shift,
            part: 1.0 / (length >> shift) as f32,
            order,
            places: steps.clone().map(|step| step / length * 2).collect(),
            shares: steps.map(|step| share(step % length)).collect(),
        })
    }

    pub fn convert(&self, phase: usize, mut sound: &[u8], output: &mut [i16]) {
        let mut index = self.order[phase / self.unit];
        for output in output.chunks_mut(BLOCK) {
            let places = &self.places[index..][..BLOCK + 1];
            let mut pairs = [[0; 2]; BLOCK];
            match sound.first_chunk() {
                Some(window) => gather(window, places, &mut pairs),
                None => {
                    let mut window = [0; WINDOW];
                    window[..sound.len()].copy_from_slice(sound);
                    gather(&window, places, &mut pairs);
                }
            }
            let shares = &self.shares[index..];
            match output.as_chunks_mut().0 {
                [output] => self.mix(&pairs, shares, output),
                _ => {
                    let mut whole = [0; BLOCK];
                    self.mix(&pairs, shares, &mut whole);
                    output.copy_from_slice(&whole[..output.len()]);
                }
            }
            sound = sound.get(places[BLOCK] - places[0]..).unwrap_or_default();
            index = (index + BLOCK) % self.order.len();
        }
    }

    #[inline(never)]
    fn mix(&self, pairs: &[[i16; 2]; BLOCK], shares: &[[i16; 2]], output: &mut [i16; BLOCK]) {
        let half = (1 << self.shift) / 2;
        for ((output, [from, to]), [near, far]) in output.iter_mut().zip(pairs).zip(shares) {
            let sum = i32::from(*from) * i32::from(*near) + i32::from(*to) * i32::from(*far);
            let sign = sum >> 31;
            let size = ((sum ^ sign) - sign + half) >> self.shift;
            let value = (size as f32 * self.part + WHOLE).to_bits() as i32;
            *output = ((value ^ sign) - sign) as i16;
        }
    }
}

#[inline(always)]
fn gather(window: &[u8; WINDOW], places: &[usize], pairs: &mut [[i16; 2]; BLOCK]) {
    let first = places[0];
    for (pair, place) in pairs.iter_mut().zip(places) {
        let at = (place - first) % PLACES;
        let bytes = u32::from_le_bytes([window[at], window[at + 1], window[at + 2], window[at + 3]]);
        *pair = [bytes as i16, (bytes >> 16) as i16];
    }
}
