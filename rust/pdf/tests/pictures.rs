use telegram_pdf::{
    Bytes, Dict, File, Lexer, Object, Unpack,
    budget::{Budget, MOST_HELD, PAGE_WORK},
    color::ColorSpace,
    filters::{ImageKind, LARGEST},
    picture::Plate,
};

const DOCUMENT: &[u8] = b"%PDF-\n1 0 obj<</Type/Catalog/Pages<<>>>>\n2 0 obj 0";

struct Expanded;

impl Unpack for Expanded {
    fn unpack(&self, name: &str, input: &[u8], _: &Dict<'_>, limit: usize, _: &mut Budget<'_>) -> Option<Vec<u8>> {
        assert!(limit <= LARGEST && matches!(name, "Fl" | "FlateDecode"));
        Some(input.to_vec())
    }
}

fn reader() -> File<'static> {
    File::with_options(DOCUMENT, &|| false, &Expanded).expect("fixture")
}

fn dict(header: &'static [u8]) -> Dict<'static> {
    let Some(Object::Dictionary(dict)) = Lexer::new(header, true).next() else { panic!("fixture") };
    dict
}

fn plate(file: &mut File<'static>, header: &'static [u8], data: &'static [u8]) -> Option<Plate<'static>> {
    Plate::read(Bytes::new(data), &dict(header), &Dict::default(), file, false, [1.; 2])
}

#[test]
fn filter_order_limits_and_image_handoff() {
    let mut file = reader();
    let stages = dict(b"<</F[/AHx/Crypt/RL/DCT]/DP[null null null <</ColorTransform 0>>]>>");
    let result = file.decode(Bytes::new(b"fe 42 80> 99"), &stages).unwrap();
    assert_eq!(&*result.bytes, b"BBB");
    let image = result.image.unwrap();
    assert_eq!(image.kind, ImageKind::Jpeg);
    assert_eq!(image.settings.get("ColorTransform").and_then(Object::integer), Some(0));
    let eight = dict(b"<</Filter[/Crypt/Crypt/Crypt/Crypt/Crypt/Crypt/Crypt/A85]>>");
    assert_eq!(&*file.decode(Bytes::new(b"z!!~>"), &eight).unwrap().bytes, &[0; 5]);
    let nine = dict(b"<</F[/Crypt/Crypt/Crypt/Crypt/Crypt/Crypt/Crypt/Crypt/Crypt]>>");
    let left = file.budget.left();
    assert!(file.decode(Bytes::new(&[]), &nine).is_none());
    assert_eq!(file.budget.left(), left);
    assert!(file.decode(Bytes::new(&[]), &dict(b"<</F/Unknown>>")).is_none());
    assert!(plate(&mut file, b"<</W 1/H 1/CS/G/F/JPXDecode>>", &[]).is_none());
}

#[test]
fn predictor_rows_and_expansion_limits() {
    let mut file = reader();
    let png = dict(b"<</F/Fl/DP<</Predictor 15/Columns 3>>>>");
    let data = Bytes::new(&[1, 2, 3, 4, 2, 1, 2, 3, 4, 5]);
    assert_eq!(&*file.decode(data, &png).unwrap().bytes, &[2, 5, 9, 3, 7, 12, 8, 0, 0]);
    let tiff = dict(b"<</F/Fl/DP<</Predictor 2/BitsPerComponent 16/Columns 2>>>>");
    let data = Bytes::new(&[255, 255, 0, 2, 11]);
    assert_eq!(&*file.decode(data, &tiff).unwrap().bytes, &[255, 255, 0, 1, 11]);
    for early in [b"<</F/LZW>>".as_slice(), b"<</F/LZW/DP<</EarlyChange 0>>>>"] {
        let data = Bytes::new(&[0x80, 0x10, 0x48, 0x50, 0x10]);
        assert_eq!(&*file.decode(data, &dict(early)).unwrap().bytes, b"AB");
    }
    let wide = dict(b"<</F/Fl/DP<</Predictor 12/Columns 16777216/Colors 32/BitsPerComponent 16>>>>");
    assert!(file.decode(Bytes::new(&[0]), &wide).is_none());
    file.budget = Budget::new(PAGE_WORK, &|| false);
    assert!(file.budget.take(MOST_HELD - 3));
    let runs = dict(b"<</F/RL>>");
    assert!(file.decode(Bytes::new(&[129, 42]), &runs).is_none());
    for filter in [b"<</F/Fl>>".as_slice(), b"<</F/A85>>"] {
        assert!(file.decode(Bytes::new(b"zzzz"), &dict(filter)).is_none());
    }
    assert_eq!(file.budget.data(), 3);
    assert_eq!(&*file.decode(Bytes::new(b"zzzz"), &runs).unwrap().bytes, b"zzz");
    assert_eq!(file.budget.data(), 0);
}

#[test]
fn png_predictor_rounds_pixel_stride_up_to_whole_bytes() {
    let mut file = reader();
    let rgb4 = dict(b"<</F/Fl/DP<</Predictor 11/Colors 3/BitsPerComponent 4/Columns 4>>>>");
    let data = Bytes::new(&[1, 0x10, 0x20, 0x05, 0x03, 0x01, 0x02]);
    assert_eq!(&*file.decode(data, &rgb4).unwrap().bytes, &[0x10, 0x20, 0x15, 0x23, 0x16, 0x25]);
    let devn4 = dict(b"<</F/Fl/DP<</Predictor 14/Colors 5/BitsPerComponent 4/Columns 2>>>>");
    let rows = Bytes::new(&[0, 10, 20, 30, 10, 20, 4, 50, 60, 70, 5, 6]);
    assert_eq!(&*file.decode(rows, &devn4).unwrap().bytes, &[10, 20, 30, 10, 20, 60, 80, 100, 65, 86]);
}

#[test]
fn downsampling_averages_covered_pixels_and_preserves_transparency() {
    let mut file = reader();
    let rgb = plate(&mut file, b"<</W 2/H 2/CS/RGB>>", &[0, 5, 255, 2, 1, 255, 0, 0, 255, 0, 0, 255]).unwrap();
    let small = rgb.picture(2, 2, None, None, false, &mut file.budget).unwrap();
    assert_eq!(small.pixels(), [1, 2, 255, 255]);
    let key = plate(&mut file, b"<</W 2/H 1/CS/RGB/Mask[255 255 0 0 0 0]>>", &[255, 0, 0, 0, 0, 255]).unwrap();
    let picture = key.picture(1, 1, None, None, true, &mut file.budget).unwrap();
    assert!(picture.has_alpha());
    assert_eq!(picture.color(0.5, 0.5), [0., 0., 1., 0.5]);
    let reduced = key.picture(2, 1, None, None, true, &mut file.budget).unwrap();
    assert_eq!(reduced.pixels(), [0, 0, 255, 128]);
    assert!(key.picture(0, 1, None, None, false, &mut file.budget).is_none());
}

#[test]
fn fax_padding_stencils_and_mask_inversion() {
    let mut file = reader();
    let header = b"<</W 1/H 2/CS/G/F/CCF/DP<</Columns 8/K -1/EncodedByteAlign true>>>>";
    let scan = plate(&mut file, header, &[0x26, 0xaa]).unwrap();
    assert_eq!(scan.width(), 1);
    let mut mask = scan.veil(1, 1, &mut file.budget).unwrap();
    assert_eq!(mask.values(), [0., 1.]);
    mask.turn();
    assert_eq!(mask.values(), [1., 0.]);
    let stencil = plate(&mut file, b"<</W 1/H 2/IM true>>", &[0]).unwrap();
    let out = stencil.picture(1, 1, Some(&mask), None, false, &mut file.budget).unwrap();
    assert_eq!(out.pixels(), [0, 0, 0, 255, 255, 255, 255, 0]);
    assert!(plate(&mut file, b"<</W 1/H 2/CS/G/F/CCF/DP<</Columns 8>>>>", &[]).is_none());
}

#[test]
fn crossed_masks_cancelled_rows_and_memory_release() {
    let mut file = reader();
    let wide = plate(&mut file, b"<</W 60000/H 1/CS/G>>", &[]).unwrap();
    let tall = plate(&mut file, b"<</W 1/H 60000/CS/G>>", &[]).unwrap();
    let mask = tall.veil(1, 1, &mut file.budget).unwrap();
    assert!(wide.picture(1, 1, Some(&mask), None, false, &mut file.budget).is_none());
    assert!(file.budget.hold(MOST_HELD).is_none());
    drop(mask);
    assert!(file.budget.hold(MOST_HELD).is_some());
    let mut cancelled = Budget::new(PAGE_WORK, &|| true);
    assert!(wide.picture(1, 1, None, None, false, &mut cancelled).is_none());
    assert!(cancelled.stopped());
    assert!(cancelled.hold(MOST_HELD).is_some());
    assert!(plate(&mut file, b"<</W 131073/H 1/CS/G>>", &[]).is_none());
    assert!(plate(&mut file, b"<</W 65536/H 65536/CS/G>>", &[]).is_none());
}

#[test]
fn more_colours_than_the_table_holds() {
    let mut file = reader();
    let marks = (0..160_000_u32).map(|i| (i % 70_000).wrapping_mul(0x9e37_79b1).to_le_bytes());
    let data: Vec<u8> = marks.clone().flatten().collect();
    let plate = plate(&mut file, b"<</W 400/H 400/CS/CMYK>>", data.leak()).unwrap();
    let mut budget = Budget::new(PAGE_WORK, &|| false);
    let picture = plate.picture(1, 1, None, None, false, &mut budget).unwrap();
    for (&pixel, mark) in picture.pixels().as_chunks::<4>().0.iter().zip(marks) {
        let color = ColorSpace::mixed(mark.map(|ink| f64::from(ink) / 255.));
        assert_eq!(pixel, color.map(|level| (level * 255. + 0.5) as u8));
    }
    assert_eq!(PAGE_WORK - budget.left(), 10_860_800);
}

#[test]
fn colours_of_16_bits_differ_in_their_low_bits_too() {
    let (black, white, dark) = ([0, 0, 0, 255], [255; 4], [7, 7, 7, 255]);
    let wide = b"<</W 2/H 1/CS/RGB/BPC 16/D[0 257 0 257 0 257]>>".as_slice();
    let again = b"<</W 3/H 1/CS/RGB/BPC 16/D[0 257 0 257 0 257]>>".as_slice();
    let inks = b"<</W 2/H 1/CS/CMYK/BPC 16/D[0 257 0 257 0 257 0 257]>>".as_slice();
    let near = b"<</W 2/H 1/CS/RGB/BPC 16>>".as_slice();
    let cases = [
        (wide, [[0; 6], [0, 255, 0, 255, 0, 255]].concat(), vec![black, white]),
        (near, [[16, 0].repeat(3), [16, 255].repeat(3)].concat(), vec![[16, 16, 16, 255], [17, 17, 17, 255]]),
        (again, [[0; 6], [0, 255, 0, 255, 0, 255], [0; 6]].concat(), vec![black, white, black]),
        (inks, [[0; 8], [0, 255, 0, 255, 0, 255, 0, 255]].concat(), vec![white, dark]),
        (b"<</W 1/H 1/CS/CMYK/BPC 16>>", vec![255; 8], vec![dark]),
    ];
    let mut file = reader();
    for (header, data, colors) in cases {
        let plate = plate(&mut file, header, data.leak()).unwrap();
        let picture = plate.picture(1, 1, None, None, false, &mut file.budget).unwrap();
        assert_eq!(picture.pixels(), colors.concat(), "{}", String::from_utf8_lossy(header));
    }
}
