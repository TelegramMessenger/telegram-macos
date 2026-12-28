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
