use telegram_document_records::FormulaRaster;

fn bytes(hex: &str) -> Vec<u8> {
    (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect()
}

fn numbers<const N: usize>(text: &str) -> [f64; N] {
    let mut fields = text.split(',');
    std::array::from_fn(|_| f64::from_bits(u64::from_str_radix(fields.next().unwrap(), 16).unwrap()))
}

#[test]
fn swift_formulas() {
    for line in include_str!("formula.txt").lines() {
        let mut parts = line.split_ascii_whitespace();
        let data = parts.next().unwrap().as_bytes();
        let encoded = parts.next().unwrap().as_bytes();
        let source = bytes(parts.next().unwrap());
        let [font, r, g, b, a] = numbers(parts.next().unwrap());
        let expected = numbers::<4>(parts.next().unwrap());
        let pixels = bytes(parts.next().unwrap());
        let formula = FormulaRaster::read(data, |s| (s == encoded).then(|| source.clone())).unwrap();
        let mut out = vec![0xff; pixels.len()];
        let metrics = formula.present_into(font, [r, g, b, a], &mut out).unwrap();
        assert_eq!(out, pixels);
        assert_eq!(formula.image().pixels, source);
        assert_eq!(
            [metrics.size[0], metrics.size[1], metrics.ascent, metrics.descent].map(f64::to_bits),
            expected.map(f64::to_bits)
        );
    }
}

#[test]
fn rejected_input_leaves_the_output_alone() {
    let record =
        r#"{"fontSize":20,"ascent":1,"descent":0,"image":{"width":1,"height":1,"data":"AAAAAA==","size":[1,1]}}"#;
    let read = |data: &[u8]| FormulaRaster::read(data, |s| (s == b"AAAAAA==").then(|| vec![0; 4]));
    for end in 0..record.len() {
        assert!(read(&record.as_bytes()[..end]).is_none());
    }
    for (from, to) in [
        ("20", "0"),
        ("20", "257"),
        ("20", "1e999"),
        ("AAAAAA==", "!"),
        ("AAAAAA==", r"AA\nAA"),
        ("[1,1]", "[0,1]"),
        ("1,\"descent", "3,\"descent"),
        ("0,\"image", "-1,\"image"),
        ("1,\"height", "2,\"height"),
        ("20", "20,\"fontSize\":1"),
    ] {
        assert!(read(record.replace(from, to).as_bytes()).is_none());
    }
    let formula = read(record.as_bytes()).unwrap();
    let mut out = [17; 4];
    assert!(formula.present_into(20., [1.; 4], &mut out[..3]).is_none());
    for x in [-1., 1.1, f64::INFINITY, f64::NAN] {
        assert!(formula.present_into(20., [1., x, 1., 1.], &mut out).is_none());
    }
    assert!(formula.present_into(f64::NAN, [1.; 4], &mut out).is_none());
    assert_eq!(out, [17; 4]);
    formula.present_into(20., [1.; 4], &mut out).unwrap();
    assert_eq!(out, [0; 4]);
}

#[test]
fn saved_image_limit_and_repeated_presentation() {
    let mut record =
        br#"{"fontSize":20,"ascent":2,"descent":0,"image":{"width":1,"height":1,"data":"/////w==","size":[1,1]}}"#
            .to_vec();
    let read = |s: &[u8]| FormulaRaster::read(s, |data| (data == b"/////w==").then(|| vec![255; 4]));
    record.resize(24 << 20, b' ');
    let formula = read(&record).unwrap();
    record.push(b' ');
    assert!(read(&record).is_none());
    let mut out = [0; 4];
    for (font, color, expected) in
        [(1., [1., 0., 0., 1.], [255, 0, 0, 255]), (256., [0., 1., 0., 0.5], [0, 128, 0, 128])]
    {
        formula.present_into(font, color, &mut out).unwrap();
        assert_eq!(out, expected);
    }
}
