use crate::power::Power;
use crate::{
    BYTE_TO_F32, Ink, Rect, byte, ink_to_rgba, limited_channel, rgba_to_ink, swift_max_f32, swift_max_f64,
    swift_min_f32, swift_min_f64, thread_count, valid_rgba_layout,
};

const LANES: usize = 8;
const UNSURE: f32 = 0.004;
const KNOWN_COLORS: usize = 1 << 15;

struct Powers {
    dark: Option<Power>,
    bright: Option<Power>,
    exposed: Option<Power>,
}

impl Powers {
    fn new(filter: &AdjustmentFilter) -> Self {
        Self {
            dark: filter.has_tone.then(|| Power::new(filter.inv_shadows)),
            bright: filter.has_tone.then(|| Power::new(filter.inv_highlights)),
            exposed: (filter.exposure != 0.0).then(|| Power::new(filter.exposure_exp)),
        }
    }
}

struct Colors<'a> {
    filter: &'a AdjustmentFilter,
    powers: &'a Powers,
    places: Vec<(u32, [f32; 3])>,
    mask: usize,
}

impl<'a> Colors<'a> {
    fn new(filter: &'a AdjustmentFilter, powers: &'a Powers, pixels: usize) -> Self {
        let heavy = [filter.has_tone, filter.exposure != 0.0, filter.warmth != 0.0];
        let costly = heavy.into_iter().filter(|&used| used).count() > 1;
        let places =
            if costly { vec![(0, [0.0; 3]); pixels.clamp(1, KNOWN_COLORS).next_power_of_two()] } else { Vec::new() };
        let mask = places.len().saturating_sub(1);
        Self { filter, powers, places, mask }
    }

    #[inline(always)]
    fn key(&self, px: &[u8]) -> (u32, usize) {
        let key = u32::from_le_bytes([px[0], px[1], px[2], 1]);
        (key, (key.wrapping_mul(0x9e37_79b1) >> 16) as usize & self.mask)
    }

    #[inline(always)]
    fn source(px: &[u8]) -> [f32; 3] {
        [BYTE_TO_F32[px[0] as usize], BYTE_TO_F32[px[1] as usize], BYTE_TO_F32[px[2] as usize]]
    }

    #[inline(always)]
    fn color(&mut self, px: &[u8]) -> [f32; 3] {
        if self.places.is_empty() {
            return self.filter.apply_color(Self::source(px));
        }
        let (key, place) = self.key(px);
        if let Some(known) = self.places.get(place)
            && known.0 == key
        {
            return known.1;
        }
        let color = self.filter.apply_color(Self::source(px));
        if let Some(known) = self.places.get_mut(place) {
            *known = (key, color);
        }
        color
    }

    #[inline(always)]
    fn block(&mut self, block: &[u8]) -> [[f32; 3]; LANES] {
        let mut colors = [[0.0_f32; 3]; LANES];
        if self.places.is_empty() {
            for (color, px) in colors.iter_mut().zip(block.chunks_exact(4)) {
                *color = Self::source(px);
            }
            if self.filter.has_tone || self.filter.exposure != 0.0 {
                self.filter.apply_colors(self.powers, &mut colors);
            } else {
                for color in &mut colors {
                    *color = self.filter.apply_color(*color);
                }
            }
            return colors;
        }
        let mut missed = 0;
        let (mut lanes, mut keys) = ([0; LANES], [(0, 0); LANES]);
        let mut asked = [[0.0_f32; 3]; LANES];
        for (lane, px) in block.chunks_exact(4).enumerate().take(LANES) {
            let (key, place) = self.key(px);
            match self.places.get(place) {
                Some(known) if known.0 == key => colors[lane] = known.1,
                _ => {
                    lanes[missed] = lane;
                    keys[missed] = (key, place);
                    asked[missed] = Self::source(px);
                    missed += 1;
                }
            }
        }
        if missed > 0 {
            self.filter.apply_colors(self.powers, &mut asked);
            for ((lane, (key, place)), color) in lanes.into_iter().zip(keys).zip(asked).take(missed) {
                colors[lane] = color;
                if let Some(known) = self.places.get_mut(place) {
                    *known = (key, color);
                }
            }
        }
        colors
    }
}

