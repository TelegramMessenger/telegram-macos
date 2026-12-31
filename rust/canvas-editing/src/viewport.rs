use telegram_canvas_strokes::Point;

#[derive(Clone, Copy, Debug)]
pub struct Frame {
    pub origin: Point,
    pub size: [f64; 2],
}

#[derive(Clone, Copy, Debug)]
pub struct Viewport {
    pub size: [f64; 2],
    pub image: [f64; 2],
    pub zoom: f64,
    offset: Point,
}

fn at_least_one(value: f64) -> f64 {
    if value >= 1.0 { value } else { 1.0 }
}

impl Viewport {
    pub fn new(size: [f64; 2], image: [f64; 2]) -> Self {
        Self { size, image, zoom: 1.0, offset: [0.0, 0.0] }
    }

    fn fitted(&self) -> [f64; 2] {
        let limit = self.size.map(at_least_one);
        let mut result = self.image;
        if result[0] > limit[0] {
            let wide = if 1.0 >= result[0] { 1.0 } else { result[0] };
            result = [limit[0], (result[1] * limit[0] / wide).ceil()];
        }
        if result[1] > limit[1] {
            let high = if 1.0 >= result[1] { 1.0 } else { result[1] };
            result = [(result[0] * limit[1] / high).ceil(), limit[1]];
        }
        result
    }

    fn scaled(&self) -> [f64; 2] {
        self.fitted().map(|side| side * self.zoom)
    }

    pub fn frame(&self) -> Frame {
        let content = self.scaled();
        let origin = [0, 1].map(|axis| {
            let (side, content, offset) = (self.size[axis], content[axis], self.offset[axis]);
            let centered = (side - content) / 2.0;
            if content > side {
                let low = side - content;
                let moved = centered + offset;
                let kept = if moved >= low { moved } else { low };
                if kept < 0.0 { kept } else { 0.0 }
            } else {
                centered
            }
        });
        Frame { origin, size: content }
    }

    pub fn scale(&self) -> f64 {
        self.scaled()[0] / at_least_one(self.image[0])
    }

    pub fn center(&self) -> Point {
        self.size.map(|side| side / 2.0)
    }

    pub fn reference(&self, [x, y]: Point) -> Point {
        let (origin, scale) = (self.frame().origin, self.scale());
        [(x - origin[0]) / scale, (y - origin[1]) / scale]
    }

    pub fn canvas(&self, [x, y]: Point) -> Point {
        let (origin, scale) = (self.frame().origin, self.scale());
        [origin[0] + x * scale, origin[1] + y * scale]
    }

    pub fn set_zoom(&mut self, value: f64, anchor: Option<Point>) {
        let anchor = anchor.unwrap_or_else(|| self.center());
        let held = self.reference(anchor);
        let least = if value < 3.0 { value } else { 3.0 };
        self.zoom = if least >= 1.0 { least } else { 1.0 };
        let (content, scale) = (self.scaled(), self.scale());
        self.offset = [0, 1].map(|axis| anchor[axis] - held[axis] * scale - (self.size[axis] - content[axis]) / 2.0);
        self.clamp();
    }

    pub fn scroll(&mut self, dx: f64, dy: f64) {
        self.offset = [self.offset[0] + dx, self.offset[1] + dy];
        self.clamp();
    }

    fn clamp(&mut self) {
        let content = self.scaled();
        let shown = self.frame().origin;
        self.offset = [0, 1].map(|axis| shown[axis] - (self.size[axis] - content[axis]) / 2.0);
    }
}

pub fn stroke_width(marker: bool, normalized: f64, width: f64, height: f64) -> f64 {
    let long = if height >= width { height } else { width };
    let larger = |a: f64, b: f64| if b >= a { b } else { a };
    let (low, high) = if marker {
        (larger(10.0, long * 0.01), larger(20.0, long * 0.09))
    } else {
        (larger(1.0, long * 0.002), larger(10.0, long * 0.07))
    };
    low + (high - low) * normalized
}

pub fn line_width(normalized: f64, width: f64, height: f64) -> f64 {
    let long = if height >= width { height } else { width };
    let larger = |a: f64, b: f64| if b >= a { b } else { a };
    let minimum = larger(10.0, long * 0.01);
    minimum + (larger(10.0, long * 0.05) - minimum) * normalized
}
