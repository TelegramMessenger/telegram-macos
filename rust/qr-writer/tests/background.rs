use telegram_qr_writer::mesh_background;

#[test]
fn qr_studio_pixels_match_swift() {
    let records = include_str!("background.txt");
    assert_eq!(records.lines().count(), 8);
    for line in records.lines() {
        let mut fields = line.split_whitespace();
        let height = fields.next().unwrap().parse().unwrap();
        let expected = fields.next().unwrap().parse::<u64>().unwrap();
        let mut value = || f64::from_bits(u64::from_str_radix(fields.next().unwrap(), 16).unwrap());
        let colors = std::array::from_fn(|_| std::array::from_fn(|_| value()));
        let points = std::array::from_fn(|_| std::array::from_fn(|_| value()));
        let bgra = mesh_background(&colors, &points, height).unwrap();
        assert_eq!(bgra.len(), 79 * height * 4);
        let digest =
            bgra.iter().fold(0xcbf29ce484222325_u64, |sum, &v| (sum ^ u64::from(v)).wrapping_mul(0x100000001b3));
        assert_eq!(digest, expected, "height {height}");
    }
}

#[test]
fn invalid_mesh_inputs() {
    let colors = [[0.; 3]; 9];
    let points = [[0.; 2]; 9];
    for height in [0, 1, 321, usize::MAX] {
        assert!(mesh_background(&colors, &points, height).is_none());
    }
    assert!(mesh_background(&[[f64::NAN; 3]; 9], &points, 2).is_none());
    assert!(mesh_background(&colors, &[[1.01, 0.]; 9], 2).is_none());
    assert_eq!(mesh_background(&colors, &points, 2).unwrap(), [0, 0, 0, 255].repeat(158));
}
