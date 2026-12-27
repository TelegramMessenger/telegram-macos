use std::env;
use std::fs;
use telegram_neural_motion::{
    ChatNeuralCloud, ChatNeuralFrame, ChatNeuralMask, NeuralMosaic, NeuralPixels, NeuralRaster, NeuralRasterOutput, Rect, Size,
};

struct Io {
    in_buf: Vec<u8>,
    in_pos: usize,
    out_buf: Vec<u8>,
}

impl Io {
    fn new(in_buf: Vec<u8>) -> Self {
        Self { in_buf, in_pos: 0, out_buf: Vec::with_capacity(1 << 20) }
    }
    fn has_more(&self) -> bool {
        self.in_pos < self.in_buf.len()
    }
    fn r_u8(&mut self) -> u8 {
        let v = self.in_buf[self.in_pos];
        self.in_pos += 1;
        v
    }
    fn r_bool(&mut self) -> bool {
        self.r_u8() != 0
    }
    fn r_u32(&mut self) -> u32 {
        let v = u32::from_le_bytes(self.in_buf[self.in_pos..self.in_pos + 4].try_into().unwrap());
        self.in_pos += 4;
        v
    }
    fn r_u64(&mut self) -> u64 {
        let v = u64::from_le_bytes(self.in_buf[self.in_pos..self.in_pos + 8].try_into().unwrap());
        self.in_pos += 8;
        v
    }
    fn r_f32(&mut self) -> f32 {
        f32::from_bits(self.r_u32())
    }
    fn r_f64(&mut self) -> f64 {
        f64::from_bits(self.r_u64())
    }
    fn r_vec2(&mut self) -> [f32; 2] {
        [self.r_f32(), self.r_f32()]
    }
    fn r_vec4(&mut self) -> [f32; 4] {
        [self.r_f32(), self.r_f32(), self.r_f32(), self.r_f32()]
    }
    fn r_vec4s(&mut self) -> Vec<[f32; 4]> {
        let n = self.r_u32() as usize;
        (0..n).map(|_| self.r_vec4()).collect()
    }
    fn r_bytes(&mut self) -> Vec<u8> {
        let n = self.r_u32() as usize;
        let out = self.in_buf[self.in_pos..self.in_pos + n].to_vec();
        self.in_pos += n;
        out
    }
    fn r_frame(&mut self) -> ChatNeuralFrame {
        ChatNeuralFrame {
            particles: self.r_vec4s(),
            segments: self.r_vec4s(),
            segment_info: self.r_vec4s(),
            rings: self.r_vec4s(),
            ring_info: self.r_vec4s(),
            core: self.r_vec4(),
            disk: self.r_vec4(),
            mark: self.r_vec4(),
            flare: self.r_vec4(),
            glints: self.r_vec4s(),
            glint_info: self.r_vec4s(),
            sprites: self.r_vec4s(),
            bound: self.r_f32(),
        }
    }

