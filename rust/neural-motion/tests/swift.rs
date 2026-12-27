use telegram_neural_motion::{
    ChatNeuralCloud, ChatNeuralFrame, ChatNeuralMask, NeuralMosaic, NeuralPixels, NeuralRaster, NeuralRasterOutput, Rect, Size,
};

fn fnv_init() -> u64 {
    0xcbf2_9ce4_8422_2325
}

fn fnv_byte(h: &mut u64, b: u8) {
    *h = (*h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3);
}

fn fnv_u32(h: &mut u64, v: u32) {
    for b in v.to_le_bytes() {
        fnv_byte(h, b);
    }
}

fn fnv_bytes(bytes: &[u8]) -> u64 {
    let mut h = fnv_init();
    for &b in bytes {
        fnv_byte(&mut h, b);
    }
    h
}

fn fnv_vec2s(arr: &[[f32; 2]]) -> u64 {
    let mut h = fnv_init();
    fnv_u32(&mut h, arr.len() as u32);
    for v in arr {
        fnv_u32(&mut h, v[0].to_bits());
        fnv_u32(&mut h, v[1].to_bits());
    }
    h
}

fn hash_frame(f: &ChatNeuralFrame) -> u64 {
    let mut h = fnv_init();
    for arr in [&f.particles, &f.segments, &f.segment_info, &f.rings, &f.ring_info, &f.glints, &f.glint_info, &f.sprites] {
        fnv_u32(&mut h, arr.len() as u32);
        for v in arr {
            for c in v {
                fnv_u32(&mut h, c.to_bits());
            }
        }
    }
    for v in [f.core, f.disk, f.mark, f.flare] {
        for c in v {
            fnv_u32(&mut h, c.to_bits());
        }
    }
    fnv_u32(&mut h, f.bound.to_bits());
    h
}

fn format_raster(tag: &str, out: &NeuralRasterOutput) -> String {
    let rect_hex = [out.rect.x, out.rect.y, out.rect.width, out.rect.height].map(|v| format!("{:016x}", v.to_bits())).join(" ");
    match &out.pixels {
        Some(p) => format!("raster {tag} {} {rect_hex} {} {} {:016x}", u8::from(out.uses_srgb), p.width, p.height, fnv_bytes(&p.bytes)),
        None => format!("raster {tag} {} {rect_hex} none", u8::from(out.uses_srgb)),
    }
}

fn picture_averages(out: &NeuralPixels) -> Vec<f32> {
    let mut sums = [0u64; 16];
    for (i, &byte) in out.bytes.iter().enumerate() {
        let (x, y) = (i / 4 % out.width, i / 4 / out.width);
        let part = usize::from(x * 2 >= out.width) + 2 * usize::from(y * 2 >= out.height);
        sums[part * 4 + i % 4] += u64::from(byte);
    }
    sums.map(|sum| sum as f32 * 4.0 / (out.width * out.height) as f32).to_vec()
}

fn frame_values(frame: &ChatNeuralFrame) -> Vec<f32> {
    let lists = [&frame.particles, &frame.segments, &frame.rings, &frame.glints, &frame.sprites];
    let mut values: Vec<f32> = lists.iter().flat_map(|list| list.iter().take(3).flatten().copied()).collect();
    values.extend([frame.core, frame.disk, frame.mark, frame.flare].into_iter().flatten());
    values.push(frame.bound);
    values
}

