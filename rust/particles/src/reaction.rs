use std::sync::OnceLock;

pub const FRAME_RATE: f64 = 60.0;
pub const FRAME_COUNT: f64 = 91.0;
pub const COPIES: usize = 7;

const PARENT_SCALE: f64 = 0.99;
const STEPS: usize = 96;
const SCALE_EASING: [f64; 4] = [0.167, 0.167, 0.833, 0.833];
const FADE_EASING: [f64; 4] = [0.3, 0.0, 0.4, 1.0];

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Sample {
    pub position: [f64; 2],
    pub scale: [f64; 2],
    pub opacity: f64,
}

struct Key {
    time: f64,
    value: [f64; 2],
    easing: [f64; 4],
    leaving: [f64; 2],
    arriving: [f64; 2],
}

struct Piece {
    in_point: f64,
    out_point: f64,
    position: &'static [Key],
    scale: &'static [Key],
    opacity: &'static [Key],
}

const fn path(time: f64, value: [f64; 2], easing: [f64; 4], leaving: [f64; 2], arriving: [f64; 2]) -> Key {
    Key { time, value, easing, leaving, arriving }
}

const fn key(time: f64, value: [f64; 2], easing: [f64; 4]) -> Key {
    path(time, value, easing, [0.0; 2], [0.0; 2])
}

const fn end(time: f64, value: [f64; 2]) -> Key {
    key(time, value, [0.0; 4])
}

const fn size(time: f64, x: f64, y: f64) -> Key {
    key(time, [x, y], SCALE_EASING)
}

const fn fade(time: f64) -> Key {
    key(time, [100.0, 0.0], FADE_EASING)
}

