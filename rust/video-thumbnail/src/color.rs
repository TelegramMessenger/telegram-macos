use crate::average::Planes;
use crate::wide;
use crate::{Color, Format};

const LANES: usize = 16;

pub struct Conversion {
    pub red: f64,
    pub blue: f64,
    pub red_weight: f64,
    pub blue_weight: f64,
    pub luma_gain: f64,
    pub chroma_gain: f64,
    pub base: f64,
}

impl Conversion {
    fn new(format: Format, matrix: i64) -> Self {
        let (red, blue, red_weight, blue_weight) = match matrix {
            2 => (1.5748, 1.8556, 0.2126, 0.0722),
            3 => (1.4746, 1.8814, 0.2627, 0.0593),
            _ => (1.402, 1.772, 0.299, 0.114),
        };
        let (luma_gain, chroma_gain, base) =
            if format == Format::FullRange { (1.0, 1.0, 0.0) } else { (255.0 / 219.0, 255.0 / 224.0, 16.0) };
        Self { red, blue, red_weight, blue_weight, luma_gain, chroma_gain, base }
    }

    pub fn factors(&self) -> [f64; 4] {
        let green = 1.0 - self.red_weight - self.blue_weight;
        [
            self.red * self.chroma_gain,
            self.red * self.red_weight / green * self.chroma_gain,
            self.blue * self.blue_weight / green * self.chroma_gain,
            self.blue * self.chroma_gain,
        ]
    }
}

pub fn bgra(format: Format, width: usize, height: usize, planes: &Planes, color: Color, workers: usize) -> Vec<u8> {
    let conversion = Conversion::new(format, color.matrix);
    let mut result = vec![0; width * height * 4];
    if color.primaries == 3 && format != Format::VideoRangeAlpha {
        let workers = workers.min(width * height / 80_000).min(height.div_ceil(2));
        if workers < 2 {
            wide::convert(&conversion, color.transfer, width, planes, &mut result);
        } else {
            let rows = height.div_ceil(2 * workers) * 2;
            let bands = std::sync::Mutex::new(result.chunks_mut(rows * width * 4).enumerate());
            let work = || loop {
                let Some((index, output)) = bands.lock().unwrap_or_else(|e| e.into_inner()).next() else { break };
                let first = index * rows;
                let part = Planes {
                    luma: (&planes.luma[first * width..]).into(),
                    chroma: (&planes.chroma[first * width.div_ceil(2)..]).into(),
                    alpha: Default::default(),
                };
                wide::convert(&conversion, color.transfer, width, &part, output);
            };
            std::thread::scope(|scope| {
                for _ in 1..workers {
                    let _ = std::thread::Builder::new().spawn_scoped(scope, work);
                }
                work();
            });
        }
    } else {
        matrixed(&conversion, width, planes, &mut result);
        if format == Format::VideoRangeAlpha {
            premultiply(&planes.alpha, &mut result);
        }
    }
    result
}

pub type Pixel = [u8; 4];
pub type Sums = [i32; 4];

#[inline(always)]
fn sum(a: &Sums, b: &Sums) -> Sums {
    let mut sums = *a;
    for channel in 0..4 {
        sums[channel] += b[channel];
    }
    sums
}

pub fn fixed(value: f64, most: f64) -> i32 {
    (value * 65536.0 * most / 255.0).round() as i32
}

pub struct Mixer {
    lights: [Sums; 256],
    blues: [Sums; 256],
    reds: [Sums; 256],
}

impl Mixer {
    pub fn new(conversion: &Conversion, most: f64, base: i32) -> Box<Self> {
        let scale = fixed(conversion.luma_gain, most);
        let offset = 32768 - base;
        let [red, green_red, green_blue, blue] = conversion.factors().map(|factor| fixed(factor, most));
        let mut mixer = Box::new(Self { lights: [[0; 4]; 256], blues: [[0; 4]; 256], reds: [[0; 4]; 256] });
        for value in 0..256 {
            let shift = value as i32 - 128;
            mixer.lights[value] = [value as i32 * scale + offset; 4];
            mixer.blues[value] = [shift * blue, -shift * green_blue, 0, 1 << 30];
            mixer.reds[value] = [0, -shift * green_red, shift * red, 0];
        }
        mixer
    }

