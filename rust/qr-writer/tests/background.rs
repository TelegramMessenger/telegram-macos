use telegram_qr_writer::{mesh_background, mesh_points};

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

#[test]
fn the_corners_stay_and_the_inner_points_keep_inside() {
    for step in 0..55 {
        let points = mesh_points(f64::from(step) * 3.7);
        assert_eq!([0, 2, 6, 8].map(|i| points[i]), [[0., 0.], [1., 0.], [0., 1.], [1., 1.]]);
        assert_eq!([points[1][1], points[3][0], points[5][0], points[7][1]], [0., 0., 1., 1.]);
        let inner = [points[1][0], points[3][1], points[4][0], points[4][1], points[5][1], points[7][0]];
        assert!(inner.iter().all(|value| (0.08..=0.92).contains(value)), "{step}");
    }
}

#[test]
fn the_two_meshes_of_the_app_match_swift() {
    for (time, expected) in [
        (0., [0x3f00_0000, 0x3f2b_1554, 0x3f22_b10f, 0x3f30_9daf, 0x3f07_39b0, 0x3f33_362d]),
        (9., [0x3f09_9de3, 0x3ed8_7671, 0x3f13_c4ec, 0x3ea4_d354, 0x3ed1_26d4, 0x3e93_d247]),
    ] {
        let points = mesh_points(time);
        let inner = [points[1][0], points[3][1], points[4][0], points[4][1], points[5][1], points[7][0]];
        assert_eq!(inner.map(|value| (value as f32).to_bits()), expected);
    }
}