#[rustfmt::skip]
static PIECES: [Piece; COPIES] = [
    Piece {
        in_point: 3.0, out_point: 46.0,
        position: &[
            path(3.0, [-3.909, -18.385], [0.195, 0.205, 0.504, 0.922], [0.0, 0.0], [0.0, 0.0]),
            path(13.0, [-22.092, -88.1], [0.279, 0.04, 0.46, 1.0], [0.0, 0.0], [0.0, 0.0]),
            end(59.0, [-31.592, 275.598]),
        ],
        scale: &[size(4.0, 12.0, 12.0), size(13.0, 20.0, 20.0), size(36.0, 28.0, 28.0), end(47.0, [4.0, 4.0])],
        opacity: &[fade(41.0), end(48.884765625, [0.0, 0.0])],
    },
    Piece {
        in_point: 3.0, out_point: 49.0,
        position: &[
            path(3.0, [-23.388, -13.688], [0.02, 0.0, 0.109, 0.548], [10.707, -41.715], [-38.374, 0.791]),
            path(13.0, [45.744, -148.649], [0.474, 0.378, 0.708, 1.0], [43.367, -0.894], [-12.625, -246.426]),
            end(61.0, [172.813, 307.068]),
        ],
        scale: &[size(3.0, -8.0, 8.0), size(13.0, -14.0, 14.0), size(43.0, -21.0, 21.0), end(52.0, [-4.0, 4.0])],
        opacity: &[fade(43.0), end(53.0, [0.0, 0.0])],
    },
    Piece {
        in_point: 4.0, out_point: 53.0,
        position: &[
            path(4.0, [-25.479, -36.14], [0.137, 0.309, 0.417, 0.808], [-14.958, -20.45], [37.448, -4.406]),
            path(17.0, [-144.226, -140.579], [0.385, 0.212, 0.434, 1.0], [-42.843, 5.041], [0.0, 0.0]),
            end(73.47265625, [-222.086, 269.091]),
        ],
        scale: &[
            key(4.0, [15.0, 15.0], [0.167, 0.167, 0.8, 1.0]),
            key(42.0, [24.0, 24.0], [0.167, 0.175, 0.833, 0.833]),
            end(55.0, [5.0, 5.0]),
        ],
        opacity: &[fade(47.0), end(55.8671875, [0.0, 0.0])],
    },
    Piece {
        in_point: 8.0, out_point: 61.0,
        position: &[
            path(7.0, [0.959, -4.44], [0.02, 0.0, 0.266, 0.874], [-18.201, -59.818], [35.75, 1.133]),
            path(19.0, [-62.024, -177.109], [0.556, 0.158, 0.708, 1.0], [-53.216, 3.549], [0.0, 0.0]),
            end(74.0, [-112.134, 339.231]),
        ],
        scale: &[size(8.0, -12.0, 12.0), size(53.0, -24.0, 24.0), end(63.0, [-4.0, 4.0])],
        opacity: &[fade(55.0), end(65.0, [0.0, 0.0])],
    },
    Piece {
        in_point: 5.0, out_point: 67.0,
        position: &[
            path(5.0, [25.869, -26.788], [0.02, 0.0, 0.069, 0.731], [14.597, -73.616], [-41.626, 1.096]),
            path(20.0, [98.524, -213.609], [0.466, 0.207, 0.705, 1.0], [50.945, -1.349], [-11.393, -177.824]),
            end(76.0, [194.127, 275.605]),
        ],
        scale: &[size(5.0, 8.0, 8.0), size(13.0, 15.0, 15.0), size(57.842, 20.0, 20.0), end(69.0, [7.0, 7.0])],
        opacity: &[fade(60.0), end(70.109375, [0.0, 0.0])],
    },
    Piece {
        in_point: 5.0, out_point: 72.0,
        position: &[
            path(5.0, [-13.449, -6.509], [0.02, 0.0, 0.1, 1.0], [0.0, 0.0], [-14.652, 1.25]),
            path(21.0, [-3.854, -220.909], [0.43, 0.0, 0.767, 0.698], [15.073, -1.286], [0.606, -106.051]),
            end(79.0, [24.793, 345.5]),
        ],
        scale: &[
            key(7.0, [-10.0, 10.0], [0.2, 0.0, 0.7, 1.0]),
            key(62.0, [-24.0, 24.0], [0.27, 0.0, 0.45, 1.0]),
            end(75.0, [-8.0, 5.0]),
        ],
        opacity: &[fade(66.0), end(77.0, [0.0, 0.0])],
    },
    Piece {
        in_point: 8.0, out_point: 56.0,
        position: &[
            path(8.0, [-4.388, -33.688], [0.02, 0.0, 0.109, 0.78], [5.707, -35.715], [-29.498, -0.693]),
            path(19.0, [31.744, -160.649], [0.474, 0.154, 0.708, 1.0], [38.182, 0.896], [-12.625, -187.426]),
            end(67.0, [98.813, 287.068]),
        ],
        scale: &[size(8.0, 8.0, 8.0), size(19.0, 14.0, 14.0), size(50.0, 17.0, 17.0), end(60.0, [5.0, 5.0])],
        opacity: &[fade(50.0), end(60.0, [0.0, 0.0])],
    },
];

struct Arc {
    points: [[f64; 2]; STEPS + 1],
    lengths: [f64; STEPS + 1],
}

impl Arc {
    fn new(from: &Key, to: &Key) -> Self {
        let [p0, p3] = [from.value, to.value];
        let p1 = [p0[0] + from.leaving[0], p0[1] + from.leaving[1]];
        let p2 = [p3[0] + from.arriving[0], p3[1] + from.arriving[1]];
        let mut arc = Self { points: [p0; STEPS + 1], lengths: [0.0; STEPS + 1] };
        for step in 1..=STEPS {
            let t = step as f64 / STEPS as f64;
            let u = 1.0 - t;
            let (a, b, c, d) = (u * u * u, 3.0 * u * u * t, 3.0 * u * t * t, t * t * t);
            let point: [f64; 2] = std::array::from_fn(|i| a * p0[i] + b * p1[i] + c * p2[i] + d * p3[i]);
            let last = arc.points[step - 1];
            arc.lengths[step] = arc.lengths[step - 1] + (point[0] - last[0]).hypot(point[1] - last[1]);
            arc.points[step] = point;
        }
        arc
    }

