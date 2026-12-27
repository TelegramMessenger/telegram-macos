use crate::lanes::{Color, Colors, LANES, Lane, are_whole, change, change_bytes, change_row};
use crate::{Ink, Rect, limited_channel, swift_max_f32, swift_max_f64, swift_min_f32, swift_min_f64};
use std::array::from_fn;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct PictureAdjustments {
    pub shadows: f64,
    pub highlights: f64,
    pub contrast: f64,
    pub fade: f64,
    pub saturation: f64,
    pub exposure: f64,
    pub warmth: f64,
    pub vignette: f64,
    pub shadows_tint: f64,
    pub highlights_tint: f64,
    pub shadows_color: [f64; 3],
    pub highlights_color: [f64; 3],
}

impl PictureAdjustments {
    pub fn amounts(&self) -> [f64; 10] {
        [
            self.shadows,
            self.highlights,
            self.contrast,
            self.fade,
            self.saturation,
            self.exposure,
            self.warmth,
            self.vignette,
            self.shadows_tint,
            self.highlights_tint,
        ]
    }

    pub fn limited_amounts(&self) -> [f64; 10] {
        self.amounts().map(|v| swift_max_f64(-1.0, swift_min_f64(1.0, v)))
    }

    pub fn is_neutral(&self) -> bool {
        self.amounts().iter().all(|v| v.abs() <= 0.005)
    }

    pub fn is_finite(&self) -> bool {
        let s_sum = (self.shadows_color[0] + self.shadows_color[1]) + self.shadows_color[2];
        let h_sum = (self.highlights_color[0] + self.highlights_color[1]) + self.highlights_color[2];
        self.amounts().iter().all(|v| v.is_finite()) && s_sum.is_finite() && h_sum.is_finite()
    }
}

#[derive(Clone, Copy, Debug)]
pub struct AdjustmentFilter {
    origin_x: f64,
    origin_y: f64,
    size_x: f32,
    size_y: f32,
    contrast: f32,
    fade: f32,
    saturation: f32,
    exposure: f32,
    warmth: f32,
    vignette: f32,
    shadows_tint: f32,
    highlights_tint: f32,
    shadows_color: [f32; 3],
    highlights_color: [f32; 3],
    inv_shadows: f32,
    inv_highlights: f32,
    highlight_lift: f32,
    shadow_drop: f32,
    fade_scale: f32,
    sat_scale: f32,
    exposure_exp: f32,
    warmth_shift: [f32; 3],
    warmth_abs: f32,
    has_tone: bool,
}

impl AdjustmentFilter {
    pub fn new(extent: Rect, values: PictureAdjustments) -> Option<Self> {
        let bounds = extent.normalized();
        let origin_x = bounds.x;
        let origin_y = bounds.y;
        let size_x = bounds.width as f32;
        let size_y = bounds.height as f32;
        if !values.is_finite()
            || !(size_x > 0.0)
            || !(size_y > 0.0)
            || !size_x.is_finite()
            || !size_y.is_finite()
            || !origin_x.is_finite()
            || !origin_y.is_finite()
        {
            return None;
        }
        let used = values.limited_amounts().map(|v| if v.abs() > 0.005 { v as f32 } else { 0.0 });
        let shadows = used[0] * 0.55 + 1.0;
        let highlights = used[1] * 0.75 + 1.0;
        let contrast = used[2] * 0.3 + 1.0;
        let fade = used[3];
        let saturation = used[4];
        let exposure = used[5] * 1.045;
        let warmth = used[6] * 0.375;
        let vignette = used[7] * 0.645;
        let shadows_tint = used[8] * 2.0;
        let highlights_tint = used[9] * 2.0;
        let shadows_color =
            [values.shadows_color[0] as f32, values.shadows_color[1] as f32, values.shadows_color[2] as f32];
        let highlights_color = [
            1.0 - values.highlights_color[0] as f32,
            1.0 - values.highlights_color[1] as f32,
            1.0 - values.highlights_color[2] as f32,
        ];
        Some(Self {
            origin_x,
            origin_y,
            size_x,
            size_y,
            contrast,
            fade,
            saturation,
            exposure,
            warmth,
            vignette,
            shadows_tint,
            highlights_tint,
            shadows_color,
            highlights_color,
            inv_shadows: 1.0 / shadows,
            inv_highlights: 1.0 / (2.0 - highlights),
            highlight_lift: swift_max_f32(1.0, highlights) - 1.0,
            shadow_drop: 1.0 - swift_min_f32(1.0, shadows),
            fade_scale: 0.9 * fade,
            sat_scale: 1.0 + if saturation > 0.0 { saturation * 1.05 } else { saturation },
            exposure_exp: if exposure > 0.0 { 1.0 + exposure } else { 1.0 / (1.0 - exposure) },
            warmth_shift: if warmth > 0.0 { [0.1765, -0.1255, 0.0902] } else { [0.0588, 0.1569, -0.1255] },
            warmth_abs: warmth.abs(),
            has_tone: shadows != 1.0 || highlights != 1.0,
        })
    }

