use std::sync::LazyLock;

pub type Rgb = [f64; 3];

fn mix(x: Rgb, y: Rgb, t: f64) -> Rgb {
    std::array::from_fn(|i| x[i] + (y[i] - x[i]) * t)
}

fn bytes(rgb: u32) -> Rgb {
    [16, 8, 0].map(|shift| f64::from((rgb >> shift) & 0xff) / 255.)
}

fn linear(c: f64) -> f64 {
    if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
}

#[inline]
pub(crate) fn gamma(c: f64) -> f64 {
    let x = c.clamp(0., 1.);
    if x <= 0.0031308 { 12.92 * x } else { 1.055 * x.powf(1. / 2.4) - 0.055 }
}

const EPS: f64 = 1e-12;
const BUCKET_SHIFT: u32 = 45;
const BUCKET_BASE: usize = (0.0031308_f64.to_bits() >> BUCKET_SHIFT) as usize;
const BUCKET_END: usize = (1.0_f64.to_bits() >> BUCKET_SHIFT) as usize;
const BUCKET_LEN: usize = BUCKET_END - BUCKET_BASE + 1;

pub(crate) struct GammaBytes {
    thresholds: [f64; 256],
    safe_lo: [f64; 255],
    safe_hi: [f64; 255],
    buckets: [u8; BUCKET_LEN],
}

static GAMMA_BYTES: LazyLock<GammaBytes> = LazyLock::new(|| {
    let mut thresholds = [f64::INFINITY; 256];
    let mut bounds = [f64::INFINITY; 256];
    bounds[0] = f64::NEG_INFINITY;
    for slot in &mut thresholds[..=10] {
        *slot = 0.0;
    }
    for k in 1..=10usize {
        let mut t = k as f64 / (12.92 * 255.);
        while t > 0.0 && (12.92 * t * 255.) as u8 >= k as u8 {
            t = t.next_down();
        }
        while t < 0.0031308 && ((12.92 * t * 255.) as u8) < k as u8 {
            t = t.next_up();
        }
        bounds[k] = t;
    }
    for k in 11..=254usize {
        let mut t = ((k as f64 / 255. + 0.055) / 1.055).powf(2.4);
        if t <= 0.0031308 {
            t = 0.0031308_f64.next_up();
        }
        while t > 0.0031308 && (gamma(t) * 255.) as u8 >= k as u8 {
            t = t.next_down();
        }
        while t < 1.0 && ((gamma(t) * 255.) as u8) < k as u8 {
            t = t.next_up();
        }
        thresholds[k] = t;
        bounds[k] = t;
    }
    let mut safe_lo = [0.0; 255];
    let mut safe_hi = [0.0; 255];
    for k in 0..255 {
        safe_lo[k] = if k == 0 { f64::NEG_INFINITY } else { bounds[k] + EPS };
        safe_hi[k] = if k == 254 { f64::INFINITY } else { bounds[k + 1] - EPS };
    }
    let mut buckets = [10u8; BUCKET_LEN];
    for (idx, slot) in buckets.iter_mut().enumerate() {
        let x = f64::from_bits(((BUCKET_BASE + idx) as u64) << BUCKET_SHIFT);
        if x > 0.0031308 {
            *slot = if x >= 1.0 { 254 } else { (gamma(x) * 255.) as u8 };
        }
    }
    GammaBytes { thresholds, safe_lo, safe_hi, buckets }
});

#[inline]
pub(crate) fn gamma_bytes() -> &'static GammaBytes {
    &GAMMA_BYTES
}

#[inline]
pub(crate) fn gamma_byte(c: f64) -> u8 {
    if !(c > 0.) {
        return 0;
    }
    if c >= 1. {
        return 254;
    }
    if c <= 0.0031308 {
        return (12.92 * c * 255.) as u8;
    }
    let table = &*GAMMA_BYTES;
    let idx = (c.to_bits() >> BUCKET_SHIFT) as usize - BUCKET_BASE;
    let mut k = usize::from(table.buckets[idx]);
    if c < table.thresholds[k] {
        while c < table.thresholds[k] {
            k -= 1;
        }
    } else {
        while k < 254 && c >= table.thresholds[k + 1] {
            k += 1;
        }
    }
    k as u8
}