    fn point(&self, fraction: f64) -> [f64; 2] {
        let fraction = if fraction < 1.0 { fraction } else { 1.0 };
        let fraction = if fraction >= 0.0 { fraction } else { 0.0 };
        let target = fraction * self.lengths[STEPS];
        let index = 1 + self.lengths[1..STEPS].partition_point(|length| *length < target);
        let span = self.lengths[index] - self.lengths[index - 1];
        let t = if span > 0.0 { (target - self.lengths[index - 1]) / span } else { 0.0 };
        let [a, b] = [self.points[index - 1], self.points[index]];
        std::array::from_fn(|i| a[i] + (b[i] - a[i]) * t)
    }
}

fn arcs() -> &'static [[Option<Box<Arc>>; 2]; COPIES] {
    static ARCS: OnceLock<[[Option<Box<Arc>>; 2]; COPIES]> = OnceLock::new();
    ARCS.get_or_init(|| {
        std::array::from_fn(|copy| {
            std::array::from_fn(|index| {
                let [from, to] = [&PIECES[copy].position[index], &PIECES[copy].position[index + 1]];
                let is_curved = from.leaving.iter().chain(&from.arriving).any(|tangent| *tangent != 0.0);
                is_curved.then(|| Box::new(Arc::new(from, to)))
            })
        })
    })
}

fn timing(x: f64, [x1, y1, x2, y2]: [f64; 4]) -> f64 {
    let coordinate = |t: f64, a: f64, b: f64| {
        let u = 1.0 - t;
        3.0 * u * u * t * a + 3.0 * u * t * t * b + t * t * t
    };
    let (mut low, mut high, mut t) = (0.0, 1.0, x);
    for _ in 0..48 {
        let value = coordinate(t, x1, x2);
        if (value - x).abs() < 1e-7 {
            break;
        }
        if value < x {
            low = t;
        } else {
            high = t;
        }
        t = (low + high) / 2.0;
    }
    coordinate(t, y1, y2)
}

fn value(keys: &[Key], frame: f64, arcs: Option<&[Option<Box<Arc>>; 2]>) -> [f64; 2] {
    let (first, last) = (&keys[0], &keys[keys.len() - 1]);
    if frame <= first.time {
        return first.value;
    }
    if frame >= last.time {
        return last.value;
    }
    let mut index = 0;
    while index + 1 < keys.len() && keys[index + 1].time <= frame {
        index += 1;
    }
    let [from, to] = [&keys[index], &keys[index + 1]];
    let eased = timing((frame - from.time) / (to.time - from.time), from.easing);
    if let Some(arc) = arcs.and_then(|arcs| arcs[index].as_ref()) {
        return arc.point(eased);
    }
    std::array::from_fn(|i| from.value[i] + (to.value[i] - from.value[i]) * eased)
}

pub fn duration() -> f64 {
    FRAME_COUNT / FRAME_RATE
}

pub fn sample(copy: usize, frame: f64) -> Option<Sample> {
    let piece = PIECES.get(copy)?;
    let local = value(piece.position, frame, Some(&arcs()[copy]));
    let scale = value(piece.scale, frame, None);
    let is_visible = frame >= piece.in_point && frame < piece.out_point;
    let opacity = if is_visible { value(piece.opacity, frame, None)[0] / 100.0 } else { 0.0 };
    let opacity = if opacity < 1.0 { opacity } else { 1.0 };
    Some(Sample {
        position: [local[0] * PARENT_SCALE, -(local[1] * PARENT_SCALE)],
        scale: [scale[0] / 100.0 * PARENT_SCALE, scale[1] / 100.0 * PARENT_SCALE],
        opacity: if opacity >= 0.0 { opacity } else { 0.0 },
    })
}

pub fn tracks() -> Vec<Vec<Sample>> {
    let steps = (duration() * 120.0).ceil() as usize;
    let at = |copy, step| sample(copy, FRAME_COUNT * step as f64 / steps as f64);
    (0..COPIES).map(|copy| (0..=steps).filter_map(|step| at(copy, step)).collect()).collect()
}
