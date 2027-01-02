#![forbid(unsafe_code)]
use crate::VoicePcm48;

const TARGET: usize = 16000;

pub struct Polyphase {
    up: usize, down: usize, reach: usize,
    phases: Vec<f32>, input: Vec<f32>, planes: Vec<f32>,
    position: usize, received: usize, produced: usize, finished: bool,
}

pub enum VoicePrepared {
    Fast(VoicePcm48),
    General(Polyphase),
}

fn gcd(mut a: usize, mut b: usize) -> usize {
    while b != 0 { (a,b)=(b,a%b); }
    a
}

fn shape(rate: usize) -> Option<(usize, usize, usize, f64)> {
    if !(8000..=192000).contains(&rate) { return None; }
    let d = gcd(rate, TARGET);
    let (up, down) = (TARGET / d, rate / d);
    let cutoff = 1.0f64.min(up as f64 / down as f64);
    let reach = (16.0 / cutoff).ceil() as usize;
    Some((up, down, reach, cutoff))
}

impl VoicePrepared {
    pub fn from_rate(rate: usize) -> Option<Self> {
        use std::f64::consts::PI;
        if rate == 48000 {
            return Some(Self::Fast(VoicePcm48::default()));
        }
        let (up, _, reach, cutoff) = shape(rate)?;
        let mut phases = Vec::with_capacity(up * reach * 2);
        let mut taps = vec![0.0; reach * 2];
        for phase in 0..up {
            let fraction = phase as f64 / up as f64;
            let mut gain = 0.0;
            for (tap, weight) in taps.iter_mut().enumerate() {
                let distance = tap as f64 - reach as f64 + 1.0 - fraction;
                let angle = PI * distance * cutoff;
                let sinc = if angle == 0.0 { 1.0 } else { angle.sin() / angle };
                *weight = sinc * (0.5 + 0.5 * (PI * distance / reach as f64).cos());
                gain += *weight;
            }
            phases.extend(taps.iter().map(|weight| (weight / gain) as f32));
        }
        Self::new(rate, phases)
    }

    pub fn coefficient_count(rate:usize)->Option<usize> {
        let (up,_,reach,_)=shape(rate)?;
        up.checked_mul(reach)?.checked_mul(2)
    }

    pub fn new(rate: usize, taps: Vec<f32>) -> Option<Self> {
        let (up,down,reach,_)=shape(rate)?;
        if taps.len()!=Self::coefficient_count(rate)? || taps.iter().any(|x|!x.is_finite()) {return None;}
        if rate==48000 {
            return Some(Self::Fast(VoicePcm48::with_taps(taps.try_into().ok()?)));
        }
        Some(Self::General(Polyphase {up, down, reach, phases:taps, planes:Vec::new(), input:vec![0.0;reach-1], position:0, received:0, produced:0, finished:false}))
    }

    pub fn append(&mut self, pcm: &[u8], channels: usize, output: &mut Vec<f32>) -> bool {
        if !(1..=2).contains(&channels) || pcm.is_empty() || pcm.len() > (1<<20) || !pcm.len().is_multiple_of(2*channels) {return false;}
        match self {
            Self::Fast(fast) => {
                fast.append(pcm,channels,output)
            }
            Self::General(general) => general.append(pcm,channels,output),
        }
    }

    pub fn finish(&mut self, output: &mut Vec<f32>) -> bool {
        match self {
            Self::Fast(fast) => {fast.finish(output);true},
            Self::General(general) => general.finish(output),
        }
    }
}

impl Polyphase {
    fn append(&mut self, pcm: &[u8], channels: usize, output: &mut Vec<f32>) -> bool {
        if self.finished {return false;}
        let Some(received)=self.received.checked_add(pcm.len()/(2*channels)) else {return false;};
        if received.checked_mul(self.up).is_none() {return false;}
        self.received=received;
        if channels==1 {
            self.input.extend(pcm.as_chunks::<2>().0.iter().map(|&p|f32::from(i16::from_le_bytes(p))/32768.0));
        } else {
            self.input.extend(pcm.as_chunks::<4>().0.iter().map(|&[a,b,c,d]|(f32::from(i16::from_le_bytes([a,b]))+f32::from(i16::from_le_bytes([c,d])))/65536.0));
        }
        self.write(usize::MAX,output)
    }

    fn finish(&mut self, output:&mut Vec<f32>)->bool {
        if self.finished{return true;}
        self.finished=true;
        let Some(limit)=self.received.checked_mul(self.up).and_then(|n|n.checked_add(self.down-1)).map(|n|n/self.down) else {return false;};
        self.input.resize(self.input.len()+self.reach+1,0.0);
        self.write(limit,output)
    }

