#![forbid(unsafe_code)]

use telegram_media_checks::{
    Conversion, FrameFormat, FramePlan, MediaDecodePlane, PortableMediaTime, Size, StreamBudgetCore, SurfaceBudgetCore,
    accepts_audio_format, accepts_time, admits, valid_dimensions, valid_plane, valid_planes,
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

fn replay(data: &[u8]) -> Vec<u8> {
    let mut r = Reader::new(data);
    let mut w = Writer::with_capacity(data.len());
    let count = r.u32();
    w.u32(count);
    let mut planes = Vec::with_capacity(4);
    for _ in 0..count {
        let tag = r.u8();
        w.u8(tag);
        match tag {
            0 => w.bool(admits(r.bool(), r.i64(), r.i64(), r.i64(), r.i64())),
            1 => w.bool(accepts_time(r.i64(), r.i64())),
            2 => w.bool(valid_dimensions(r.i64(), r.i64())),
            3 => w.bool(valid_plane(r.i64(), r.i64(), r.i64(), r.i64(), r.i64(), r.i64())),
            4 => {
                let plane_count = usize::from(r.u8());
                planes.clear();
                for _ in 0..plane_count {
                    planes.push(MediaDecodePlane::new(r.i64(), r.i64(), r.i64(), r.i64(), r.i64()));
                }
                w.bool(valid_planes(&planes, r.i64(), r.i64(), r.bool(), r.i64(), r.i64()));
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
            8 => w.bool(accepts_audio_format(r.i32(), r.i32(), r.i32(), r.i32())),
            9 => {
                let mut budget = StreamBudgetCore::new(r.i64(), r.i64());
                let ops = r.u32();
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
                    match r.u8() {
                        0 => resident = r.i64(),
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
                            budget.materialize_working(u128::from(r.u64()));
                            w.i64(budget.reserved_bytes());
                        }
                        4 => {
                            budget.release_working(u128::from(r.u64()));
                            w.i64(budget.reserved_bytes());
                        }
                        5 => {
                            let id = u128::from(r.u64());
                            let b = r.i64();
                            w.bool(budget.reserve_allocation(id, b, || resident));
                            w.i64(budget.reserved_bytes());
                        }
                        6 => {
                            budget.release_allocation(u128::from(r.u64()));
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
                            budget.release_surface(u128::from(r.u64()), r.u32());
                            w.i64(budget.reserved_bytes());
                        }
                        9 => {
                            budget.release_owner(u128::from(r.u64()));
                            w.i64(budget.reserved_bytes());
                        }
                        _ => w.i64(budget.reserved_bytes()),
                    }
                }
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
