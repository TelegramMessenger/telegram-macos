use crate::{
    BYTE_TO_F32, Ink, Rect, ink_to_rgba, limited_channel, rgba_to_ink, swift_max_f32, swift_max_f64, swift_min_f32,
    swift_min_f64, thread_count, valid_rgba_layout,
};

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
    fn toned(&self, color: [f32; 3]) -> [f32; 3] {
        let light = ((color[0] + color[1]) + color[2]) * 0.3;
        let dark = light.powf(self.inv_shadows);
        let bright = (1.0 - light).powf(self.inv_highlights);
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
        let light = (0.299 * color[0] + 0.587 * color[1]) + 0.114 * color[2];
        let amount = self.warmth_abs * (light * 3.14159_f32).sin();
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
            color = self.toned(color);
        }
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
        if self.exposure != 0.0 {
            let p = Self::power3([1.0 - color[0], 1.0 - color[1], 1.0 - color[2]], self.exposure_exp);
            color = [1.0 - p[0], 1.0 - p[1], 1.0 - p[2]];
        }
        if self.warmth != 0.0 {
            color = self.warmed(color);
        }
        color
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
        let threads = thread_count(width * height, height);
        let rows = &mut pixels[..height * row_bytes];
        let process_chunk = |start_row: usize, chunk: &mut [u8]| {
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
                if has_vig {
                    for (col, px) in active.chunks_exact_mut(4).enumerate() {
                        let a = px[3];
                        if a == 255 {
                            let mut color =
                                [BYTE_TO_F32[px[0] as usize], BYTE_TO_F32[px[1] as usize], BYTE_TO_F32[px[2] as usize]];
                            color = self.apply_color(color);
                            color = self.apply_vignette_sq(color, u_sq_ref[col], v_sq);
                            px[0] = swift_min_f32(255.0, swift_max_f32(0.0, color[0] * 255.0)).round() as u8;
                            px[1] = swift_min_f32(255.0, swift_max_f32(0.0, color[1] * 255.0)).round() as u8;
                            px[2] = swift_min_f32(255.0, swift_max_f32(0.0, color[2] * 255.0)).round() as u8;
                        } else if a == 0 {
                            px[0] = 0;
                            px[1] = 0;
                            px[2] = 0;
                        } else {
                            let ink = rgba_to_ink(px[0], px[1], px[2], a);
                            let w = ink[3];
                            let mut color = Self::limited3([ink[0] / w, ink[1] / w, ink[2] / w]);
                            color = self.apply_color(color);
                            color = self.apply_vignette_sq(color, u_sq_ref[col], v_sq);
                            if w < 1.0 {
                                color = Self::limited3(color);
                            }
                            px.copy_from_slice(&ink_to_rgba([color[0] * w, color[1] * w, color[2] * w, w]));
                        }
                    }
                } else {
                    for px in active.chunks_exact_mut(4) {
                        let a = px[3];
                        if a == 255 {
                            let mut color =
                                [BYTE_TO_F32[px[0] as usize], BYTE_TO_F32[px[1] as usize], BYTE_TO_F32[px[2] as usize]];
                            color = self.apply_color(color);
                            px[0] = swift_min_f32(255.0, swift_max_f32(0.0, color[0] * 255.0)).round() as u8;
                            px[1] = swift_min_f32(255.0, swift_max_f32(0.0, color[1] * 255.0)).round() as u8;
                            px[2] = swift_min_f32(255.0, swift_max_f32(0.0, color[2] * 255.0)).round() as u8;
                        } else if a == 0 {
                            px[0] = 0;
                            px[1] = 0;
                            px[2] = 0;
                        } else {
                            let ink = rgba_to_ink(px[0], px[1], px[2], a);
                            let w = ink[3];
                            let mut color = Self::limited3([ink[0] / w, ink[1] / w, ink[2] / w]);
                            color = self.apply_color(color);
                            if w < 1.0 {
                                color = Self::limited3(color);
                            }
                            px.copy_from_slice(&ink_to_rgba([color[0] * w, color[1] * w, color[2] * w, w]));
                        }
                    }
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