#[inline(always)]
fn gamma_byte_guarded(c: f64, table: &GammaBytes) -> Option<u8> {
    let k = if c > 0.0031308 {
        if c >= 1.0 {
            return Some(254);
        }
        let idx = (c.to_bits() >> BUCKET_SHIFT) as usize - BUCKET_BASE;
        usize::from(table.buckets[idx])
    } else if c > 0.0 {
        ((12.92 * c * 255.) as usize).min(10)
    } else if c < -EPS {
        return Some(0);
    } else {
        return None;
    };
    if c > table.safe_lo[k] && c < table.safe_hi[k] {
        Some(k as u8)
    } else if k < 254 && c > table.safe_lo[k + 1] && c < table.safe_hi[k + 1] {
        Some((k + 1) as u8)
    } else {
        None
    }
}

#[inline]
pub(crate) fn bgra_from_oklab(lab: [f64; 3], table: &GammaBytes) -> [u8; 4] {
    let [light, a, b] = lab;
    let lv = light + 0.3963377774 * a + 0.2158037573 * b;
    let mv = light - 0.1055613458 * a - 0.0638541728 * b;
    let sv = light - 0.0894841775 * a - 1.2914855480 * b;
    if lv.abs() <= 2.0 && mv.abs() <= 2.0 && sv.abs() <= 2.0 {
        let l = lv * lv * lv;
        let m = mv * mv * mv;
        let s = sv * sv * sv;
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
        let bl = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
        if let (Some(rb), Some(gb), Some(bb)) =
            (gamma_byte_guarded(r, table), gamma_byte_guarded(g, table), gamma_byte_guarded(bl, table))
        {
            return [bb, gb, rb, 255];
        }
    }
    let [r, g, b] = linear_rgb(lab).map(gamma_byte);
    [b, g, r, 255]
}

fn luminance([r, g, b]: Rgb) -> f64 {
    0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
}

pub fn oklab(rgb: Rgb) -> [f64; 3] {
    let [r, g, b] = rgb.map(linear);
    let l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b).cbrt();
    let m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b).cbrt();
    let s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b).cbrt();
    [
        0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
        1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    ]
}

#[inline]
fn cube(x: f64) -> f64 {
    if !(1e-100..=1e100).contains(&x.abs()) {
        return x.powf(3.);
    }
    const SPLIT: f64 = 134_217_729.0;
    let two_prod = |a: f64, b: f64| -> (f64, f64) {
        let p = a * b;
        let ca = SPLIT * a;
        let a_hi = ca - (ca - a);
        let a_lo = a - a_hi;
        let cb = SPLIT * b;
        let b_hi = cb - (cb - b);
        let b_lo = b - b_hi;
        let e = ((a_hi * b_hi - p) + a_hi * b_lo + a_lo * b_hi) + a_lo * b_lo;
        (p, e)
    };
    let (s_hi, s_lo) = two_prod(x, x);
    let (c_hi, c_lo) = two_prod(s_hi, x);
    c_hi + (c_lo + s_lo * x)
}

#[inline]
pub(crate) fn linear_rgb([light, a, b]: [f64; 3]) -> Rgb {
    let l = cube(light + 0.3963377774 * a + 0.2158037573 * b);
    let m = cube(light - 0.1055613458 * a - 0.0638541728 * b);
    let s = cube(light - 0.0894841775 * a - 1.2914855480 * b);
    [
        4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
    ]
}

fn from_oklab(lab: [f64; 3]) -> Rgb {
    linear_rgb(lab).map(gamma)
}

fn halve(mut low: f64, mut high: f64, steps: usize, fits: impl Fn(f64) -> bool) -> (f64, f64) {
    for _ in 0..steps {
        let middle = (low + high) / 2.;
        if fits(middle) {
            low = middle;
        } else {
            high = middle;
        }
    }
    (low, high)
}

