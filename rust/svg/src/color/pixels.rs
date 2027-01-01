use super::words::Blend;

pub type Color = [f32; 4];

const ALMOST_HALF: f32 = 0.499_999_97;

pub enum Covers<'a> {
    Even(f32),
    Cells(&'a [f32]),
}

pub fn byte(value: f32) -> u8 {
    let value = if value < 255.0 { value } else { 255.0 };
    let value = if value > 0.0 { value } else { 0.0 };
    (value + ALMOST_HALF) as i32 as u8
}

pub fn share(value: u8) -> f32 {
    f32::from(value) / 255.0
}

fn over(ink: Color, pixel: [u8; 4]) -> [u8; 4] {
    let rest = 1.0 - ink[3];
    let mut result = pixel;
    for (value, ink) in result.iter_mut().zip(ink) {
        *value = byte(ink * 255.0 + f32::from(*value) * rest);
    }
    result
}

#[inline(never)]
pub fn cover(pixels: &mut [[u8; 4]], colors: &[Color], covers: Covers<'_>, veil: Option<&[u8]>) {
    match (covers, veil) {
        (Covers::Even(cover), None) => cover_by(pixels, colors, std::iter::repeat(cover)),
        (Covers::Cells(covers), None) => cover_by(pixels, colors, covers.iter().copied()),
        (Covers::Even(cover), Some(veil)) => {
            let cover = smaller_than_one(cover);
            cover_by(pixels, colors, veil.iter().map(|&veil| cover * share(veil)));
        }
        (Covers::Cells(covers), Some(veil)) => {
            let covers = covers.iter().zip(veil).map(|(&cover, &veil)| smaller_than_one(cover) * share(veil));
            cover_by(pixels, colors, covers);
        }
    }
}

fn smaller_than_one(cover: f32) -> f32 {
    if cover < 1.0 { cover } else { 1.0 }
}

fn cover_by(pixels: &mut [[u8; 4]], colors: &[Color], covers: impl Iterator<Item = f32>) {
    for ((pixel, color), cover) in pixels.iter_mut().zip(colors).zip(covers) {
        if cover > 0.0 {
            let cover = smaller_than_one(cover);
            *pixel = over(color.map(|value| value * cover), *pixel);
        }
    }
}

pub fn lay(below: &mut [[u8; 4]], above: &[[u8; 4]], opacity: f32, veil: Option<&[u8]>, blend: Blend) {
    match veil {
        None => lay_by(below, above, std::iter::repeat(opacity), blend),
        Some(veil) => lay_by(below, above, veil.iter().map(|&veil| opacity * share(veil)), blend),
    }
}

pub fn add(below: &mut [[u8; 4]], above: &[[u8; 4]]) {
    for (pixel, above) in below.iter_mut().zip(above) {
        *pixel = std::array::from_fn(|lane| pixel[lane].saturating_add(above[lane]));
    }
}

fn lay_by(below: &mut [[u8; 4]], above: &[[u8; 4]], covers: impl Iterator<Item = f32>, blend: Blend) {
    for ((pixel, above), cover) in below.iter_mut().zip(above).zip(covers) {
        if above[3] == 0 || cover <= 0.0 {
            continue;
        }
        let ink = above.map(|value| share(value) * cover);
        *pixel = if blend == Blend::Normal || pixel[3] == 0 { over(ink, *pixel) } else { mixed(ink, *pixel, blend) };
    }
}

fn mixed(top: Color, pixel: [u8; 4], blend: Blend) -> [u8; 4] {
    let back = pixel.map(share);
    let mut both = blend.mode().mix(back.map(|value| value / back[3]), top.map(|value| value / top[3]), true);
    both[3] = 1.0;
    let mut result = pixel;
    for (lane, value) in result.iter_mut().enumerate() {
        let sum = top[lane] * (1.0 - back[3]) + back[lane] * (1.0 - top[3]) + both[lane] * (top[3] * back[3]);
        *value = byte(sum * 255.0);
    }
    result
}
