use super::*;
use crate::{
    Bytes, Lexer, Reference, Stream,
    budget::{MOST_HELD, PAGE_WORK},
};
use std::rc::Rc;

fn file() -> File<'static> {
    File::open(b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>").expect("fixture")
}

fn shade(file: &mut File<'static>, header: &'static [u8], data: Option<&'static [u8]>) -> Option<Shading<'static>> {
    let mut object = Lexer::new(header, true).next()?;
    if let Some(data) = data {
        let Object::Dictionary(dictionary) = object else { return None };
        object = Object::Stream(Rc::new(Stream {
            offset: 0,
            bytes: Bytes::new(data),
            dictionary,
            reference: Reference { number: 1, generation: 0 },
        }));
    }
    Shading::read(Some(&object), &Dict::default(), file, Matrix::default(), 4, 4, true)
}

#[test]
fn function_charges_only_visible_domain_samples() {
    let mut file = file();
    let header = b"<</ShadingType 1/Function/Identity/ColorSpace/DeviceRGB/Matrix[2 0 0 2 0 0]/BBox[1 0 3 4]/Background[1 0 1]>>";
    let shade = shade(&mut file, header, None).expect("function");
    let mut pixels = [[1.; 4]; 4];
    let before = file.budget.left();
    shade.row(0, 0, &mut pixels, &mut file.budget);
    assert_eq!(pixels, [[0.; 4], [0.75, 0.25, 0., 1.], [1., 0., 1., 1.], [0.; 4]]);
    assert_eq!(file.budget.left(), before - 24);
}

#[test]
fn line_ramp_rounds_to_nearest_and_extends_one_end() {
    let mut file = file();
    let header = b"<</ShadingType 2/ColorSpace/DeviceGray/Coords[1 0 2 0]/Extend[false true]/Function/Identity>>";
    let paint = shade(&mut file, header, None).expect("line");
    let mut pixels = [[0.; 4]; 3];
    let before = file.budget.left();
    paint.row(0, 1, &mut pixels, &mut file.budget);
    let half = (128.0 / 255.0) as f32;
    assert_eq!(pixels, [[0.; 4], [half, half, half, 1.], [1.; 4]]);
    let mut bytes = [[17; 4]; 3];
    assert!(paint.opaque_row(0, 1, &mut bytes));
    assert_eq!(bytes, [[17; 4], [128, 128, 128, 255], [255; 4]]);
    assert_eq!(file.budget.left(), before);
}

#[test]
fn rings_prefer_largest_admissible_root() {
    let mut file = file();
    let header = b"<</ShadingType 3/ColorSpace/DeviceGray/Coords[.5 .5 1 4.5 .5 1]/Function/Identity>>";
    let paint = shade(&mut file, header, None).expect("rings");
    let mut pixels = [[0.; 4]; 2];
    paint.row(2, 0, &mut pixels, &mut file.budget);
    assert_eq!(pixels[0][0], (191.0 / 255.0) as f32);
    assert_eq!(pixels[1], [1.; 4]);
    paint.row(3, 3, &mut pixels, &mut file.budget);
    assert_eq!(pixels, [[0.; 4]; 2]);
}

const FREE: &[u8] =
    b"<</ShadingType 4/ColorSpace/DeviceRGB/BitsPerCoordinate 8/BitsPerComponent 8/Decode[0 4 0 4 0 1 0 1 0 1]>>";
const TRIANGLE: &[u8] = &[0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 255, 0, 0, 0, 255, 0, 0, 255];

#[test]
fn mesh_interpolation_uses_pixel_centers_and_retains_its_sheet() {
    let mut file = file();
    let sheet = shade(&mut file, FREE, Some(TRIANGLE)).expect("mesh");
    assert!(file.budget.hold(MOST_HELD - 255).is_none());
    let mut pixels = [[0.; 4]; 4];
    sheet.row(0, 1, &mut pixels, &mut file.budget);
    assert_eq!(pixels[0], [0.5, 0.125, 0.375, 1.]);
    assert_eq!(pixels[2], [0.0, 0.625, 0.375, 1.]);
    assert_eq!(pixels[3], [0.; 4]);
    drop(sheet);
    let hold = file.budget.hold(MOST_HELD - 255).expect("released");
    assert!(shade(&mut file, FREE, Some(TRIANGLE)).is_none());
    drop(hold);
    file.budget = Budget::new(PAGE_WORK, &|| true);
    assert!(shade(&mut file, FREE, Some(TRIANGLE)).is_none());
    assert!(file.budget.stopped());
}

#[test]
fn lattice_requires_two_columns_and_ignores_short_last_row() {
    let mut file = file();
    let invalid = b"<</ShadingType 5/ColorSpace/DeviceGray/BitsPerCoordinate 8/BitsPerComponent 8/Decode[0 4 0 4 0 1]/VerticesPerRow 1>>";
    assert!(shade(&mut file, invalid, Some(TRIANGLE)).is_none());
    let header = b"<</ShadingType 5/ColorSpace/DeviceGray/BitsPerCoordinate 8/BitsPerComponent 8/Decode[0 4 0 4 0 1]/VerticesPerRow 2>>";
    let data = &[0, 0, 255, 255, 0, 255, 0, 255, 255, 255, 255, 255, 0, 0, 0];
    let shade = shade(&mut file, header, Some(data)).expect("lattice");
    let mut row = [[0.; 4]; 4];
    shade.row(0, 2, &mut row, &mut file.budget);
    assert_eq!(row, [[1.; 4]; 4]);
}

#[test]
fn a_gradient_used_again_costs_the_same_and_follows_its_matrix() {
    let mut file = file();
    let header = b"<</ShadingType 2/ColorSpace/DeviceGray/Coords[0 0 4 0]/Function/Identity>>";
    let object = Lexer::new(header, true).next();
    let resources = Dict::default();
    let row = |file: &mut File<'static>, matrix| {
        let (left, data) = (file.budget.left(), file.budget.data());
        let shading = Shading::read(object.as_ref(), &resources, file, matrix, 4, 4, true).expect("line");
        let cost = (left - file.budget.left(), data - file.budget.data());
        let mut pixels = [[0.; 4]; 4];
        shading.row(0, 0, &mut pixels, &mut file.budget);
        (cost, pixels)
    };
    let near = Matrix::default();
    let far = Matrix([2., 0., 0., 2., -1., 0.]);
    let first = row(&mut file, near);
    let second = row(&mut file, far);
    assert_eq!(file.gradients.0.len(), 1);
    assert_eq!(first.0, second.0);
    assert_ne!(first.1, second.1);
    file.clear_cache();
    assert!(file.gradients.0.is_empty());
    assert_eq!(row(&mut file, far), second);
    let other = Dict::new(vec![(Bytes::new(b"A"), Object::Null)]);
    Shading::read(object.as_ref(), &other, &mut file, near, 4, 4, true).expect("line");
    assert_eq!(file.gradients.0.len(), 2);
    for _ in 0..MOST_KNOWN {
        shade(&mut file, header, None).expect("line");
    }
    assert_eq!(file.gradients.0.len(), MOST_KNOWN);
}