    fn w_u8(&mut self, v: u8) {
        self.out_buf.push(v);
    }
    fn w_bool(&mut self, v: bool) {
        self.out_buf.push(u8::from(v));
    }
    fn w_u32(&mut self, v: u32) {
        self.out_buf.extend_from_slice(&v.to_le_bytes());
    }
    fn w_i32(&mut self, v: i32) {
        self.w_u32(v as u32);
    }
    fn w_u64(&mut self, v: u64) {
        self.out_buf.extend_from_slice(&v.to_le_bytes());
    }
    fn w_f32(&mut self, v: f32) {
        self.w_u32(v.to_bits());
    }
    fn w_f64(&mut self, v: f64) {
        self.w_u64(v.to_bits());
    }
    fn w_vec2(&mut self, v: [f32; 2]) {
        self.w_f32(v[0]);
        self.w_f32(v[1]);
    }
    fn w_vec4(&mut self, v: [f32; 4]) {
        self.w_f32(v[0]);
        self.w_f32(v[1]);
        self.w_f32(v[2]);
        self.w_f32(v[3]);
    }
    fn w_vec4s(&mut self, arr: &[[f32; 4]]) {
        self.w_u32(arr.len() as u32);
        for &item in arr {
            self.w_vec4(item);
        }
    }
    fn w_frame(&mut self, f: &ChatNeuralFrame) {
        self.w_vec4s(&f.particles);
        self.w_vec4s(&f.segments);
        self.w_vec4s(&f.segment_info);
        self.w_vec4s(&f.rings);
        self.w_vec4s(&f.ring_info);
        self.w_vec4(f.core);
        self.w_vec4(f.disk);
        self.w_vec4(f.mark);
        self.w_vec4(f.flare);
        self.w_vec4s(&f.glints);
        self.w_vec4s(&f.glint_info);
        self.w_vec4s(&f.sprites);
        self.w_f32(f.bound);
    }
    fn w_pixels(&mut self, p: Option<&NeuralPixels>) {
        let Some(p) = p else {
            self.w_u8(0);
            return;
        };
        self.w_u8(1);
        self.w_u32(p.width as u32);
        self.w_u32(p.height as u32);
        self.w_u32(p.bytes.len() as u32);
        self.out_buf.extend_from_slice(&p.bytes);
    }
    fn w_raster_out(&mut self, o: &NeuralRasterOutput) {
        self.w_bool(o.uses_srgb);
        self.w_f64(o.rect.x);
        self.w_f64(o.rect.y);
        self.w_f64(o.rect.width);
        self.w_f64(o.rect.height);
        self.w_pixels(o.pixels.as_ref());
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    let mut io = Io::new(fs::read(&args[1]).unwrap());
    let mut raster = NeuralRaster::new();
    let mut mosaic = NeuralMosaic::new();
    let mut masks: Vec<Option<ChatNeuralMask>> = Vec::new();
    let mut frames: Vec<ChatNeuralFrame> = Vec::new();

    while io.has_more() {
        let op = io.r_u8();
        match op {
            1 => {
                let seed = io.r_u64();
                let mut cloud = ChatNeuralCloud::new(seed);
                cloud.quiet = io.r_bool();
                let has_side = io.r_bool();
                let side_v = io.r_f32();
                if has_side {
                    cloud.side = Some(side_v);
                }
                let has_reach = io.r_bool();
                let reach_v = io.r_f32();
                if has_reach {
                    cloud.reach = Some(reach_v);
                }
                let has_anchor = io.r_bool();
                let anchor_v = io.r_vec2();
                if has_anchor {
                    cloud.anchor = Some(anchor_v);
                }
                let size = Size::new(io.r_f64(), io.r_f64());
                let n_events = io.r_u32() as usize;
                for _ in 0..n_events {
                    let ev = io.r_u8();
                    match ev {
                        1 => {
                            let t = io.r_f64();
                            let emit_frame = io.r_bool();
                            let save_frame = io.r_bool();
                            cloud.step(t, size);
                            io.w_i32(cloud.bursts() as i32);
                            io.w_i32(cloud.tears() as i32);
                            io.w_i32(cloud.landings() as i32);
                            io.w_bool(cloud.engaged());
                            io.w_bool(cloud.resting());
                            if emit_frame || save_frame {
                                let f = cloud.frame(t, size);
                                if emit_frame {
                                    io.w_frame(&f);
                                }
                                if save_frame {
                                    frames.push(f);
                                }
                            }
                        }
                        2 => {
                            let t = io.r_f64();
                            cloud.excite(t);
                        }
                        3 => {
                            let p = io.r_vec2();
                            let t = io.r_f64();
                            io.w_bool(cloud.grab(p, t, size));
                        }
                        4 => {
                            let p = io.r_vec2();
                            if let Some(res) = cloud.drag(p, size) {
                                io.w_bool(true);
                                io.w_f32(res);
                            } else {
                                io.w_bool(false);
                            }
                        }
                        5 => {
                            let t = io.r_f64();
                            cloud.release(t);
                        }
                        6 => cloud.calm(),
                        7 => {
                            let t = io.r_f64();
                            let r = io.r_f32();
                            cloud.begin_morph(t, r);
                        }
                        8 => {
                            let t = io.r_f64();
                            let sw = io.r_f64();
                            let sh = io.r_f64();
                            let custom = Size::new(sw, sh);
                            cloud.step(t, custom);
                            io.w_i32(cloud.bursts() as i32);
                            io.w_i32(cloud.tears() as i32);
                            io.w_i32(cloud.landings() as i32);
                            io.w_bool(cloud.engaged());
                            io.w_bool(cloud.resting());
                            let f = cloud.frame(t, custom);
                            io.w_frame(&f);
                        }
                        _ => panic!("unknown cloud ev {ev}"),
                    }
                }
            }
            2 => {
                let w = io.r_u32() as i32;
                let h = io.r_u32() as i32;
                let bytes = io.r_bytes();
                let mask = if w >= 0 && h >= 0 { ChatNeuralMask::new(w as usize, h as usize, bytes) } else { None };
                io.w_bool(mask.is_some());
                let n_pts = io.r_u32() as usize;
                for _ in 0..n_pts {
                    let x = io.r_f32();
                    let y = io.r_f32();
                    if let Some(m) = &mask {
                        io.w_f32(m.sample(x, y));
                    }
                }
                masks.push(mask);
            }
            3 => {
                let w = io.r_u32() as i32;
                let h = io.r_u32() as i32;
                let bytes = io.r_bytes();
                let rect = Rect::new(io.r_f64(), io.r_f64(), io.r_f64(), io.r_f64());
                let cw = io.r_u32() as i32;
                let ch = io.r_u32() as i32;
                let mask = if w >= 0 && h >= 0 && cw >= 0 && ch >= 0 {
                    ChatNeuralMask::from_coverage(&bytes, w as usize, h as usize, rect, cw as usize, ch as usize)
                } else {
                    None
                };
                io.w_bool(mask.is_some());
                if let Some(m) = &mask {
                    for y in 0..m.height() {
                        for x in 0..m.width() {
                            io.w_f32(m.sample(x as f32 + 0.5, y as f32 + 0.5));
                        }
                    }
                }
                masks.push(mask);
            }
            4 => {
                let use_saved = io.r_bool();
                let frame = if use_saved { frames[io.r_u32() as usize].clone() } else { io.r_frame() };
                let comp = io.r_vec4();
                let srgb = io.r_vec4();
                let size = Size::new(io.r_f64(), io.r_f64());
                let scale = io.r_f64();
                let mask_idx = io.r_u32() as i32;
                let mask = if mask_idx >= 0 { masks[mask_idx as usize].as_ref() } else { None };
                let out = raster.render(&frame, comp, srgb, size, scale, mask);
                io.w_raster_out(&out);
            }
            5 => {
                let n = io.r_u32() as usize;
                for _ in 0..n {
                    let e0 = io.r_f32();
                    let e1 = io.r_f32();
                    let x = io.r_f32();
                    io.w_f32(NeuralMosaic::smoothstep(e0, e1, x));
                }
            }
            6 => {
                let size = Size::new(io.r_f64(), io.r_f64());
                let radius = io.r_f32();
                let cell = io.r_f32();
                let homes = NeuralMosaic::homes(size, radius, cell);
                io.w_u32(homes.len() as u32);
                for h in homes {
                    io.w_vec2(h);
                }
            }
            7 => {
                if io.r_bool() {
                    let w = io.r_u32() as i32;
                    let h = io.r_u32() as i32;
                    let bytes = io.r_bytes();
                    let src = if w >= 0 && h >= 0 { NeuralPixels::new(bytes, w as usize, h as usize) } else { None };
                    mosaic.set_source(src);
                } else {
                    mosaic.set_source(None);
                }
            }
            8 => {
                let use_saved = io.r_bool();
                let frame = if use_saved { frames[io.r_u32() as usize].clone() } else { io.r_frame() };
                let n_homes = io.r_u32() as usize;
                let homes: Vec<[f32; 2]> = (0..n_homes).map(|_| io.r_vec2()).collect();
                let time = io.r_f32();
                let settling = io.r_f32();
                let center = io.r_vec2();
                let radius = io.r_f32();
                let cell = io.r_f32();
                let size = Size::new(io.r_f64(), io.r_f64());
                let scale = io.r_f64();
                let out = mosaic.render(&frame, &homes, time, settling, center, radius, cell, size, scale);
                io.w_pixels(out.as_ref());
            }
            9 => {
                frames.clear();
            }
            10 => {
                let mut m = NeuralMosaic::new();
                let mut r = NeuralRaster::new();
                let big_src = NeuralPixels::new(vec![128; 16], 2, 2);
                m.set_source(big_src);
                assert!(NeuralPixels::new(vec![], usize::MAX, usize::MAX).is_none());
                assert!(NeuralPixels::new(vec![0; 4], 0, 1).is_none());
                assert!(ChatNeuralMask::new(usize::MAX, usize::MAX, vec![]).is_none());
                assert!(ChatNeuralMask::from_coverage(&[1], 1, 1, Rect::new(f64::NAN, f64::INFINITY, f64::INFINITY, 1.0), 4, 4).is_some());
                assert!(ChatNeuralMask::from_coverage(&[1], 1, 1, Rect::new(0.0, 0.0, 1.0, 1.0), usize::MAX, 2).is_none());
                let _ = NeuralMosaic::homes(Size::new(f64::INFINITY, f64::NAN), f32::INFINITY, 1e-30);
                let _ = NeuralMosaic::homes(Size::new(100.0, 100.0), f32::MAX, 1e-30);
                let mut wild = ChatNeuralFrame::new();
                wild.core = [f32::NAN, f32::INFINITY, f32::MAX, f32::INFINITY];
                wild.particles = vec![[f32::INFINITY, f32::NEG_INFINITY, f32::MAX, f32::NAN], [1e30, -1e30, 1e20, 1e20]];
                wild.segments = vec![[f32::NAN, 0.0, f32::INFINITY, -1e30]];
                wild.segment_info = vec![[1e30, 1e20, 0.0, f32::NAN]];
                wild.rings = vec![[f32::INFINITY, f32::NAN, 1e30, 1e30]];
                wild.ring_info = vec![[f32::NAN, f32::INFINITY, -1.0, 0.0]];
                wild.glints = vec![[1e30, -1e30, f32::INFINITY, f32::NAN]];
                wild.glint_info = vec![[f32::NAN, f32::INFINITY, 0.0, 0.0]];
                wild.sprites = vec![[f32::NAN, f32::INFINITY, 1e30, 1e30], [f32::INFINITY, 0.0, 1e30, 2.0]];
                wild.bound = f32::INFINITY;
                let _ = r.render(&wild, [f32::NAN, f32::INFINITY, -1e30, 1e30], [1.0; 4], Size::new(16.0, 16.0), 2.0, None);
                wild.disk = [f32::NAN, f32::INFINITY, 1e30, 1.0];
                wild.flare = [f32::INFINITY, f32::NAN, -f32::INFINITY, f32::INFINITY];
                wild.mark = [f32::NAN, 0.0, 0.0, 0.0];
                let _ = r.render(&wild, [1.0; 4], [1.0; 4], Size::new(16.0, 16.0), 2.0, None);
                let _ = r.render(&wild, [1.0; 4], [1.0; 4], Size::new(f64::INFINITY, 10.0), 1.0, None);
                let _ = r.render(&wild, [1.0; 4], [1.0; 4], Size::new(10.0, 10.0), 0.0, None);
                let _ = r.render(&wild, [1.0; 4], [1.0; 4], Size::new(10.0, 10.0), f64::NAN, None);
                let _ = r.render(&wild, [1.0; 4], [1.0; 4], Size::new(10.0, 10.0), f64::INFINITY, None);
                let _ = r.render(&wild, [1.0; 4], [1.0; 4], Size::new(10.0, 10.0), -2.0, None);
                let _ = m.render(
                    &wild,
                    &[[f32::NAN, f32::INFINITY]],
                    f32::NAN,
                    f32::INFINITY,
                    [f32::NAN, 0.0],
                    f32::INFINITY,
                    1e-30,
                    Size::new(16.0, 16.0),
                    2.0,
                );
                let _ = m.render(&wild, &[[0.0, 0.0]], -5.0, 1.0, [8.0, 8.0], 6.0, 2.0, Size::new(-100.0, -100.0), 1.0);
                let _ = m.render(&wild, &[[0.0, 0.0]], 1.0, 1.0, [8.0, 8.0], 6.0, 2.0, Size::new(f64::INFINITY, 10.0), 1.0);
                let _ = m.render(&wild, &[[0.0, 0.0]], 1.0, 1.0, [8.0, 8.0], 6.0, 2.0, Size::new(10.0, 10.0), 0.0);
                let _ = m.render(&wild, &[[0.0, 0.0]], 1.0, 1.0, [8.0, 8.0], 6.0, 2.0, Size::new(10.0, 10.0), f64::NAN);
                let mut c = ChatNeuralCloud::new(7);
                c.excite(0.0);
                c.step(0.0, Size::new(100.0, 100.0));
                c.step(0.3, Size::new(100.0, 100.0));
                let _ = c.frame(f64::NAN, Size::new(100.0, 100.0));
                let _ = c.frame(f64::INFINITY, Size::new(100.0, 100.0));
                let _ = c.frame(f64::NEG_INFINITY, Size::new(100.0, 100.0));
                let _ = c.frame(-1e20, Size::new(100.0, 100.0));
                let _ = c.frame(1e25, Size::new(100.0, 100.0));
                c.side = Some(f32::NAN);
                c.reach = Some(0.0);
                c.anchor = Some([f32::INFINITY, f32::NEG_INFINITY]);
                c.step(f64::NAN, Size::new(f64::NAN, f64::INFINITY));
                c.step(f64::INFINITY, Size::new(-10.0, 0.0));
                let _ = c.grab([f32::NAN, f32::INFINITY], f64::NAN, Size::new(100.0, 100.0));
                let _ = c.drag([f32::INFINITY, f32::NEG_INFINITY], Size::new(0.0, 0.0));
                c.begin_morph(f64::NAN, 0.0);
                let _ = c.frame(f64::NAN, Size::new(0.0, 0.0));
                io.w_u8(1);
            }
            _ => panic!("unknown op {op}"),
        }
    }

    fs::write(&args[2], &io.out_buf).unwrap();
}
