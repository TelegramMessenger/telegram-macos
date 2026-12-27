use telegram_chat_position::*;

fn test_lines() -> Lines {
    Lines::new(2_000, 200, 1_800, 40, 80, PixelScale::TWO)
}

fn assert_conversion(convert: impl Fn(f64) -> Px, cases: &[(f64, Px)]) {
    for &(input, expected) in cases {
        assert_eq!(convert(input), expected, "input {input}");
    }
}

#[test]
fn testLinesVisibilityMidAndMetrics() {
    let lines = test_lines();
    for &(top, bottom, visible) in &[
        (100, 200, 0),
        (100, 201, 1),
        (1_800, 1_900, 0),
        (1_799, 1_900, 1),
        (0, 2_000, 1_600),
        (500, 700, 200),
        (0, 150, 0),
        (1_900, 2_000, 0),
        (600, 600, 0),
    ] {
        assert_eq!(lines.visible_px(top, bottom), visible);
        assert_eq!(lines.is_visible(top, bottom), visible > 0);
    }
    for &(top, bottom, full) in &[
        (200, 1_800, true),
        (200, 201, true),
        (1_799, 1_800, true),
        (199, 1_800, false),
        (200, 1_801, false),
        (199, 300, false),
        (1_700, 1_801, false),
    ] {
        assert_eq!(lines.is_fully_visible(top, bottom), full);
    }
    for &(top, bottom, expected) in &[
        (200, 1_800, 1_000),
        (1, 4, 2),
        (-3, 0, -2),
        (-3, -2, -3),
        (-4, 0, -2),
        (0, 1, 0),
    ] {
        assert_eq!(Lines::new(100, top, bottom, 0, 0, PixelScale::TWO).mid_px(), expected);
    }
    assert_eq!(
        [
            lines.readable_px(),
            lines.pin_line_px(),
            lines.y(Line::Top),
            lines.y(Line::Mid),
            lines.y(Line::Bottom),
            lines.epsilon_px(),
        ],
        [1_600, 1_760, 200, 1_000, 1_800, 1]
    );
    assert_eq!(Lines::new(100, 0, 100, 0, 0, PixelScale::new(1)).epsilon_px(), 0);
}

#[test]
fn testMotionCurveNavigationControlPointsAndSpringDuration() {
    let overshoot: f32 = 1.0_f32 + 0.4_f32 / 3.0_f32;
    assert_eq!(
        MotionCurve::NAVIGATION,
        MotionCurve::Bezier { x1: 0.5, y1: overshoot as f64, x2: 1.0, y2: 1.0, duration: 0.35 }
    );
    let omega = 9.23_f64 / 0.35_f64;
    let spring = MotionCurve::Spring { mass: 1.0, stiffness: omega * omega, damping: 2.0 * omega, duration: 0.35, delay: 0.1 };
    assert!((spring.duration() - 0.45).abs() <= 1e-12);
}

#[test]
fn testPixelScaleConversionsBoundsAndClamping() {
    let max_height = i32::MAX as Px;
    let limit = PixelScale::LIMIT_PX;
    assert_eq!(RowSpec::MAX_HEIGHT_PX, max_height);
    assert_eq!(limit, 1 << 53);
    assert_eq!(PixelScale::FACTOR_MIN..=PixelScale::FACTOR_MAX, 1..=64);
    assert_conversion(
        |x| PixelScale::TWO.height_px(x),
        &[
            (10.25, 21),
            (10.0, 20),
            (10.5, 21),
            (0.0001, 1),
            (0.0, 0),
            (-3.0, 0),
            (f64::NAN, 2),
            (f64::INFINITY, 2),
            (f64::NEG_INFINITY, 2),
            (f64::MAX, max_height),
            (1e10, max_height),
            (1e300, max_height),
            (-f64::MAX, 0),
        ],
    );
    assert_conversion(
        |x| PixelScale::new(1).height_px(x),
        &[(10.25, 11), (2_147_483_647.0, max_height), (2_147_483_648.0, max_height)],
    );
    assert_eq!(PixelScale::new(3).height_px(1.0 / 3.0), 1);
    assert_eq!(PixelScale::new(3).height_px(f64::NAN), 3);
    assert_conversion(
        |x| PixelScale::TWO.px(x),
        &[
            (-0.25, -1),
            (0.25, 1),
            (0.24, 0),
            (-0.24, 0),
            (10.75, 22),
            (-10.75, -22),
            (f64::NAN, 0),
            (f64::INFINITY, 0),
            (f64::NEG_INFINITY, 0),
            (1e19, limit),
            (-1e19, -limit),
            (f64::MAX, limit),
            (-f64::MAX, -limit),
        ],
    );
    assert_conversion(
        |x| PixelScale::new(1).px(x),
        &[(2.5, 3), (-2.5, -3), ((1i64 << 52) as f64, 1 << 52)],
    );
    assert_eq!(
        [PixelScale::TWO.points(21), PixelScale::TWO.points(-3), PixelScale::new(1).points(7)],
        [10.5, -1.5, 7.0]
    );
    for value in [0, 1, 7, 255, 1_000_001] {
        assert_eq!(PixelScale::TWO.px(PixelScale::TWO.points(value)), value);
        assert_eq!(PixelScale::TWO.height_px(PixelScale::TWO.points(value)), value);
    }
    assert_conversion(
        |x| PixelScale::from_backing_scale(x).factor(),
        &[
            (0.0, 1),
            (1.0, 1),
            (1.5, 2),
            (2.0, 2),
            (3.0, 3),
            (-2.0, 1),
            (f64::NAN, 1),
            (f64::INFINITY, 1),
            (1e9, 64),
        ],
    );
    for &(input, expected) in &[(0, 1), (-5, 1), (64, 64), (1_000, 64), (i64::MAX, 64)] {
        assert_eq!(PixelScale::new(input).factor(), expected);
    }
}

