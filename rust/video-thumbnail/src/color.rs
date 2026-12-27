use crate::average::Planes;
use crate::wide;
use crate::{Color, Format};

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
    let mut result = vec![255; width * height * 4];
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

type Line<'a> = ((&'a mut [u8], &'a [u8]), &'a [u8]);

pub fn lines<'a>(width: usize, planes: &'a Planes, result: &'a mut [u8]) -> impl Iterator<Item = Line<'a>> {
    let chroma = planes.chroma.chunks_exact(width.div_ceil(2) * 2).flat_map(|row| [row, row]);
    result.chunks_exact_mut(width * 4).zip(planes.luma.chunks_exact(width)).zip(chroma)
}

fn matrixed(conversion: &Conversion, width: usize, planes: &Planes, result: &mut [u8]) {
    let fixed = |value: f64| (value * 65536.0).round() as i32;
    let scale = fixed(conversion.luma_gain);
    let offset = 32768 - conversion.base as i32 * scale;
    let [red, green_red, green_blue, blue] = conversion.factors().map(fixed);
    for ((line, luma), chroma) in lines(width, planes, result) {
        let paint = |y: u8, [cb, cr]: [u8; 2]| {
            let (cb, cr) = (i32::from(cb) - 128, i32::from(cr) - 128);
            let light = i32::from(y) * scale + offset;
            let channel = |value: i32| (value >> 16).clamp(0, 255) as u8;
            [
                channel(light + cb * blue),
                channel(light - cb * green_blue - cr * green_red),
                channel(light + cr * red),
                255,
            ]
        };
        let (pairs, last) = line.as_chunks_mut::<4>().0.as_chunks_mut::<2>();
        let chroma = chroma.as_chunks::<2>().0;
        for ((target, &[a, b]), &uv) in pairs.iter_mut().zip(luma.as_chunks::<2>().0).zip(chroma) {
            *target = [paint(a, uv), paint(b, uv)];
        }
        if let [pixel] = last {
            *pixel = paint(luma[width - 1], chroma[width / 2]);
        }
    }
}

fn premultiply(alpha: &[u8], result: &mut [u8]) {
    for (pixel, &alpha) in result.as_chunks_mut::<4>().0.iter_mut().zip(alpha) {
        pixel[3] = alpha;
        if alpha != 255 {
            for byte in &mut pixel[..3] {
                *byte = ((u32::from(*byte) * u32::from(alpha) + 127) / 255) as u8;
            }
        }
    }
}
