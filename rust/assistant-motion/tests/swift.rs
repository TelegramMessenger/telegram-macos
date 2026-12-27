#![forbid(unsafe_code)]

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

fn replay(data: &[u8]) -> Vec<u8> {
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
                let mut p = AIDuckBubblePhysics::new(
                    Point::new(dcx, dcy),
                    dr,
                    &members,
                    Rect::new(bx, by, bw, bh),
                    busy,
                );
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

const EXACT_BITS: bool = cfg!(all(target_vendor = "apple", target_arch = "aarch64", not(debug_assertions)));
const APPLE_ARM64: bool = cfg!(all(target_vendor = "apple", target_arch = "aarch64"));

fn assert_f64_near(a: f64, b: f64, context: &str) {
    let ua = a.to_bits();
    let ub = b.to_bits();
    if ua == ub {
        return;
    }
    if a.is_nan() && b.is_nan() {
        return;
    }
    if APPLE_ARM64 {
        let same_sign = (ua >> 63) == (ub >> 63);
        assert!(same_sign && ua.abs_diff(ub) <= 4, "{context}: {a} ({ua:016x}) vs {b} ({ub:016x})");
    } else {
        let tol = 1e-9 * (1.0 + a.abs().max(b.abs()));
        assert!((a - b).abs() <= tol, "{context}: {a} vs {b}");
    }
}

fn verify_lockstep(cases: &[u8], actual: &[u8], expected: &[u8]) {
    let mut rc = Reader::new(cases);
    let mut ra = Reader::new(actual);
    let mut re = Reader::new(expected);
    let count = rc.u32();
    assert_eq!(ra.u32(), count);
    assert_eq!(re.u32(), count);
    for idx in 0..count {
        let tag = rc.u8();
        assert_eq!(ra.u8(), tag, "case {idx} tag");
        assert_eq!(re.u8(), tag, "case {idx} tag");
        match tag {
            0 => {
                for _ in 0..7 {
                    let _ = rc.f64();
                }
                let _ = rc.bool();
                let mcount = usize::from(rc.u8());
                for _ in 0..mcount {
                    let _ = rc.i64();
                }
                let ops = rc.u32();
                for op_idx in 0..ops {
                    match rc.u8() {
                        0 => {
                            let _ = rc.f64();
                        }
                        1 => {
                            let _ = rc.f64();
                            let _ = rc.f64();
                        }
                        2 => {
                            let _ = rc.bool();
                        }
                        3 => {
                            let n = usize::from(rc.u8());
                            for _ in 0..n {
                                let _ = rc.i64();
                            }
                        }
                        4 => {}
                        5 => {
                            let _ = rc.f64();
                            let _ = rc.f64();
                            assert_eq!(ra.u8(), re.u8(), "case {idx} op {op_idx} contains");
                        }
                        _ => {}
                    }
                }
                for k in 0..11 {
                    assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} hdr[{k}]"));
                }
                assert_eq!(ra.u8(), re.u8(), "case {idx} front");
                assert_eq!(ra.u8(), re.u8(), "case {idx} calm");
                for k in 0..4 {
                    assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} metric[{k}]"));
                }
                let nn = re.u32();
                assert_eq!(ra.u32(), nn, "case {idx} nodes.len");
                for k in 0..nn {
                    assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} node[{k}].x"));
                    assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} node[{k}].y"));
                }
                let na = re.u32();
                assert_eq!(ra.u32(), na, "case {idx} avatars.len");
                for k in 0..na {
                    assert_eq!(ra.i64(), re.i64(), "case {idx} avatar[{k}].id");
                    for f in 0..6 {
                        assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} avatar[{k}].f[{f}]"));
                    }
                    assert_eq!(ra.u8(), re.u8(), "case {idx} avatar[{k}].leaving");
                }
            }
            1 => {
                let _ = rc.f64();
                let _ = rc.f64();
                let ops = rc.u32();
                for op_idx in 0..ops {
                    match rc.u8() {
                        0 => {}
                        1 => {
                            for _ in 0..3 {
                                let _ = rc.f64();
                            }
                        }
                        2 | 3 => {
                            for _ in 0..7 {
                                let _ = rc.f64();
                            }
                        }
                        4 => {
                            let _ = rc.f64();
                            let _ = rc.f64();
                        }
                        5 => {
                            let _ = rc.f64();
                            assert_eq!(ra.u8(), re.u8(), "case {idx} op {op_idx} step");
                        }
                        _ => {}
                    }
                }
                for k in 0..4 {
                    assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} float[{k}]"));
                }
                let has_target = re.u8();
                assert_eq!(ra.u8(), has_target, "case {idx} has_target");
                if has_target != 0 {
                    assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} target.x"));
                    assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} target.y"));
                }
                assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} stretch.dx"));
                assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} stretch.dy"));
                assert_eq!(ra.u8(), re.u8(), "case {idx} is_at_rest");
                for k in 0..3 {
                    assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} def[{k}]"));
                }
            }
            2 => {
                let _ = rc.i64();
                let _ = rc.u32();
                let _ = rc.bool();
                for _ in 0..9 {
                    let _ = rc.f64();
                }
                for k in 0..6 {
                    assert_f64_near(ra.f64(), re.f64(), &format!("case {idx} pure[{k}]"));
                }
            }
            _ => panic!("unknown tag"),
        }
    }
    assert_eq!(ra.pos, actual.len());
    assert_eq!(re.pos, expected.len());
}

#[test]
fn matches_recorded_swift_answers() {
    let cases = include_bytes!("swift_cases.bin");
    let expected = include_bytes!("swift_answers.bin");
    let actual = replay(cases);
    assert_eq!(actual.len(), expected.len());
    if EXACT_BITS {
        assert_eq!(actual.as_slice(), expected.as_slice());
    } else {
        verify_lockstep(cases, &actual, expected);
    }
}
