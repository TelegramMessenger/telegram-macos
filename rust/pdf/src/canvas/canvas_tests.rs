use super::{image::Kept, *};
use crate::{
    Bytes, Dict, File, Lexer, Object,
    budget::{MOST_HELD, PAGE_WORK},
    picture::Plate,
};
use std::cell::RefCell;

fn polygon<const N: usize>(points: [Point; N]) -> Contours {
    let mut paths = Contours::new();
    paths.push(points);
    paths
}

#[test]
fn layer_limits_restoration_and_white_background() {
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    assert!(Canvas::new(usize::MAX, 2, &mut budget).is_none());
    assert!(Canvas::new(1, MAX_PIXELS + 1, &mut budget).is_none());
    let mut canvas = Canvas::new(2, 1, &mut budget).unwrap();
    canvas.erase(255);
    for i in 0..6 {
        assert!(canvas.begin(&mut budget));
        assert_eq!(canvas.pixels, [0; 8]);
        canvas.erase(i);
    }
    assert!(!canvas.begin(&mut budget));
    for i in (0..6).rev() {
        assert_eq!(canvas.end().values(), &[i; 8]);
    }
    let base = canvas.end();
    assert_eq!(base.values(), &[255; 8]);
    assert_eq!(canvas.pixels, [255; 8]);
    canvas.pixels.copy_from_slice(&[127, 0, 64, 127, 0, 0, 0, 0]);
    canvas.flatten();
    assert_eq!(canvas.pixels, [255, 128, 192, 255, 255, 255, 255, 255]);
    drop(canvas);
    assert!(budget.hold(MOST_HELD).is_none());
    drop(base);
    assert!(budget.hold(MOST_HELD).is_some());
}

#[test]
fn integer_rectangle_and_general_scan_have_identical_pixels_and_cost() {
    for &(a, b, c, d) in &[(2., 3., 11., 7.), (-4., -5., 20., 20.), (-5., 0., 0., 8.), (-12., -4., 13., 1.)] {
        let fast = polygon([[a, b], [c, b], [c, d], [a, d]]);
        let general = polygon([[a, b], [c, b], [c, b], [c, d], [a, d]]);
        for blend in Blend::ALL {
            let run = |path: &Contours| {
                let mut budget = Budget::new(PAGE_WORK, &|| false);
                let mut canvas = Canvas::new(13, 9, &mut budget).unwrap();
                canvas.erase(170);
                let color = [0.42, 0.13, 0.84, 0.7];
                canvas.fill(path, false, &color, 0.9, blend, &canvas.whole(), None, &mut budget);
                (canvas.pixels, budget.left())
            };
            assert_eq!(run(&fast), run(&general));
        }
    }
}

#[test]
fn masks_skip_transparent_samples_in_left_to_right_order() {
    #[derive(Default)]
    struct Probe(RefCell<Vec<(usize, usize)>>);
    impl Brush for Probe {
        fn row(&self, x: usize, y: usize, out: &mut [Color], budget: &mut Budget<'_>) {
            for (i, color) in out.iter_mut().enumerate() {
                self.0.borrow_mut().push((x + i, y));
                budget.spend(8);
                *color = [0.0, 0.0, 1.0, 1.0];
            }
        }
    }
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    let mut canvas = Canvas::new(128, 4, &mut budget).unwrap();
    let mut parts = polygon([[0., 0.], [45., 0.], [45., 4.], [0., 4.]]);
    parts.push([[60., 0.], [128., 0.], [128., 4.], [60., 4.]]);
    let clip = canvas.clip(&parts, false, &canvas.whole(), &mut budget);
    let sub = polygon([[2., 0.], [120., 0.], [120., 4.], [2., 4.]]);
    let sub = canvas.clip(&sub, false, &clip, &mut budget);
    let frame = polygon([[0., 0.], [125., 0.], [125., 4.], [0., 4.]]);
    let mut mask = vec![255; 512];
    for value in mask.iter_mut().step_by(3) {
        *value = 0;
    }
    let mask = Sheet::new(mask, budget.hold(512).unwrap());
    let probe = Probe::default();
    canvas.fill(&frame, false, &probe, 1.0, Blend::Normal, &sub, Some(&mask), &mut budget);
    let expected: Vec<_> =
        (0..512).filter(|i| i % 3 != 0 && matches!(i % 128, 2..=44 | 60..=119)).map(|i| (i % 128, i / 128)).collect();
    assert_eq!(*probe.0.borrow(), expected);
    assert_eq!(canvas.pixels.iter().filter(|&&v| v == 255).count(), expected.len() * 2);
}