pub fn ink(rgb: Rgb) -> Rgb {
    let [light, a, b] = oklab(rgb);
    let (sin, cos) = {
        let hue = b.atan2(a);
        (hue.sin(), hue.cos())
    };
    let widest = |light: f64| {
        let shown = |chroma: f64| {
            linear_rgb([light, chroma * cos, chroma * sin]).iter().all(|c| (-1e-4..=1. + 1e-4).contains(c))
        };
        halve(0., 0.45, 20, shown).0
    };
    let relative = ((a * a + b * b).sqrt() / widest(light).max(1e-6)).min(1.);
    let target = luminance(rgb).clamp(0.06, 0.2);
    let at = |light: f64| {
        let chroma = relative * widest(light);
        from_oklab([light, chroma * cos, chroma * sin])
    };
    let (low, high) = halve(0.15, light.max(0.3), 26, |light| luminance(at(light)) <= target);
    at((low + high) / 2.)
}

pub fn blend(x: Rgb, y: Rgb, t: f64) -> Rgb {
    from_oklab(mix(oklab(x), oklab(y), t))
}

pub fn pastel([r, g, b]: Rgb) -> Rgb {
    let high = [g, b].into_iter().fold(r, |high, c| if c >= high { c } else { high });
    let low = [g, b].into_iter().fold(r, |low, c| if c < low { c } else { low });
    let d = high - low;
    let saturation = if (high + low) / 2. > 0.5 { d / (2. - high - low) } else { d / (high + low) };
    let hue = if high == r {
        (g - b) / d + if g < b { 6. } else { 0. }
    } else if high == g {
        (b - r) / d + 2.
    } else {
        (r - g) / d + 4.
    } / 6.;
    if saturation > 0. {
        let saturation = saturation.min(0.8);
        let q = 0.8 + saturation - 0.8 * saturation;
        let p = 1.6 - q;
        [hue + 1. / 3., hue, hue - 1. / 3.].map(|t| {
            let t = if t < 0. {
                t + 1.
            } else if t > 1. {
                t - 1.
            } else {
                t
            };
            if t < 1. / 6. {
                p + (q - p) * 6. * t
            } else if t < 1. / 2. {
                q
            } else if t < 2. / 3. {
                p + (q - p) * (2. / 3. - t) * 6.
            } else {
                p
            }
        })
    } else {
        [0.8; 3]
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Palette {
    pub colors: [Rgb; 9],
    pub ink: Rgb,
}

impl Palette {
    pub fn profile(center: u32, edge: u32) -> Palette {
        let edge = bytes(edge);
        Palette::new(bytes(center), edge, mix(edge, [0.; 3], 0.45), [1.; 3])
    }

    pub fn backdrop(center: u32, edge: u32, pattern: u32, text: u32) -> Palette {
        Palette::new(bytes(center), bytes(edge), bytes(pattern), bytes(text))
    }

    fn new(center: Rgb, edge: Rgb, pattern: Rgb, text: Rgb) -> Palette {
        let toward = |t| mix(center, edge, t);
        let (corner, side, low) = (toward(0.85), toward(0.5), mix(edge, pattern, 0.12));
        Palette {
            colors: [corner, toward(0.35), corner, side, mix(center, text, 0.1), side, low, toward(0.62), low],
            ink: ink(blend(center, edge, 0.72)),
        }
    }
}

pub fn swatch(colors: &[Rgb; 9], side: usize) -> Option<Vec<u8>> {
    if side < 2 {
        return None;
    }
    let mut pixels = vec![0; side.checked_mul(side)?.checked_mul(4)?];
    let radius = side as f64 / 2.;
    let cell = |i: usize| {
        let at = i as f64 / (side - 1) as f64 * 2.;
        let first = (at as usize).min(1);
        let t = at - first as f64;
        (first, t * t * (3. - 2. * t))
    };
    for (y, line) in pixels.chunks_exact_mut(side * 4).enumerate() {
        let (row, v) = cell(y);
        let dy = y as f64 + 0.5 - radius;
        for (x, pixel) in line.as_chunks_mut::<4>().0.iter_mut().enumerate() {
            let dx = x as f64 + 0.5 - radius;
            let alpha = (radius - (dx * dx + dy * dy).sqrt()).clamp(0., 1.);
            if alpha <= 0. {
                continue;
            }
            let (column, u) = cell(x);
            let across = |row: usize| mix(colors[row * 3 + column], colors[row * 3 + column + 1], u);
            let [r, g, b] = mix(across(row), across(row + 1), v).map(|c| (c * alpha * 255.) as u8);
            *pixel = [r, g, b, (alpha * 255.) as u8];
        }
    }
    Some(pixels)
}
