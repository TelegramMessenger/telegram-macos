#![forbid(unsafe_code)]

use std::error::Error;
use std::fs::{read, write};
use std::time::Instant;
use telegram_assistant_motion::{AIDuckBubblePhysics, AIFloatingPhysics, Layout, Point, Rect, Size, Vector};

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

    fn u64(&mut self, v: u64) {
        self.bytes.extend_from_slice(&v.to_le_bytes());
    }

    fn i64(&mut self, v: i64) {
        self.bytes.extend_from_slice(&v.to_le_bytes());
    }

    fn f64_bits(&mut self, v: f64) {
        self.u64(if v.is_nan() { 0x7ff8_0000_0000_0000 } else { v.to_bits() });
    }
}

fn dump_bubble(p: &AIDuckBubblePhysics, w: &mut Writer) {
    w.f64_bits(p.time);
    w.f64_bits(p.position.0);
    w.f64_bits(p.position.1);
    w.f64_bits(p.position.2);
    w.f64_bits(p.velocity.0);
    w.f64_bits(p.velocity.1);
    w.f64_bits(p.velocity.2);
    w.f64_bits(p.core_level);
    w.f64_bits(p.layout.bubble);
    w.f64_bits(p.layout.avatar);
    w.f64_bits(p.layout.core);
    w.bool(p.front);
    w.bool(p.is_calm());
    w.f64_bits(p.depth());
    w.f64_bits(p.scale());
    w.f64_bits(p.opacity());
    w.f64_bits(p.radius());
    w.u32(p.nodes.len() as u32);
    for n in &p.nodes {
        w.f64_bits(n.x);
        w.f64_bits(n.y);
    }
    w.u32(p.avatars.len() as u32);
    for a in &p.avatars {
        w.i64(a.id);
        w.f64_bits(a.position.x);
        w.f64_bits(a.position.y);
        w.f64_bits(a.velocity.dx);
        w.f64_bits(a.velocity.dy);
        w.f64_bits(a.angle);
        w.f64_bits(a.presence);
        w.bool(a.leaving);
    }
}

fn run_cases(data: &[u8]) -> Vec<u8> {
    let mut r = Reader::new(data);
    let mut w = Writer::with_capacity(data.len() * 2);
    let count = r.u32();
    w.u32(count);
    let mut members = Vec::with_capacity(16);
    for _ in 0..count {
        let tag = r.u8();
        w.u8(tag);
        match tag {
            0 => {
                let dcx = r.f64();
                let dcy = r.f64();
                let dr = r.f64();
                let bx = r.f64();
                let by = r.f64();
                let bw = r.f64();
                let bh = r.f64();
                let busy = r.bool();
                let mcount = usize::from(r.u8());
                members.clear();
                for _ in 0..mcount {
                    members.push(r.i64());
                }
                let mut p =
                    AIDuckBubblePhysics::new(Point::new(dcx, dcy), dr, &members, Rect::new(bx, by, bw, bh), busy);
                let ops = r.u32();
                for _ in 0..ops {
                    match r.u8() {
                        0 => p.advance(r.f64()),
                        1 => p.duck_center = Point::new(r.f64(), r.f64()),
                        2 => p.busy = r.bool(),
                        3 => {
                            let n = usize::from(r.u8());
                            members.clear();
                            for _ in 0..n {
                                members.push(r.i64());
                            }
                            p.set_members(&members);
                        }
                        4 => p.hide_core(),
                        5 => w.bool(p.contains(Point::new(r.f64(), r.f64()))),
                        _ => {}
                    }
                }
                dump_bubble(&p, &mut w);
            }
            1 => {
                let mut f = AIFloatingPhysics::new(Point::new(r.f64(), r.f64()));
                let ops = r.u32();
                for _ in 0..ops {
                    match r.u8() {
                        0 => f.begin_drag(),
                        1 => f.drag(Point::new(r.f64(), r.f64()), r.f64()),
                        2 => f.release(
                            Rect::new(r.f64(), r.f64(), r.f64(), r.f64()),
                            Size::new(r.f64(), r.f64()),
                            r.f64(),
                        ),
                        3 => f.settle(
                            Rect::new(r.f64(), r.f64(), r.f64(), r.f64()),
                            Size::new(r.f64(), r.f64()),
                            r.f64(),
                        ),
                        4 => f.jolt(Vector::new(r.f64(), r.f64())),
                        5 => w.bool(f.step(r.f64())),
                        _ => {}
                    }
                }
                w.f64_bits(f.position.x);
                w.f64_bits(f.position.y);
                w.f64_bits(f.velocity.dx);
                w.f64_bits(f.velocity.dy);
                if let Some(t) = f.target {
                    w.u8(1);
                    w.f64_bits(t.x);
                    w.f64_bits(t.y);
                } else {
                    w.u8(0);
                }
                w.f64_bits(f.stretch.dx);
                w.f64_bits(f.stretch.dy);
                w.bool(f.is_at_rest());
                let def = f.deformation();
                w.f64_bits(def.angle);
                w.f64_bits(def.along);
                w.f64_bits(def.across);
            }
            2 => {
                let id = r.i64();
                let cnt = r.u32() as usize;
                let core = r.bool();
                let pt = Point::new(r.f64(), r.f64());
                let bounds = Rect::new(r.f64(), r.f64(), r.f64(), r.f64());
                let size = Size::new(r.f64(), r.f64());
                let margin = r.f64();
                w.f64_bits(AIDuckBubblePhysics::phase(id));
                let layout = Layout::make(cnt, core);
                w.f64_bits(layout.bubble);
                w.f64_bits(layout.avatar);
                w.f64_bits(layout.core);
                let clamped = AIFloatingPhysics::clamp(pt, bounds, size, margin);
                w.f64_bits(clamped.x);
                w.f64_bits(clamped.y);
            }
            _ => panic!("unknown tag"),
        }
    }
    w.bytes
}

