use telegram_canvas_strokes::manipulation::{
    Placement, Resize, magnified, minimum_side, moved, resized, tail, turned,
};

const PLACEMENT: Placement = Placement {
    origin: [10.0, 20.0],
    view_scale: 2.0,
    position: [100.0, 50.0],
    rotation: 0.0,
    scale: 0.5,
};

#[test]
fn handles_follow_the_item() {
    let handles = PLACEMENT.resize_handles([40.0, 20.0]);
    let expected = [
        [-1, -1],
        [0, -1],
        [1, -1],
        [-1, 0],
        [1, 0],
        [-1, 1],
        [0, 1],
        [1, 1],
    ]
    .map(|[dx, dy]: [i8; 2]| {
        (
            [dx, dy],
            [210.0 + 20.0 * f64::from(dx), 120.0 + 10.0 * f64::from(dy)],
        )
    });
    assert_eq!(handles, expected);
    assert_eq!(
        PLACEMENT.edge_handles([40.0, 20.0], 4.0),
        [[186.0, 120.0], [234.0, 120.0]]
    );
    assert_eq!(PLACEMENT.outline([40.0, 20.0], 3.0), [46.0, 26.0]);
    assert_eq!(
        PLACEMENT.tail_handle([40.0, 20.0], [0.25, 5.0], true),
        [220.0, 135.0]
    );
}

#[test]
fn moving_and_turning_snap() {
    let found = moved([98.0, 10.0], [1.0, 0.0], [200.0, 100.0], 100.0, 1.0);
    assert_eq!(
        (found.position, found.snaps_x, found.snaps_y),
        ([100.0, 10.0], true, false)
    );
    for (x, snaps_x) in [(98.1, true), (97.9, false), (101.9, true), (102.1, false)] {
        assert_eq!(
            moved([x, 10.0], [0.0, 0.0], [200.0, 100.0], 100.0, 1.0).snaps_x,
            snaps_x,
            "{x}"
        );
    }
    let found = turned(1.0, 0.0, [0.0, 0.0], [10.0, 0.0], [10.0, 9.3]);
    assert!(found.snaps && found.rotation == std::f64::consts::FRAC_PI_4);
    let found = turned(1.0, 0.0, [0.0, 0.0], [10.0, 0.0], [20.0, 0.5]);
    assert!(found.snaps && found.rotation == 0.0 && found.scale > 2.0);
}

#[test]
fn sizes_keep_their_smallest_side() {
    let resize = Resize {
        handle: [1, 0],
        delta: [-50.0, 9.0],
        scale: 1.0,
        rotation: 0.0,
        minimum: 5.0,
        keeps_aspect: false,
    };
    assert_eq!(resized([20.0, 10.0], resize), ([5.0, 10.0], [-7.5, 0.0]));
    assert_eq!(magnified([20.0, 10.0], 0.1, 5.0), [5.0, 5.0]);
    assert_eq!(minimum_side([200.0, 100.0]), 5.0);
    assert_eq!(tail([0.0, 40.0], [20.0, 10.0]), [0.5, 10.0]);
}