    fn write_blocks(&mut self, limit: usize, output: &mut Vec<f32>) {
        let width = self.reach * 2;
        let Some(last) = self.input.len().checked_sub(width) else { return };
        let available = ((last + 1) * self.up).saturating_sub(self.position).div_ceil(self.down);
        let remaining = available.min(limit.saturating_sub(self.produced));
        let Some(block32) = self.up.checked_mul(32) else { return };
        let count32 = remaining / block32 * block32;
        let count16 = if self.up > 2 {
            let Some(block16) = self.up.checked_mul(16) else { return };
            (remaining - count32) / block16 * block16
        } else {
            0
        };
        let total = count32 + count16;
        if total == 0 {
            return;
        }
        let stride = self.input.len().div_ceil(self.down);
        if self.down > 1 {
            self.planes.resize(stride * self.down, 0.0);
            if self.down <= 8 {
                for (offset, plane) in self.planes.chunks_exact_mut(stride).enumerate() {
                    for (dst, src) in plane.iter_mut().zip(self.input[offset..].iter().step_by(self.down)) {
                        *dst = *src;
                    }
                }
            } else {
                for (col, chunk) in self.input.chunks(self.down).enumerate() {
                    let mut at = col;
                    for &value in chunk {
                        self.planes[at] = value;
                        at += stride;
                    }
                }
            }
        }
        let start = output.len();
        output.resize(start + total, 0.0);
        let (part32, part16) = output[start..].split_at_mut(count32);
        let planes = if self.down == 1 { &self.input } else { &self.planes };
        let mut position = self.position;
        if self.down > 8 {
            if count32 > 0 {
                position = filter_lanes::<32, true>(self.up, self.down, width, &self.phases, planes, stride, position, part32);
            }
            if count16 > 0 {
                position = filter_lanes::<16, true>(self.up, self.down, width, &self.phases, planes, stride, position, part16);
            }
        } else {
            if count32 > 0 {
                position = filter_lanes::<32, false>(self.up, self.down, width, &self.phases, planes, stride, position, part32);
            }
            if count16 > 0 {
                position = filter_lanes::<16, false>(self.up, self.down, width, &self.phases, planes, stride, position, part16);
            }
        }
        self.position = position;
        self.produced += total;
    }

    fn write_batch4(&mut self, limit: usize, output: &mut Vec<f32>) {
        let width = self.reach * 2;
        let Some(last) = self.input.len().checked_sub(width) else { return };
        let available = ((last + 1) * self.up).saturating_sub(self.position).div_ceil(self.down);
        let remaining = available.min(limit.saturating_sub(self.produced));
        let count = remaining / 4 * 4;
        if count == 0 {
            return;
        }
        let Some(end_position) = count.checked_mul(self.down).and_then(|delta| self.position.checked_add(delta)) else {
            return;
        };
        output.reserve(remaining);
        let up = self.up;
        let down = self.down;
        let step_q = down / up;
        let step_r = down % up;
        let mut pos_start = self.position / up;
        let mut pos_phase = self.position % up;
        for _ in 0..count / 4 {
            let mut starts = [0usize; 4];
            let mut offsets = [0usize; 4];
            for k in 0..4 {
                starts[k] = pos_start;
                offsets[k] = pos_phase * width;
                pos_start += step_q;
                pos_phase += step_r;
                if pos_phase >= up {
                    pos_phase -= up;
                    pos_start += 1;
                }
            }
            let t0 = &self.phases[offsets[0]..offsets[0] + width];
            let t1 = &self.phases[offsets[1]..offsets[1] + width];
            let t2 = &self.phases[offsets[2]..offsets[2] + width];
            let t3 = &self.phases[offsets[3]..offsets[3] + width];
            let s0 = &self.input[starts[0]..starts[0] + width];
            let s1 = &self.input[starts[1]..starts[1] + width];
            let s2 = &self.input[starts[2]..starts[2] + width];
            let s3 = &self.input[starts[3]..starts[3] + width];
            let mut sum0 = 0.0f32;
            let mut sum1 = 0.0f32;
            let mut sum2 = 0.0f32;
            let mut sum3 = 0.0f32;
            for j in 0..width {
                sum0 += t0[j] * s0[j];
                sum1 += t1[j] * s1[j];
                sum2 += t2[j] * s2[j];
                sum3 += t3[j] * s3[j];
            }
            output.extend_from_slice(&[sum0, sum1, sum2, sum3]);
        }
        self.position = end_position;
        self.produced += count;
    }

