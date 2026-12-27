use crate::Point;

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Placement {
    pub origin: Point,
    pub view_scale: f64,
    pub position: Point,
    pub rotation: f64,
    pub scale: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Moved {
    pub position: Point,
    pub snaps_x: bool,
    pub snaps_y: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Turned {
    pub scale: f64,
    pub rotation: f64,
    pub snaps: bool,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Resize {
    pub handle: [i8; 2],
    pub delta: Point,
    pub scale: f64,
    pub rotation: f64,
    pub minimum: f64,
    pub keeps_aspect: bool,
}

fn smaller(a: f64, b: f64) -> f64 {
    if b < a { b } else { a }
}

fn larger(a: f64, b: f64) -> f64 {
    if b >= a { b } else { a }
}

fn rotated([x, y]: Point, angle: f64) -> Point {
    let (sine, cosine) = (angle.sin(), angle.cos());
    [x * cosine - y * sine, x * sine + y * cosine]
}

impl Placement {
    pub fn apply(&self, [x, y]: Point) -> Point {
        let turned = rotated([x * self.scale, y * self.scale], self.rotation);
        self.canvas([self.position[0] + turned[0], self.position[1] + turned[1]])
    }

    pub fn canvas(&self, [x, y]: Point) -> Point {
        [
            self.origin[0] + x * self.view_scale,
            self.origin[1] + y * self.view_scale,
        ]
    }

    pub fn edge_handles(&self, [width, _]: [f64; 2], inset: f64) -> [Point; 2] {
        let reach = width / 2.0 + inset / larger(0.001, self.view_scale * self.scale);
        [self.apply([-reach, 0.0]), self.apply([reach, 0.0])]
    }

    pub fn resize_handles(&self, [width, height]: [f64; 2]) -> [([i8; 2], Point); 8] {
        [
            [-1, -1],
            [0, -1],
            [1, -1],
            [-1, 0],
            [1, 0],
            [-1, 1],
            [0, 1],
            [1, 1],
        ]
        .map(|[dx, dy]| {
            (
                [dx, dy],
                self.apply([f64::from(dx) * width / 2.0, f64::from(dy) * height / 2.0]),
            )
        })
    }

    pub fn tail_handle(&self, [width, height]: [f64; 2], [x, y]: Point, mirrored: bool) -> Point {
        let x = if mirrored { 0.5 - x } else { x - 0.5 };
        self.apply([x * width, height / 2.0 + y])
    }

    pub fn outline(&self, [width, height]: [f64; 2], inset: f64) -> [f64; 2] {
        [width, height].map(|side| side * self.view_scale * self.scale + inset * 2.0)
    }
}

pub fn minimum_side([width, height]: [f64; 2]) -> f64 {
    smaller(width, height) * 0.05
}

pub fn moved(
    [x, y]: Point,
    offset: Point,
    image: [f64; 2],
    view_width: f64,
    view_scale: f64,
) -> Moved {
    let middle = [image[0] / 2.0, image[1] / 2.0];
    let range = 0.02 * view_width / view_scale;
    let (x, y) = (x + offset[0], y + offset[1]);
    let (snaps_x, snaps_y) = ((x - middle[0]).abs() < range, (y - middle[1]).abs() < range);
    let position = [
        if snaps_x { middle[0] } else { x },
        if snaps_y { middle[1] } else { y },
    ];
    Moved {
        position,
        snaps_x,
        snaps_y,
    }
}

pub fn turned(scale: f64, rotation: f64, center: Point, start: Point, point: Point) -> Turned {
    let [from_x, from_y] = [start[0] - center[0], start[1] - center[1]];
    let [to_x, to_y] = [point[0] - center[0], point[1] - center[1]];
    let scale = larger(
        0.05,
        scale * to_x.hypot(to_y) / larger(1.0, from_x.hypot(from_y)),
    );
    let angle = rotation + to_y.atan2(to_x) - from_y.atan2(from_x);
    let step = std::f64::consts::PI / 4.0;
    let nearest = (angle / step).round() * step;
    let snaps = (angle - nearest).abs() < 0.06;
    Turned {
        scale,
        rotation: if snaps { nearest } else { angle },
        snaps,
    }
}

pub fn resized([width, height]: [f64; 2], resize: Resize) -> ([f64; 2], Point) {
    let Resize {
        handle: [dx, dy],
        delta,
        scale,
        rotation,
        minimum,
        keeps_aspect,
    } = resize;
    let [dx, dy] = [f64::from(dx), f64::from(dy)];
    let local = rotated(delta, -rotation);
    let mut wide = if dx == 0.0 {
        width
    } else {
        larger(minimum, width + dx * local[0] / scale)
    };
    let mut high = if dy == 0.0 {
        height
    } else {
        larger(minimum, height + dy * local[1] / scale)
    };
    if keeps_aspect {
        let side = if dy == 0.0 {
            wide
        } else if dx == 0.0 {
            high
        } else {
            larger(wide, high)
        };
        (wide, high) = (side, side);
    }
    let shift = [
        dx * (wide - width) / 2.0 * scale,
        dy * (high - height) / 2.0 * scale,
    ];
    ([wide, high], rotated(shift, rotation))
}

pub fn magnified(size: [f64; 2], factor: f64, minimum: f64) -> [f64; 2] {
    size.map(|side| larger(minimum, side * factor))
}

pub fn tail([x, y]: Point, [width, height]: [f64; 2]) -> Point {
    let across = (x + width / 2.0) / larger(1.0, width);
    [
        larger(0.0, smaller(1.0, across)),
        larger(0.0, smaller(height, y - height / 2.0)),
    ]
}