#[inline(always)]
fn power_near(value: f32, exponent: f32) -> f32 {
    const ROOT_HALF: u32 = 0x3f35_04f3;
    let bits = value.to_bits().wrapping_sub(ROOT_HALF);
    let whole = (bits as i32) >> 23;
    let middle = f32::from_bits((bits & 0x007f_ffff) + ROOT_HALF);
    let s = (middle - 1.0) / (middle + 1.0);
    let s2 = s * s;
    let series = s * (2.885_39 + s2 * (0.961_796_7 + s2 * (0.577_078 + s2 * (0.412_198_6 + s2 * 0.320_598_9))));
    let asked = exponent * (whole as f32 + series);
    let above = if asked > -125.0 { asked } else { -125.0 };
    let low = if above < 125.0 { above } else { 125.0 };
    let shifted = low + 12_582_912.0;
    let nearest = shifted.to_bits().wrapping_sub(12_582_912.0_f32.to_bits()) as i32;
    let r = (low - (shifted - 12_582_912.0)) * std::f32::consts::LN_2;
    let tail = 1.0 + r * (1.0 + r * (0.5 + r * (1.0 / 6.0 + r * (1.0 / 24.0 + r * (1.0 / 120.0 + r * (1.0 / 720.0))))));
    let found = tail * f32::from_bits(((nearest + 127) as u32) << 23);
    if value >= f32::MIN_POSITIVE { found } else { 0.0 }
}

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
    fn power3(c: [f32; 3], exponent: f32) -> [f32; 3] {
        [
            swift_max_f32(0.0, c[0]).powf(exponent),
            swift_max_f32(0.0, c[1]).powf(exponent),
            swift_max_f32(0.0, c[2]).powf(exponent),
        ]
    }

    #[inline(always)]
    fn limited3(c: [f32; 3]) -> [f32; 3] {
        [limited_channel(c[0], 0.0, 1.0), limited_channel(c[1], 0.0, 1.0), limited_channel(c[2], 0.0, 1.0)]
    }

    #[inline(always)]
    fn light(color: [f32; 3]) -> f32 {
        ((color[0] + color[1]) + color[2]) * 0.3
    }

    #[inline(always)]
    fn toned(&self, color: [f32; 3], light: f32, dark: f32, bright: f32) -> [f32; 3] {
        let shadow = swift_min_f32(1.0, swift_max_f32(0.0, (dark - (0.76 * dark) * dark) - light));
        let highlight = swift_min_f32(0.0, swift_max_f32(-1.0, ((1.0 - bright) + (0.8 * bright) * bright) - light));
        let shifted = if light > 0.00001 {
            let ratio = ((light + shadow) + highlight) / light;
            [color[0] * ratio, color[1] * ratio, color[2] * ratio]
        } else {
            color
        };
        let level = (light - 0.5) * 1.5 + 0.5;
        let rest = 1.0 - level;
        let lift = ((level * level) * level) * self.highlight_lift;
        let drop = 1.0 - ((rest * rest) * rest) * self.shadow_drop;
        [
            (shifted[0] + (1.0 - shifted[0]) * lift) * drop,
            (shifted[1] + (1.0 - shifted[1]) * lift) * drop,
            (shifted[2] + (1.0 - shifted[2]) * lift) * drop,
        ]
    }

    #[inline(always)]
    fn warmed(&self, color: [f32; 3]) -> [f32; 3] {
        const REFERENCE_WARMTH_ANGLE: f32 = 314_159.0 / 100_000.0;
        let light = (0.299 * color[0] + 0.587 * color[1]) + 0.114 * color[2];
        let amount = self.warmth_abs * (light * REFERENCE_WARMTH_ANGLE).sin();
        let sx = self.warmth_shift[0] * amount;
        let sy = self.warmth_shift[1] * amount;
        let sz = self.warmth_shift[2] * amount;
        let y = light + sx;
        let u = (color[2] - light) / 1.772 + sy;
        let v = (color[0] - light) / 1.402 + sz;
        let gv = ((0.299_f32 * 1.402_f32) / 0.587_f32) * v;
        let gu = ((0.114_f32 * 1.772_f32) / 0.587_f32) * u;
        [1.402 * v + y, (y - gv) - gu, 1.772 * u + y]
    }

    #[inline(always)]
    fn apply_color(&self, mut color: [f32; 3]) -> [f32; 3] {
        if self.has_tone {
            let light = Self::light(color);
            let dark = light.powf(self.inv_shadows);
            let bright = (1.0 - light).powf(self.inv_highlights);
            color = self.toned(color, light, dark, bright);
        }
        color = self.graded(color);
        if self.exposure != 0.0 {
            let p = Self::power3([1.0 - color[0], 1.0 - color[1], 1.0 - color[2]], self.exposure_exp);
            color = [1.0 - p[0], 1.0 - p[1], 1.0 - p[2]];
        }
        if self.warmth != 0.0 {
            color = self.warmed(color);
        }
        color
    }

    fn apply_colors(&self, powers: &Powers, colors: &mut [[f32; 3]; LANES]) {
        if let (Some(dark), Some(bright)) = (&powers.dark, &powers.bright) {
            let lights: [f32; LANES] = std::array::from_fn(|lane| Self::light(colors[lane]));
            let darks = dark.raise(&lights);
            let brights = bright.raise(&lights.map(|light| 1.0 - light));
            for lane in 0..LANES {
                colors[lane] = self.toned(colors[lane], lights[lane], darks[lane], brights[lane]);
            }
        }
        for color in colors.iter_mut() {
            *color = self.graded(*color);
        }
        if let Some(exposed) = &powers.exposed {
            for channel in 0..3 {
                let rest: [f32; LANES] = std::array::from_fn(|lane| swift_max_f32(0.0, 1.0 - colors[lane][channel]));
                let raised = exposed.raise(&rest);
                for lane in 0..LANES {
                    colors[lane][channel] = 1.0 - raised[lane];
                }
            }
        }
        if self.warmth != 0.0 {
            for color in colors.iter_mut() {
                *color = self.warmed(*color);
            }
        }
    }

    #[inline(always)]
    fn graded(&self, mut color: [f32; 3]) -> [f32; 3] {
        if self.contrast != 1.0 {
            color = Self::limited3([
                (color[0] - 0.5) * self.contrast + 0.5,
                (color[1] - 0.5) * self.contrast + 0.5,
                (color[2] - 0.5) * self.contrast + 0.5,
            ]);
        }
        if self.fade != 0.0 {
            for c in &mut color {
                let x = *c;
                let curve = ((-0.9772_f32 * x + 1.708_f32) * x - 0.1603_f32) * x + 0.2878_f32;
                *c = x + (curve - x) * self.fade_scale;
            }
        }
        if self.saturation != 0.0 {
            let gray = (0.2126 * color[0] + 0.7152 * color[1]) + 0.0722 * color[2];
            color = Self::limited3([
                gray + (color[0] - gray) * self.sat_scale,
                gray + (color[1] - gray) * self.sat_scale,
                gray + (color[2] - gray) * self.sat_scale,
            ]);
        }
        if self.shadows_tint != 0.0 {
            color = Self::limited3([
                color[0] + ((Self::raised(color[0]) - color[0]) * self.shadows_color[0]) * self.shadows_tint,
                color[1] + ((Self::raised(color[1]) - color[1]) * self.shadows_color[1]) * self.shadows_tint,
                color[2] + ((Self::raised(color[2]) - color[2]) * self.shadows_color[2]) * self.shadows_tint,
            ]);
        }
        if self.highlights_tint != 0.0 {
            color = Self::limited3([
                color[0]
                    + (((1.0 - Self::raised(1.0 - color[0])) - color[0]) * self.highlights_color[0])
                        * self.highlights_tint,
                color[1]
                    + (((1.0 - Self::raised(1.0 - color[1])) - color[1]) * self.highlights_color[1])
                        * self.highlights_tint,
                color[2]
                    + (((1.0 - Self::raised(1.0 - color[2])) - color[2]) * self.highlights_color[2])
                        * self.highlights_tint,
            ]);
        }
        color
    }

    fn grade_block(&self, block: &mut [u8; LANES * 4]) -> bool {
        let pixels = block.as_chunks_mut::<4>().0;
        if pixels.iter().fold(255, |alpha, px| alpha & px[3]) != 255 {
            return false;
        }
        let mut colors = [[0.0_f32; LANES]; 3];
        for (lane, px) in pixels.iter().enumerate() {
            for channel in 0..3 {
                colors[channel][lane] = BYTE_TO_F32[px[channel] as usize];
            }
        }
        let mut bytes = [[0_i32; LANES]; 3];
        for lane in 0..LANES {
            let color = self.graded([colors[0][lane], colors[1][lane], colors[2][lane]]);
            for channel in 0..3 {
                let held = swift_min_f32(255.0, swift_max_f32(0.0, color[channel] * 255.0));
                let whole = held as i32;
                bytes[channel][lane] = whole + i32::from(held - whole as f32 >= 0.5);
            }
        }
        for (lane, px) in pixels.iter_mut().enumerate() {
            for channel in 0..3 {
                px[channel] = bytes[channel][lane] as u8;
            }
        }
        true
    }

    #[inline(always)]
    fn apply_vignette_sq(&self, color: [f32; 3], u_sq: f32, v_sq: f32) -> [f32; 3] {
        let distance = ((u_sq + v_sq) * 2.0).sqrt() * 0.7;
        let exponent = 1.0_f32 / (1.0_f32 - 0.62_f32);
        let curve = if distance > 0.5 {
            1.0 - (2.0 - 2.0 * distance).powf(exponent) * 0.5
        } else {
            (2.0 * distance).powf(exponent) * 0.5
        };
        let amount = curve * self.vignette;
        let p = Self::power3(color, 1.0 / (1.0 - amount));
        let scale = 1.0 - amount * amount;
        [p[0] * scale, p[1] * scale, p[2] * scale]
    }

    #[inline(always)]
    fn opaque_bytes(color: [f32; 3]) -> [u8; 3] {
        color.map(|c| byte(swift_min_f32(255.0, swift_max_f32(0.0, c * 255.0))))
    }

    fn vignette_block(&self, colors: &[[f32; 3]; LANES], u_sq: &[f32], v_sq: f32, block: &mut [u8]) {
        let u_sq: [f32; LANES] = std::array::from_fn(|lane| u_sq[lane]);
        let exponent = 1.0_f32 / (1.0_f32 - 0.62_f32);
        let (mut powers, mut scales) = ([0.0_f32; LANES], [0.0_f32; LANES]);
        for lane in 0..LANES {
            let distance = ((u_sq[lane] + v_sq) * 2.0).sqrt() * 0.7;
            let outer = distance > 0.5;
            let base = if outer { 2.0 - 2.0 * distance } else { 2.0 * distance };
            let half = power_near(base, exponent) * 0.5;
            let amount = if outer { 1.0 - half } else { half } * self.vignette;
            powers[lane] = 1.0 / (1.0 - amount);
            scales[lane] = 1.0 - amount * amount;
        }
        let lanes: [[f32; LANES]; 3] = std::array::from_fn(|channel| std::array::from_fn(|lane| colors[lane][channel]));
        let mut bytes = [[0_i32; LANES]; 3];
        let mut unsure = [0_u32; LANES];
        for channel in 0..3 {
            for lane in 0..LANES {
                let c = lanes[channel][lane];
                let found = power_near(if c > 0.0 { c } else { 0.0 }, powers[lane]) * scales[lane] * 255.0;
                let above = if found > 0.0 { found } else { 0.0 };
                let held = if above < 255.0 { above } else { 255.0 };
                let raised = held + 0.5;
                let whole = raised as i32;
                let part = raised - whole as f32;
                bytes[channel][lane] = whole;
                unsure[lane] |=
                    u32::from(part < UNSURE) | u32::from(part > 1.0 - UNSURE) | u32::from(!(c.abs() <= 16.0));
            }
        }
        for (lane, px) in block.chunks_exact_mut(4).enumerate() {
            if unsure[lane] == 0 {
                px[0] = bytes[0][lane] as u8;
                px[1] = bytes[1][lane] as u8;
                px[2] = bytes[2][lane] as u8;
            } else {
                px[..3].copy_from_slice(&Self::opaque_bytes(self.apply_vignette_sq(colors[lane], u_sq[lane], v_sq)));
            }
        }
    }

    #[inline(always)]
    fn apply_vignette(&self, color: [f32; 3], u: f32, v_sq: f32) -> [f32; 3] {
        self.apply_vignette_sq(color, u * u, v_sq)
    }

    #[inline(always)]
    pub fn apply(&self, pixel: Ink, x: f64, y: f64) -> Ink {
        let w = pixel[3];
        if !(w > 0.0) {
            return [0.0; 4];
        }
        let mut color = Self::limited3([pixel[0] / w, pixel[1] / w, pixel[2] / w]);
        color = self.apply_color(color);
        if self.vignette != 0.0 {
            let u = ((x - self.origin_x) as f32) / self.size_x - 0.5;
            let v = ((y - self.origin_y) as f32) / self.size_y - 0.5;
            color = self.apply_vignette(color, u, v * v);
        }
        if w < 1.0 {
            color = Self::limited3(color);
        }
        [color[0] * w, color[1] * w, color[2] * w, w]
    }

    pub fn apply_row(&self, line: &mut [Ink], first_x: f64, y: f64) {
        if self.vignette == 0.0 {
            for pixel in line.iter_mut() {
                let w = pixel[3];
                if !(w > 0.0) {
                    *pixel = [0.0; 4];
                    continue;
                }
                let mut color = Self::limited3([pixel[0] / w, pixel[1] / w, pixel[2] / w]);
                color = self.apply_color(color);
                if w < 1.0 {
                    color = Self::limited3(color);
                }
                *pixel = [color[0] * w, color[1] * w, color[2] * w, w];
            }
        } else {
            let v = ((y - self.origin_y) as f32) / self.size_y - 0.5;
            let v_sq = v * v;
            for (i, pixel) in line.iter_mut().enumerate() {
                let w = pixel[3];
                if !(w > 0.0) {
                    *pixel = [0.0; 4];
                    continue;
                }
                let mut color = Self::limited3([pixel[0] / w, pixel[1] / w, pixel[2] / w]);
                color = self.apply_color(color);
                let x = (first_x + i as f64) + 0.5;
                let u = ((x - self.origin_x) as f32) / self.size_x - 0.5;
                color = self.apply_vignette(color, u, v_sq);
                if w < 1.0 {
                    color = Self::limited3(color);
                }
                *pixel = [color[0] * w, color[1] * w, color[2] * w, w];
            }
        }
    }

    #[inline(always)]
    fn apply_byte(&self, colors: &mut Colors, px: &mut [u8], place: Option<(f32, f32)>) {
        let a = px[3];
        if a == 255 {
            let mut color = colors.color(px);
            if let Some((u_sq, v_sq)) = place {
                color = self.apply_vignette_sq(color, u_sq, v_sq);
            }
            px[..3].copy_from_slice(&Self::opaque_bytes(color));
        } else if a == 0 {
            px[..3].fill(0);
        } else {
            let ink = rgba_to_ink(px[0], px[1], px[2], a);
            let w = ink[3];
            let mut color = Self::limited3([ink[0] / w, ink[1] / w, ink[2] / w]);
            color = self.apply_color(color);
            if let Some((u_sq, v_sq)) = place {
                color = self.apply_vignette_sq(color, u_sq, v_sq);
            }
            if w < 1.0 {
                color = Self::limited3(color);
            }
            px.copy_from_slice(&ink_to_rgba([color[0] * w, color[1] * w, color[2] * w, w]));
        }
    }

    #[inline(never)]
    fn apply_uniform_opaque(&self, first: [u8; 4], block: &mut [u8]) {
        let out = Self::opaque_bytes(self.apply_color(Colors::source(&first)));
        block.as_chunks_mut::<4>().0.fill([out[0], out[1], out[2], 255]);
    }

    fn apply_opaque_bytes(&self, colors: &mut Colors, block: &mut [u8]) {
        if colors.places.is_empty() {
            let first = [block[0], block[1], block[2], 255];
            if block.as_chunks::<4>().0[1..].iter().all(|&px| px == first) {
                self.apply_uniform_opaque(first, block);
                return;
            }
        }
        let found = colors.block(block);
        for (color, px) in found.into_iter().zip(block.chunks_exact_mut(4)) {
            px[..3].copy_from_slice(&Self::opaque_bytes(color));
        }
    }

    pub fn apply_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let max_y = self.origin_y + height as f64;
        let has_vig = self.vignette != 0.0;
        let u_sq: Vec<f32> = if has_vig {
            (0..width)
                .map(|col| {
                    let x = (self.origin_x + col as f64) + 0.5;
                    let u = ((x - self.origin_x) as f32) / self.size_x - 0.5;
                    u * u
                })
                .collect()
        } else {
            Vec::new()
        };
        let u_sq_ref = &u_sq;
        let powers = Powers::new(self);
        let powers_ref = &powers;
        let threads = thread_count(width * height, height);
        let rows = &mut pixels[..height * row_bytes];
        let process_chunk = |start_row: usize, chunk: &mut [u8]| {
            let mut colors = Colors::new(self, powers_ref, chunk.len() / 4);
            for (offset, row_slice) in chunk.chunks_exact_mut(row_bytes).enumerate() {
                let row = start_row + offset;
                let v_sq = if has_vig {
                    let y = (max_y - row as f64) - 0.5;
                    let v = ((y - self.origin_y) as f32) / self.size_y - 0.5;
                    v * v
                } else {
                    0.0
                };
                let active = &mut row_slice[..width * 4];
                if !has_vig && colors.places.is_empty() && !self.has_tone && self.exposure == 0.0 {
                    let mut rest = active;
                    if self.warmth == 0.0 {
                        let (blocks, after) = rest.as_chunks_mut::<{ LANES * 4 }>();
                        for block in blocks {
                            if !self.grade_block(block) {
                                for px in block.chunks_exact_mut(4) {
                                    self.apply_byte(&mut colors, px, None);
                                }
                            }
                        }
                        rest = after;
                    }
                    for px in rest.chunks_exact_mut(4) {
                        if px[3] == 255 {
                            let color = self.apply_color(Colors::source(px));
                            px[0] = byte(swift_min_f32(255.0, swift_max_f32(0.0, color[0] * 255.0)));
                            px[1] = byte(swift_min_f32(255.0, swift_max_f32(0.0, color[1] * 255.0)));
                            px[2] = byte(swift_min_f32(255.0, swift_max_f32(0.0, color[2] * 255.0)));
                        } else {
                            self.apply_byte(&mut colors, px, None);
                        }
                    }
                    continue;
                }
                let mut start = 0;
                for block in active.chunks_exact_mut(LANES * 4) {
                    let opaque = block.chunks_exact(4).fold(true, |opaque, px| opaque & (px[3] == 255));
                    if !opaque {
                        for (lane, px) in block.chunks_exact_mut(4).enumerate() {
                            self.apply_byte(&mut colors, px, has_vig.then(|| (u_sq_ref[start + lane], v_sq)));
                        }
                    } else if has_vig {
                        let found = colors.block(block);
                        self.vignette_block(&found, &u_sq_ref[start..start + LANES], v_sq, block);
                    } else {
                        self.apply_opaque_bytes(&mut colors, block);
                    }
                    start += LANES;
                }
                for (col, px) in active.chunks_exact_mut(4).enumerate().skip(start) {
                    self.apply_byte(&mut colors, px, has_vig.then(|| (u_sq_ref[col], v_sq)));
                }
            }
        };
        if threads <= 1 {
            process_chunk(0, rows);
        } else {
            let chunk_rows = height.div_ceil(threads);
            let chunk_bytes = chunk_rows * row_bytes;
            std::thread::scope(|scope| {
                for (index, chunk) in rows.chunks_mut(chunk_bytes).enumerate() {
                    let start_row = index * chunk_rows;
                    scope.spawn(move || process_chunk(start_row, chunk));
                }
            });
        }
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn single_heavy_fast_path_matches_pixel_by_pixel_on_edge_cases() {
        let mut seed = 0x517c_c1b7_2722_0a95_u64;
        let mut next_u8 = || -> u8 {
            seed ^= seed << 13;
            seed ^= seed >> 7;
            seed ^= seed << 17;
            (seed >> 24) as u8
        };
        let layouts = [
            (1, 1, 4, Rect::new(0.0, 0.0, 1.0, 1.0)),
            (7, 1, 32, Rect::new(0.0, 0.0, 7.0, 1.0)),
            (8, 2, 36, Rect::new(-3.0, 2.0, 8.0, 2.0)),
            (37, 10, 37 * 4 + 12, Rect::new(4.5, -1.5, 37.0, 10.0)),
        ];
        let edits: [PictureAdjustments; 10] = [
            PictureAdjustments { shadows: 0.75, ..Default::default() },
            PictureAdjustments { shadows: -0.9, ..Default::default() },
            PictureAdjustments { highlights: 0.8, ..Default::default() },
            PictureAdjustments { highlights: -0.7, ..Default::default() },
            PictureAdjustments { exposure: 0.55, ..Default::default() },
            PictureAdjustments { exposure: -0.85, ..Default::default() },
            PictureAdjustments { shadows: 0.6, vignette: 0.75, contrast: 0.3, saturation: 0.4, ..Default::default() },
            PictureAdjustments { exposure: 0.45, vignette: -0.65, fade: 0.5, ..Default::default() },
            PictureAdjustments { warmth: 0.7, ..Default::default() },
            PictureAdjustments { shadows: 0.5, exposure: 0.4, ..Default::default() },
        ];
        for (width, height, row_bytes, extent) in layouts {
            let mut src = vec![0xaa_u8; height * row_bytes];
            for row in 0..height {
                for col in 0..width {
                    let i = row * row_bytes + col * 4;
                    let pixel = if width == 37 {
                        match (row, col) {
                            (0, 0..8) => [0, 0, 0, 255],
                            (0, 8..16) => [255, 255, 255, 255],
                            (0, 16..24) => [128, 128, 128, 255],
                            (0, 24) => [0, 0, 0, 255],
                            (0, 25) => [1, 0, 0, 255],
                            (0, 26) => [255, 255, 255, 255],
                            (0, 27) => [0, 1, 0, 255],
                            (0, 28) => [0, 0, 1, 255],
                            (2, 1) => [next_u8(), next_u8(), next_u8(), 0],
                            (2, 5) => [next_u8(), next_u8(), next_u8(), 127],
                            (2, 8..16) => [0, 0, 0, 255],
                            (2, 16..24) => [255, 255, 255, 255],
                            _ => [next_u8(), next_u8(), next_u8(), 255],
                        }
                    } else if width == 8 && row == 0 {
                        [128, 128, 128, 255]
                    } else if width == 8 && row == 1 && col == 0 {
                        [0, 0, 0, 255]
                    } else if width == 8 && row == 1 && col == 1 {
                        [1, 0, 0, 255]
                    } else if width == 8 && row == 1 && col == 2 {
                        [255, 255, 255, 255]
                    } else {
                        [next_u8(), next_u8(), next_u8(), 255]
                    };
                    src[i..i + 4].copy_from_slice(&pixel);
                }
            }
            for values in edits {
                let filter = AdjustmentFilter::new(extent, values).unwrap();
                let mut got = src.clone();
                assert!(filter.apply_rgba(&mut got, width, height, row_bytes));
                let mut want = src.clone();
                let max_y = filter.origin_y + height as f64;
                for row in 0..height {
                    let y = (max_y - row as f64) - 0.5;
                    for col in 0..width {
                        let x = (filter.origin_x + col as f64) + 0.5;
                        let i = row * row_bytes + col * 4;
                        let px = &mut want[i..i + 4];
                        let out = filter.apply(rgba_to_ink(px[0], px[1], px[2], px[3]), x, y);
                        px.copy_from_slice(&ink_to_rgba(out));
                    }
                }
                assert_eq!(got, want, "mismatch for {width}x{height} rb={row_bytes} values={values:?}");
            }
        }
    }
}
