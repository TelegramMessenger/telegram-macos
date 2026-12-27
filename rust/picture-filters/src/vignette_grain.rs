use crate::lanes::{Colors, Lane, change_bytes, change_row, floor};
use crate::{Ink, Rect, swift_max_f32, swift_max_f64, swift_min_f32, swift_min_f64};
use std::array::from_fn;

const GRAIN: f32 = 2.3;
const FEWEST_KNOWN: usize = 1 << 10;
const MOST_KNOWN: usize = 1 << 14;

#[derive(Clone, Copy, Debug)]
struct KnownGradient {
    point: [f32; 2],
    gradient: [f32; 2],
}

#[derive(Clone, Debug)]
struct GrainState {
    cell: [f32; 2],
    bottom_left: [f32; 2],
    bottom_right: [f32; 2],
    top_left: [f32; 2],
    top_right: [f32; 2],
    known: Vec<KnownGradient>,
}

impl GrainState {
    fn new(params: &VignetteParams) -> Self {
        let rows = (params.size_x / GRAIN) as usize;
        let count =
            if params.grain > 0.0 { rows.clamp(FEWEST_KNOWN / 4, MOST_KNOWN / 4).next_power_of_two() * 4 } else { 1 };
        Self {
            cell: [f32::INFINITY; 2],
            bottom_left: [0.0; 2],
            bottom_right: [0.0; 2],
            top_left: [0.0; 2],
            top_right: [0.0; 2],
            known: vec![KnownGradient { point: [f32::NAN; 2], gradient: [0.0; 2] }; count],
        }
    }

    #[inline(always)]
    fn hash(x: f32, y: f32) -> f32 {
        (x * 12.9898_f32 + y * 78.233_f32).sin() * 43758.5453_f32
    }

    #[inline(always)]
    fn gradient(&mut self, point: [f32; 2]) -> [f32; 2] {
        let slot = if point[0].abs() + point[1].abs() < 16_777_216.0 {
            (((point[1] as i32) << 2) | ((point[0] as i32) & 3)) as usize & (self.known.len() - 1)
        } else {
            0
        };
        if self.known[slot].point == point {
            return self.known[slot].gradient;
        }
        let lx = (point[0] + 0.5) / 256.0;
        let ly = (point[1] + 0.5) / 256.0;
        let value = Self::hash(lx, ly) * 1.3647_f32;
        let permutation = (value - floor(value)) * 2.0 - 1.0;
        let seed = Self::hash(permutation, 0.5_f32 / 256.0_f32);
        let p0 = seed;
        let p1 = seed * 1.2154_f32;
        let gradient = [(p0 - floor(p0)) * 8.0 - 5.0, (p1 - floor(p1)) * 8.0 - 5.0];
        self.known[slot] = KnownGradient { point, gradient };
        gradient
    }

    #[inline(always)]
    fn move_to(&mut self, nx: f32, ny: f32) {
        if nx != self.cell[0] || ny != self.cell[1] {
            if nx == self.cell[0] && ny == self.cell[1] + 1.0 {
                self.bottom_left = self.top_left;
                self.bottom_right = self.top_right;
            } else {
                self.bottom_left = self.gradient([nx, ny]);
                self.bottom_right = self.gradient([nx + 1.0, ny]);
            }
            self.top_left = self.gradient([nx, ny + 1.0]);
            self.top_right = self.gradient([nx + 1.0, ny + 1.0]);
            self.cell = [nx, ny];
        }
    }

    #[inline(always)]
    fn noise<const N: usize>(&mut self, xs: &Lane<N>, ys: &Lane<N>, weights: &Lane<N>) -> Lane<N> {
        let ((left, fx), (below, fy)) = (Self::split(xs), Self::split(ys));
        let mut corners = [[[0.0; N]; 4]; 2];
        for lane in 0..N {
            if weights[lane] > 0.0 {
                self.move_to(left[lane], below[lane]);
                let gradients = [self.bottom_left, self.bottom_right, self.top_left, self.top_right];
                for (corner, gradient) in gradients.into_iter().enumerate() {
                    corners[0][corner][lane] = gradient[0];
                    corners[1][corner][lane] = gradient[1];
                }
            }
        }
        Self::blended(&corners, &[fx, fy])
    }