fn compute_all() -> (Vec<String>, Vec<Vec<f32>>) {
    let mut lines = Vec::new();
    let mut values = Vec::new();
    let cloud_seeds: [u64; 20] =
        [0, 1, 2, 3, 4, 5, 7, 8, 9, 11, 17, 42, 71, 99, 123, 256, 1337, 0xFFFF_FFFF, 0xDEAD_BEEF_CAFE_BABE, u64::MAX];
    let size = Size::new(200.0, 120.0);
    let scenarios = ["idle", "quiet", "excite", "grab_release", "burst_full", "morph", "calm_mid", "anchor_side", "time_jump"];
    let mut frame = ChatNeuralFrame::new();

    for (idx, &seed) in cloud_seeds.iter().enumerate() {
        let scen = scenarios[idx % scenarios.len()];
        let mut cloud = ChatNeuralCloud::new(seed);
        if scen == "quiet" {
            cloud.quiet = true;
        }
        if scen == "anchor_side" {
            cloud.anchor = Some([30.0, 40.0]);
            cloud.side = Some(50.0);
            cloud.reach = Some(80.0);
        }
        let mut h = fnv_init();
        for i in 0..180usize {
            let t = i as f64 / 60.0;
            let mut step_t = t;
            if scen == "excite" && matches!(i, 0 | 20 | 90) {
                cloud.excite(t);
            }
            if scen == "grab_release" {
                if i == 15 {
                    fnv_byte(&mut h, u8::from(cloud.grab([100.0, 60.0], t, size)));
                }
                if (16..45).contains(&i) {
                    if let Some(d) = cloud.drag([100.0 + (i - 15) as f32 * 1.5, 60.0 - (i - 15) as f32 * 0.5], size) {
                        fnv_byte(&mut h, 1);
                        fnv_u32(&mut h, d.to_bits());
                    } else {
                        fnv_byte(&mut h, 0);
                    }
                }
                if i == 45 {
                    cloud.release(t);
                }
            }
            if scen == "burst_full" {
                if i == 10 {
                    fnv_byte(&mut h, u8::from(cloud.grab([100.0, 60.0], t, size)));
                    if let Some(d) = cloud.drag([4000.0, 60.0], size) {
                        fnv_u32(&mut h, d.to_bits());
                    }
                }
                if i == 60 {
                    cloud.release(t);
                }
            }
            if scen == "morph" {
                if i == 20 {
                    cloud.begin_morph(t, 22.0);
                }
                if i == 40 {
                    fnv_byte(&mut h, u8::from(cloud.grab([100.0, 60.0], t, size)));
                    cloud.begin_morph(t, 50.0);
                }
            }
            if scen == "calm_mid" {
                if i == 10 {
                    cloud.grab([100.0, 60.0], t, size);
                    cloud.drag([4000.0, 60.0], size);
                }
                if i == 30 {
                    cloud.calm();
                }
            }
            if scen == "time_jump" {
                if i == 50 {
                    step_t = 5000.0;
                } else if i == 51 {
                    step_t = 4999.0;
                } else if i > 51 {
                    step_t = 5000.0 + (i - 51) as f64 / 60.0;
                }
            }
            cloud.step(step_t, size);
            fnv_u32(&mut h, cloud.bursts() as u32);
            fnv_u32(&mut h, cloud.tears() as u32);
            fnv_u32(&mut h, cloud.landings() as u32);
            fnv_byte(&mut h, u8::from(cloud.engaged()));
            fnv_byte(&mut h, u8::from(cloud.resting()));
            if i % 15 == 0 || i == 179 {
                cloud.fill_frame(step_t, size, &mut frame);
                let fh = hash_frame(&frame);
                fnv_u32(&mut h, fh as u32);
                fnv_u32(&mut h, (fh >> 32) as u32);
            }
        }
        values.push(frame_values(&frame));
        lines.push(format!(
            "cloud {seed} {scen} {} {} {} {} {} {h:016x}",
            cloud.bursts(),
            cloud.tears(),
            cloud.landings(),
            u8::from(cloud.engaged()),
            u8::from(cloud.resting())
        ));
    }

    let m1 = ChatNeuralMask::new(2, 2, vec![0, 255, 128, 64]).unwrap();
    let m_pts: [(f32, f32); 10] = [
        (0.5, 0.5),
        (1.5, 0.5),
        (1.0, 1.0),
        (2.0, 0.5),
        (3.0, 0.5),
        (-0.5, 0.5),
        (0.0, 0.0),
        (2.49, 2.49),
        (f32::NAN, 0.5),
        (f32::INFINITY, 0.5),
    ];
    let m_vals: Vec<String> = m_pts.iter().map(|&(x, y)| format!("{:08x}", m1.sample(x, y).to_bits())).collect();
    lines.push(format!("mask_sample {}", m_vals.join(" ")));

    let cov_cases: [(&[u8], usize, usize, Rect, usize, usize); 5] = [
        (&[10, 20, 30, 40], 2, 2, Rect::new(1.0, 0.0, 2.0, 2.0), 3, 2),
        (&[0, 100, 200, 100], 2, 2, Rect::new(0.0, 0.0, 1.0, 1.0), 1, 1),
        (&[200], 1, 1, Rect::new(0.5, 0.0, 1.0, 1.0), 2, 1),
        (&[10, 20, 30, 40], 2, 2, Rect::new(-1.0, -1.0, 2.0, 2.0), 1, 1),
        (&[50, 100, 150, 200, 250, 25], 3, 2, Rect::new(0.25, -0.5, 4.5, 3.25), 5, 4),
    ];
    for (ci, &(cov, mw, mh, rc, cw, ch)) in cov_cases.iter().enumerate() {
        let m = ChatNeuralMask::from_coverage(cov, mw, mh, rc, cw, ch).unwrap();
        let mut vals = Vec::new();
        for y in 0..ch {
            for x in 0..cw {
                vals.push(format!("{:08x}", m.sample(x as f32 + 0.5, y as f32 + 0.5).to_bits()));
            }
        }
        lines.push(format!("mask_cov {ci} {}", vals.join(" ")));
    }

    let ss_inputs: [(f32, f32, f32); 13] = [
        (0.0, 1.0, -0.5),
        (0.0, 1.0, 0.0),
        (0.0, 1.0, 0.25),
        (0.0, 1.0, 0.5),
        (0.0, 1.0, 1.0),
        (0.0, 1.0, 1.5),
        (1.0, 1.0, 0.5),
        (1.0, 1.0, 1.0),
        (1.0, 1.0, 1.5),
        (2.0, 1.0, 1.5),
        (0.0, 1.0, f32::NAN),
        (0.0, 1.0, f32::INFINITY),
        (0.0, 1.0, f32::NEG_INFINITY),
    ];
    let ss_vals: Vec<String> = ss_inputs.iter().map(|&(a, b, x)| format!("{:08x}", NeuralMosaic::smoothstep(a, b, x).to_bits())).collect();
    lines.push(format!("smoothstep {}", ss_vals.join(" ")));

    for (w, h, r, c) in [(40.0, 40.0, 16.0_f32, 4.0_f32), (62.0, 62.0, 28.0, 3.5), (34.0, 20.0, 12.0, 2.5)] {
        let hs = NeuralMosaic::homes(Size::new(w, h), r, c);
        lines.push(format!("homes {} {} {r:.1} {c:.1} {} {:016x}", w as i32, h as i32, hs.len(), fnv_vec2s(&hs)));
    }

    let mut raster = NeuralRaster::new();
    let white = [1.0, 1.0, 1.0, 1.0];
    let color = [0.2, 0.4, 0.8, 0.5];
    let bright = [1.0, 0.9, 0.8, 0.9];
    let weird = [-0.3, 1.5, 0.6, 1.4];
    let r_mask_bytes: Vec<u8> = (0..128 * 128)
        .map(|i| {
            let x = (i % 128) as i32;
            let y = (i / 128) as i32;
            if (x - 64) * (x - 64) + (y - 64) * (y - 64) < 30 * 30 { ((x * 7 + y * 13) % 256) as u8 } else { 0 }
        })
        .collect();
    let r_mask = ChatNeuralMask::new(128, 128, r_mask_bytes).unwrap();

    let mut r_cloud = ChatNeuralCloud::new(17);
    let r_size = Size::new(64.0, 64.0);
    for i in 0..140usize {
        let t = i as f64 / 60.0;
        if i == 10 {
            r_cloud.grab([32.0, 32.0], t, r_size);
        }
        if i == 15 {
            r_cloud.drag([4000.0, 32.0], r_size);
        }
        if i == 90 {
            r_cloud.calm();
            r_cloud.begin_morph(t, 18.0);
        }
        r_cloud.step(t, r_size);
        if matches!(i, 5 | 12 | 35 | 50 | 100 | 110 | 130) {
            let f = r_cloud.frame(t, r_size);
            for sc in [1, 2, 3] {
                let out = raster.render(&f, color, bright, r_size, f64::from(sc), if sc == 2 { Some(&r_mask) } else { None });
                values.extend(out.pixels.as_ref().map(picture_averages));
                lines.push(format_raster(&format!("pipe_{i}_s{sc}"), &out));
            }
        }
    }

    let mut big_cloud = ChatNeuralCloud::new(71);
    big_cloud.side = Some(34.0);
    for i in 0..=30 {
        big_cloud.step(i as f64 / 60.0, Size::new(240.0, 180.0));
    }
    let big_frame = big_cloud.frame(0.5, Size::new(240.0, 180.0));
    lines.push(format_raster("big_s2", &raster.render(&big_frame, color, white, Size::new(240.0, 180.0), 2.0, None)));
    lines.push(format_raster("big_weird", &raster.render(&big_frame, weird, weird, Size::new(240.0, 180.0), 1.0, None)));
    lines.push(format_raster("empty_200", &raster.render(&ChatNeuralFrame::new(), color, white, Size::new(200.0, 200.0), 1.0, None)));
    lines.push(format_raster("empty_1", &raster.render(&ChatNeuralFrame::new(), color, white, Size::new(1.0, 1.0), 1.0, None)));

    let mut synth = ChatNeuralFrame::new();
    synth.core = [19.5, 18.5, 4.0, 0.4];
    synth.particles = vec![[10.2, 12.4, 0.9, 0.8], [28.3, 22.1, 1.2, 0.6]];
    synth.segments = vec![[4.0, 30.0, 32.0, 8.0], [10.0, 6.0, 28.0, 29.0]];
    synth.segment_info = vec![[0.8, 0.3, 1.1, 0.4], [0.6, 0.25, 0.9, 0.0]];
    synth.rings = vec![[19.5, 18.5, 9.0, 0.7], [19.5, 18.5, 14.0, 0.9]];
    synth.ring_info = vec![[0.37, 0.0, 0.0, 0.0], [0.1, 1.0, 0.7, 0.0]];
    synth.glints = vec![[15.2, 14.3, 1.5, 0.7]];
    synth.glint_info = vec![[0.3, 1.1, 0.0, 0.0]];
    synth.sprites = vec![
        [10.0, 10.0, 3.2, 0.9],
        [0.6, 0.8, 2.8, 2.0],
        [22.0, 20.0, 4.0, 0.85],
        [-0.5, 0.8660254, 1.7, 1.0],
        [30.0, 26.0, 3.5, 0.95],
        [0.8, -0.6, 2.1, 0.0],
    ];
    lines.push(format_raster("synth_think", &raster.render(&synth, color, bright, Size::new(39.0, 37.0), 2.0, None)));
    synth.disk = [19.5, 18.5, 13.0, 1.0];
    synth.mark = [0.55, 0.0, 1.0, 0.0];
    synth.flare = [0.3, -0.25, 0.4, 1.5];
    synth.bound = 15.5;
    lines.push(format_raster("synth_morph_solid", &raster.render(&synth, color, bright, Size::new(39.0, 37.0), 2.0, Some(&r_mask))));

    let mut mosaic = NeuralMosaic::new();
    let mut src_bytes = vec![0u8; 16 * 16 * 4];
    for i in 0..16 * 16 {
        src_bytes[i * 4] = ((i * 19 + 40) & 255) as u8;
        src_bytes[i * 4 + 1] = ((i * 37 + 90) & 255) as u8;
        src_bytes[i * 4 + 2] = ((i * 71 + 130) & 255) as u8;
        src_bytes[i * 4 + 3] = 255;
    }
    mosaic.set_source(NeuralPixels::new(src_bytes, 16, 16));
    let m_size = Size::new(40.0, 40.0);
    let m_homes = NeuralMosaic::homes(m_size, 16.0, 4.0);
    let mut m_cloud = ChatNeuralCloud::new(4);
    for i in 0..=120 {
        m_cloud.step(i as f64 / 60.0, m_size);
    }
    for (fi, settling) in [(0, 0.0_f32), (60, 0.5), (120, 1.0)] {
        let f = m_cloud.frame(fi as f64 / 60.0, m_size);
        for sc in [1, 2, 3] {
            let p = mosaic.render(&f, &m_homes, fi as f32 / 60.0, settling, [20.0, 20.0], 16.0, 4.0, m_size, f64::from(sc)).unwrap();
            values.push(picture_averages(&p));
            lines.push(format!("mosaic f{fi}_s{sc} {} {} {:016x}", p.width, p.height, fnv_bytes(&p.bytes)));
        }
    }
    (lines, values)
}

