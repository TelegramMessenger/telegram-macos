#![forbid(unsafe_code)]

use std::error::Error;
use std::fs::{read, write};
use std::time::Instant;
use telegram_media_checks::{
    Conversion, FrameFormat, FramePlan, MediaDecodePlane, PortableMediaTime, Size, StreamBudgetCore, SurfaceBudget,
    SurfaceBudgetCore, accepts_audio_format, accepts_time, admits, valid_dimensions, valid_plane, valid_planes,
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

    fn f64(&mut self) -> f64 {
        f64::from_bits(self.u64())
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

    fn bool(&mut self, v: bool) {
        self.bytes.push(u8::from(v));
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

    fn f64_bits(&mut self, v: f64) {
        if v.is_nan() {
            self.u64(0x7ff8_0000_0000_0000);
        } else {
            self.u64(v.to_bits());
        }
    }

    fn write_time(&mut self, t: PortableMediaTime) {
        self.bool(t.is_valid());
        self.bool(t.is_numeric());
        self.i64(t.value());
        self.i32(t.timescale());
        self.f64_bits(t.seconds());
    }
}

fn read_time(r: &mut Reader<'_>) -> PortableMediaTime {
    match r.u8() {
        0 => PortableMediaTime::from_ticks(r.i64(), r.i32()),
        1 => PortableMediaTime::from_seconds(r.f64(), r.i32()),
        2 => PortableMediaTime::ZERO,
        3 => PortableMediaTime::INVALID,
        _ => PortableMediaTime::POSITIVE_INFINITY,
    }
}

fn run_cases(data: &[u8]) -> Vec<u8> {
    let mut r = Reader::new(data);
    let mut w = Writer::with_capacity(data.len());
    let count = r.u32();
    w.u32(count);
    let mut planes = Vec::with_capacity(4);
    for _ in 0..count {
        let tag = r.u8();
        w.u8(tag);
        match tag {
            0 => {
                let audio = r.bool();
                let streams = r.i64();
                let audio_streams = r.i64();
                let maximum = r.i64();
                let reserved = r.i64();
                w.bool(admits(audio, streams, audio_streams, maximum, reserved));
            }
            1 => {
                let value = r.i64();
                let timescale = r.i64();
                w.bool(accepts_time(value, timescale));
            }
            2 => {
                let width = r.i64();
                let height = r.i64();
                w.bool(valid_dimensions(width, height));
            }
            3 => {
                let width = r.i64();
                let height = r.i64();
                let bpr = r.i64();
                let bpe = r.i64();
                let offset = r.i64();
                let alloc = r.i64();
                w.bool(valid_plane(width, height, bpr, bpe, offset, alloc));
            }
            4 => {
                let plane_count = usize::from(r.u8());
                planes.clear();
                for _ in 0..plane_count {
                    planes.push(MediaDecodePlane::new(r.i64(), r.i64(), r.i64(), r.i64(), r.i64()));
                }
                let width = r.i64();
                let height = r.i64();
                let alpha = r.bool();
                let bps = r.i64();
                let alloc = r.i64();
                w.bool(valid_planes(&planes, width, height, alpha, bps, alloc));
            }
            5 => {
                let width = r.i64();
                let height = r.i64();
                let ow = r.f64();
                let oh = r.f64();
                let format = match r.u8() {
                    0 => FrameFormat::Bgra,
                    1 => FrameFormat::VideoRangeNV12,
                    _ => FrameFormat::Other,
                };
                let a = r.f64();
                let b = r.f64();
                let c = r.f64();
                let d = r.f64();
                if let Some(plan) = FramePlan::new(width, height, Size::new(ow, oh), format, a, b, c, d) {
                    w.u8(1);
                    match plan.conversion {
                        Conversion::Bgra => {
                            w.u8(0);
                            w.u8(0);
                            w.u8(0);
                        }
                        Conversion::Transfer => {
                            w.u8(1);
                            w.u8(0);
                            w.u8(0);
                        }
                        Conversion::OrientedNV12 { rotated, resample } => {
                            w.u8(2);
                            w.bool(rotated);
                            w.bool(resample);
                        }
                    }
                    w.f64_bits(plan.transfer_size.width);
                    w.f64_bits(plan.transfer_size.height);
                } else {
                    w.u8(0);
                }
            }
            6 => {
                let bw = r.f64();
                let bh = r.f64();
                let mw = r.f64();
                let mh = r.f64();
                if let Some((scale, size)) = FramePlan::fit(Size::new(bw, bh), Size::new(mw, mh)) {
                    w.u8(1);
                    w.f64_bits(scale);
                    w.f64_bits(size.width);
                    w.f64_bits(size.height);
                } else {
                    w.u8(0);
                }
            }
            7 => {
                let left = read_time(&mut r);
                let right = read_time(&mut r);
                let target_scale = r.i32();
                w.write_time(left);
                w.write_time(right);
                w.i64(left.rounded_up(target_scale));
                w.bool(left < right);
                w.bool(left == right);
                w.write_time(left + right);
                if right.is_numeric() && right.value() == i64::MIN {
                    let _ = left - right;
                    w.u8(0);
                } else {
                    w.u8(1);
                    w.write_time(left - right);
                }
            }
            8 => {
                let sr = r.i32();
                let ch = r.i32();
                let esr = r.i32();
                let ech = r.i32();
                w.bool(accepts_audio_format(sr, ch, esr, ech));
            }
            9 => {
                let maximum = r.i64();
                let reserved = r.i64();
                let ops = r.u32();
                let mut budget = StreamBudgetCore::new(maximum, reserved);
                for _ in 0..ops {
                    let op = r.u8();
                    let audio = r.bool();
                    if op == 0 {
                        w.bool(budget.reserve(audio));
                    } else {
                        budget.release(audio);
                    }
                }
            }
            10 => {
                let max_bytes = r.i64();
                let max_surface = r.i64();
                let max_per_owner = r.i64();
                let max_resident = r.i64();
                let mut resident = r.i64();
                let ops = r.u32();
                let mut budget = SurfaceBudgetCore::new(max_bytes, max_surface, max_per_owner, max_resident, resident);
                for _ in 0..ops {
                    let op = r.u8();
                    match op {
                        0 => {
                            resident = r.i64();
                        }
                        1 => {
                            let id = u128::from(r.u64());
                            let b = r.i64();
                            let h = r.i64();
                            w.bool(budget.reserve_working(id, b, h, || resident));
                            w.i64(budget.reserved_bytes());
                        }
                        2 => {
                            let id = u128::from(r.u64());
                            let b = r.i64();
                            let has_h = r.bool();
                            let h = r.i64();
                            w.bool(budget.resize_working(id, b, has_h.then_some(h), || resident).0);
                            w.i64(budget.reserved_bytes());
                        }
                        3 => {
                            let id = u128::from(r.u64());
                            budget.materialize_working(id);
                            w.i64(budget.reserved_bytes());
                        }
                        4 => {
                            let id = u128::from(r.u64());
                            budget.release_working(id);
                            w.i64(budget.reserved_bytes());
                        }
                        5 => {
                            let id = u128::from(r.u64());
                            let b = r.i64();
                            w.bool(budget.reserve_allocation(id, b, || resident));
                            w.i64(budget.reserved_bytes());
                        }
                        6 => {
                            let id = u128::from(r.u64());
                            budget.release_allocation(id);
                            w.i64(budget.reserved_bytes());
                        }
                        7 => {
                            let id = u128::from(r.u64());
                            let surface = r.u32();
                            let b = r.i64();
                            w.bool(budget.reserve(id, surface, b, || resident).0);
                            w.i64(budget.reserved_bytes());
                        }
                        8 => {
                            let id = u128::from(r.u64());
                            let surface = r.u32();
                            budget.release_surface(id, surface);
                            w.i64(budget.reserved_bytes());
                        }
                        9 => {
                            let id = u128::from(r.u64());
                            budget.release_owner(id);
                            w.i64(budget.reserved_bytes());
                        }
                        _ => {
                            w.i64(budget.reserved_bytes());
                        }
                    }
                }
            }
            _ => panic!("unknown tag"),
        }
    }
    w.bytes
}

fn bench(kind: &str, rounds: usize) {
    let start = Instant::now();
    let mut acc: u64 = 0;
    match kind {
        "planes" => {
            let planes = [
                MediaDecodePlane::new(1920, 1080, 1920, 1, 0),
                MediaDecodePlane::new(960, 540, 1920, 2, 1920 * 1080),
                MediaDecodePlane::new(1920, 1080, 1920, 1, 1920 * 1080 + 1920 * 540),
            ];
            for i in 0..rounds {
                let alloc = 1920 * 1080 * 3 + (i as i64 & 1023);
                if valid_planes(&planes, 1920, 1080, true, 1, alloc) {
                    acc = acc.wrapping_add(1);
                }
            }
        }
        "time" => {
            let scales = [24_i32, 30, 600, 44100, 48000, 90000, 1_000_000, 1_000_000_007];
            for i in 0..rounds {
                let s1 = scales[i & 7];
                let s2 = scales[(i >> 3) & 7];
                let a = PortableMediaTime::from_ticks(i as i64 * 1001 - 500_000, s1);
                let b = PortableMediaTime::from_ticks((i as i64 * 37) % 100_000, s2);
                let sum = a + b;
                let diff = a - b;
                let ru = sum.rounded_up(s2);
                acc = acc.wrapping_add(ru as u64 ^ u64::from(a < b) ^ diff.value() as u64);
            }
        }
        "budget" => {
            let mut budget =
                SurfaceBudgetCore::new(432 * 1024 * 1024, 128 * 1024 * 1024, 64, 448 * 1024 * 1024, 30 * 1024 * 1024);
            let resident = 30 * 1024 * 1024_i64;
            for r in 0..rounds {
                let base = (r as u128) << 8;
                for owner_i in 0..32_u128 {
                    let owner = base + owner_i + 1;
                    if budget.reserve_working(owner, 4 * 1024 * 1024, 0, || resident) {
                        let _ = budget.resize_working(owner, 6 * 1024 * 1024, Some(9 * 1024 * 1024), || resident);
                        budget.materialize_working(owner);
                        for s in 1..=8_u32 {
                            if budget.reserve_allocation(owner, 1_500_000, || resident) {
                                let _ = budget.reserve(owner, s, 1_500_000, || resident);
                            }
                        }
                    }
                }
                acc = acc.wrapping_add(budget.reserved_bytes() as u64);
                for owner_i in 0..32_u128 {
                    let owner = base + owner_i + 1;
                    for s in 1..=8_u32 {
                        budget.release_surface(owner, s);
                    }
                    budget.release_owner(owner);
                    budget.release_working(owner);
                }
            }
        }
        "budget_locked" => {
            let budget =
                SurfaceBudget::new(432 * 1024 * 1024, 128 * 1024 * 1024, 64, 448 * 1024 * 1024, || 30 * 1024 * 1024);
            for r in 0..rounds {
                let base = (r as u128) << 8;
                for owner_i in 0..32_u128 {
                    let owner = base + owner_i + 1;
                    if budget.reserve_working(owner, 4 * 1024 * 1024, 0) {
                        let _ = budget.resize_working(owner, 6 * 1024 * 1024, Some(9 * 1024 * 1024));
                        budget.materialize_working(owner);
                        for s in 1..=8_u32 {
                            if budget.reserve_allocation(owner, 1_500_000) {
                                let _ = budget.reserve(owner, s, 1_500_000);
                            }
                        }
                    }
                }
                acc = acc.wrapping_add(budget.reserved_bytes() as u64);
                for owner_i in 0..32_u128 {
                    let owner = base + owner_i + 1;
                    for s in 1..=8_u32 {
                        budget.release_surface(owner, s);
                    }
                    budget.release_owner(owner);
                    budget.release_working(owner);
                }
            }
        }
        "fit" => {
            for i in 0..rounds {
                let bw = 320.0 + ((i * 17) % 7800) as f64;
                let bh = 240.0 + ((i * 29) % 4100) as f64;
                let mw = 128.0 + ((i * 13) % 2048) as f64;
                let mh = 128.0 + ((i * 19) % 2048) as f64;
                if let Some((s, sz)) = FramePlan::fit(Size::new(bw, bh), Size::new(mw, mh)) {
                    acc = acc.wrapping_add(s.to_bits() ^ sz.width.to_bits() ^ sz.height.to_bits());
                }
            }
        }
        _ => panic!("unknown bench"),
    }
    let ms = start.elapsed().as_secs_f64() * 1000.0;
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