    #[inline(never)]
    fn split<const N: usize>(places: &Lane<N>) -> (Lane<N>, Lane<N>) {
        let starts = places.map(floor);
        (starts, from_fn(|lane| places[lane] - starts[lane]))
    }

    #[inline(never)]
    fn blended<const N: usize>([slopes_x, slopes_y]: &[[Lane<N>; 4]; 2], [fx, fy]: &[Lane<N>; 2]) -> Lane<N> {
        let smooth = |f: f32| ((f * f) * f) * (f * (f * 6.0 - 15.0) + 10.0);
        let row = |lane: usize, corner: usize, y: f32| {
            let a = slopes_x[corner][lane] * fx[lane] + slopes_y[corner][lane] * y;
            let b = slopes_x[corner + 1][lane] * (fx[lane] - 1.0) + slopes_y[corner + 1][lane] * y;
            a + (b - a) * smooth(fx[lane])
        };
        from_fn(|lane| {
            let lower = row(lane, 0, fy[lane]);
            lower + (row(lane, 2, fy[lane] - 1.0) - lower) * smooth(fy[lane])
        })
    }
}

#[derive(Clone, Copy, Debug)]
struct VignetteParams {
    bounds: Rect,
    size_x: f32,
    size_y: f32,
    vignette: f32,
    grain: f32,
    sine: f32,
    cosine: f32,
    inv_sqrt_half: f32,
}

impl VignetteParams {
    #[inline(always)]
    fn change<const N: usize>(&self, state: &mut GrainState, colors: &mut Colors<N>, us: &Lane<N>, v: f32) {
        if self.vignette != 0.0 {
            self.shade(colors, us, v);
        }
        if self.grain > 0.0 {
            let weights = Self::weights(colors);
            let xs = self.turned(us, v, [self.cosine, -self.sine], self.size_x);
            let ys = self.turned(us, v, [self.sine, self.cosine], self.size_y);
            let noise = state.noise(&xs, &ys, &weights);
            self.add_grain(colors, &noise, &weights);
        }
        for values in colors {
            *values = values.map(|value| swift_min_f32(1.0, swift_max_f32(0.0, value)));
        }
    }

    #[inline(never)]
    fn shade<const N: usize>(&self, colors: &mut Colors<N>, us: &Lane<N>, v: f32) {
        let power = 1.0_f32 / (1.0_f32 - 0.62_f32);
        let distances: Lane<N> = us.map(|u| ((u * u + v * v).sqrt() / self.inv_sqrt_half) * 0.7);
        let curves = distances.map(|distance| {
            if distance > 0.5 {
                1.0 - (2.0 - 2.0 * distance).powf(power) * 0.5
            } else {
                (2.0 * distance).powf(power) * 0.5
            }
        });
        let amounts = curves.map(|curve| (curve * self.vignette.abs()) * 0.645);
        let exponents = amounts.map(|amount| 1.0 / (1.0 - amount));
        let facing = |value: f32| if self.vignette < 0.0 { 1.0 - value } else { value };
        for values in colors {
            let tones = values.map(|value| swift_min_f32(1.0, swift_max_f32(0.0, facing(value))));
            let shaded: Lane<N> = from_fn(|lane| tones[lane].powf(exponents[lane]));
            *values = from_fn(|lane| facing(shaded[lane] * (1.0 - amounts[lane] * amounts[lane])));
        }
    }

    #[inline(never)]
    fn turned<const N: usize>(&self, us: &Lane<N>, v: f32, [along, across]: [f32; 2], size: f32) -> Lane<N> {
        us.map(|u| (((u * along + v * across) + 0.5) * size) / GRAIN)
    }

    #[inline(never)]
    fn weights<const N: usize>([red, green, blue]: &Colors<N>) -> Lane<N> {
        from_fn(|lane| {
            let light = (red[lane] * 0.299 + green[lane] * 0.587) + blue[lane] * 0.114;
            let luminance = swift_min_f32(1.0, swift_max_f32(0.0, light));
            let t = swift_min_f32(1.0, luminance / 0.2);
            let base = swift_min_f32(1.0, swift_max_f32(0.0, (1.0 - (t * t) * (3.0 - 2.0 * t)) + luminance));
            1.0 - ((base * base) * base) * base
        })
    }