fn bench(kind: &str, rounds: usize) {
    let mut acc: u64 = 0;
    let start = Instant::now();
    match kind {
        "bubble_idle_4" => {
            let mut p = AIDuckBubblePhysics::new(
                Point::new(700.0, 400.0),
                26.0,
                &[1, 2, 3, 4],
                Rect::new(0.0, 0.0, 1512.0, 945.0),
                false,
            );
            for _ in 0..rounds {
                p.advance(1.0 / 120.0);
                acc ^= p.nodes[0].x.to_bits() ^ p.nodes[20].y.to_bits();
            }
            for n in &p.nodes {
                acc = acc.wrapping_add(n.x.to_bits() ^ n.y.to_bits());
            }
            for a in &p.avatars {
                acc = acc.wrapping_add(a.position.x.to_bits() ^ a.position.y.to_bits());
            }
        }
        "bubble_drag_8" => {
            let mut p = AIDuckBubblePhysics::new(
                Point::new(700.0, 400.0),
                26.0,
                &[1, 2, 3, 4, 5, 6, 7, 8],
                Rect::new(0.0, 0.0, 1512.0, 945.0),
                true,
            );
            for frame in 0..rounds {
                let t = frame as f64 * (1.0 / 60.0);
                p.duck_center = Point::new(750.0 + (t * 2.3).sin() * 400.0, 470.0 + (t * 1.7).cos() * 250.0);
                if frame % 300 == 150 {
                    p.set_members(&[2, 3, 4, 5, 6, 7, 8, 9]);
                } else if frame % 300 == 0 && frame > 0 {
                    p.set_members(&[1, 2, 3, 4, 5, 6, 7, 8]);
                }
                p.advance(1.0 / 60.0);
            }
            for n in &p.nodes {
                acc = acc.wrapping_add(n.x.to_bits() ^ n.y.to_bits());
            }
            for a in &p.avatars {
                acc = acc.wrapping_add(a.position.x.to_bits() ^ a.position.y.to_bits());
            }
        }
        "bubble_crowd_16" => {
            let ids: Vec<i64> = (1..=16).collect();
            let mut p = AIDuckBubblePhysics::new(
                Point::new(700.0, 400.0),
                26.0,
                &ids,
                Rect::new(0.0, 0.0, 1512.0, 945.0),
                true,
            );
            for frame in 0..rounds {
                let t = frame as f64 * (1.0 / 60.0);
                p.duck_center = Point::new(700.0 + (t * 1.5).sin() * 120.0, 400.0 + (t * 1.1).cos() * 80.0);
                p.advance(1.0 / 60.0);
            }
            for n in &p.nodes {
                acc = acc.wrapping_add(n.x.to_bits() ^ n.y.to_bits());
            }
            for a in &p.avatars {
                acc = acc.wrapping_add(a.position.x.to_bits() ^ a.position.y.to_bits());
            }
        }
        "floating_physics" => {
            let bounds = Rect::new(-1440.0, 0.0, 1440.0, 900.0);
            let size = Size::new(56.0, 56.0);
            let mut f = AIFloatingPhysics::new(Point::new(-700.0, 400.0));
            for i in 0..rounds {
                if i % 240 == 0 {
                    f.begin_drag();
                    f.drag(Point::new(-680.0 + (i % 500) as f64, 390.0), 0.05);
                    f.release(bounds, size, 16.0);
                    f.jolt(Vector::new(3.0, 7.0));
                }
                let moving = f.step(1.0 / 120.0);
                let def = f.deformation();
                acc = acc.wrapping_add(
                    u64::from(moving)
                        ^ f.position.x.to_bits()
                        ^ def.angle.to_bits()
                        ^ def.along.to_bits()
                        ^ def.across.to_bits(),
                );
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
