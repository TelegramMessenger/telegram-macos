use crate::lab::{CHUNK, Encoder, place};
use crate::profile::{Colors, Profile};

pub struct Painter {
    profile: Profile,
    lights: Option<Box<[[[f32; 4]; 256]; 3]>>,
}

impl Painter {
    pub fn new(profile: Profile) -> Option<Self> {
        if profile.levels != 256 {
            return None;
        }
        let lights = match &profile.colors {
            Colors::Matrix { curves, lights } => {
                let mut table = Box::new([[[0.0; 4]; 256]; 3]);
                for ((table, curve), lights) in table.iter_mut().zip(curves.iter()).zip(lights) {
                    for (level, entry) in table.iter_mut().enumerate() {
                        let value = curve.value(level, 256);
                        let [red, green, blue] = lights.map(|light| light * value);
                        *entry = [blue, green, red, 0.0];
                    }
                }
                Some(table)
            }
            Colors::Table(_) => None,
        };
        Some(Self { profile, lights })
    }

    pub fn paint(&self, pixels: &mut [[u8; 4]]) {
        let Some(lights) = &self.lights else {
            for pixel in pixels {
                let [red, green, blue] = self.profile.color(pixel[2].into(), pixel[1].into(), pixel[0].into());
                (pixel[2], pixel[1], pixel[0]) = (red, green, blue);
            }
            return;
        };
        let encoder = Encoder::new();
        let [reds, greens, blues] = &**lights;
        for pixels in pixels.chunks_mut(CHUNK) {
            let mut sums = [[0.0; 4]; CHUNK];
            for (sums, pixel) in sums.iter_mut().zip(&*pixels) {
                let (red, green, blue) =
                    (&reds[usize::from(pixel[2])], &greens[usize::from(pixel[1])], &blues[usize::from(pixel[0])]);
                for (channel, sum) in sums.iter_mut().enumerate() {
                    *sum = red[channel] + green[channel] + blue[channel];
                }
            }
            let mut places = [[0; 4]; CHUNK];
            for (at, sum) in places.as_flattened_mut().iter_mut().zip(sums.as_flattened()) {
                *at = place(*sum);
            }
            for (pixel, places) in pixels.iter_mut().zip(&places) {
                *pixel = [encoder.at(places[0]), encoder.at(places[1]), encoder.at(places[2]), pixel[3]];
            }
        }
    }
}
