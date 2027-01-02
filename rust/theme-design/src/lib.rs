#![forbid(unsafe_code)]

mod oklch;

use std::fmt::Write;

use oklch::Oklch;
use telegram_characters::composed;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tint {
    Neutral,
    Soft,
    Rich,
}

/// What was asked for. `colors` are names with their values, each name once.
#[derive(Clone, Copy, Debug)]
pub struct Theme<'a> {
    pub accent: Option<u32>,
    pub bubbles: &'a [u32],
    pub tint: Tint,
    pub colors: &'a [(&'a str, u32)],
}

/// The theme it is made from.
#[derive(Clone, Copy, Debug)]
pub struct Base {
    pub accent: u32,
    pub dark: bool,
    pub classic: bool,
    pub tinted: bool,
}

/// A colour of the palette in sRGB: red, green, blue, alpha.
pub type Color<'a> = (&'a str, Option<[f64; 4]>);

#[derive(Clone, Debug)]
pub struct Design<'a> {
    pub accent: u32,
    pub bubbles: Vec<u32>,
    pub use_palette_tint: bool,
    dark: bool,
    theme: Theme<'a>,
}

impl<'a> Design<'a> {
    pub fn new(theme: Theme<'a>, base: Base) -> Self {
        let dark = base.dark;
        let accent = theme.accent.map_or(base.accent, |accent| readable_accent(accent, dark));
        let bubbles = if theme.bubbles.is_empty() && theme.accent.is_some() && !base.classic {
            bubbles(accent, dark)
        } else {
            readable_bubbles(theme.bubbles)
        };
        let use_palette_tint = base.tinted && theme.tint == Tint::Rich;
        Self { accent, bubbles, use_palette_tint, dark, theme }
    }

    /// The four colours of the gradient behind a chat.
    pub fn wallpaper(&self) -> [u32; 4] {
        let base = Oklch::from_rgb(self.accent);
        let scale = match self.theme.tint {
            Tint::Neutral => 0.45,
            Tint::Soft => 0.8,
            Tint::Rich => 1.15,
        };
        let stops = if self.dark {
            [(-28.0, 0.30, 0.055), (-9.0, 0.24, 0.05), (9.0, 0.28, 0.065), (28.0, 0.21, 0.045)]
        } else {
            [(-28.0, 0.93, 0.045), (-9.0, 0.88, 0.06), (9.0, 0.91, 0.05), (28.0, 0.86, 0.065)]
        };
        stops.map(|(turn, l, c): (f64, f64, f64)| {
            Oklch { l, c: oklch::min(c * scale, base.c), h: base.h }.rotated(turn).rgb()
        })
    }

    /// The text of the theme file: `base`, the grays of the palette in the hue of the accent, the asked colours.
    /// `colors` is read only when grays are tinted.
    pub fn text(&self, base: &str, colors: &[Color]) -> String {
        let mut text = base.to_owned();
        if self.theme.tint != Tint::Neutral && !self.use_palette_tint {
            let level = match (self.theme.tint, self.dark) {
                (Tint::Soft, true) => 0.016,
                (Tint::Soft, false) => 0.012,
                (_, true) => 0.034,
                (_, false) => 0.026,
            };
            let hue = Oklch::from_rgb(self.accent).h;
            for &(name, value) in colors {
                let Some([red, green, blue, alpha]) = value else { continue };
                let byte = |value: f64| (oklch::clamped(value) * 255.0).round() as u32;
                let packed = byte(red) << 16 | byte(green) << 8 | byte(blue);
                let Some(shifted) = tinted(packed, hue, level) else { continue };
                let _ = write!(text, "{name} = #{shifted:06x}");
                if alpha < 0.999 {
                    let _ = write!(text, ":{alpha:.3}");
                }
                text.push('\n');
            }
        }
        let mut asked: Vec<_> = self.theme.colors.iter().map(|&(name, color)| (composed(name), name, color)).collect();
        asked.sort_by(|a, b| a.0.cmp(&b.0));
        for (_, name, color) in asked {
            let _ = writeln!(text, "{name} = #{:06x}", color & 0xff_ffff);
        }
        text
    }
}

