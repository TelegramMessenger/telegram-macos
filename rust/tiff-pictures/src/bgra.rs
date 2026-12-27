use crate::lab::Encoder;
use crate::profile::{Colors, Profile};

pub struct Painter {
    profile: Profile,
    lights: Option<Box<[[[f32; 3]; 256]; 3]>>,
}

impl Painter {
    pub fn new(profile: Profile) -> Option<Self> {
        if profile.levels != 256 {
            return None;
        }
        let lights = match &profile.colors {
            Colors::Matrix { curves, lights } => {
                let mut table = Box::new([[[0.0; 3]; 256]; 3]);
                for ((table, curve), lights) in table.iter_mut().zip(curves.iter()).zip(lights) {
                    for (level, entry) in table.iter_mut().enumerate() {
                        let value = curve.value(level, 256);
                        *entry = lights.map(|light| light * value);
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
        for pixel in pixels {
            let (red, green, blue) =
                (&reds[usize::from(pixel[2])], &greens[usize::from(pixel[1])], &blues[usize::from(pixel[0])]);
            pixel[2] = encoder.level(red[0] + green[0] + blue[0]);
            pixel[1] = encoder.level(red[1] + green[1] + blue[1]);
            pixel[0] = encoder.level(red[2] + green[2] + blue[2]);
        }
    }
}
