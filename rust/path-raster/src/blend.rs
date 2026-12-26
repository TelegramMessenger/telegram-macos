#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Blend {
    #[default]
    Normal,
    Multiply,
    Screen,
    Overlay,
    Darken,
    Lighten,
    Dodge,
    Burn,
    HardLight,
    SoftLight,
    Difference,
    Exclusion,
    Hue,
    Saturation,
    Color,
    Luminosity,
}

type Color = [f32; 4];

impl Blend {
    pub const ALL: [Self; 16] = [
        Self::Normal,
        Self::Multiply,
        Self::Screen,
        Self::Overlay,
        Self::Darken,
        Self::Lighten,
        Self::Dodge,
        Self::Burn,
        Self::HardLight,
        Self::SoftLight,
        Self::Difference,
        Self::Exclusion,
        Self::Hue,
        Self::Saturation,
        Self::Color,
        Self::Luminosity,
    ];

    pub fn name(self) -> &'static str {
        match self {
            Self::Normal => "Normal",
            Self::Multiply => "Multiply",
            Self::Screen => "Screen",
            Self::Overlay => "Overlay",
            Self::Darken => "Darken",
            Self::Lighten => "Lighten",
            Self::Dodge => "ColorDodge",
            Self::Burn => "ColorBurn",
            Self::HardLight => "HardLight",
            Self::SoftLight => "SoftLight",
            Self::Difference => "Difference",
            Self::Exclusion => "Exclusion",
            Self::Hue => "Hue",
            Self::Saturation => "Saturation",
            Self::Color => "Color",
            Self::Luminosity => "Luminosity",
        }
    }

    pub fn named(name: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|blend| blend.name() == name)
    }

    #[inline]
    pub fn mix(self, below: Color, above: Color, bgr: bool) -> Color {
        let each = |change: fn(f32, f32) -> f32| {
            [change(below[0], above[0]), change(below[1], above[1]), change(below[2], above[2]), above[3]]
        };
        let zip = |change: fn(f32, f32) -> f32| [0, 1, 2, 3].map(|lane| change(below[lane], above[lane]));
        match self {
            Self::Normal => above,
            Self::Multiply => zip(|below, above| below * above),
            Self::Screen => zip(|below, above| below + above - below * above),
            Self::Exclusion => zip(|below, above| below + above - 2.0 * below * above),
            Self::Overlay => each(|below, above| hard(above, below)),
            Self::HardLight => each(hard),
            Self::Darken => each(least),
            Self::Lighten => each(most),
            Self::Difference => each(|below, above| (below - above).abs()),
            Self::Dodge if bgr => each(|below, above| if below <= 0.0 { 0.0 } else { dodge(below, above) }),
            Self::Dodge => each(|below, above| if below == 0.0 { 0.0 } else { dodge(below, above) }),
            Self::Burn => each(burn),
            Self::SoftLight => each(soft),
            Self::Hue => toned(spread(above, range(below)), below, bgr),
            Self::Saturation => toned(spread(below, range(above)), below, bgr),
            Self::Color => toned(above, below, bgr),
            Self::Luminosity => toned(below, above, bgr),
        }
    }
}

pub fn light(color: Color, bgr: bool) -> f32 {
    if bgr {
        color[0] * 0.11 + color[1] * 0.59 + color[2] * 0.3
    } else {
        0.3 * color[0] + 0.59 * color[1] + 0.11 * color[2]
    }
}

fn least(first: f32, second: f32) -> f32 {
    if second < first { second } else { first }
}

fn most(first: f32, second: f32) -> f32 {
    if second >= first { second } else { first }
}

fn ends(color: Color) -> (f32, f32) {
    (least(least(color[0], color[1]), color[2]), most(most(color[0], color[1]), color[2]))
}

fn range(color: Color) -> f32 {
    let (low, high) = ends(color);
    high - low
}

fn hard(below: f32, above: f32) -> f32 {
    if above <= 0.5 { 2.0 * below * above } else { 1.0 - 2.0 * (1.0 - below) * (1.0 - above) }
}

fn dodge(below: f32, above: f32) -> f32 {
    if above >= 1.0 { 1.0 } else { least(1.0, below / (1.0 - above)) }
}

fn burn(below: f32, above: f32) -> f32 {
    if below >= 1.0 {
        1.0
    } else if above <= 0.0 {
        0.0
    } else {
        1.0 - least(1.0, (1.0 - below) / above)
    }
}

fn soft(below: f32, above: f32) -> f32 {
    if above <= 0.5 {
        return below - (1.0 - 2.0 * above) * below * (1.0 - below);
    }
    let curve = if below <= 0.25 { ((16.0 * below - 12.0) * below + 4.0) * below } else { below.sqrt() };
    below + (2.0 * above - 1.0) * (curve - below)
}

fn spread(color: Color, width: f32) -> Color {
    let (low, high) = ends(color);
    let size = high - low;
    if size > 0.0 { color.map(|value| (value - low) * (width / size)) } else { [0.0; 4] }
}

fn toned(color: Color, reference: Color, bgr: bool) -> Color {
    let level = light(reference, bgr);
    let shift = level - light(color, bgr);
    let mut color = color.map(|value| value + shift);
    let (low, high) = ends(color);
    if low < 0.0 {
        color = color.map(|value| level + (value - level) * (level / (level - low)));
    }
    if high > 1.0 {
        color = color.map(|value| level + (value - level) * ((1.0 - level) / (high - level)));
    }
    color
}