    fn write(&mut self,limit:usize,output:&mut Vec<f32>)->bool {
        let width=self.reach*2;
        self.write_blocks(limit, output);
        if self.up > 2 {
            self.write_batch4(limit, output);
        }
        while self.produced<limit && self.position/self.up + width<=self.input.len() {
            let start=self.position/self.up;
            let phase=(self.position%self.up)*width;
            #[cfg(test)]
            SCALAR_WINDOWS.set(SCALAR_WINDOWS.get() + 1);
            let mut sum=0.0f32;
            for (&tap,&sample) in self.phases[phase..phase+width].iter().zip(&self.input[start..start+width]) {sum+=tap*sample;}
            output.push(sum);
            let Some(position)=self.position.checked_add(self.down) else {return false;};
            self.position=position;
            self.produced+=1;
        }
        let used=(self.position/self.up).min(self.input.len());
        self.input.drain(..used);
        self.position-=used*self.up;
        true
    }
}

#[inline(always)]
fn filter_lanes<const LANES: usize, const SPLIT_WRAP: bool>(
    up: usize,
    down: usize,
    width: usize,
    phases: &[f32],
    planes: &[f32],
    stride: usize,
    mut position: usize,
    output: &mut [f32],
) -> usize {
    let block = LANES * up;
    let planes_len = planes.len();
    for samples in output.chunks_exact_mut(block) {
        for phase in 0..up {
            let pos = position + phase * down;
            let first = pos / up;
            let taps = pos % up * width;
            let mut sums = [0.0f32; LANES];
            let mut at = first % down * stride + first / down;
            if SPLIT_WRAP {
                let mut tap_slice = &phases[taps..taps + width];
                while !tap_slice.is_empty() {
                    let row = at / stride;
                    let take = (down - row).min(tap_slice.len());
                    let (head, tail) = tap_slice.split_at(take);
                    for &tap in head {
                        let values = &planes[at..at + LANES];
                        at += stride;
                        for i in 0..LANES {
                            sums[i] += tap * values[i];
                        }
                    }
                    if at >= planes_len {
                        at -= planes_len - 1;
                    }
                    tap_slice = tail;
                }
            } else {
                for &tap in &phases[taps..taps + width] {
                    let values = &planes[at..at + LANES];
                    at += stride;
                    if at >= planes_len {
                        at -= planes_len - 1;
                    }
                    for i in 0..LANES {
                        sums[i] += tap * values[i];
                    }
                }
            }
            for (dst, value) in samples[phase..].iter_mut().step_by(up).zip(sums) {
                *dst = value;
            }
        }
        position += block * down;
    }
    position
}