    #[inline(always)]
    fn raised(c: f32) -> f32 {
        ((-0.003671_f32 * c + 0.3842_f32) * c + 0.3764_f32) * c + 0.2515_f32
    }

    #[inline(always)]
    fn limited3(c: Color) -> Color {
        [limited_channel(c[0], 0.0, 1.0), limited_channel(c[1], 0.0, 1.0), limited_channel(c[2], 0.0, 1.0)]
    }

    #[inline(always)]
    fn tone<const N: usize>(&self, colors: &mut Colors<N>, power: &mut impl FnMut(Power, f32, f32) -> f32) {
        let [red, green, blue] = &*colors;
        let light: Lane<N> = from_fn(|lane| ((red[lane] + green[lane]) + blue[lane]) * 0.3);
        let dark = light.map(|light| power(Power::Dark, light, self.inv_shadows));
        let bright = light.map(|light| power(Power::Bright, 1.0 - light, self.inv_highlights));
        self.lift(colors, &light, &dark, &bright);
    }

    #[inline(never)]
    fn lift<const N: usize>(&self, colors: &mut Colors<N>, light: &Lane<N>, dark: &Lane<N>, bright: &Lane<N>) {
        let [red, green, blue] = colors;
        for lane in 0..N {
            let (light, dark, bright) = (light[lane], dark[lane], bright[lane]);
            let shadow = swift_min_f32(1.0, swift_max_f32(0.0, (dark - (0.76 * dark) * dark) - light));
            let highlight = swift_min_f32(0.0, swift_max_f32(-1.0, ((1.0 - bright) + (0.8 * bright) * bright) - light));
            let ratio = ((light + shadow) + highlight) / light;
            let level = (light - 0.5) * 1.5 + 0.5;
            let rest = 1.0 - level;
            let lift = ((level * level) * level) * self.highlight_lift;
            let drop = 1.0 - ((rest * rest) * rest) * self.shadow_drop;
            let toned = |c: f32| {
                let shifted = if light > 0.00001 { c * ratio } else { c };
                (shifted + (1.0 - shifted) * lift) * drop
            };
            [red[lane], green[lane], blue[lane]] = [toned(red[lane]), toned(green[lane]), toned(blue[lane])];
        }
    }

    #[inline(always)]
    fn warm<const N: usize>(&self, colors: &mut Colors<N>) {
        let [red, green, blue] = &*colors;
        let light: Lane<N> = from_fn(|lane| (0.299 * red[lane] + 0.587 * green[lane]) + 0.114 * blue[lane]);
        let waves = light.map(|light| (light * 3.14159_f32).sin());
        self.balance(colors, &light, &waves);
    }

