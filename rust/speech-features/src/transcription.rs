const TAPS: [f32; 96] = [
    -6.2787685e-06,
    -2.5633582e-05,
    3.6626405e-19,
    0.00010673645,
    0.00017010601,
    -4.945389e-19,
    -0.00034668072,
    -0.00046163908,
    3.5382436e-18,
    0.0007495229,
    0.00092442246,
    -1.9028668e-18,
    -0.0013414848,
    -0.0015859987,
    1.05021746e-17,
    0.0021535757,
    0.0024796354,
    -1.5645309e-17,
    -0.003225007,
    -0.0036484324,
    2.2085274e-17,
    0.0046091755,
    0.005152576,
    -6.496793e-18,
    -0.00638449,
    -0.0070826868,
    7.764255e-18,
    0.008675078,
    0.009585919,
    -8.9830086e-18,
    -0.011693469,
    -0.012921453,
    3.9424467e-17,
    0.015838122,
    0.017592747,
    -1.109072e-17,
    -0.021950368,
    -0.02471758,
    1.189868e-17,
    0.032149013,
    0.03734911,
    -1.2499048e-17,
    -0.053668622,
    -0.06774031,
    1.2868752e-17,
    0.13723926,
    0.27536258,
    0.33332515,
    0.27536258,
    0.13723926,
    1.2868752e-17,
    -0.06774031,
    -0.053668622,
    -1.2499048e-17,
    0.03734911,
    0.032149013,
    1.189868e-17,
    -0.02471758,
    -0.021950368,
    -1.109072e-17,
    0.017592747,
    0.015838122,
    3.9424467e-17,
    -0.012921453,
    -0.011693469,
    -8.9830086e-18,
    0.009585919,
    0.008675078,
    7.764255e-18,
    -0.0070826868,
    -0.00638449,
    -6.496793e-18,
    0.005152576,
    0.0046091755,
    2.2085274e-17,
    -0.0036484324,
    -0.003225007,
    -1.5645309e-17,
    0.0024796354,
    0.0021535757,
    1.05021746e-17,
    -0.0015859987,
    -0.0013414848,
    -1.9028668e-18,
    0.00092442246,
    0.0007495229,
    3.5382436e-18,
    -0.00046163908,
    -0.00034668072,
    -4.945389e-19,
    0.00017010601,
    0.00010673645,
    3.6626405e-19,
    -2.5633582e-05,
    -6.2787685e-06,
    -0.0,
];

pub struct VoicePcm48 {
    taps: [f32; 96],
    input: Vec<f32>,
    planes: Vec<f32>,
    finished: bool,
}

impl Default for VoicePcm48 {
    fn default() -> Self {
        Self { taps: TAPS, input: vec![0.0; 47], planes: Vec::new(), finished: false }
    }
}

impl VoicePcm48 {
    pub fn with_taps(taps: [f32;96]) -> Self { Self { taps, ..Self::default() } }

    pub fn append(&mut self, pcm: &[u8], channels: usize, output: &mut Vec<f32>) -> bool {
        if self.finished
            || pcm.is_empty()
            || pcm.len() > 1 << 20
            || !(1..=2).contains(&channels)
            || !pcm.len().is_multiple_of(2 * channels)
        {
            return false;
        }
        if channels == 1 {
            self.input.extend(pcm.as_chunks::<2>().0.iter().map(|&pair| f32::from(i16::from_le_bytes(pair)) / 32768.0));
        } else {
            self.input.extend(pcm.as_chunks::<4>().0.iter().map(|&[a, b, c, d]| {
                let left = i16::from_le_bytes([a, b]);
                let right = i16::from_le_bytes([c, d]);
                (f32::from(left) + f32::from(right)) / 65536.0
            }));
        }
        self.write(output);
        true
    }

    pub fn finish(&mut self, output: &mut Vec<f32>) {
        if !self.finished {
            self.finished = true;
            self.input.extend([0.0; 48]);
            self.write(output);
        }
    }

    fn write(&mut self, output: &mut Vec<f32>) {
        if self.input.len() < self.taps.len() {
            return;
        }
        let count = (self.input.len() - self.taps.len()) / 3 + 1;
        let start = output.len();
        output.resize(start + count, 0.0);
        let (blocks, tail) = output[start..].as_chunks_mut::<32>();
        if !blocks.is_empty() {
            let triples = self.input.as_chunks::<3>().0;
            self.planes.resize(triples.len() * 3, 0.0);
            let (a, rest) = self.planes.split_at_mut(triples.len());
            let (b, c) = rest.split_at_mut(triples.len());
            for (i, &[x, y, z]) in triples.iter().enumerate() {
                a[i] = x;
                b[i] = y;
                c[i] = z;
            }
            for (i, block) in blocks.iter_mut().enumerate() {
                let mut sums = [0.0; 32];
                for (j, weights) in self.taps.as_chunks::<3>().0.iter().enumerate() {
                    let offset = i * 32 + j;
                    let x = &a[offset..offset + 32];
                    let y = &b[offset..offset + 32];
                    let z = &c[offset..offset + 32];
                    for k in 0..32 {
                        sums[k] += x[k] * weights[0];
                        sums[k] += y[k] * weights[1];
                        sums[k] += z[k] * weights[2];
                    }
                }
                *block = sums;
            }
        }
        for (i, sample) in tail.iter_mut().enumerate() {
            let offset = (blocks.len() * 32 + i) * 3;
            for (tap, value) in self.taps.iter().zip(&self.input[offset..]) {
                *sample += tap * value;
            }
        }
        self.input.drain(..3 * count);
    }
}
