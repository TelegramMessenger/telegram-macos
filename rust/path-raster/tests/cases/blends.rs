use super::{Digest, Random};
use path_raster::{Blend, light};

const SPECIAL: [f32; 9] = [0.0, -0.0, 1.0, 0.5, 0.25, -0.25, 1.5, f32::NAN, f32::INFINITY];

pub fn answer(seed: u64) -> String {
    let (mut random, mut digest) = (Random(seed), Digest::default());
    let (blend, bgr, is_ordinary) = (Blend::ALL[seed as usize % 16], seed & 16 != 0, seed & 32 == 0);
    let mut color = || {
        [0, 1, 2, 3]
            .map(|_| if !is_ordinary && random.below(3) == 0 { SPECIAL[random.below(9)] } else { random.unit() as f32 })
    };
    for _ in 0..256 {
        let (below, above) = (color(), color());
        blend.mix(below, above, bgr).iter().for_each(|value| digest.add_float(*value));
        digest.add_float(light(below, bgr));
    }
    digest.text()
}
