#![forbid(unsafe_code)]

use telegram_picture_filters::*;

struct Rng {
    state: u64,
}

impl Rng {
    fn next(&mut self) -> u64 {
        self.state ^= self.state << 13;
        self.state ^= self.state >> 7;
        self.state ^= self.state << 17;
        self.state
    }
    fn u8(&mut self) -> u8 {
        (self.next() >> 16) as u8
    }
    fn unit(&mut self) -> f32 {
        (self.next() & 0xffff) as f32 / 65535.0
    }
}

fn fnv(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |h, &b| (h ^ u64::from(b)).wrapping_mul(0x100_0000_01b3))
}

fn fnv_inks(inks: &[Ink]) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for v in inks {
        for &c in v {
            let bits = c.to_bits();
            for shift in [0, 8, 16, 24] {
                h = (h ^ u64::from((bits >> shift) & 0xff)).wrapping_mul(0x100_0000_01b3);
            }
        }
    }
    h
}

fn f32_hex(v: f32) -> String {
    format!("{:08x}", v.to_bits())
}

fn ink_hex(v: Ink) -> String {
    format!("{},{},{},{}", f32_hex(v[0]), f32_hex(v[1]), f32_hex(v[2]), f32_hex(v[3]))
}

fn make_picture(width: usize, height: usize, row_bytes: usize, style: usize, seed: u64) -> Vec<u8> {
    let mut out = vec![0xA5u8; height * row_bytes];
    let mut rng = Rng { state: seed | 1 };
    for y in 0..height {
        let base = y * row_bytes;
        for x in 0..width {
            let at = base + x * 4;
            match style {
                0 => {
                    out[at] = 112;
                    out[at + 1] = 168;
                    out[at + 2] = 64;
                    out[at + 3] = 255;
                }
                1 => {
                    let r = if width > 1 { (x * 255 / (width - 1)) as u8 } else { 128 };
                    let g = if height > 1 { (y * 255 / (height - 1)) as u8 } else { 128 };
                    let b = ((usize::from(r) + usize::from(g)) / 2) as u8;
                    out[at] = r;
                    out[at + 1] = g;
                    out[at + 2] = b;
                    out[at + 3] = 255;
                }
                2 => {
                    let a = rng.u8();
                    out[at] = rng.u8().min(a);
                    out[at + 1] = rng.u8().min(a);
                    out[at + 2] = rng.u8().min(a);
                    out[at + 3] = a;
                }
                _ => {
                    let a = if (x + y) % 3 == 0 { 0 } else { ((x * 13 + y * 29) % 256) as u8 };
                    out[at] = (((x * 7) % 256) as u8).min(a);
                    out[at + 1] = (((y * 11) % 256) as u8).min(a);
                    out[at + 2] = ((((x ^ y) * 5) % 256) as u8).min(a);
                    out[at + 3] = a;
                }
            }
        }
    }
    out
}

fn make_cube(dimension: usize, seed: u64) -> Vec<u8> {
    let mut rng = Rng { state: seed | 1 };
    let mut data = Vec::with_capacity(dimension * dimension * dimension * 16);
    for _ in 0..dimension * dimension * dimension {
        let a = rng.unit();
        for c in [rng.unit() * a, rng.unit() * a, rng.unit() * a, a] {
            data.extend_from_slice(&c.to_le_bytes());
        }
    }
    data
}