    #[inline(never)]
    fn balance<const N: usize>(&self, colors: &mut Colors<N>, light: &Lane<N>, waves: &Lane<N>) {
        let [red, green, blue] = colors;
        for lane in 0..N {
            let light = light[lane];
            let amount = self.warmth_abs * waves[lane];
            let sx = self.warmth_shift[0] * amount;
            let sy = self.warmth_shift[1] * amount;
            let sz = self.warmth_shift[2] * amount;
            let y = light + sx;
            let u = (blue[lane] - light) / 1.772 + sy;
            let v = (red[lane] - light) / 1.402 + sz;
            let gv = ((0.299_f32 * 1.402_f32) / 0.587_f32) * v;
            let gu = ((0.114_f32 * 1.772_f32) / 0.587_f32) * u;
            [red[lane], green[lane], blue[lane]] = [1.402 * v + y, (y - gv) - gu, 1.772 * u + y];
        }
    }

    #[inline(always)]
    fn change<const N: usize>(&self, colors: &mut Colors<N>, power: &mut impl FnMut(Power, f32, f32) -> f32) {
        if self.has_tone {
            self.tone(colors, power);
        }
        if self.contrast != 1.0 {
            self.add_contrast(colors);
        }
        if self.fade != 0.0 {
            self.add_fade(colors);
        }
        if self.saturation != 0.0 {
            self.saturate(colors);
        }
        if self.shadows_tint != 0.0 {
            self.tint_shadows(colors);
        }
        if self.highlights_tint != 0.0 {
            self.tint_highlights(colors);
        }
        if self.exposure != 0.0 {
            for values in colors.iter_mut() {
                let rest = values.map(|c| swift_max_f32(0.0, 1.0 - c));
                *values = rest.map(|rest| power(Power::Exposed, rest, self.exposure_exp)).map(|dark| 1.0 - dark);
            }
        }
        if self.warmth != 0.0 {
            self.warm(colors);
        }
    }

    #[inline(never)]
    fn add_contrast<const N: usize>(&self, colors: &mut Colors<N>) {
        change(colors, |color| Self::limited3(color.map(|c| (c - 0.5) * self.contrast + 0.5)));
    }

    #[inline(never)]
    fn add_fade<const N: usize>(&self, colors: &mut Colors<N>) {
        change(colors, |color| {
            color.map(|c| {
                let curve = ((-0.9772_f32 * c + 1.708_f32) * c - 0.1603_f32) * c + 0.2878_f32;
                c + (curve - c) * self.fade_scale
            })
        });
    }

    #[inline(never)]
    fn saturate<const N: usize>(&self, colors: &mut Colors<N>) {
        change(colors, |color| {
            let gray = (0.2126 * color[0] + 0.7152 * color[1]) + 0.0722 * color[2];
            Self::limited3(color.map(|c| gray + (c - gray) * self.sat_scale))
        });
    }

    #[inline(never)]
    fn tint_shadows<const N: usize>(&self, colors: &mut Colors<N>) {
        change(colors, |color| {
            Self::limited3(from_fn(|i| {
                color[i] + ((Self::raised(color[i]) - color[i]) * self.shadows_color[i]) * self.shadows_tint
            }))
        });
    }

    #[inline(never)]
    fn tint_highlights<const N: usize>(&self, colors: &mut Colors<N>) {
        change(colors, |color| {
            Self::limited3(from_fn(|i| {
                let lowered = 1.0 - Self::raised(1.0 - color[i]);
                color[i] + ((lowered - color[i]) * self.highlights_color[i]) * self.highlights_tint
            }))
        });
    }