    #[inline(never)]
    fn add_grain<const N: usize>(&self, colors: &mut Colors<N>, noise: &Lane<N>, weights: &Lane<N>) {
        for values in colors {
            for lane in 0..N {
                let grainy = values[lane] + ((noise[lane] * weights[lane]) * self.grain) * 0.04;
                values[lane] = if weights[lane] > 0.0 { grainy } else { values[lane] };
            }
        }
    }

    #[inline(always)]
    fn across(&self, x: f64) -> f32 {
        ((x - self.bounds.x) as f32) / self.size_x - 0.5
    }

    #[inline(always)]
    fn down(&self, y: f64) -> f32 {
        (1.0 - ((y - self.bounds.y) as f32) / self.size_y) - 0.5
    }

    fn covers_row(&self, y: f64) -> bool {
        y >= self.bounds.y && y < self.bounds.max_y()
    }
}

#[derive(Clone, Debug)]
pub struct VignetteAndGrain {
    params: VignetteParams,
    state: GrainState,
}

impl VignetteAndGrain {
    pub fn new(extent: Rect, vignette: f64, grain: f64) -> Option<Self> {
        let bounds = extent.normalized();
        let size_x = bounds.width as f32;
        let size_y = bounds.height as f32;
        if !(size_x > 0.0)
            || !(size_y > 0.0)
            || !size_x.is_finite()
            || !size_y.is_finite()
            || !bounds.x.is_finite()
            || !bounds.y.is_finite()
            || !bounds.max_x().is_finite()
            || !bounds.max_y().is_finite()
        {
            return None;
        }
        let vignette = swift_max_f64(-1.0, swift_min_f64(1.0, vignette)) as f32;
        let grain = swift_max_f64(0.0, swift_min_f64(1.0, grain)) as f32;
        let params = VignetteParams {
            bounds,
            size_x,
            size_y,
            vignette,
            grain,
            sine: 1.425_f32.sin(),
            cosine: 1.425_f32.cos(),
            inv_sqrt_half: 0.5_f32.sqrt(),
        };
        Some(Self { params, state: GrainState::new(&params) })
    }

    #[inline(always)]
    pub fn apply(&mut self, pixel: Ink, x: f64, y: f64) -> Ink {
        let w = pixel[3];
        if !(w > 0.0) || !self.params.bounds.covers(x, y) {
            return [0.0; 4];
        }
        let mut colors = [[pixel[0] / w], [pixel[1] / w], [pixel[2] / w]];
        self.params.change(&mut self.state, &mut colors, &[self.params.across(x)], self.params.down(y));
        [colors[0][0] * w, colors[1][0] * w, colors[2][0] * w, w]
    }

    pub fn apply_row(&mut self, line: &mut [Ink], first_x: f64, y: f64) {
        let Self { params, state } = self;
        if !params.covers_row(y) {
            return line.fill([0.0; 4]);
        }
        let place = |index: usize| (first_x + index as f64) + 0.5;
        change_row(line, |colors, _, first| {
            let us = from_fn(|lane| params.across(place(first + lane)));
            params.change(state, colors, &us, params.down(y));
        });
        for (index, pixel) in line.iter_mut().enumerate() {
            if !params.bounds.covers(place(index), y) {
                *pixel = [0.0; 4];
            }
        }
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        let params = &self.params;
        let max_y = params.bounds.y + height as f64;
        let place = |column: usize| (params.bounds.x + column as f64) + 0.5;
        let is_drawn = change_bytes(pixels, (width, height, row_bytes), || {
            let mut state = GrainState::new(params);
            move |colors, first, row| {
                let us = from_fn(|lane| params.across(place(first + lane)));
                params.change(&mut state, colors, &us, params.down((max_y - row as f64) - 0.5));
            }
        });
        if is_drawn {
            for (row, line) in pixels.chunks_mut(row_bytes).take(height).enumerate() {
                let covered = params.covers_row((max_y - row as f64) - 0.5);
                for (column, pixel) in line[..width * 4].as_chunks_mut::<4>().0.iter_mut().enumerate() {
                    if !covered || place(column) >= params.bounds.max_x() {
                        pixel.fill(0);
                    }
                }
            }
        }
        is_drawn
    }
}