#[test]
fn subpixel_clips_layers_and_work_exhaustion() {
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    let mut canvas = Canvas::new(1, 1, &mut budget).unwrap();
    let half = polygon([[0., 0.], [1., 0.], [1., 1.]]);
    let clip = canvas.clip(&half, false, &canvas.whole(), &mut budget);
    let clip = canvas.clip(&half, false, &clip, &mut budget);
    assert!(canvas.begin(&mut budget));
    canvas.pixels.copy_from_slice(&[128, 0, 0, 128]);
    let sheet = canvas.end();
    canvas.lay(&sheet, 1.0, Blend::Normal, &clip, None, &mut budget);
    assert_eq!(canvas.pixels, [32, 0, 0, 32]);
    let mut short = Budget::new(1, &|| false);
    assert!(!canvas.begin(&mut short));
    assert_eq!(canvas.pixels, [32, 0, 0, 32]);
    assert!(canvas.clip(&half, true, &clip, &mut short).is_empty());
}

#[test]
fn flattened_open_and_closed_contours_charge_per_point() {
    let mut path = Contour::new([1., 2.]);
    path.line([7., 8.]);
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    let lines = lines([path.parts(), (&path.points[..], true)], Matrix::default(), TOLERANCE, &mut budget);
    assert_eq!(lines.iter().map(|line| line.is_closed).collect::<Vec<_>>(), [false, true]);
    assert_eq!(lines.contours().points(), [[1., 2.], [7., 8.], [1., 2.], [7., 8.]]);
    assert_eq!(budget.left(), PAGE_WORK - 4 * 64);
}

#[test]
fn one_part_bends_keep_the_same_points_and_flags_as_curves() {
    let start = [1.125, 0.5];
    let end = [4.125, 0.5];
    for height in [0.5, 0.53125, 0.625, 2.5] {
        let first = [2.125, height];
        let second = [3.125, height];
        let bend = Bend::new(start, first, second, end, TOLERANCE);
        let mut expected = Lines::new();
        expected.start(start);
        expected.curve(&bend);
        expected.close();
        let points = [start, first, second, end];
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let actual = lines([(&points[..], true)], Matrix::default(), TOLERANCE, &mut budget);
        assert_eq!(actual.contours(), expected.contours());
        let line = actual.iter().next().unwrap();
        assert!(line.is_closed);
        assert_eq!(line.inside_curve, expected.iter().next().unwrap().inside_curve);
        assert_eq!(budget.left(), PAGE_WORK - (1 + bend.parts()) * 64);
    }
}