    #[inline(always)]
    fn shade<const N: usize>(&self, colors: &mut Colors<N>, places: Lane<N>, v: f32) {
        let distances = places.map(|u| ((u * u + v * v) * 2.0).sqrt() * 0.7);
        let exponent = 1.0_f32 / (1.0_f32 - 0.62_f32);
        let curves = distances.map(|distance| {
            if distance > 0.5 {
                1.0 - (2.0 - 2.0 * distance).powf(exponent) * 0.5
            } else {
                (2.0 * distance).powf(exponent) * 0.5
            }
        });
        let amounts = curves.map(|curve| curve * self.vignette);
        let exponents = amounts.map(|amount| 1.0 / (1.0 - amount));
        for values in colors {
            let shaded: Lane<N> = from_fn(|lane| swift_max_f32(0.0, values[lane]).powf(exponents[lane]));
            *values = from_fn(|lane| shaded[lane] * (1.0 - amounts[lane] * amounts[lane]));
        }
    }

    #[inline(always)]
    fn across(&self, x: f64) -> f32 {
        ((x - self.origin_x) as f32) / self.size_x - 0.5
    }

    #[inline(always)]
    fn down(&self, y: f64) -> f32 {
        ((y - self.origin_y) as f32) / self.size_y - 0.5
    }

    #[inline(always)]
    pub fn apply(&self, pixel: Ink, x: f64, y: f64) -> Ink {
        let w = pixel[3];
        if !(w > 0.0) {
            return [0.0; 4];
        }
        let mut colors = Self::limited3([pixel[0] / w, pixel[1] / w, pixel[2] / w]).map(|c| [c]);
        self.change(&mut colors, &mut |_, base, exponent| base.powf(exponent));
        if self.vignette != 0.0 {
            self.shade(&mut colors, [self.across(x)], self.down(y));
        }
        let mut color = colors.map(|[c]| c);
        if w < 1.0 {
            color = Self::limited3(color);
        }
        [color[0] * w, color[1] * w, color[2] * w, w]
    }

    pub fn apply_row(&self, line: &mut [Ink], first_x: f64, y: f64) {
        let mut powers = KnownPowers::new();
        let v = self.down(y);
        change_row(line, |colors, alphas, first| {
            change(colors, Self::limited3);
            self.change(colors, &mut |power, base, exponent| powers.find(power, base, exponent));
            if self.vignette != 0.0 {
                self.shade(colors, from_fn(|lane| self.across((first_x + (first + lane) as f64) + 0.5)), v);
            }
            if !are_whole(alphas) {
                for values in colors {
                    for lane in 0..LANES {
                        let limited = limited_channel(values[lane], 0.0, 1.0);
                        values[lane] = if alphas[lane] < 1.0 { limited } else { values[lane] };
                    }
                }
            }
        });
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        let max_y = self.origin_y + height as f64;
        change_bytes(pixels, (width, height, row_bytes), || {
            let mut powers = KnownPowers::new();
            move |colors, first, row| {
                self.change(colors, &mut |power, base, exponent| powers.find(power, base, exponent));
                if self.vignette != 0.0 {
                    let places = from_fn(|lane| self.across((self.origin_x + (first + lane) as f64) + 0.5));
                    self.shade(colors, places, self.down((max_y - row as f64) - 0.5));
                }
                change(colors, Self::limited3);
            }
        })
    }
}

#[derive(Clone, Copy)]
enum Power {
    Dark,
    Bright,
    Exposed,
}

struct KnownPowers {
    bases: [[f32; Self::SIZE]; 3],
    powers: [[f32; Self::SIZE]; 3],
}

impl KnownPowers {
    const SIZE: usize = 1 << Self::BITS;
    const BITS: u32 = 10;

    fn new() -> Self {
        Self { bases: [[f32::NAN; Self::SIZE]; 3], powers: [[0.0; Self::SIZE]; 3] }
    }

    #[inline(always)]
    fn find(&mut self, power: Power, base: f32, exponent: f32) -> f32 {
        let slot = (base.to_bits().wrapping_mul(0x9e37_79b1) >> (u32::BITS - Self::BITS)) as usize;
        let (known, answer) = (&mut self.bases[power as usize][slot], &mut self.powers[power as usize][slot]);
        if *known != base {
            (*known, *answer) = (base, base.powf(exponent));
        }
        *answer
    }
}
