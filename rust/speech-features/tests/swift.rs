#![forbid(unsafe_code)]

use telegram_speech_features::{
    AudioWaveform, SubjectSticker, is_speaking, make_bitstream, peaks_from_samples, speech_only, speech_rms,
};

struct Reader<'a> {
    bytes: &'a [u8],
    pos: usize,
}

impl<'a> Reader<'a> {
    fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, pos: 0 }
    }

    fn u8(&mut self) -> u8 {
        let v = self.bytes[self.pos];
        self.pos += 1;
        v
    }

    fn bool(&mut self) -> bool {
        self.u8() != 0
    }

    fn u32(&mut self) -> u32 {
        let chunk: [u8; 4] = self.bytes[self.pos..self.pos + 4].try_into().unwrap();
        self.pos += 4;
        u32::from_le_bytes(chunk)
    }

    fn i32(&mut self) -> i32 {
        self.u32() as i32
    }

    fn u64(&mut self) -> u64 {
        let chunk: [u8; 8] = self.bytes[self.pos..self.pos + 8].try_into().unwrap();
        self.pos += 8;
        u64::from_le_bytes(chunk)
    }

    fn i64(&mut self) -> i64 {
        self.u64() as i64
    }

    fn slice(&mut self, len: usize) -> &'a [u8] {
        let out = &self.bytes[self.pos..self.pos + len];
        self.pos += len;
        out
    }
}

struct Writer {
    bytes: Vec<u8>,
}

impl Writer {
    fn with_capacity(cap: usize) -> Self {
        Self { bytes: Vec::with_capacity(cap) }
    }

    fn u8(&mut self, v: u8) {
        self.bytes.push(v);
    }

    fn u32(&mut self, v: u32) {
        self.bytes.extend_from_slice(&v.to_le_bytes());
    }

    fn i32(&mut self, v: i32) {
        self.bytes.extend_from_slice(&v.to_le_bytes());
    }

    fn u64(&mut self, v: u64) {
        self.bytes.extend_from_slice(&v.to_le_bytes());
    }

    fn i64(&mut self, v: i64) {
        self.bytes.extend_from_slice(&v.to_le_bytes());
    }

    fn f32_bits(&mut self, v: f32) {
        self.u32(if v.is_nan() { 0x7fc0_0000 } else { v.to_bits() });
    }

    fn f64_bits(&mut self, v: f64) {
        self.u64(if v.is_nan() { 0x7ff8_0000_0000_0000 } else { v.to_bits() });
    }

    fn raw(&mut self, slice: &[u8]) {
        self.bytes.extend_from_slice(slice);
    }
}

fn replay(data: &[u8]) -> Vec<u8> {
    let mut r = Reader::new(data);
    let mut w = Writer::with_capacity(data.len() * 2);
    let count = r.u32();
    w.u32(count);
    let mut pcm_buf = Vec::new();
    let mut pixel_buf = Vec::new();
    for _ in 0..count {
        let tag = r.u8();
        w.u8(tag);
        match tag {
            0 => {
                let bits = r.i64();
                let len = r.u32() as usize;
                let raw = r.slice(len);
                let wf = if bits < 0 {
                    AudioWaveform::new(Vec::new(), 31)
                } else {
                    AudioWaveform::from_bitstream(raw, bits as usize)
                };
                w.i32(wf.peak);
                w.u32(wf.samples.len() as u32);
                w.raw(&wf.samples);
            }
            1 => {
                let peak = r.i32();
                let len = r.u32() as usize;
                let raw = r.slice(len);
                let bs = make_bitstream(raw, peak);
                w.u32(bs.len() as u32);
                w.raw(&bs);
            }
            2 => {
                let _peak = r.i32();
                let bar_count = r.i64();
                let len = r.u32() as usize;
                let raw = r.slice(len);
                let peaks = if bar_count <= 0 { Vec::new() } else { peaks_from_samples(raw, bar_count as usize) };
                w.u32(peaks.len() as u32);
                for p in peaks {
                    w.f64_bits(p);
                }
            }
            3 => {
                let st = SubjectSticker::new(r.i64(), r.i64(), r.i64(), r.bool());
                w.i64(st.width);
                w.i64(st.height);
                w.i64(st.inset);
                w.i64(st.canvas_width());
                w.i64(st.canvas_height());
            }
            4 => {
                let width = r.i64();
                let height = r.i64();
                let stride = r.i64();
                let len = r.u32() as usize;
                let raw = r.slice(len);
                pixel_buf.clear();
                pixel_buf.extend_from_slice(raw);
                if width > 0 && height > 0 && stride > 0 {
                    SubjectSticker::outline(&mut pixel_buf, width as usize, height as usize, stride as usize);
                }
                w.u32(pixel_buf.len() as u32);
                w.raw(&pixel_buf);
            }
            5 => {
                let len = r.u32() as usize;
                pcm_buf.clear();
                pcm_buf.reserve(len);
                for _ in 0..len {
                    pcm_buf.push(f32::from_bits(r.u32()));
                }
                let out = speech_only(&pcm_buf);
                w.u32(out.len() as u32);
                for s in out {
                    w.f32_bits(s);
                }
            }
            6 => {
                let len = r.u32() as usize;
                pcm_buf.clear();
                pcm_buf.reserve(len);
                for _ in 0..len {
                    pcm_buf.push(f32::from_bits(r.u32()));
                }
                let rms = speech_rms(&pcm_buf);
                w.f32_bits(rms);
                w.u8(u8::from(is_speaking(&pcm_buf)));
            }
            _ => panic!("unknown tag"),
        }
    }
    w.bytes
}

#[test]
fn matches_recorded_swift_answers() {
    let cases = include_bytes!("swift_cases.bin");
    let expected = include_bytes!("swift_answers.bin");
    let actual = replay(cases);
    assert_eq!(actual.len(), expected.len());
    assert_eq!(actual.as_slice(), expected.as_slice());
}
