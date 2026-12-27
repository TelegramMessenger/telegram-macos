#![forbid(unsafe_code)]

use std::error::Error;
use std::fs::{read, write};
use std::time::Instant;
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

fn run_cases(data: &[u8]) -> Vec<u8> {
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
                let width = r.i64();
                let height = r.i64();
                let side = r.i64();
                let outline = r.bool();
                let st = SubjectSticker::new(width, height, side, outline);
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

fn fingerprint(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325_u64, |h, &b| (h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3))
}

fn bench(kind: &str, rounds: usize) {
    let mut acc: u64 = 0;
    let ms = match kind {
        "bitstream_decode" => {
            let bitstream: Vec<u8> = (0..1024 * 1024).map(|i| ((i * 131 + 17) & 0xFF) as u8).collect();
            let mut last = Vec::new();
            let start = Instant::now();
            for _ in 0..rounds {
                let wf = AudioWaveform::from_bitstream(&bitstream, 5);
                acc = acc.wrapping_add(u64::from(wf.samples[0]) ^ u64::from(wf.samples[wf.samples.len() - 2]));
                last = wf.samples;
            }
            let elapsed = start.elapsed().as_secs_f64() * 1000.0;
            acc ^= fingerprint(&last);
            elapsed
        }
        "bitstream_encode" => {
            let n = 1024 * 1024 * 8 / 5;
            let mut samples = Vec::with_capacity(n * 2);
            for i in 0..n {
                let v = ((i as i32 * 97 - 16000) % 32767) as i16;
                samples.extend_from_slice(&v.to_le_bytes());
            }
            let mut last = Vec::new();
            let start = Instant::now();
            for _ in 0..rounds {
                let bs = make_bitstream(&samples, 32767);
                acc = acc.wrapping_add(u64::from(bs[0]) ^ u64::from(bs[bs.len() - 1]));
                last = bs;
            }
            let elapsed = start.elapsed().as_secs_f64() * 1000.0;
            acc ^= fingerprint(&last);
            elapsed
        }
        "peaks" => {
            let n = 1024 * 1024 * 8 / 5;
            let mut samples = Vec::with_capacity(n * 2);
            for i in 0..n {
                let v = ((i * 257 + 13) & 0xFFFF) as u16;
                samples.extend_from_slice(&v.to_le_bytes());
            }
            let start = Instant::now();
            for _ in 0..rounds {
                let p = peaks_from_samples(&samples, 100);
                for v in p {
                    acc = acc.wrapping_add(v.to_bits());
                }
            }
            start.elapsed().as_secs_f64() * 1000.0
        }
        "sticker_512" | "sticker_2560" => {
            let side = if kind == "sticker_512" { 512 } else { 2560 };
            let stride = side * 4;
            let mut base = vec![0_u8; stride * side];
            let cx = side as isize / 2;
            let cy = side as isize / 2;
            let r2 = (side as isize / 3) * (side as isize / 3);
            for y in 0..side {
                for x in 0..side {
                    let dx = x as isize - cx;
                    let dy = y as isize - cy;
                    if dx * dx + dy * dy <= r2 {
                        let i = y * stride + x * 4;
                        base[i] = (x & 0xFF) as u8;
                        base[i + 1] = (y & 0xFF) as u8;
                        base[i + 2] = 180;
                        base[i + 3] = if dx * dx + dy * dy <= r2 - 4000 { 255 } else { 140 };
                    }
                }
            }
            let mut work = base.clone();
            let start = Instant::now();
            for _ in 0..rounds {
                work.copy_from_slice(&base);
                SubjectSticker::outline(&mut work, side, side, stride);
                acc = acc.wrapping_add(u64::from(work[0]) ^ u64::from(work[stride * (side / 2) + 3]));
            }
            let elapsed = start.elapsed().as_secs_f64() * 1000.0;
            acc ^= fingerprint(&work);
            elapsed
        }
        "speech_only_30s" => {
            let n = 30 * 16_000;
            let mut pcm = Vec::with_capacity(n);
            for i in 0..n {
                let sec = i / 16_000;
                let amp = if sec % 3 == 0 { 0.0002_f32 } else { 0.25_f32 };
                pcm.push(((i as f32) * 0.07).sin() * amp);
            }
            let start = Instant::now();
            for _ in 0..rounds {
                let out = speech_only(&pcm);
                acc = acc.wrapping_add(out.len() as u64);
                if let Some(&first) = out.first() {
                    acc ^= u64::from(first.to_bits());
                }
                if let Some(&last) = out.last() {
                    acc ^= u64::from(last.to_bits()).rotate_left(17);
                }
            }
            start.elapsed().as_secs_f64() * 1000.0
        }
        "speech_rms" => {
            let n = 30 * 16_000;
            let pcm: Vec<f32> = (0..n).map(|i| ((i as f32) * 0.05).sin() * 0.03).collect();
            let start = Instant::now();
            for _ in 0..rounds {
                for chunk in pcm.chunks(960) {
                    let r = speech_rms(chunk);
                    acc = acc.wrapping_add(u64::from(r.to_bits()));
                }
            }
            start.elapsed().as_secs_f64() * 1000.0
        }
        _ => panic!("unknown bench"),
    };
    println!("{ms:.3} {acc:016x}");
}

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    match words[..] {
        ["cases", input, output] => {
            let data = read(input)?;
            let out = run_cases(&data);
            write(output, out)?;
        }
        ["bench", kind, rounds] => {
            bench(kind, rounds.parse()?);
        }
        _ => return Err("usage: cases IN OUT | bench KIND ROUNDS".into()),
    }
    Ok(())
}
