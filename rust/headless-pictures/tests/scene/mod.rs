use std::borrow::Cow;
use std::error::Error;
use std::fmt::Write;

use telegram_headless_pictures::{
    Color, ColorSpace, Effect, Image, Picture, PictureAdjustments, Rect, Renderer, Transform, average_color, convert,
};

pub type Answer<T> = Result<T, Box<dyn Error>>;

pub struct Dice(u64);

impl Dice {
    pub fn new(seed: u64) -> Self {
        Self(seed.wrapping_mul(0x9e37_79b9_7f4a_7c15) | 1)
    }

    pub fn next(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0
    }

    pub fn below(&mut self, count: u64) -> u64 {
        (self.next() >> 20) % count
    }
}

fn pixels(count: usize, width: usize, style: u64, seed: u64) -> Vec<u8> {
    let mut dice = Dice::new(seed);
    let mut bytes = Vec::with_capacity(count + 4);
    let flat = dice.next().to_le_bytes();
    while bytes.len() < count {
        let at = bytes.len() / 4;
        let (x, y) = (at % width.max(1), at / width.max(1));
        let random = (dice.next() >> 16).to_le_bytes();
        let [r, g, b, a] = [random[0], random[1], random[2], random[3]];
        bytes.extend(match style {
            0 => [flat[0], flat[1], flat[2], 255],
            1 => [(x * 5 + y) as u8, (y * 7) as u8, (x ^ y) as u8, 255],
            2 => [r.min(a), g.min(a), b.min(a), a],
            3 => [r, g, b, a],
            4 => [r, g, b, if random[4] < 8 { a } else { 255 }],
            5 if (x / 3 + y / 3) % 2 == 0 => [r, 0, b, 0],
            _ => [r, g, b, 255],
        });
    }
    bytes.truncate(count);
    bytes
}

fn cube(dimension: usize, seed: u64, damage: u64) -> Vec<u8> {
    let mut dice = Dice::new(seed);
    let mut bytes = Vec::new();
    for _ in 0..dimension * dimension * dimension {
        let alpha = if damage == 1 { 1.0 } else { dice.below(65) as f32 / 64.0 };
        for _ in 0..3 {
            bytes.extend((dice.below(65) as f32 / 64.0 * alpha).to_le_bytes());
        }
        bytes.extend(alpha.to_le_bytes());
    }
    if damage == 2 {
        bytes.pop();
    }
    if damage == 3 {
        bytes[..4].copy_from_slice(&f32::NAN.to_le_bytes());
    }
    bytes
}

pub fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3))
}

fn space(number: u64) -> ColorSpace {
    match number {
        0 => ColorSpace::Srgb,
        1 => ColorSpace::DisplayP3,
        other => ColorSpace::Other(other as u32),
    }
}

struct Words<'a>(std::str::SplitAsciiWhitespace<'a>);

impl Words<'_> {
    fn number(&mut self) -> Answer<u64> {
        Ok(self.0.next().ok_or("the line is too short")?.parse()?)
    }

    fn real(&mut self) -> Answer<f64> {
        Ok(f64::from_bits(u64::from_str_radix(self.0.next().ok_or("the line is too short")?, 16)?))
    }

    fn reals<const N: usize>(&mut self) -> Answer<[f64; N]> {
        let mut values = [0.0; N];
        for value in &mut values {
            *value = self.real()?;
        }
        Ok(values)
    }

    fn rect(&mut self) -> Answer<Rect> {
        let [x, y, width, height] = self.reals()?;
        Ok(Rect::new(x, y, width, height))
    }

    fn color(&mut self) -> Answer<Color> {
        Ok(Color { space: space(self.number()?), components: self.reals()? })
    }
}

pub struct Task {
    pub picture: Picture<'static>,
    pub renderer: Renderer,
    pub area: Rect,
}