    #[inline(always)]
    fn four(&self, &[a, b, c, d]: &[u8; 4], pairs: &[[u8; 2]; 2]) -> [Sums; 4] {
        let tint = |[cb, cr]: [u8; 2]| sum(&self.blues[usize::from(cb)], &self.reds[usize::from(cr)]);
        let light = |y: u8, tint: &Sums| sum(&self.lights[usize::from(y)], tint);
        let (left, right) = (tint(pairs[0]), tint(pairs[1]));
        [light(a, &left), light(b, &left), light(c, &right), light(d, &right)]
    }

    #[inline(always)]
    pub fn paint(&self, width: usize, planes: &Planes, result: &mut [u8], put: impl Fn(&[Sums; 4], &mut [Pixel; 4])) {
        let chroma = planes.chroma.chunks_exact(width.div_ceil(2) * 2).flat_map(|row| [row, row]);
        let lines = result.as_chunks_mut::<4>().0.chunks_exact_mut(width);
        for ((line, luma), chroma) in lines.zip(planes.luma.chunks_exact(width)).zip(chroma) {
            let (fours, rest) = line.as_chunks_mut::<4>();
            let (lumas, last) = luma.as_chunks::<4>();
            let (pairs, last_pairs) = chroma.as_chunks::<2>().0.split_at(fours.len() * 2);
            for ((pixels, luma), pairs) in fours.iter_mut().zip(lumas).zip(pairs.as_chunks().0) {
                put(&self.four(luma, pairs), pixels);
            }
            if !rest.is_empty() {
                let (mut luma, mut pairs, mut pixels) = ([0; 4], [[0; 2]; 2], [[0; 4]; 4]);
                luma[..last.len()].copy_from_slice(last);
                pairs[..last_pairs.len()].copy_from_slice(last_pairs);
                put(&self.four(&luma, &pairs), &mut pixels);
                rest.copy_from_slice(&pixels[..rest.len()]);
            }
        }
    }
}

fn matrixed(conversion: &Conversion, width: usize, planes: &Planes, result: &mut [u8]) {
    let mixer = Mixer::new(conversion, 255.0, conversion.base as i32 * fixed(conversion.luma_gain, 255.0));
    mixer.paint(width, planes, result, |sums, pixels| {
        for (pixel, sums) in pixels.iter_mut().zip(sums) {
            for channel in 0..4 {
                pixel[channel] = (sums[channel] >> 16).clamp(0, 255) as u8;
            }
        }
    });
}

fn premultiply(alpha: &[u8], result: &mut [u8]) {
    let (pixels, rest) = result.as_chunks_mut::<4>().0.as_chunks_mut::<LANES>();
    let (alphas, last) = alpha.as_chunks::<LANES>();
    for (pixels, alpha) in pixels.iter_mut().zip(alphas) {
        for (pixel, &alpha) in pixels.iter_mut().zip(alpha) {
            pixel[3] = alpha;
        }
        if *alpha != [255; LANES] {
            for pixel in pixels {
                *pixel = darkened(*pixel);
            }
        }
    }
    for (pixel, &alpha) in rest.iter_mut().zip(last) {
        *pixel = darkened([pixel[0], pixel[1], pixel[2], alpha]);
    }
}

#[inline(always)]
fn darkened(pixel: Pixel) -> Pixel {
    let alpha = u16::from(pixel[3]);
    let channel = |value: u8| {
        let product = u16::from(value) * alpha + 127;
        ((product + 1 + (product >> 8)) >> 8) as u8
    };
    [channel(pixel[0]), channel(pixel[1]), channel(pixel[2]), pixel[3]]
}
