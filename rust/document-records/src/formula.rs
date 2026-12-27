use crate::{Preview, json::Json};

pub struct FormulaRaster {
    pixels: Vec<u8>,
    width: u32,
    height: u32,
    size: [f64; 2],
    font_size: f64,
    ascent: f64,
    descent: f64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct FormulaMetrics {
    pub size: [f64; 2],
    pub ascent: f64,
    pub descent: f64,
}

impl FormulaRaster {
    pub fn read(data: &[u8], mut decode_base64: impl FnMut(&[u8]) -> Option<Vec<u8>>) -> Option<Self> {
        if data.len() > 24 << 20 {
            return None;
        }
        let (mut width, mut height, mut size, mut pixels) = (None, None, None, None);
        let (mut font_size, mut ascent, mut descent) = (None, None, None);
        let mut image = false;
        Json::read(data, |json| {
            json.object(|json, key| {
                match key {
                    "image" if !image => {
                        image = true;
                        json.object(|json, key| {
                            match key {
                                "width" if width.is_none() => width = Some(json.integer()?),
                                "height" if height.is_none() => height = Some(json.integer()?),
                                "size" if size.is_none() => size = Some(json.pair()?),
                                "data" if pixels.is_none() => pixels = Some(json.base64(&mut decode_base64)?),
                                _ => return None,
                            }
                            Some(())
                        })?;
                    }
                    "fontSize" if font_size.is_none() => font_size = Some(json.number()?),
                    "ascent" if ascent.is_none() => ascent = Some(json.number()?),
                    "descent" if descent.is_none() => descent = Some(json.number()?),
                    _ => return None,
                }
                Some(())
            })
        })?;
        let raster = Self {
            pixels: pixels?,
            width: width?,
            height: height?,
            size: size?,
            font_size: font_size?,
            ascent: ascent?,
            descent: descent?,
        };
        (raster.image().is_valid()
            && (1.0..=256.0).contains(&raster.font_size)
            && raster.ascent >= 0.0
            && raster.descent >= 0.0
            && raster.ascent + raster.descent <= raster.size[1] + 1.0)
            .then_some(raster)
    }

    pub fn image(&self) -> Preview<'_> {
        Preview { pixels: &self.pixels, width: self.width, height: self.height, size: self.size }
    }

    pub fn present_into(&self, font_size: f64, color: [f64; 4], output: &mut [u8]) -> Option<FormulaMetrics> {
        if output.len() != self.pixels.len()
            || !(1.0..=256.0).contains(&font_size)
            || !color.iter().all(|v| (0.0..=1.0).contains(v))
        {
            return None;
        }
        let [red, green, blue, alpha] = color.map(|v| (v * 255.0).round() as u32);
        let palette: [[u8; 4]; 256] = std::array::from_fn(|level| {
            let coverage = level as u32 * alpha;
            let channel = |v| ((v * coverage + 32512) / 65025) as u8;
            [channel(red), channel(green), channel(blue), ((coverage + 127) / 255) as u8]
        });
        for (src, dst) in self.pixels.as_chunks::<4>().0.iter().zip(output.as_chunks_mut::<4>().0) {
            *dst = palette[usize::from(src[3])];
        }
        let scale = font_size * 1.12 / self.font_size;
        Some(FormulaMetrics {
            size: self.size.map(|v| v * scale),
            ascent: self.ascent * scale,
            descent: self.descent * scale,
        })
    }
}