pub fn read(line: &str) -> Answer<(String, Option<Task>)> {
    let mut words = Words(line.split_ascii_whitespace());
    let mut stack: Vec<Picture<'static>> = Vec::new();
    let mut known = String::new();
    while let Some(word) = words.0.next() {
        let mut pop = || stack.pop().ok_or("the stack is empty");
        let picture = match word {
            "image" => {
                let [width, height, number, style, seed, count] =
                    [(); 6].map(|()| words.number()).into_iter().collect::<Answer<Vec<_>>>()?[..]
                else {
                    return Err("image".into());
                };
                let pixels = Cow::Owned(pixels(count as usize, width as usize, style, seed));
                Picture::image(Image { width: width as usize, height: height as usize, space: space(number), pixels })
            }
            "color" => Picture::color(words.color()?),
            "linear" => {
                let colors = [words.color()?, words.color()?];
                let [a, b, c, d] = words.reals()?;
                Picture::linear_gradient(colors, (a, b), (c, d))
            }
            "radial" => {
                let colors = [words.color()?, words.color()?];
                let [a, b, c, d] = words.reals()?;
                Picture::radial_gradient(colors, (a, b), (c, d))
            }
            "rounded" => {
                let (area, radius) = (words.rect()?, words.real()?);
                Picture::rounded_rect(area, radius, words.color()?)
            }
            "copy" => stack.last().ok_or("the stack is empty")?.clone(),
            "move" => {
                let [m11, m12, m21, m22, x, y] = words.reals()?;
                pop()?.transformed(Transform { m11, m12, m21, m22, x, y })
            }
            "resize" => {
                let [width, height] = words.reals()?;
                pop()?.resized(width, height)
            }
            "crop" => pop()?.cropped(words.rect()?),
            "over" => {
                let base = pop()?;
                pop()?.composited(&base)
            }
            "blur" => pop()?.applying(Effect::Blur { sigma: words.real()? }),
            "encode" => pop()?.applying(Effect::EncodeSrgb),
            "decode" => pop()?.applying(Effect::DecodeSrgb),
            "grain" => {
                let [vignette, grain] = words.reals()?;
                pop()?.applying(Effect::VignetteAndGrain { vignette, grain })
            }
            "warmth" => {
                let [neutral, target] = words.reals()?;
                pop()?.applying(Effect::Temperature { neutral, target })
            }
            "shade" => {
                let [highlights, shadows] = words.reals()?;
                pop()?.applying(Effect::HighlightShadow { highlights, shadows })
            }
            "tones" => {
                let count = words.number()?;
                let values = (0..count).map(|_| words.real()).collect::<Answer<_>>()?;
                pop()?.applying(Effect::ToneCurve(values))
            }
            "polynomial" => pop()?.applying(Effect::Polynomial(words.reals()?)),
            "controls" => {
                let [brightness, contrast, saturation] = words.reals()?;
                pop()?.applying(Effect::ColorControls { brightness, contrast, saturation })
            }
            "cube" => {
                let (dimension, seed, damage) = (words.number()? as usize, words.number()?, words.number()?);
                pop()?.applying(Effect::ColorCube { data: Cow::Owned(cube(dimension, seed, damage)), dimension })
            }
            "adjust" => {
                let values = words.reals::<10>()?;
                let (shadows_color, highlights_color) = (words.reals()?, words.reals()?);
                pop()?.applying(Effect::Adjustments(PictureAdjustments {
                    shadows: values[0],
                    highlights: values[1],
                    contrast: values[2],
                    fade: values[3],
                    saturation: values[4],
                    exposure: values[5],
                    warmth: values[6],
                    vignette: values[7],
                    shadows_tint: values[8],
                    highlights_tint: values[9],
                    shadows_color,
                    highlights_color,
                }))
            }
            "dissolve" => {
                let target = pop()?;
                pop()?.applying(Effect::Dissolve { target, amount: words.real()? })
            }
            "maximum" => {
                let other = pop()?;
                pop()?.applying(Effect::Maximum(other))
            }
            "mask" => {
                let (background, mask) = (pop()?, pop()?);
                pop()?.applying(Effect::Masked { mask, background, by_alpha: words.number()? == 1 })
            }
            "enhance" => {
                let picture = pop()?;
                match picture.enhancer() {
                    Some(enhancer) => enhancer.enhance(&picture),
                    None => {
                        known.push_str("plain ");
                        picture
                    }
                }
            }
            "render" => {
                let renderer = Renderer { output: space(words.number()?), linear: words.number()? == 1 };
                let picture = pop()?;
                let Rect { x, y, width, height } = picture.extent();
                for value in [x, y, width, height] {
                    write!(known, "{:x} ", if value.is_nan() { 1 } else { (value + 0.0).to_bits() })?;
                }
                let area = if words.number()? == 1 { picture.extent() } else { words.rect()? };
                return Ok((known, Some(Task { picture, renderer, area })));
            }
            "convert" => {
                let (count, style, seed) = (words.number()? as usize, words.number()?, words.number()?);
                let (from, to) = (space(words.number()?), space(words.number()?));
                let mut bytes = pixels(count, 100, style, seed);
                let average = average_color(&bytes, from, to);
                let done = convert(&mut bytes, from, to);
                let average = average.map(|color| color.components.map(f64::to_bits));
                return Ok((format!("{done} {:x} {average:x?}", if done { hash(&bytes) } else { 0 }), None));
            }
            "srgb" => {
                let color = words.color()?.converted_to_srgb();
                return Ok((format!("{:x?}", color.map(|color| color.components.map(f64::to_bits))), None));
            }
            other => return Err(format!("unknown word {other}").into()),
        };
        stack.push(picture);
    }
    Err("the line has no result".into())
}

pub fn answer(line: &str) -> Answer<(String, Option<Image<'static>>)> {
    let (known, task) = read(line)?;
    let Some(task) = task else { return Ok((known, None)) };
    let image = task.renderer.image(&task.picture, task.area);
    let result = match &image {
        Some(image) => format!("{} {} {:x}", image.width, image.height, hash(&image.pixels)),
        None => "none".into(),
    };
    Ok((known + &result, image))
}