const SAME_SYSTEM: bool = cfg!(all(target_vendor = "apple", target_arch = "aarch64", not(debug_assertions)));
const LARGEST_DIFFERENCE: f32 = 0.05;

fn without_hash(line: &str) -> &str {
    let is_float = ["cloud ", "raster ", "mosaic "].iter().any(|kind| line.starts_with(kind));
    if is_float { line.rsplit_once(' ').map_or(line, |(start, _)| start) } else { line }
}

#[test]
fn every_frame_and_picture_matches_swift() {
    let (lines, values) = compute_all();
    let expected: Vec<&str> = include_str!("swift.txt").lines().collect();
    assert_eq!(lines.len(), expected.len());
    for (actual, expected) in lines.iter().zip(expected) {
        if SAME_SYSTEM {
            assert_eq!(actual, expected);
        } else {
            assert_eq!(without_hash(actual), without_hash(expected));
        }
    }
    let recorded: Vec<Vec<f32>> = include_str!("swift_values.txt")
        .lines()
        .map(|line| line.split(' ').map(|word| f32::from_bits(u32::from_str_radix(word, 16).unwrap())).collect())
        .collect();
    assert_eq!(values.len(), recorded.len());
    for (row, (actual, expected)) in values.iter().zip(&recorded).enumerate() {
        assert_eq!(actual.len(), expected.len());
        for (column, (a, b)) in actual.iter().zip(expected).enumerate() {
            let is_near = if SAME_SYSTEM { a.to_bits() == b.to_bits() } else { (a - b).abs() <= LARGEST_DIFFERENCE };
            assert!(is_near, "row {row}, value {column}: {a} and {b}");
        }
    }
}