#[test]
fn mesh_row_clipping_matches_naive_rasterization_bit_for_bit() {
    let cases: [([Point; 3], usize, usize); 11] = [
        ([[2.3, 4.7], [60.9, 10.2], [25.4, 58.1]], 64, 64),
        ([[2.3, 4.7], [25.4, 58.1], [60.9, 10.2]], 64, 64),
        ([[0.0, 0.0], [120.0, 118.0], [118.0, 120.0]], 128, 128),
        ([[5.0, 30.0], [95.0, 30.0], [50.0, 32.0]], 100, 60),
        ([[40.0, 2.0], [40.0, 90.0], [42.0, 45.0]], 80, 100),
        ([[-40.0, -25.0], [140.0, 15.0], [35.0, 120.0]], 80, 80),
        ([[0.0, 0.0], [12.0, 1.0], [2.0, 12.0]], 32, 32),
        ([[1.0, 1.0], [90.0, 1.0], [90.0, 90.0]], 96, 96),
        ([[-1e10, 0.0], [1e10, 50.0], [30.0, 80.0]], 64, 64),
        ([[-100.0, 0.0], [-50.0, 0.0], [-75.0, 50.0]], 64, 64),
        ([[100.0, 0.0], [150.0, 0.0], [125.0, 50.0]], 64, 64),
    ];
    let colors: [Color; 3] = [[0.9, 0.1, 0.2, 1.0], [0.1, 0.85, 0.3, 1.0], [0.2, 0.3, 0.95, 1.0]];
    for (points, width, height) in cases {
        let mut budget = Budget::new(PAGE_WORK, &|| false);
        let mesh = Mesh::Free(vec![[
            mesh::Corner::new(points[0], colors[0]),
            mesh::Corner::new(points[1], colors[1]),
            mesh::Corner::new(points[2], colors[2]),
        ]]);
        let sheet = mesh.paint(Matrix::default(), width, height, [0.0; 4], &mut budget).expect("paint");
        let mut expected = vec![[0.0f32; 4]; width * height];
        let [[x, y], [x1, y1], [x2, y2]] = points;
        let (u, v) = (x1 - x, y1 - y);
        let (s, t) = (x2 - x, y2 - y);
        let area = u * t - s * v;
        for row in 0..height {
            let dy = row as f64 + 0.5 - y;
            for column in 0..width {
                let dx = column as f64 + 0.5 - x;
                let second = (dx * t - s * dy) / area;
                let third = (u * dy - dx * v) / area;
                if second >= -0.001 && third >= -0.001 && second + third <= 1.001 {
                    let first = (1.0 - second - third) as f32;
                    let pixel = &mut expected[row * width + column];
                    for i in 0..3 {
                        pixel[i] = colors[0][i] * first + colors[1][i] * second as f32 + colors[2][i] * third as f32;
                    }
                    pixel[3] = 1.0;
                }
            }
        }
        for (idx, (got, want)) in sheet.pixels().iter().zip(&expected).enumerate() {
            assert_eq!(
                got.map(f32::to_bits),
                want.map(f32::to_bits),
                "case {points:?} pixel ({}, {})",
                idx % width,
                idx / width
            );
        }
    }
}

