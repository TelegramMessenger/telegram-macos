use std::sync::LazyLock;

use crate::{Frame, Refusal, Slot};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rgb(pub [f64; 3]);

fn linear(v: f64) -> f64 {
    if v <= 0.03928 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) }
}

static BYTE_LEVELS: LazyLock<[(f64, f64); 256]> = LazyLock::new(|| {
    std::array::from_fn(|i| {
        let v = i as f64 / 255.0;
        (v, linear(v))
    })
});

impl Rgb {
    pub fn luminance(self) -> f64 {
        let levels = &*BYTE_LEVELS;
        let [r, g, b] = self.0.map(|v| {
            let (channel, level) = levels[usize::from((v * 255.0) as u8)];
            if channel.to_bits() == v.to_bits() { level } else { linear(v) }
        });
        0.2126 * r + 0.7152 * g + 0.0722 * b
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Colors {
    pub text: Rgb,
    pub placeholder: Rgb,
    pub accent: Rgb,
    pub backdrop: bool,
}

fn meets_contrast(ink: Rgb, samples: &[f64], minimum: f64) -> bool {
    let a = ink.luminance();
    let mut ratios = samples.iter().map(|&b| {
        let high = if b >= a { b } else { a };
        let low = if b < a { b } else { a };
        (high + 0.05) / (low + 0.05)
    });
    ratios.next().is_some_and(|first| first >= minimum) && !ratios.any(|ratio| ratio < minimum)
}

const DARK: Colors = Colors { text: Rgb([0.968; 3]), placeholder: Rgb([0.735; 3]), accent: Rgb([1.; 3]), backdrop: false };
const LIGHT: Colors = Colors { text: Rgb([0.0886; 3]), placeholder: Rgb([0.4556; 3]), accent: Rgb([0.; 3]), backdrop: false };
const BACKED: Colors = Colors { backdrop: true, ..LIGHT };

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Choice { Backed, Dark, Light, CustomDark, CustomLight }

fn custom(slot: &Slot, primary: Colors) -> Option<Colors> {
    slot.text.map(|text| Colors { text, placeholder: slot.placeholder.unwrap_or(primary.placeholder), accent: slot.accent.unwrap_or(primary.accent), backdrop: false })
}

pub fn resolve_choice(slot: &Slot, samples: &[Rgb]) -> Choice {
    if samples.is_empty() { return Choice::Backed; }
    let levels: Vec<_> = samples.iter().map(|s| s.luminance()).collect();
    let dark = levels.iter().sum::<f64>() / (levels.len() as f64) < 0.18;
    let (primary, other, primary_choice, other_choice, custom_choice) = if dark {
        (DARK, LIGHT, Choice::Dark, Choice::Light, Choice::CustomDark)
    } else { (LIGHT, DARK, Choice::Light, Choice::Dark, Choice::CustomLight) };
    let meets = |c: Colors| meets_contrast(c.text, &levels, 4.5) && meets_contrast(c.placeholder, &levels, 3.) && meets_contrast(c.accent, &levels, 3.);
    if custom(slot, primary).is_some_and(meets) { custom_choice }
    else if meets(primary) { primary_choice }
    else if meets(other) { other_choice }
    else { Choice::Backed }
}

pub fn resolve(slot: &Slot, samples: &[Rgb]) -> Colors {
    match resolve_choice(slot, samples) {
        Choice::Backed => BACKED,
        Choice::Dark => DARK,
        Choice::Light => LIGHT,
        Choice::CustomDark => custom(slot, DARK).unwrap_or(DARK),
        Choice::CustomLight => custom(slot, LIGHT).unwrap_or(LIGHT),
    }
}

pub fn choice_wire(input: &[u8], output: &mut [u8]) -> bool {
    if input.len() < 75 || (input.len()-75) % 24 != 0 || output.len() != 1 { return false; }
    fn rgb(bytes: &[u8]) -> Option<Rgb> {
        let v = std::array::from_fn(|i| f64::from_le_bytes(bytes[i*8..(i+1)*8].try_into().unwrap()));
        v.iter().all(|v| v.is_finite() && *v >= 0. && *v <= 255.).then_some(Rgb(v))
    }
    let mut slot = Slot::default();
    let mut custom_valid = true;
    for (i, c) in [ &mut slot.text, &mut slot.placeholder, &mut slot.accent ].into_iter().enumerate() {
        let offset=i*25;
        match input[offset] {
            0 => {},
            1 => { let Some(x)=rgb(&input[offset+1..offset+25]) else {return false;}; *c=Some(x); },
            2 => custom_valid=false,
            _ => return false,
        }
    }
    if !custom_valid { slot.text = None; }
    let Some(samples)=input[75..].chunks_exact(24).map(rgb).collect::<Option<Vec<_>>>() else {return false;};
    output[0]=match resolve_choice(&slot,&samples){Choice::Backed=>0,Choice::Dark=>1,Choice::Light=>2,Choice::CustomDark=>3,Choice::CustomLight=>4}; true
}

#[derive(Clone, Copy)]
pub struct Grid {
    pub columns: usize,
    pub rows: usize,
}

impl Default for Grid {
    fn default() -> Self {
        Self { columns: 24, rows: 6 }
    }
}

impl Grid {
    pub fn scale(self, rect: Frame, view: (f64, f64)) -> Result<Option<f64>, Refusal> {
        if self.columns == 0 || self.rows == 0 {
            return Err(Refusal::InvalidGrid);
        }
        if !(rect.width >= 1.
            && rect.height >= 1.
            && rect.width.is_finite()
            && rect.height.is_finite()
            && view.0 >= 1.
            && view.1 >= 1.)
        {
            return Ok(None);
        }
        Ok(Some((self.columns as f64 / rect.width).min(self.rows as f64 / rect.height).clamp(0.1, 1.)))
    }

    pub fn samples(
        self,
        rgba: &[u8],
        width: usize,
        height: usize,
        rect: Frame,
        view_width: f64,
    ) -> Result<Vec<Rgb>, Refusal> {
        if self.scale(rect, (view_width, 1.))?.is_none() {
            return Ok(Vec::new());
        }
        if width.checked_mul(height).and_then(|n| n.checked_mul(4)) != Some(rgba.len())
            || !(view_width >= 1. && view_width.is_finite())
        {
            return Err(Refusal::InvalidImage);
        }
        let scale = width as f64 / view_width;
        let x = rect.x * scale;
        let y = rect.y * scale;
        let right = x + rect.width * scale;
        let bottom = y + rect.height * scale;
        if ![x, y, right, bottom].iter().all(|v| v.is_finite()) {
            return Err(Refusal::InvalidImage);
        }
        let left = x.floor() as usize;
        let top = y.floor() as usize;
        let right = (right.ceil() as usize).min(width);
        let bottom = (bottom.ceil() as usize).min(height);
        let mut out = Vec::new();
        if left >= right || top >= bottom {
            return Ok(out);
        }
        let dx = ((right - left) / self.columns).max(1);
        let dy = ((bottom - top) / self.rows).max(1);
        for y in (top..bottom).step_by(dy) {
            for x in (left..right).step_by(dx) {
                let i = (y * width + x) * 4;
                let alpha = f64::from(rgba[i + 3].max(1));
                out.push(Rgb([rgba[i], rgba[i + 1], rgba[i + 2]].map(|v| f64::from(v) / alpha)));
            }
        }
        Ok(out)
    }
}