#[cfg(test)]
thread_local! {
    static SCALAR_WINDOWS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

#[cfg(test)]
mod tests {
    use super::*;
    fn state(rate:usize)->VoicePrepared {
        let n=VoicePrepared::coefficient_count(rate).unwrap();
        VoicePrepared::new(rate, (0..n).map(|i| (i % 37) as f32 / 37.0).collect()).unwrap()
    }
    #[test]
    fn splits_and_final_length() {
        for rate in [8000,16000,22050,24000,32000,44100,48000,96000,192000] {
            let pcm:Vec<u8> = (0..1001).flat_map(|i| (i as i16-500).to_le_bytes()).collect();
            let (mut whole,mut split)=(state(rate),state(rate));
            let (mut a,mut b)=(Vec::new(),Vec::new());
            assert!(whole.append(&pcm,1,&mut a));
            for chunk in pcm.chunks(14) {assert!(split.append(chunk,1,&mut b));}
            assert!(whole.finish(&mut a));
            assert!(split.finish(&mut b));
            assert_eq!(a,b,"rate {rate}");
            assert_eq!(a.len(), (1001*16000usize).div_ceil(rate));
            assert!(split.finish(&mut b));
            assert_eq!(a,b);
            assert!(!split.append(&[0,0],1,&mut b));
        }
    }
    #[test]
    fn high_up_rates_match_scalar_reference_bits() {
        fn scalar_resample(rate: usize, pcm: &[u8], channels: usize) -> Vec<u32> {
            let mut stream = VoicePrepared::from_rate(rate).unwrap();
            let mut out = Vec::new();
            let VoicePrepared::General(general) = &mut stream else { panic!("expected general") };
            let width = general.reach * 2;
            if channels == 1 {
                general.input.extend(pcm.as_chunks::<2>().0.iter().map(|&p| f32::from(i16::from_le_bytes(p)) / 32768.0));
            } else {
                general.input.extend(pcm.as_chunks::<4>().0.iter().map(|&[a, b, c, d]| {
                    (f32::from(i16::from_le_bytes([a, b])) + f32::from(i16::from_le_bytes([c, d]))) / 65536.0
                }));
            }
            let received = pcm.len() / (2 * channels);
            let limit = (received * general.up + general.down - 1) / general.down;
            general.input.resize(general.input.len() + general.reach + 1, 0.0);
            let mut position = 0usize;
            while out.len() < limit && position / general.up + width <= general.input.len() {
                let start = position / general.up;
                let phase = (position % general.up) * width;
                let mut sum = 0.0f32;
                for (&tap, &sample) in general.phases[phase..phase + width].iter().zip(&general.input[start..start + width]) {
                    sum += tap * sample;
                }
                out.push(sum.to_bits());
                position += general.down;
            }
            out
        }

        let mut seed = 0x9e37_79b9_7f4a_7c15u64;
        let mut next_sample = || {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            (seed >> 48) as i16
        };
        for &(rate, frames, chunk_frames) in &[
            (11025usize, 11025usize, 11025usize),
            (12000, 12000, 257),
            (22050, 22050, 22050),
            (22050, 22050, 4099),
            (44100, 44100, 44100),
            (44100, 44100, 882),
            (44100, 44100, 4410),
            (44100, 882, 882),
            (44100, 3, 3),
            (88200, 88200, 88200),
            (24000, 24000, 24000),
            (32000, 32000, 32000),
        ] {
            for channels in [1, 2] {
                let pcm: Vec<u8> = (0..frames * channels)
                    .flat_map(|i| {
                        let s = match i % 251 {
                            0 => i16::MIN,
                            1 => i16::MAX,
                            2 => 0,
                            3 => 1,
                            4 => -1,
                            _ => next_sample(),
                        };
                        s.to_le_bytes()
                    })
                    .collect();
                let expected = scalar_resample(rate, &pcm, channels);
                let mut stream = VoicePrepared::from_rate(rate).unwrap();
                let mut actual = Vec::new();
                for chunk in pcm.chunks(chunk_frames * channels * 2) {
                    assert!(stream.append(chunk, channels, &mut actual), "rate {rate} ch {channels}");
                }
                assert!(stream.finish(&mut actual), "rate {rate} ch {channels}");
                let actual_bits: Vec<u32> = actual.into_iter().map(f32::to_bits).collect();
                assert_eq!(actual_bits, expected, "rate {rate} frames {frames} chunk {chunk_frames} ch {channels}");
            }
        }
    }

    #[test]
    fn long_frames_only_filter_the_tail_one_sample_at_a_time() {
        for rate in [8000, 12000, 16000, 22050, 24000, 32000, 44100, 88200, 96000, 192000] {
            let mut stream = state(rate);
            let mut out = Vec::new();
            SCALAR_WINDOWS.set(0);
            for _ in 0..2 {
                assert!(stream.append(&[1; 8192], 1, &mut out));
                assert!(SCALAR_WINDOWS.replace(0) < 64, "rate {rate}");
            }
            assert!(stream.finish(&mut out));
            assert_eq!(out.len(), (8192 * TARGET).div_ceil(rate));
        }
    }

    #[test]
    fn prepared_rates_preserve_a_constant_signal() {
        for rate in [8000, 16000, 22050, 24000, 32000, 44100, 48000, 96000, 192000] {
            let mut stream = VoicePrepared::from_rate(rate).unwrap();
            let pcm = [0, 64].repeat(rate / 20);
            let mut output = Vec::new();
            assert!(stream.append(&pcm, 1, &mut output));
            assert!(stream.finish(&mut output));
            assert_eq!(output.len(), ((rate / 20) * TARGET).div_ceil(rate));
            for value in &output[32..output.len() - 32] {
                assert!((value - 0.5).abs() < 1e-6, "rate {rate}: {value}");
            }
        }
    }

    #[test]
    fn invalid_inputs_do_not_mutate() {
        assert!(VoicePrepared::from_rate(7999).is_none());
        assert!(VoicePrepared::from_rate(192001).is_none());
        assert!(VoicePrepared::coefficient_count(7999).is_none());
        assert!(VoicePrepared::coefficient_count(192001).is_none());
        assert!(VoicePrepared::new(48000,vec![0.0;95]).is_none());
        assert!(VoicePrepared::new(48000,vec![f32::NAN;96]).is_none());
        let mut s=state(48000);
        let mut out=Vec::new();
        assert!(!s.append(&[0,0],0,&mut out));
        assert!(!s.append(&[0,0],2,&mut out));
        assert!(!s.append(&[],1,&mut out));
        assert!(!s.append(&vec![0;(1<<20)+2],1,&mut out));
        assert!(out.is_empty());
        assert!(s.finish(&mut out));
        assert!(out.is_empty());
    }
}