#[test]
fn opaque_picture_rows_match_individual_samples() {
    let pixels: Vec<_> = (0..7 * 3 * 3).map(|i| (i * 139) as u8).collect();
    let mut file = File::open(b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>").unwrap();
    let Some(Object::Dictionary(dict)) = Lexer::new(b"<</W 7/H 3/CS/RGB>>", true).next() else { panic!() };
    let plate = Plate::read(Bytes::new(&pixels), &dict, &Dict::default(), &mut file, false, [1.; 2]).unwrap();
    for smooth in [false, true] {
        let picture = plate.picture(1, 1, None, None, smooth, &mut file.budget).unwrap();
        for a in [-0.2, 1.0 / 7.0, 0.03] {
            let brush = PictureBrush::new(&picture, Matrix([a, 0., 0., -0.25, 0.2, 1.0]));
            let straight = Straight::new(&brush, 0..21).unwrap();
            let mut kept = Kept::default();
            for y in 0..6 {
                let mut out = [[0; 4]; 21];
                straight.paint(0, y, &mut out, &mut kept);
                let mut samples = [[0.; 4]; 21];
                brush.row(0, y, &mut samples, &mut file.budget);
                assert_eq!(out, samples.map(|color| color.map(|v| (v * 255.0 + 0.5) as u8)));
            }
        }
    }
}

#[test]
fn straight_smooth_rows_match_samples_across_clamps_subspans_and_directions() {
    for (width, height) in [(1usize, 1usize), (9, 1), (1, 5), (11, 7)] {
        let pixels: Vec<_> = (0..width * height * 3).map(|i| ((i * 197 + 31) >> 1) as u8).collect();
        let dict_bytes = format!("<</W {width}/H {height}/CS/RGB>>");
        let mut file = File::open(b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>").unwrap();
        let Some(Object::Dictionary(dict)) = Lexer::new(dict_bytes.as_bytes(), true).next() else { panic!() };
        let plate = Plate::read(Bytes::new(&pixels), &dict, &Dict::default(), &mut file, false, [1.; 2]).unwrap();
        let picture = plate.picture(1, 1, None, None, true, &mut file.budget).unwrap();
        for (a, d, dx, dy) in [
            (1.0 / 17.0, -1.0 / 9.0, 0.0, 1.0),
            (1.0 / 13.7, 1.0 / 8.3, 0.07, -0.05),
            (1.0 / 11.0, 0.0, 0.0, 0.5 / height as f64),
        ] {
            let brush = PictureBrush::new(&picture, Matrix([a, 0., 0., d, dx, dy]));
            let straight = Straight::new(&brush, 2..20).unwrap();
            let mut kept = Kept::default();
            for y in (0..10).chain((0..10).rev()) {
                let mut out = [[0; 4]; 7];
                straight.paint(5, y, &mut out, &mut kept);
                let mut samples = [[0.; 4]; 7];
                brush.row(5, y, &mut samples, &mut file.budget);
                assert_eq!(out, samples.map(|color| color.map(|v| (v * 255.0 + 0.5) as u8)));
            }
            kept.forget();
            let mut out = [[0; 4]; 18];
            straight.paint(2, 0, &mut out, &mut kept);
            let mut samples = [[0.; 4]; 18];
            brush.row(2, 0, &mut samples, &mut file.budget);
            assert_eq!(out, samples.map(|color| color.map(|v| (v * 255.0 + 0.5) as u8)));
        }
    }
}

#[test]
fn reused_rasters_clear_edges_and_have_fixed_limits() {
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    let mut canvas = Canvas::new(64, 64, &mut budget).unwrap();
    let ink = [0.25, 0.75, 0.5, 1.0];
    for n in 0..180 {
        let right = 2.25 + f64::from((n * 13) % 47);
        let bottom = 1.75 + f64::from((n / 11) % 16);
        let shape = polygon([[0.1, 0.2], [right, 0.25], [right / 2.0, bottom]]);
        let mut reference = Canvas::new(64, 64, &mut budget).unwrap();
        reference.fill(&shape, n % 2 == 0, &ink, 1.0, Blend::Normal, &reference.whole(), None, &mut budget);
        canvas.erase(0);
        canvas.fill(&shape, n % 2 == 0, &ink, 1.0, Blend::Normal, &canvas.whole(), None, &mut budget);
        assert_eq!(canvas.pixels, reference.pixels);
    }
    assert_eq!(canvas.raster.small.len(), 32);
    assert!(canvas.raster.small.iter().all(|&(w, h, _)| w <= 32 && h <= 32));
    let mut dense = Contours::new();
    dense.push([[0., 0.], [1., 2.], [2., 0.]].into_iter().cycle().take(180));
    let next = canvas.raster.next;
    canvas.fill(&dense, false, &ink, 1.0, Blend::Normal, &canvas.whole(), None, &mut budget);
    assert_eq!(canvas.raster.next, next);
}

#[test]
fn large_pictures_stop_after_the_same_row_as_single_samples() {
    let (width, height) = (301, 700);
    let pixels: Vec<_> = (0..width * height * 3).map(|i| ((i * 139) >> 3) as u8).collect();
    let mut file = File::open(b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>").unwrap();
    let Some(Object::Dictionary(dict)) = Lexer::new(b"<</W 301/H 700/CS/RGB>>", true).next() else { panic!() };
    let plate = Plate::read(Bytes::new(&pixels), &dict, &Dict::default(), &mut file, false, [1.; 2]).unwrap();
    let picture = plate.picture(1, 1, None, None, true, &mut file.budget).unwrap();
    let brush = PictureBrush::new(&picture, Matrix([1. / 290., 0., 0., -1. / 690., 0.01, 1.]));
    let shape = polygon([[4., 3.], [294., 3.], [294., 693.], [4., 693.]]);
    let frame = 691 * 2 * 96;
    let row = 291 * 9;
    for rows in [0, 1, 511, 512, 600, 690] {
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let mut canvas = Canvas::new(width, height, &mut budget).unwrap();
        canvas.erase(200);
        let before = canvas.pixels.clone();
        let mut budget = Budget::new(frame + row * rows + 1, &|| false);
        canvas.fill(&shape, false, &brush, 1., Blend::Normal, &canvas.whole(), None, &mut budget);
        let mut expected = before;
        let mut colors = [[0.; 4]; 290];
        for y in 3..3 + rows {
            brush.row(4, y, &mut colors, &mut file.budget);
            let row = &mut expected.as_chunks_mut::<4>().0[y * width + 4..][..290];
            for (pixel, color) in row.iter_mut().zip(colors) {
                *pixel = color.map(|v| (v * 255. + 0.5) as u8)
            }
        }
        assert!(canvas.pixels == expected, "{rows}");
        assert_eq!(budget.left(), usize::from(rows == 690));
    }
}

#[test]
fn a_picture_takes_no_rows_from_the_picture_before() {
    let mut file = File::open(b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>").unwrap();
    let Some(Object::Dictionary(dict)) = Lexer::new(b"<</W 2/H 1/CS/RGB>>", true).next() else { panic!() };
    let mut draw = |canvas: &mut Canvas, pixels: &'static [u8; 6], right: f64| {
        let plate = Plate::read(Bytes::new(pixels), &dict, &Dict::default(), &mut file, false, [1.; 2]).unwrap();
        let picture = plate.picture(1, 1, None, None, true, &mut file.budget).unwrap();
        let brush = PictureBrush::new(&picture, Matrix([1. / right, 0., 0., -1. / 9., 0., 1.]));
        let shape = polygon([[0.5, 0.5], [right, 0.5], [right, 8.5], [0.5, 8.5]]);
        canvas.fill(&shape, false, &brush, 1., Blend::Normal, &canvas.whole(), None, &mut file.budget);
        canvas.pixels.as_chunks::<4>().0[4 * canvas.width + 50]
    };
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    let mut canvas = Canvas::new(400, 10, &mut budget).unwrap();
    assert_eq!(draw(&mut canvas, &[200; 6], 120.5), [200, 200, 200, 255]);
    assert_eq!(draw(&mut canvas, &[60; 6], 120.5), [60, 60, 60, 255]);
    assert_eq!(draw(&mut canvas, &[90; 6], 390.5), [90, 90, 90, 255]);
}

#[test]
fn solid_lut_matches_put_bit_for_bit_across_edges_and_all_bytes() {
    use super::blend::{SolidLut, put};
    let mut lut = SolidLut::default();
    let base: Vec<[u8; 4]> = (0..256).map(|i| [i as u8, (i * 3) as u8, (255 - i) as u8, (i ^ 0x55) as u8]).collect();
    let colors: &[Color] = &[
        [0.42, 0.13, 0.84, 0.7],
        [0.42, 0.13, 0.84, 0.25],
        [0.0, -0.0, 1.0, 1.0],
        [-0.25, 1.25, 0.5, 0.8],
        [f32::NAN, 0.5, 0.2, 1.0],
        [f32::INFINITY, f32::NEG_INFINITY, 0.1, 1.0],
    ];
    let shares: &[f32] = &[
        0.0,
        f32::from_bits(1),
        1.0 / 255.0,
        0.137,
        0.5,
        0.9989,
        1.0,
        1.25,
        -0.5,
        f32::NAN,
        f32::INFINITY,
    ];
    for &color in colors {
        for &share in shares {
            for len in [0, 1, 31, 32, 33, 256] {
                let mut got = base[..len].to_vec();
                let mut expected = base[..len].to_vec();
                lut.fill(&mut got, color, share);
                for pixel in &mut expected {
                    put(pixel, color, share);
                }
                assert_eq!(got, expected, "color={color:?} share={share:?} len={len}");
            }
        }
    }
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    let mut canvas = Canvas::new(128, 32, &mut budget).unwrap();
    for (i, byte) in canvas.pixels.iter_mut().enumerate() {
        *byte = (i.wrapping_mul(73) ^ (i >> 3)) as u8;
    }
    let initial = canvas.pixels.clone();
    let rect = polygon([[2., 2.], [126., 2.], [126., 30.], [2., 30.]]);
    let color = [0.2, 0.5, 0.8, 0.45];
    canvas.pixels.copy_from_slice(&initial);
    canvas.fill(&rect, false, &color, 0.8, Blend::Normal, &canvas.whole(), None, &mut budget);
    let mut expected = initial.clone();
    let share = color[3] * 0.8;
    for y in 2..30 {
        for x in 2..126 {
            put(&mut expected.as_chunks_mut::<4>().0[y * 128 + x], color, share);
        }
    }
    assert_eq!(canvas.pixels, expected);
    let mut row_clip = polygon([[4., 2.], [120., 2.], [120., 28.], [4., 28.]]);
    row_clip.push([[10., 4.], [114., 4.], [114., 26.], [10., 26.]]);
    let clip = canvas.clip(&row_clip, true, &canvas.whole(), &mut budget);
    let soft = polygon([[8., 1.], [124., 1.], [124., 30.], [8., 2.]]);
    let soft_clip = canvas.clip(&soft, false, &clip, &mut budget);
    for (alpha, solid) in [(1.0, [0.3, 0.6, 0.9, 1.0]), (0.6, [0.3, 0.6, 0.9, 1.0]), (0.7, [0.8, 0.2, 0.4, 0.5])] {
        canvas.pixels.copy_from_slice(&initial);
        canvas.fill(&rect, false, &solid, alpha, Blend::Normal, &soft_clip, None, &mut budget);
        let mut expected = initial.clone();
        let out = expected.as_chunks_mut::<4>().0;
        for y in soft_clip.top..soft_clip.bottom {
            let x0 = soft_clip.left;
            soft_clip.segments(x0, y, soft_clip.width(), |offset, len, opacity| {
                for i in 0..len {
                    let level = match opacity {
                        super::clip::Opacity::Level(v) => v,
                        super::clip::Opacity::Samples(s) => s[i],
                    };
                    let s = alpha * (f32::from(level) / 255.0) * solid[3];
                    if s > 0.0 {
                        put(&mut out[y * 128 + x0 + offset + i], solid, s);
                    }
                }
            });
        }
        assert_eq!(canvas.pixels, expected, "alpha={alpha} solid={solid:?}");
    }
    let finite_zero = [0.2, 0.5, 0.8, 1.0];
    let mut zero_px = base.clone();
    super::blend::masked_solid(&mut zero_px, finite_zero, Covers::Uniform(1.0), super::clip::Opacity::Level(0), 0, &mut lut);
    assert_eq!(zero_px, base);
    let mut mid_px = base.clone();
    let mut mid_expected = base.clone();
    super::blend::masked_solid(&mut mid_px, finite_zero, Covers::Uniform(1.0), super::clip::Opacity::Level(127), 0, &mut lut);
    for pixel in &mut mid_expected {
        put(pixel, finite_zero, f32::from(127u8) / 255.0);
    }
    assert_eq!(mid_px, mid_expected);
    let mut nan_px = base.clone();
    let mut nan_expected = base.clone();
    let nan_color = [f32::NAN, 0.5, 0.2, 1.0];
    super::blend::masked_solid(&mut nan_px, nan_color, Covers::Uniform(1.0), super::clip::Opacity::Level(0), 0, &mut lut);
    for pixel in &mut nan_expected {
        put(pixel, nan_color, 0.0);
    }
    assert_eq!(nan_px, nan_expected);
}

#[test]
fn canvas_lay_normal_matches_scalar_reference_bit_for_bit() {
    use super::blend::put;
    let reference = |dst: &mut [[u8; 4]], src: &[[u8; 4]], alpha: f32, level: u8| {
        for (pixel, &color) in dst.iter_mut().zip(src) {
            if color[3] == 0 {
                continue;
            }
            let a = f32::from(color[3]);
            let share = (alpha * a / 255.0) * (f32::from(level) / 255.0);
            if share > 0.0 {
                if share == 1.0 && color[3] == 255 {
                    *pixel = color;
                } else {
                    put(pixel, color.map(|v| f32::from(v) / a), share);
                }
            }
        }
    };
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    for len in [1usize, 2, 3, 4, 5, 7, 16, 33, 100] {
        let mut src = Vec::with_capacity(len);
        let mut dst_init = Vec::with_capacity(len);
        for i in 0..len {
            let a = match i % 8 {
                0 => 0,
                1 => 255,
                2 => 1,
                3 => 254,
                _ => ((i * 53 + 17) % 256) as u8,
            };
            let c0 = ((i * 97 + 11) % 256) as u8;
            let c1 = ((i * 31 + 200) % 256) as u8;
            let c2 = ((i * 7 + a as usize) % 256) as u8;
            src.push([c0, c1, c2, a]);
            dst_init.push([(i * 19) as u8, (255 - (i * 13) % 256) as u8, (i * 41) as u8, (i * 29) as u8]);
        }
        let mut canvas = Canvas::new(len, 1, &mut budget).unwrap();
        assert!(canvas.begin(&mut budget));
        for (px, &s) in canvas.pixels.as_chunks_mut::<4>().0.iter_mut().zip(&src) {
            *px = s;
        }
        let layer = canvas.end();
        let clip = canvas.whole();
        for &alpha in &[
            0.0f32,
            -0.0,
            f32::from_bits(1),
            1.0 / 255.0,
            0.25,
            0.5,
            0.7,
            0.99,
            1.0,
            1.25,
            -0.5,
            f32::NAN,
            f32::INFINITY,
        ] {
            for (px, &d) in canvas.pixels.as_chunks_mut::<4>().0.iter_mut().zip(&dst_init) {
                *px = d;
            }
            canvas.lay(&layer, alpha, Blend::Normal, &clip, None, &mut budget);
            let mut expected = dst_init.clone();
            reference(&mut expected, &src, alpha, 255);
            assert_eq!(canvas.pixels.as_chunks::<4>().0, expected.as_slice(), "len={len} alpha={alpha}");
        }
    }
    let (w, h) = (96usize, 8usize);
    let mut canvas = Canvas::new(w, h, &mut budget).unwrap();
    let mut run_shape = polygon([[8.0, 1.0], [88.0, 1.0], [88.0, 7.0], [8.0, 7.0]]);
    run_shape.push([[20.0, 2.0], [76.0, 2.0], [76.0, 6.0], [20.0, 6.0]]);
    let base_clip = canvas.clip(&run_shape, true, &canvas.whole(), &mut budget);
    let soft_shape = polygon([[4.0, 0.5], [92.0, 0.5], [92.0, 7.5], [4.0, 1.5]]);
    let dense_clip = canvas.clip(&soft_shape, false, &base_clip, &mut budget);
    let mut dst_init = vec![[0u8; 4]; w * h];
    let mut src_init = vec![[0u8; 4]; w * h];
    for i in 0..w * h {
        let a = match i % 7 {
            0 => 0,
            1 | 2 => 255,
            _ => 1 + ((i * 37) % 254) as u8,
        };
        src_init[i] = [((i * 73) % 256) as u8, ((i * 41) % 256) as u8, ((i * 19) % 256) as u8, a];
        dst_init[i] = [((i * 11) % 256) as u8, ((i * 23) % 256) as u8, ((i * 29) % 256) as u8, ((i * 31) % 256) as u8];
    }
    assert!(canvas.begin(&mut budget));
    for (px, &s) in canvas.pixels.as_chunks_mut::<4>().0.iter_mut().zip(&src_init) {
        *px = s;
    }
    let layer = canvas.end();
    for clip in [&base_clip, &dense_clip] {
        for &alpha in &[0.0f32, 0.35, 0.5, 0.85, 1.0] {
            for (px, &d) in canvas.pixels.as_chunks_mut::<4>().0.iter_mut().zip(&dst_init) {
                *px = d;
            }
            canvas.lay(&layer, alpha, Blend::Normal, clip, None, &mut budget);
            let mut expected = dst_init.clone();
            for y in clip.top..clip.bottom {
                clip.segments(clip.left, y, clip.width(), |offset, len, opacity| {
                    let start = y * w + clip.left + offset;
                    for i in 0..len {
                        let level = match opacity {
                            super::clip::Opacity::Level(v) => v,
                            super::clip::Opacity::Samples(s) => s[i],
                        };
                        reference(&mut expected[start + i..start + i + 1], &src_init[start + i..start + i + 1], alpha, level);
                    }
                });
            }
            assert_eq!(canvas.pixels.as_chunks::<4>().0, expected.as_slice(), "clip alpha={alpha}");
        }
    }
    for &a in &[1u8, 2, 17, 64, 127, 128, 191, 253, 254] {
        for c in (0..=255u8).step_by(3).chain([255]) {
            for d in (0..=255u8).step_by(5).chain([255]) {
                let mut got = [d, d, d, d];
                let mut exp = [d, d, d, d];
                let src = [c, 255 - c, a, a];
                super::blend::lay_over_pixel(&mut got, src);
                reference(std::slice::from_mut(&mut exp), std::slice::from_ref(&src), 1.0, 255);
                assert_eq!(got, exp, "a={a} c={c} d={d}");
            }
        }
    }
}
