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
        object = Object::Stream(Rc::new(Stream { offset: 0,
            bytes: Bytes::new(data),
            dictionary,
            reference: Reference { number: 1, generation: 0 },
        }));
    }
    Shading::read(Some(&object), &Dict::default(), file, Matrix::default(), 4, 4)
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
        let shading = Shading::read(object.as_ref(), &resources, file, matrix, 4, 4).expect("line");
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
    Shading::read(object.as_ref(), &other, &mut file, near, 4, 4).expect("line");
    assert_eq!(file.gradients.0.len(), 2);
    for _ in 0..MOST_KNOWN {
        shade(&mut file, header, None).expect("line");
    }
    assert_eq!(file.gradients.0.len(), MOST_KNOWN);
}