#[test]
fn every_filter_matches_the_recorded_answers_of_swift() {
    let expected: Vec<&str> = include_str!("swift.txt").lines().collect();
    let mut actual: Vec<String> = Vec::with_capacity(expected.len());

    let test_pixels: [Ink; 12] = [
        [0.0, 0.0, 0.0, 0.0],
        [0.0, 0.0, 0.0, 1.0],
        [1.0, 1.0, 1.0, 1.0],
        [40.0 / 255.0, 90.0 / 255.0, 200.0 / 255.0, 1.0],
        [220.0 / 255.0, 180.0 / 255.0, 60.0 / 255.0, 1.0],
        [15.0 / 255.0, 12.0 / 255.0, 30.0 / 255.0, 1.0],
        [64.0 / 255.0, 32.0 / 255.0, 16.0 / 255.0, 128.0 / 255.0],
        [-0.2, 0.5, 1.3, 0.8],
        [0.5, 0.5, 0.5, -0.1],
        [f32::NAN, 0.3, 0.7, 1.0],
        [0.3, 0.6, 0.9, f32::NAN],
        [0.8, 0.4, 0.2, 1.5],
    ];
    let levels: [f64; 14] =
        [-2.0, -1.0, -0.5, -0.01, -0.005, 0.0, 0.005, 0.006, 0.01, 0.5, 1.0, 2.0, f64::NAN, f64::INFINITY];
    let slider_names = [
        "shadows",
        "highlights",
        "contrast",
        "fade",
        "saturation",
        "exposure",
        "warmth",
        "vignette",
        "shadowsTint",
        "highlightsTint",
        "all",
    ];
    for (si, sname) in slider_names.iter().enumerate() {
        for (li, &val) in levels.iter().enumerate() {
            let mut adj = PictureAdjustments {
                shadows_color: [0.2, 0.6, 0.8],
                highlights_color: [0.9, 0.5, 0.3],
                ..Default::default()
            };
            match si {
                0 => adj.shadows = val,
                1 => adj.highlights = val,
                2 => adj.contrast = val,
                3 => adj.fade = val,
                4 => adj.saturation = val,
                5 => adj.exposure = val,
                6 => adj.warmth = val,
                7 => adj.vignette = val,
                8 => adj.shadows_tint = val,
                9 => adj.highlights_tint = val,
                _ => {
                    adj.shadows = val;
                    adj.highlights = -val * 0.5;
                    adj.contrast = val;
                    adj.fade = val;
                    adj.saturation = val;
                    adj.exposure = val;
                    adj.warmth = val;
                    adj.vignette = val;
                    adj.shadows_tint = val;
                    adj.highlights_tint = val;
                }
            }
            let ext = Rect::new(-5.5, 3.25, 12.0, 9.0);
            let id = format!("adj_{sname}_{li}");
            if let Some(f) = AdjustmentFilter::new(ext, adj) {
                let vals: Vec<String> = test_pixels
                    .iter()
                    .enumerate()
                    .map(|(idx, &px)| {
                        ink_hex(f.apply(px, ext.x + idx as f64 * 1.1 - 1.0, ext.y + idx as f64 * 0.7 - 0.5))
                    })
                    .collect();
                actual.push(format!("{id} ok {} {} {}", adj.is_neutral(), adj.is_finite(), vals.join(";")));
            } else {
                actual.push(format!("{id} nil {} {}", adj.is_neutral(), adj.is_finite()));
            }
        }
    }

    let vg_levels: [f64; 10] = [-2.0, -1.0, -0.5, -0.01, 0.0, 0.01, 0.5, 1.0, 2.0, f64::NAN];
    for (vi, &v) in vg_levels.iter().enumerate() {
        for (gi, &g) in [-1.0, 0.0, 0.01, 0.5, 1.0, 2.0, f64::NAN].iter().enumerate() {
            let ext = Rect::new(-4.0, 7.0, 17.0, 13.0);
            let id = format!("vg_{vi}_{gi}");
            if let Some(mut f) = VignetteAndGrain::new(ext, v, g) {
                let vals: Vec<String> = test_pixels
                    .iter()
                    .enumerate()
                    .map(|(idx, &px)| {
                        ink_hex(f.apply(px, ext.x + idx as f64 * 1.5 + 0.5, ext.y + idx as f64 * 1.1 + 0.5))
                    })
                    .collect();
                actual.push(format!("{id} ok {}", vals.join(";")));
            } else {
                actual.push(format!("{id} nil"));
            }
        }
    }

    for (hi, &h) in [-0.5, 0.0, 0.01, 0.5, 1.0, 1.5, f64::NAN].iter().enumerate() {
        for (si, &s) in [-2.0, -1.0, -0.5, -0.01, 0.0, 0.01, 0.5, 1.0, 2.0, f64::NAN].iter().enumerate() {
            let id = format!("hs_{hi}_{si}");
            if let Some(f) = HighlightsAndShadows::new(h, s) {
                let a: Vec<String> = test_pixels.iter().map(|&px| ink_hex(f.apply(px, false))).collect();
                let b: Vec<String> = test_pixels.iter().map(|&px| ink_hex(f.apply(px, true))).collect();
                actual.push(format!("{id} ok {}|{}", a.join(";"), b.join(";")));
            } else {
                actual.push(format!("{id} nil"));
            }
        }
    }

    for (ni, &n) in
        [0.0, 1666.0, 1667.0, 2222.0, 4000.0, 6500.0, 25000.0, 25001.0, f64::NAN, f64::INFINITY].iter().enumerate()
    {
        for (ti, &t) in [1666.0, 1667.0, 4200.0, 6500.0, 8800.0, 25000.0, 25001.0, f64::NAN].iter().enumerate() {
            let id = format!("wb_{ni}_{ti}");
            if let Some(f) = WhiteBalance::new(n, t) {
                let a: Vec<String> = test_pixels.iter().map(|&px| ink_hex(f.apply(px, false))).collect();
                let b: Vec<String> = test_pixels.iter().map(|&px| ink_hex(f.apply(px, true))).collect();
                actual.push(format!("{id} ok {}|{}", a.join(";"), b.join(";")));
            } else {
                actual.push(format!("{id} nil"));
            }
        }
    }

    let curve_inputs: [f32; 12] =
        [-1.0, -0.01, 0.0, 0.01, 0.25, 0.5, 0.75, 1.0, 1.5, f32::NAN, f32::INFINITY, f32::NEG_INFINITY];
    for (ki, k) in [
        [0.0, 0.25, 0.5, 0.75, 1.0],
        [0.06, 0.17, 0.62, 0.92, 1.0],
        [0.0, 0.01, 0.5, 1.0, 1.0],
        [-0.2, 0.5, 1.2, 0.3, 0.9],
    ]
    .iter()
    .enumerate()
    {
        let c = Curve::new(k[0], k[1], k[2], k[3], k[4]);
        let vals: Vec<String> = curve_inputs.iter().map(|&v| f32_hex(c.value(v))).collect();
        actual.push(format!("curve_{ki} ok {}", vals.join(";")));
    }

    for (ci, dim) in [1usize, 2, 3, 16, 129].into_iter().enumerate() {
        let id = format!("cube_{ci}");
        let data = if (2..=128).contains(&dim) { make_cube(dim, dim as u64 ^ 0x99) } else { vec![0u8; 16] };
        if let Some(cube) = ColorCube::new(&data, dim) {
            let vals: Vec<String> = test_pixels.iter().map(|&px| ink_hex(cube.lookup(px))).collect();
            actual.push(format!("{id} ok {}", vals.join(";")));
        } else {
            actual.push(format!("{id} nil"));
        }
    }

    let gauss_cases: [(usize, usize, f64, usize, usize); 16] = [
        (1, 1, 0.0, 1_000_000, 1_000_000),
        (1, 1, 0.01, 1_000_000, 1_000_000),
        (1, 1, 0.5, 1_000_000, 1_000_000),
        (1, 1, 1.0, 1_000_000, 1_000_000),
        (17, 13, 0.5, 1_000_000, 1_000_000),
        (17, 13, 3.5, 1_000_000, 1_000_000),
        (17, 13, 3.5, 3_000, 1_000_000),
        (23, 19, 15.0, 2_000, 1_000_000),
        (23, 19, 30.0, 1_200, 1_000_000),
        (23, 19, 64.0, 1_000, 1_000_000),
        (13, 11, 83.0, 1_000_000, 1_000_000),
        (13, 11, 128.0, 1_000_000, 1_000_000),
        (13, 11, 129.0, 1_000_000, 1_000_000),
        (13, 11, -1.0, 1_000_000, 1_000_000),
        (13, 11, f64::NAN, 1_000_000, 1_000_000),
        (13, 11, f64::INFINITY, 1_000_000, 1_000_000),
    ];
    for (gi, (w, h, sigma, max_b, max_w)) in gauss_cases.into_iter().enumerate() {
        let id = format!("gauss_unit_{gi}");
        let mut rng = Rng { state: (gi as u64 + 1).wrapping_mul(0x517cc1b727220a95) };
        let src: Vec<Ink> = (0..w * h).map(|_| [rng.unit(), rng.unit(), rng.unit(), rng.unit()]).collect();
        if let Some(g) = Gaussian::new(w, h, sigma, 1, |b, wk| b <= max_b && wk <= max_w) {
            let out = g.apply_slice(&src, w, h).unwrap();
            actual.push(format!(
                "{id} ok {} {} {} {} {:016x}",
                g.width(),
                g.height(),
                g.step(),
                g.border(),
                fnv_inks(&out)
            ));
        } else {
            actual.push(format!("{id} nil"));
        }
    }

    let enh_sample = make_picture(64, 64, 64 * 4, 2, 42);
    let enh = Enhancement::new(&enh_sample, 64, 64, srgb_encode, srgb_decode).unwrap();
    let cube16 = ColorCube::new(&make_cube(16, 123), 16).unwrap();
    let curve = Curve::new(0.06, 0.17, 0.62, 0.92, 1.0);
    let hs = HighlightsAndShadows::new(0.7, 0.4).unwrap();
    let wb = WhiteBalance::new(6500.0, 4200.0).unwrap();
    let full_adj = PictureAdjustments {
        shadows: 0.5,
        highlights: -0.3,
        contrast: 0.4,
        fade: 0.25,
        saturation: 0.35,
        exposure: 0.2,
        warmth: 0.45,
        vignette: 0.6,
        shadows_tint: 0.3,
        highlights_tint: 0.2,
        shadows_color: [0.2, 0.5, 0.8],
        highlights_color: [0.9, 0.4, 0.3],
    };

    let sizes: [(usize, usize, usize); 6] =
        [(1, 1, 4), (1, 7, 7), (7, 1, 31), (17, 13, 17 * 4 + 5), (64, 48, 64 * 4 + 13), (256, 128, 256 * 4 + 28)];
    for (w, h, rb) in sizes {
        for style in 0..4 {
            let seed = (w * 10007 + h * 131 + style * 17 + rb) as u64;
            let src = make_picture(w, h, rb, style, seed);
            let src_hash = fnv(&src);
            let ext = Rect::new(0.0, 0.0, w as f64, h as f64);

            let f = AdjustmentFilter::new(ext, full_adj).unwrap();
            let mut out = src.clone();
            assert!(f.apply_rgba(&mut out, w, h, rb));
            actual.push(format!("pic_adj_{w}x{h}_rb{rb}_s{style} {src_hash:016x} {:016x}", fnv(&out)));

            let f = VignetteAndGrain::new(ext, 0.7, 0.6).unwrap();
            let mut out = src.clone();
            assert!(f.apply_rgba(&mut out, w, h, rb));
            actual.push(format!("pic_vg_{w}x{h}_rb{rb}_s{style} {src_hash:016x} {:016x}", fnv(&out)));

            let mut out = src.clone();
            assert!(enh.apply_rgba(&mut out, w, h, rb));
            actual.push(format!("pic_enh_{w}x{h}_rb{rb}_s{style} {src_hash:016x} {:016x}", fnv(&out)));

            let mut out = src.clone();
            assert!(cube16.apply_rgba(&mut out, w, h, rb));
            actual.push(format!("pic_cube_{w}x{h}_rb{rb}_s{style} {src_hash:016x} {:016x}", fnv(&out)));

            let mut out = src.clone();
            assert!(curve.apply_rgba(&mut out, w, h, rb));
            actual.push(format!("pic_curve_{w}x{h}_rb{rb}_s{style} {src_hash:016x} {:016x}", fnv(&out)));

            let mut out = src.clone();
            assert!(hs.apply_rgba(&mut out, w, h, rb, false));
            actual.push(format!("pic_hs_{w}x{h}_rb{rb}_s{style} {src_hash:016x} {:016x}", fnv(&out)));

            let mut out = src.clone();
            assert!(wb.apply_rgba(&mut out, w, h, rb, false));
            actual.push(format!("pic_wb_{w}x{h}_rb{rb}_s{style} {src_hash:016x} {:016x}", fnv(&out)));

            let g = Gaussian::new(w, h, 2.5, 1, |b, s| b <= 64 * 1024 * 1024 && s <= 512 * 1024 * 1024).unwrap();
            let mut out = src.clone();
            assert!(g.blur_rgba_into(&src, &mut out, w, h, rb));
            actual.push(format!("pic_gauss_{w}x{h}_rb{rb}_s{style} {src_hash:016x} {:016x}", fnv(&out)));

            if w >= 17 && h >= 13 {
                let tw = (w / 3).max(1);
                let th = (h / 3).max(1);
                let mut out = vec![0u8; tw * th * 4];
                assert!(Reduction::reduce_rgba_into(&src, w, h, rb, &mut out, tw, th, tw * 4));
                actual.push(format!(
                    "pic_reduce_{w}x{h}_to_{tw}x{th}_rb{rb}_s{style} {src_hash:016x} {:016x}",
                    fnv(&out)
                ));
            }

            let tw = if w == 1 { 3 } else { (w / 2).max(1) };
            let th = if h == 1 { 3 } else { (h / 2).max(1) };
            for rounded in [false, true] {
                let out = averaged_strided(&src, (w, h), rb, (tw, th), tw * 4, rounded).unwrap();
                actual.push(format!(
                    "pic_avg_{w}x{h}_to_{tw}x{th}_r{}_s{style} {src_hash:016x} {:016x}",
                    usize::from(rounded),
                    fnv(&out)
                ));
            }
        }
    }

    let on_linux: Vec<&str> = include_str!("swift-linux.txt").lines().collect();
    assert_eq!(actual.len(), expected.len());
    for (idx, (got, want)) in actual.iter().zip(expected.iter()).enumerate() {
        assert!(got == want || on_linux.contains(&got.as_str()), "line {}: {got} instead of {want}", idx + 1);
    }
}