#[test]
fn testRowSpecHeightClampingAndMutation() {
    let max_height = i32::MAX as Px;
    assert_eq!(RowSpec::new(RowKey(1), -4, RowFlags::EMPTY, HistoryOrder::new(1, 0), false).height_px(), 0);
    assert_eq!(RowSpec::new(RowKey(1), max_height + 10, RowFlags::EMPTY, HistoryOrder::new(1, 0), false).height_px(), max_height);
    let mut spec = RowSpec::new(RowKey(1), 77, RowFlags::EMPTY, HistoryOrder::new(1, 0), false);
    for &(height, expected) in &[
        (max_height + 10, max_height),
        (u32::MAX as Px + 1, max_height),
        (-4, 0),
        (max_height, max_height),
        (0, 0),
        (120, 120),
    ] {
        spec.set_height_px(height);
        assert_eq!(spec.height_px(), expected);
    }
    spec.set_height_px(max_height);
    let next = spec.height_px() + 1;
    spec.set_height_px(next);
    assert_eq!(spec.height_px(), max_height);
    let mut rows = vec![
        RowSpec::new(RowKey(1), 10, RowFlags::EMPTY, HistoryOrder::new(1, 0), false),
        RowSpec::new(RowKey(2), 20, RowFlags::EMPTY, HistoryOrder::new(2, 0), false),
    ];
    rows[0].set_height_px(u32::MAX as Px + 1);
    rows[1].set_height_px(-1);
    let mut geometry = RowGeometry::new();
    geometry.insert(&rows, 0);
    assert_eq!(geometry.total_px(), rows[0].height_px() + rows[1].height_px());
}

#[test]
fn testDecodingValidatesPixelScaleAndRowSpecBounds() {
    assert_eq!(PixelScale::try_from_factor(2), Some(PixelScale::TWO));
    assert_eq!(PixelScale::try_from_factor(64).map(|s| s.factor()), Some(64));
    for corrupt in [0, -1, 65, i64::MAX] {
        assert_eq!(PixelScale::try_from_factor(corrupt), None, "factor {corrupt}");
    }
    assert_eq!(PixelScale::try_from_factor(3).map(|s| s.factor()), Some(3));

    let spec = RowSpec::new(RowKey(7), 77, RowFlags::DATE_HEADER, HistoryOrder::new(9, -1), true);
    assert_eq!(
        RowSpec::try_new_exact(spec.key, spec.height_px(), spec.flags, spec.order, spec.is_arrival),
        Some(spec)
    );
    for corrupt in [i32::MAX as Px + 1, u32::MAX as Px + 1, -1, Px::MIN, Px::MAX] {
        assert_eq!(
            RowSpec::try_new_exact(spec.key, corrupt, spec.flags, spec.order, spec.is_arrival),
            None,
            "height {corrupt}"
        );
    }
    for edge in [0 as Px, i32::MAX as Px] {
        let decoded = RowSpec::try_new_exact(spec.key, edge, spec.flags, spec.order, spec.is_arrival).expect("edge valid");
        assert_eq!(decoded.height_px(), edge);
        assert_eq!(decoded.key, spec.key);
        assert_eq!(decoded.flags, spec.flags);
        assert_eq!(decoded.order, spec.order);
        assert_eq!(decoded.is_arrival, spec.is_arrival);
    }
}