fn readable_accent(accent: u32, dark: bool) -> u32 {
    let mut value = Oklch::from_rgb(accent);
    let (low, high) = if dark { (0.66, 0.84) } else { (0.48, 0.64) };
    value.l = oklch::min(oklch::max(value.l, low), high);
    value.rgb()
}

fn bubbles(accent: u32, dark: bool) -> Vec<u32> {
    let base = Oklch::from_rgb(accent);
    let c = oklch::min(base.c, if dark { 0.13 } else { 0.16 });
    let (first, second) = if dark { (0.47, 0.41) } else { (0.60, 0.54) };
    vec![Oklch { l: first, c, h: base.h }.rotated(-8.0).rgb(), Oklch { l: second, c, h: base.h }.rotated(10.0).rgb()]
}

fn readable_bubbles(colors: &[u32]) -> Vec<u32> {
    let darkened = |color: u32| {
        let mut value = Oklch::from_rgb(color);
        value.l = 0.6;
        value.rgb()
    };
    let readable = |&color: &u32| {
        if (0.64..=0.82).contains(&Oklch::from_rgb(color).l) { darkened(color) } else { color }
    };
    let mut bubbles: Vec<u32> = colors.iter().map(readable).collect();
    let Some(&first) = bubbles.first() else {
        return bubbles;
    };
    let text = if weighted(first, |channel| channel) > 0.75 { 0.0 } else { 1.0 };
    for color in &mut bubbles {
        let light = weighted(*color, linear);
        if (light.max(text) + 0.05) / (light.min(text) + 0.05) < 3.0 {
            *color = darkened(*color);
        }
    }
    if text == 0.0 {
        lift_dips(&mut bubbles);
    }
    bubbles
}

/// Between two colours the mix of the channels can be darker than both, so black text is lost in the middle of a gradient.
fn lift_dips(bubbles: &mut [u32]) {
    let dips = |from: u32, to: u32| {
        (0..=20).any(|step| {
            let mix = |shift: u32, weight: f64| {
                let (a, b) = (f64::from(from >> shift & 0xff), f64::from(to >> shift & 0xff));
                weight * linear((a + (b - a) * f64::from(step) / 20.0) / 255.0)
            };
            (mix(16, 0.2126) + mix(8, 0.7152) + mix(0, 0.0722) + 0.05) / 0.05 < 3.0
        })
    };
    for _ in 0..8 {
        let mut lifted = false;
        for at in 1..bubbles.len() {
            let mut tries = 0;
            while dips(bubbles[at - 1], bubbles[at]) && tries < 50 {
                let lower = if weighted(bubbles[at - 1], linear) <= weighted(bubbles[at], linear) { at - 1 } else { at };
                let mut value = Oklch::from_rgb(bubbles[lower]);
                value.l += 0.02;
                bubbles[lower] = value.rgb();
                lifted = true;
                tries += 1;
            }
        }
        if !lifted {
            break;
        }
    }
}

fn weighted(color: u32, channel: impl Fn(f64) -> f64) -> f64 {
    let part = |shift: u32| channel(f64::from(color >> shift & 0xff) / 255.0);
    0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
}

fn linear(channel: f64) -> f64 {
    if channel <= 0.04045 { channel / 12.92 } else { ((channel + 0.055) / 1.055).powf(2.4) }
}

fn tinted(color: u32, hue: f64, level: f64) -> Option<u32> {
    let value = Oklch::from_rgb(color);
    if !(value.c < 0.04 && value.l > 0.03 && value.l < 0.985) {
        return None;
    }
    let weight = 0.35 + 0.65 * (std::f64::consts::PI * value.l).sin();
    Some(Oklch { l: value.l, c: level * weight, h: hue }.rgb())
}
