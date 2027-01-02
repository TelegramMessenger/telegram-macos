use super::picture::Image;
use super::shade::{Canvas, byte, mix, smoothstep};

#[derive(Clone, Copy, Debug)]
pub struct Dust<'a> {
    pub grains: &'a [[f32; 8]],
    pub background: f32,
    pub canvas: Canvas,
    pub origin: [f32; 2],
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Grains {
    pub left: usize,
    pub top: usize,
    pub image: Image,
}

const CHUNK: usize = 32;

struct Grain {
    x: f32,
    y: f32,
    radius: f32,
    corners: [f32; 4],
    gray: f32,
}

impl Grain {
    fn new(
        background: f32,
        canvas: Canvas,
        origin: [f32; 2],
        rows: usize,
        [x, y, radius, alpha, shade, ..]: [f32; 8],
    ) -> Option<Self> {
        if alpha <= 0.0 || radius <= 0.0 {
            return None;
        }
        let Canvas { width, height, scale } = canvas;
        let across = |x: f32| smoothstep(4.0, 20.0, x) * smoothstep(4.0, 20.0, width - x);
        let up = |y: f32| smoothstep(4.0, 28.0, y) * smoothstep(8.0, 40.0, height - y);
        let (x, y) = (origin[0] + x, origin[1] + y);
        let (left, right, low, high) = (across(x - radius), across(x + radius), up(y - radius), up(y + radius));
        let corners = [left * low, right * low, left * high, right * high].map(|corner| corner * alpha);
        let gray = mix(background, if background > 0.5 { 0.52 } else { 0.8 }, shade);
        let is_seen = corners.iter().any(|corner| *corner > 0.0);
        is_seen.then_some(Self { x: x * scale, y: rows as f32 - y * scale, radius: radius * scale, corners, gray })
    }

    fn put(&self, pixels: &mut [[u8; 4]], width: usize, start: [i64; 2], end: [i64; 2]) {
        let [near_left, near_right, far_left, far_right] = self.corners;
        let reach = |place: f32, axis: usize| {
            let first = ((place - self.radius) as i64).max(start[axis]);
            first..((place + self.radius) as i64 + 1).min(end[axis])
        };
        let (columns, rows) = (reach(self.x, 0), reach(self.y, 1));
        for row in rows {
            let y = (self.y - row as f32 - 0.5) / self.radius;
            let high = (y + 1.0) / 2.0;
            let line = (row - start[1]) as usize * width;
            let mut column = columns.start;
            while column < columns.end {
                let count = ((columns.end - column) as usize).min(CHUNK);
                let mut alphas = [0.0f32; CHUNK];
                for (step, slot) in alphas[..count].iter_mut().enumerate() {
                    let x = (((column + step as i64) as i32) as f32 + 0.5 - self.x) / self.radius;
                    let distance = x * x + y * y;
                    let right = (x + 1.0) / 2.0;
                    let fade = if right + high <= 1.0 {
                        near_left + (near_right - near_left) * right + (far_left - near_left) * high
                    } else {
                        far_right + (far_left - far_right) * (1.0 - right) + (near_right - far_right) * (1.0 - high)
                    };
                    let alpha = fade * (1.0 - smoothstep(0.4, 1.0, distance.sqrt()));
                    *slot = if distance >= 1.0 { 0.0 } else { alpha };
                }
                let first = line + (column - start[0]) as usize;
                for (pixel, &alpha) in pixels[first..first + count].iter_mut().zip(&alphas) {
                    if alpha > 0.0 {
                        let over =
                            |level: f32, under: u8| byte(level * alpha * 255.0 + f32::from(under) * (1.0 - alpha));
                        let gray = over(self.gray, pixel[0]);
                        *pixel = [gray, gray, gray, over(1.0, pixel[3])];
                    }
                }
                column += count as i64;
            }
        }
    }
}

pub struct Cloud {
    grains: Vec<Grain>,
    start: [i64; 2],
    end: [i64; 2],
}

impl Cloud {
    pub fn new(
        background: f32,
        canvas: Canvas,
        origin: [f32; 2],
        grains: impl Iterator<Item = [f32; 8]>,
    ) -> Option<Self> {
        let (columns, rows) = canvas.pixels()?;
        let grains = grains.filter_map(|grain| Grain::new(background, canvas, origin, rows, grain)).collect::<Vec<_>>();
        let first = grains.first()?;
        let (mut least, mut most, mut reach) = ([first.x, first.y], [first.x, first.y], 0f32);
        for grain in &grains {
            least = [least[0].min(grain.x), least[1].min(grain.y)];
            most = [most[0].max(grain.x), most[1].max(grain.y)];
            reach = reach.max(grain.radius);
        }
        let start = least.map(|place| ((place - reach) as i64).max(0));
        let end =
            [(most[0], columns), (most[1], rows)].map(|(place, side)| ((place + reach) as i64 + 1).min(side as i64));
        (end[0] > start[0] && end[1] > start[1]).then_some(Self { grains, start, end })
    }

    pub fn corner(&self) -> [usize; 2] {
        self.start.map(|side| side as usize)
    }

    pub fn size(&self) -> [usize; 2] {
        [0, 1].map(|axis| (self.end[axis] - self.start[axis]) as usize)
    }

    pub fn draw_into(&self, pixels: &mut [u8]) -> bool {
        let [width, height] = self.size();
        if pixels.len() != width * height * 4 {
            return false;
        }
        pixels.fill(0);
        let rgba = pixels.as_chunks_mut().0;
        self.grains.iter().for_each(|grain| grain.put(rgba, width, self.start, self.end));
        true
    }
}

pub fn draw_grains(dust: &Dust) -> Option<Grains> {
    let cloud = Cloud::new(dust.background, dust.canvas, dust.origin, dust.grains.iter().copied())?;
    let ([left, top], [width, height]) = (cloud.corner(), cloud.size());
    let mut pixels = vec![0; width * height * 4];
    cloud.draw_into(&mut pixels).then_some(Grains { left, top, image: Image { width, height, pixels } })
}