#[test]
fn line_plan_matches_per_pixel_evaluation_bit_for_bit() {
    let gradient = |start, way, extend| Gradient {
        start,
        way,
        extend,
        colors: Box::new(std::array::from_fn(|i| {
            let v = i as f32 / 256.0;
            [v, 1.0 - v, (i % 13) as f32 / 12.0, if i == BACKGROUND { 0.0 } else { 1.0 }]
        })),
        pixels: Box::new(std::array::from_fn(|i| {
            if i == BACKGROUND { [0, 0, 0, 0] } else { [i as u8, 255 - i as u8, (i * 7) as u8, 255] }
        })),
    };
    let cases: &[([f64; 6], Point, Point, [bool; 2], Option<PageBox>, usize, usize, usize)] = &[
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [100.0, 0.0], [1000.0, 0.0], [false, false], None, 0, 0, 1200),
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [100.0, 0.0], [1000.0, 0.0], [true, true], None, 0, 0, 1200),
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [100.0, 0.0], [1000.0, 0.0], [false, true], None, 0, 0, 1200),
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [100.0, 0.0], [1000.0, 0.0], [true, false], None, 0, 0, 1200),
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 0.0], [2000.0, 0.0], [false, false], None, 100, 0, 1000),
        ([-1.0, 0.0, 0.0, 1.0, 1100.0, 0.0], [100.0, 0.0], [1000.0, 0.0], [false, false], None, 0, 0, 1200),
        ([-1.0, 0.0, 0.0, 1.0, 1100.0, 0.0], [100.0, 0.0], [1000.0, 0.0], [true, true], None, 0, 0, 1200),
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 50.0], [0.0, 500.0], [false, false], None, 0, 200, 1024),
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 50.0], [0.0, 500.0], [false, false], None, 0, 200, 4),
        ([1.0, -1.0, 0.0, 1.0, 0.0, 10.0], [0.0, 0.0], [500.0, 500.0], [true, true], None, 0, 5, 512),
        ([1.0, -1.0, 0.0, 1.0, 0.0, 10.0], [0.0, 0.0], [500.0, 500.0], [false, false], None, 0, 5, 512),
        ([0.7, 0.35, -0.2, 0.8, -50.0, 20.0], [10.0, 20.0], [400.0, 250.0], [false, true], None, 0, 17, 1024),
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 0.0], [10.0, 0.0], [false, false], None, 0, 0, 64),
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 0.0], [1000.0, 0.0], [false, false], None, 0, 0, 5),
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 0.0], [1000.0, 0.0], [false, false], None, 0, 0, 1),
        ([1.0, 0.0, 0.0, 1.0, 1e14, 0.0], [1e14, 0.0], [1000.0, 0.0], [true, true], None, 0, 0, 128),
        ([1.0, 0.0, 0.0, 1.0, 1e8, 0.0], [0.0, 0.0], [10.0, 0.0], [true, true], None, 0, 0, 64),
        (
            [1.0, 0.0, 0.0, 1.0, 0.0, 0.0],
            [10.0, 0.0],
            [500.0, 0.0],
            [true, true],
            Some(PageBox { left: 50.0, bottom: 0.0, right: 400.0, top: 100.0 }),
            0,
            10,
            512,
        ),
        ([f64::NAN, 0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 0.0], [100.0, 0.0], [true, true], None, 0, 0, 32),
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [0.0, 0.0], [510.0, 0.0], [false, false], None, 0, 0, 512),
        ([1.0, 0.0, 0.0, 1.0, 0.0, 0.0], [500.0, 0.0], [500.0, 0.0], [false, false], None, 0, 0, 600),
    ];
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    for &(matrix, start, way, extend, bounds, x, y, len) in cases {
        let size = way[0] * way[0] + way[1] * way[1];
        let g = Rc::new(gradient(start, way, extend));
        let shading = Shading { bounds, back: Matrix(matrix), clear: [0.0; 4], kind: Kind::Line(g.clone(), size) };
        let mut got_row = vec![[0.0f32; 4]; len];
        shading.row(x, y, &mut got_row, &mut budget);
        let mut expected_row = vec![[0.0f32; 4]; len];
        for (i, pixel) in expected_row.iter_mut().enumerate() {
            let point = shading.back.apply([x as f64 + 0.5 + i as f64, y as f64 + 0.5]);
            *pixel = if !shading.contains(point) { [0.0; 4] } else { g.colors[g.line(point, size)] };
        }
        assert_eq!(
            got_row.iter().map(|c| c.map(f32::to_bits)).collect::<Vec<_>>(),
            expected_row.iter().map(|c| c.map(f32::to_bits)).collect::<Vec<_>>(),
            "row mismatch matrix={matrix:?} way={way:?} extend={extend:?} bounds={bounds:?} len={len}"
        );
        let mut got_px = vec![[17u8; 4]; len];
        let ok = shading.opaque_row(x, y, &mut got_px);
        assert_eq!(ok, bounds.is_none());
        if ok {
            let mut expected_px = vec![[17u8; 4]; len];
            for (i, pixel) in expected_px.iter_mut().enumerate() {
                let point = shading.back.apply([x as f64 + 0.5 + i as f64, y as f64 + 0.5]);
                let value = g.pixels[g.line(point, size)];
                if value[3] == 255 {
                    *pixel = value;
                }
            }
            assert_eq!(got_px, expected_px, "opaque_row mismatch matrix={matrix:?} way={way:?} extend={extend:?}");
        }
    }
    let degenerate = Shading {
        bounds: None,
        back: Matrix::default(),
        clear: [0.0; 4],
        kind: Kind::Line(Rc::new(gradient([0.0, 0.0], [100.0, 0.0], [true, true])), 0.0),
    };
    let mut got = vec![[1.0f32; 4]; 16];
    degenerate.row(0, 0, &mut got, &mut budget);
    assert_eq!(got, vec![[0.0f32; 4]; 16]);
    let mut px = vec![[9u8; 4]; 16];
    assert!(!degenerate.opaque_row(0, 0, &mut px));
    let g_in = gradient([0.0, 0.0], [2000.0, 0.0], [false, false]);
    let s_in = Shading { bounds: None, back: Matrix::default(), clear: [0.0; 4], kind: Kind::Line(Rc::new(g_in), 4_000_000.0) };
    let g_in_ref = match &s_in.kind { Kind::Line(g, _) => g, _ => unreachable!() };
    assert!(matches!(s_in.line_plan(g_in_ref, 4_000_000.0, 100.5, 0.5, 1000), Some(LinePlan::InUnit { .. })));
    assert!(matches!(s_in.line_plan(g_in_ref, 4_000_000.0, -50.5, 0.5, 2500), Some(LinePlan::Full { .. })));
    let g_boundary = gradient([0.0, 0.0], [255.0, 0.0], [false, false]);
    let s_boundary = Shading { bounds: None, back: Matrix::default(), clear: [0.0; 4], kind: Kind::Line(Rc::new(g_boundary), 65_025.0) };
    let g_b_ref = match &s_boundary.kind { Kind::Line(g, _) => g, _ => unreachable!() };
    assert!(matches!(s_boundary.line_plan(g_b_ref, 65_025.0, 2.5, 0.5, 64), Some(LinePlan::InUnit { .. })));
    let mut b_px = vec![[3u8; 4]; 64];
    assert!(s_boundary.opaque_row(2, 0, &mut b_px));
    for (i, &got) in b_px.iter().enumerate() {
        let p = s_boundary.back.apply([2.5 + i as f64, 0.5]);
        assert_eq!(got, g_b_ref.pixels[g_b_ref.line(p, 65_025.0)]);
    }
    let mut f_px = vec![[3u8; 4]; 300];
    assert!(s_boundary.opaque_row(0, 0, &mut f_px));
    for (i, &got) in f_px.iter().enumerate() {
        let p = s_boundary.back.apply([0.5 + i as f64, 0.5]);
        let val = g_b_ref.pixels[g_b_ref.line(p, 65_025.0)];
        assert_eq!(got, if val[3] == 255 { val } else { [3u8; 4] });
    }
    let g_v = gradient([0.0, 0.0], [0.0, 500.0], [false, false]);
    let s_v = Shading { bounds: None, back: Matrix::default(), clear: [0.0; 4], kind: Kind::Line(Rc::new(g_v), 250_000.0) };
    let g_v_ref = match &s_v.kind { Kind::Line(g, _) => g, _ => unreachable!() };
    assert!(matches!(s_v.line_plan(g_v_ref, 250_000.0, 0.5, 10.5, 64), Some(LinePlan::Const(_))));
    assert!(s_v.line_plan(g_v_ref, 250_000.0, 0.5, f64::NAN, 64).is_none());
    let g_ovf = gradient([0.0, 0.0], [0.0, 100.0], [false, false]);
    let s_ovf = Shading {
        bounds: None,
        back: Matrix([1e308, 0.0, 0.0, 1.0, 0.0, 0.0]),
        clear: [0.0; 4],
        kind: Kind::Line(Rc::new(g_ovf), 10_000.0),
    };
    let g_ovf_ref = match &s_ovf.kind { Kind::Line(g, _) => g, _ => unreachable!() };
    assert!(s_ovf.line_plan(g_ovf_ref, 10_000.0, 0.5, 50.5, 16).is_none());
    let mut ovf_row = vec![[0.0f32; 4]; 16];
    s_ovf.row(0, 50, &mut ovf_row, &mut budget);
    let mut expected_ovf_row = vec![[0.0f32; 4]; 16];
    let mut ovf_px = vec![[9u8; 4]; 16];
    assert!(s_ovf.opaque_row(0, 50, &mut ovf_px));
    let mut expected_ovf_px = vec![[9u8; 4]; 16];
    for i in 0..16 {
        let point = s_ovf.back.apply([0.5 + i as f64, 50.5]);
        let idx = g_ovf_ref.line(point, 10_000.0);
        assert_eq!(idx, if i < 2 { 129 } else { 0 });
        expected_ovf_row[i] = g_ovf_ref.colors[idx];
        let val = g_ovf_ref.pixels[idx];
        if val[3] == 255 {
            expected_ovf_px[i] = val;
        }
    }
    assert_eq!(
        ovf_row.iter().map(|c| c.map(f32::to_bits)).collect::<Vec<_>>(),
        expected_ovf_row.iter().map(|c| c.map(f32::to_bits)).collect::<Vec<_>>()
    );
    assert_eq!(ovf_px, expected_ovf_px);
    let g_edge = gradient([0.0, 0.0], [500.0, 0.0], [false, false]);
    let edge_shading = Shading {
        bounds: None,
        back: Matrix([1.0, 0.0, 0.0, 1.0, 0.0, 0.0]),
        clear: [0.0; 4],
        kind: Kind::Line(Rc::new(g_edge), 250_000.0),
    };
    let mut edge_px = vec![[5u8; 4]; 2000];
    assert!(edge_shading.opaque_row(0, 0, &mut edge_px));
    let mut expected_edge = vec![[5u8; 4]; 2000];
    let g_edge_ref = match &edge_shading.kind { Kind::Line(g, _) => g, _ => unreachable!() };
    for (i, pixel) in expected_edge.iter_mut().enumerate() {
        let point = edge_shading.back.apply([0.5 + i as f64, 0.5]);
        let value = g_edge_ref.pixels[g_edge_ref.line(point, 250_000.0)];
        if value[3] == 255 {
            *pixel = value;
        }
    }
    assert_eq!(edge_px, expected_edge);
}
