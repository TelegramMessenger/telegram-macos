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

struct Grain {
    x: f32,
    y: f32,
    radius: f32,
    corners: [f32; 4],
    gray: f32,
}

impl Grain {
    fn new(dust: &Dust, rows: usize, [x, y, radius, alpha, shade, ..]: [f32; 8]) -> Option<Self> {
        if alpha <= 0.0 || radius <= 0.0 {
            return None;
        }
        let Canvas { width, height, scale } = dust.canvas;
        let across = |x: f32| smoothstep(4.0, 20.0, x) * smoothstep(4.0, 20.0, width - x);
        let up = |y: f32| smoothstep(4.0, 28.0, y) * smoothstep(8.0, 40.0, height - y);
        let (x, y) = (dust.origin[0] + x, dust.origin[1] + y);
        let (left, right, low, high) = (across(x - radius), across(x + radius), up(y - radius), up(y + radius));
        let corners = [left * low, right * low, left * high, right * high].map(|corner| corner * alpha);
        let gray = mix(dust.background, if dust.background > 0.5 { 0.52 } else { 0.8 }, shade);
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
            for column in columns.clone() {
                let x = (column as f32 + 0.5 - self.x) / self.radius;
                let distance = x * x + y * y;
                if distance >= 1.0 {
                    continue;
                }
                let right = (x + 1.0) / 2.0;
                let fade = if right + high <= 1.0 {
                    near_left + (near_right - near_left) * right + (far_left - near_left) * high
                } else {
                    far_right + (far_left - far_right) * (1.0 - right) + (near_right - far_right) * (1.0 - high)
                };
                let alpha = fade * (1.0 - smoothstep(0.4, 1.0, distance.sqrt()));
                if alpha > 0.0 {
                    let pixel = &mut pixels[line + (column - start[0]) as usize];
                    let over = |level: f32, under: u8| byte(level * alpha * 255.0 + f32::from(under) * (1.0 - alpha));
                    let gray = over(self.gray, pixel[0]);
                    *pixel = [gray, gray, gray, over(1.0, pixel[3])];
                }
            }
        }
    }
}

pub fn draw_grains(dust: &Dust) -> Option<Grains> {
    let (columns, rows) = dust.canvas.pixels()?;
    let grains = dust.grains.iter().filter_map(|grain| Grain::new(dust, rows, *grain)).collect::<Vec<_>>();
    let first = grains.first()?;
    let (mut least, mut most, mut reach) = ([first.x, first.y], [first.x, first.y], 0f32);
    for grain in &grains {
        least = [least[0].min(grain.x), least[1].min(grain.y)];
        most = [most[0].max(grain.x), most[1].max(grain.y)];
        reach = reach.max(grain.radius);
    }
    let start = least.map(|place| ((place - reach) as i64).max(0));
    let end = [(most[0], columns), (most[1], rows)].map(|(place, side)| ((place + reach) as i64 + 1).min(side as i64));
    if end[0] <= start[0] || end[1] <= start[1] {
        return None;
    }
    let (width, height) = ((end[0] - start[0]) as usize, (end[1] - start[1]) as usize);
    let mut pixels = vec![0; width * height * 4];
    let rgba = pixels.as_chunks_mut().0;
    grains.iter().for_each(|grain| grain.put(rgba, width, start, end));
    let image = Image { width, height, pixels };
    Some(Grains { left: start[0] as usize, top: start[1] as usize, image })
}
