#![forbid(unsafe_code)]

use std::error::Error;
use std::fs::{read, write};
use std::time::Instant;
use telegram_photo_editing::{PhotoCut, Rect, Size, Turn};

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

    fn u64(&mut self) -> u64 {
        let chunk: [u8; 8] = self.bytes[self.pos..self.pos + 8].try_into().unwrap();
        self.pos += 8;
        u64::from_le_bytes(chunk)
    }

    fn i64(&mut self) -> i64 {
        self.u64() as i64
    }

    fn f64(&mut self) -> f64 {
        f64::from_bits(self.u64())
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

    fn u64(&mut self, v: u64) {
        self.bytes.extend_from_slice(&v.to_le_bytes());
    }

    fn i64(&mut self, v: i64) {
        self.bytes.extend_from_slice(&v.to_le_bytes());
    }

    fn f64_bits(&mut self, v: f64) {
        self.u64(if v.is_nan() { 0x7ff8_0000_0000_0000 } else { v.to_bits() });
    }

    fn raw(&mut self, slice: &[u8]) {
        self.bytes.extend_from_slice(slice);
    }
}

fn decode_turn(b: u8) -> Option<Turn> {
    match b {
        1 => Some(Turn::Right),
        2 => Some(Turn::Down),
        3 => Some(Turn::Left),
        _ => None,
    }
}

fn run_cases(data: &[u8], threads: usize) -> Vec<u8> {
    let mut r = Reader::new(data);
    let mut w = Writer::with_capacity(data.len() * 2);
    let count = r.u32();
    w.u32(count);
    for _ in 0..count {
        let tag = r.u8();
        w.u8(tag);
        match tag {
            0 => {
                let width = r.i64();
                let height = r.i64();
                let turn = decode_turn(r.u8());
                let mirrored = r.bool();
                let has_crop = r.bool();
                let crop = if has_crop { Some(Rect::new(r.f64(), r.f64(), r.f64(), r.f64())) } else { None };
                let pixel_len = r.u32() as usize;
                let source = r.slice(pixel_len);
                if let Some(cut) = PhotoCut::new(width, height, turn, mirrored, crop) {
                    w.u8(1);
                    w.i64(cut.columns);
                    w.i64(cut.rows);
                    let fs = cut.full_size();
                    w.f64_bits(fs.width);
                    w.f64_bits(fs.height);
                    let t = cut.transform();
                    w.f64_bits(t.m11);
                    w.f64_bits(t.m12);
                    w.f64_bits(t.m21);
                    w.f64_bits(t.m22);
                    w.f64_bits(t.tx);
                    w.f64_bits(t.ty);
                    let fr = cut.frame();
                    w.f64_bits(fr.x);
                    w.f64_bits(fr.y);
                    w.f64_bits(fr.width);
                    w.f64_bits(fr.height);
                    if let Some(out) = cut.pixels_on(source, threads) {
                        w.u8(1);
                        w.u32(out.len() as u32);
                        w.raw(&out);
                    } else {
                        w.u8(0);
                    }
                } else {
                    w.u8(0);
                }
            }
            1 => {
                let sel = Rect::new(r.f64(), r.f64(), r.f64(), r.f64());
                let from = Size::new(r.f64(), r.f64());
                let to = Size::new(r.f64(), r.f64());
                if let Some(cropped) = PhotoCut::crop(sel, from, to) {
                    w.u8(1);
                    w.f64_bits(cropped.x);
                    w.f64_bits(cropped.y);
                    w.f64_bits(cropped.width);
                    w.f64_bits(cropped.height);
                } else {
                    w.u8(0);
                }
            }
            _ => panic!("unknown tag"),
        }
    }
    w.bytes
}

fn fingerprint(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325_u64, |h, &b| (h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3))
}

fn make_image(w: usize, h: usize) -> Vec<u8> {
    let total = w * h * 4;
    let mut out = vec![0_u8; total];
    for (i, b) in out.iter_mut().enumerate() {
        *b = ((i.wrapping_mul(31).wrapping_add(7)) & 0xFF) as u8;
    }
    out
}

fn bench(kind: &str, rounds: usize) {
    let (w, h, turn, mirrored, crop) = match kind {
        "cut_4k_none" => (3840_i64, 2160_i64, None, false, None),
        "cut_4k_right" => (3840, 2160, Some(Turn::Right), false, None),
        "cut_4k_left_mirror" => (3840, 2160, Some(Turn::Left), true, None),
        "cut_4k_down" => (3840, 2160, Some(Turn::Down), false, None),
        "cut_12mp_right_crop" => (4000, 3000, Some(Turn::Right), false, Some(Rect::new(300.0, 400.0, 2400.0, 3200.0))),
        _ => panic!("unknown bench"),
    };
    let source = make_image(w as usize, h as usize);
    let cut = PhotoCut::new(w, h, turn, mirrored, crop).unwrap();
    let mut acc: u64 = 0;
    let mut last = Vec::new();
    let start = Instant::now();
    for _ in 0..rounds {
        let out = cut.pixels(&source).unwrap();
        acc = acc.wrapping_add(u64::from(out[0]) ^ u64::from(out[out.len() - 1]));
        last = out;
    }
    let ms = start.elapsed().as_secs_f64() * 1000.0;
    acc ^= fingerprint(&last);
    println!("{ms:.3} {acc:016x}");
}

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let words: Vec<&str> = args.iter().map(String::as_str).collect();
    match words[..] {
        ["cases", input, output, threads] => {
            let threads = threads.parse()?;
            let data = read(input)?;
            let out = run_cases(&data, threads);
            write(output, out)?;
        }
        ["bench", kind, rounds] => {
            bench(kind, rounds.parse()?);
        }
        _ => return Err("usage: cases IN OUT THREADS | bench KIND ROUNDS".into()),
    }
    Ok(())
}
