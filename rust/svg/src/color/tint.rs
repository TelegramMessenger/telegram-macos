use crate::number::{larger, next_number, number, smaller, starts_number};
use crate::scan::{byte, is_space};
use std::sync::LazyLock;

pub type Tint = [f32; 4];

pub const BLACK: Tint = [0.0, 0.0, 0.0, 1.0];
pub const WHITE: Tint = [1.0; 4];
pub const CLEAR: Tint = [0.0; 4];
const LONGEST: usize = 64;

pub fn numbers(text: &[u8]) -> impl Iterator<Item = (f64, bool)> {
    components(text, None)
}

fn components(text: &[u8], hue_channel: Option<usize>) -> impl Iterator<Item = (f64, bool)> {
    let mut index = 0;
    (0..).map_while(move |channel| {
        index += text.get(index..)?.iter().position(|&byte| starts_number(byte))?;
        let mut value = number(next_number(text, &mut index));
        if hue_channel == Some(channel) {
            value = degrees(value, &text[index..]);
        }
        Some((value, byte(text, index) == b'%'))
    })
}

pub(crate) fn degrees(value: f64, rest: &[u8]) -> f64 {
    let unit = rest.split(|byte| !byte.is_ascii_alphabetic()).next().unwrap_or_default();
    if unit.eq_ignore_ascii_case(b"turn") {
        value * 360.0
    } else if unit.eq_ignore_ascii_case(b"grad") {
        value * 0.9
    } else if unit.eq_ignore_ascii_case(b"rad") {
        value.to_degrees()
    } else {
        value
    }
}

pub fn fraction(text: &[u8]) -> Option<f32> {
    starts_number(byte(text, 0)).then(|| part(if text.ends_with(b"%") { number(text) / 100.0 } else { number(text) }))
}

pub fn lowercased(text: &[u8]) -> String {
    String::from_utf8_lossy(text).to_lowercase()
}

fn part(value: f64) -> f32 {
    larger(0.0, smaller(1.0, value)) as f32
}

pub fn parse(text: &[u8]) -> Option<Tint> {
    if text.len() > LONGEST {
        return None;
    }
    let end = text.iter().position(|&byte| is_space(byte) || byte == b'(').unwrap_or(text.len());
    let word = &text[..end];
    if let Some(digits) = word.strip_prefix(b"#") {
        return of_digits(digits);
    }
    let is_one_of = |names: [&str; 2]| names.iter().any(|name| word.eq_ignore_ascii_case(name.as_bytes()));
    if is_one_of(["rgb", "rgba"]) {
        return of_values(text, None, |values| {
            values.map(|(value, is_percent)| part(value / if is_percent { 100.0 } else { 255.0 }))
        });
    }
    if is_one_of(["hsl", "hsla"]) {
        return of_values(text, Some(0), |values| of_a_turn(values.map(|(value, _)| value)));
    }
    if word.eq_ignore_ascii_case(b"oklab") {
        return of_values(text, None, |[light, green_red, blue_yellow]| {
            of_oklab(share(light, 1.0), share(green_red, 0.4), share(blue_yellow, 0.4))
        });
    }
    if word.eq_ignore_ascii_case(b"oklch") {
        return of_values(text, Some(2), |[light, chroma, hue]| {
            let (sine, cosine) = hue.0.to_radians().sin_cos();
            let chroma = larger(0.0, share(chroma, 0.4));
            of_oklab(share(light, 1.0), chroma * cosine, chroma * sine)
        });
    }
    if word.eq_ignore_ascii_case(b"hwb") {
        return of_values(text, Some(0), |[hue, white, black]| {
            let (white, black) = (f64::from(part(white.0 / 100.0)), f64::from(part(black.0 / 100.0)));
            if white + black >= 1.0 {
                return [part(white / (white + black)); 3];
            }
            of_a_turn([hue.0, 100.0, 50.0]).map(|level| part(f64::from(level) * (1.0 - white - black) + white))
        });
    }
    if word.eq_ignore_ascii_case(b"lab") {
        return of_values(text, None, |[light, green_red, blue_yellow]| {
            of_lab(light.0, share(green_red, 125.0), share(blue_yellow, 125.0))
        });
    }
    if word.eq_ignore_ascii_case(b"lch") {
        return of_values(text, Some(2), |[light, chroma, hue]| {
            let (sine, cosine) = hue.0.to_radians().sin_cos();
            let chroma = larger(0.0, share(chroma, 150.0));
            of_lab(light.0, chroma * cosine, chroma * sine)
        });
    }
    if word.eq_ignore_ascii_case(b"transparent") {
        return Some(CLEAR);
    }
    let folded;
    let name = if word.is_ascii() {
        word
    } else {
        folded = lowercased(word);
        folded.as_bytes()
    };
    let (_, color) = NAMES.get(name_group(name)?)?.iter().find(|(key, _)| key.eq_ignore_ascii_case(name))?;
    let [blue, green, red, _] = color.to_le_bytes().map(|level| f32::from(level) / 255.0);
    Some([blue, green, red, 1.0])
}

fn of_digits(digits: &[u8]) -> Option<Tint> {
    let size = if digits.len() > 4 { 2 } else { 1 };
    if !matches!(digits.len(), 3 | 4 | 6 | 8) || !digits.iter().all(u8::is_ascii_hexdigit) {
        return None;
    }
    let digit = |index: usize| char::from(digits[index]).to_digit(16).unwrap_or(0);
    let level = |index: usize| (digit(index * size) * 16 + digit(index * size + size - 1)) as f32 / 255.0;
    Some([level(2), level(1), level(0), if digits.len() / size > 3 { level(3) } else { 1.0 }])
}

fn of_values(text: &[u8], hue_channel: Option<usize>, color: impl Fn([(f64, bool); 3]) -> [f32; 3]) -> Option<Tint> {
    let mut values = components(text, hue_channel);
    let first = [values.next()?, values.next()?, values.next()?];
    let alpha = values.next().map_or(1.0, |(value, is_percent)| part(if is_percent { value / 100.0 } else { value }));
    if values.next().is_some() {
        return None;
    }
    let [red, green, blue] = color(first);
    Some([blue, green, red, alpha])
}

fn of_a_turn([turn, strength, light]: [f64; 3]) -> [f32; 3] {
    let turn = turn % 360.0 / 30.0 + 12.0;
    let light = f64::from(part(light / 100.0));
    let reach = f64::from(part(strength / 100.0)) * smaller(light, 1.0 - light);
    [0.0, 8.0, 4.0].map(|start| {
        let step = (start + turn) % 12.0;
        part(light - reach * larger(-1.0, smaller(smaller(step - 3.0, 9.0 - step), 1.0)))
    })
}

fn share((value, is_percent): (f64, bool), whole: f64) -> f64 {
    if is_percent { value / 100.0 * whole } else { value }
}

fn of_oklab(light: f64, green_red: f64, blue_yellow: f64) -> [f32; 3] {
    let light = f64::from(part(light));
    let cone = |toward: f64, across: f64| (light + toward * green_red + across * blue_yellow).powi(3);
    let long = cone(0.396_337_777_4, 0.215_803_757_3);
    let medium = cone(-0.105_561_345_8, -0.063_854_172_8);
    let short = cone(-0.089_484_177_5, -1.291_485_548);
    [
        4.076_741_662_1 * long - 3.307_711_591_3 * medium + 0.230_969_929_2 * short,
        -1.268_438_004_6 * long + 2.609_757_401_1 * medium - 0.341_319_396_5 * short,
        -0.004_196_086_3 * long - 0.703_418_614_7 * medium + 1.707_614_701 * short,
    ]
    .map(|linear| {
        part(if linear <= 0.003_130_8 { 12.92 * linear } else { 1.055 * linear.powf(1.0 / 2.4) - 0.055 })
    })
}

fn of_lab(light: f64, green_red: f64, blue_yellow: f64) -> [f32; 3] {
    const KAPPA: f64 = 24389.0 / 27.0;
    const EPSILON: f64 = 216.0 / 24389.0;
    let light = larger(0.0, smaller(100.0, light));
    let y_axis = (light + 16.0) / 116.0;
    let x_axis = green_red / 500.0 + y_axis;
    let z_axis = y_axis - blue_yellow / 200.0;
    let cube = |axis: f64| if axis.powi(3) > EPSILON { axis.powi(3) } else { (116.0 * axis - 16.0) / KAPPA };
    let y = if light > KAPPA * EPSILON { y_axis.powi(3) } else { light / KAPPA };
    let (x, z) = (cube(x_axis) * 0.3457 / 0.3585, cube(z_axis) * (1.0 - 0.3457 - 0.3585) / 0.3585);
    let (x, y, z) = (
        0.955_473_452_704_218_2 * x - 0.023_098_536_874_261_423 * y + 0.063_259_308_661_021_7 * z,
        -0.028_369_706_963_208_136 * x + 1.009_995_458_005_822_6 * y + 0.021_041_398_966_943_008 * z,
        0.012_314_001_688_319_899 * x - 0.020_507_696_433_477_912 * y + 1.330_365_936_608_075_3 * z,
    );
    [
        3.240_969_941_904_522_6 * x - 1.537_383_177_570_094 * y - 0.498_610_760_293_003_4 * z,
        -0.969_243_636_280_879_6 * x + 1.875_967_501_507_720_2 * y + 0.041_555_057_407_175_59 * z,
        0.055_630_079_696_993_66 * x - 0.203_976_958_888_976_5 * y + 1.056_971_514_242_878_6 * z,
    ]
    .map(|linear| {
        part(if linear <= 0.003_130_8 { 12.92 * linear } else { 1.055 * linear.powf(1.0 / 2.4) - 0.055 })
    })
}

fn name_group(name: &[u8]) -> Option<usize> {
    let first = name.first()?.to_ascii_lowercase();
    first.is_ascii_lowercase().then(|| 26 * name.len() + usize::from(first - b'a'))
}

type NameGroup = Vec<(&'static [u8], u32)>;

static NAMES: LazyLock<Vec<NameGroup>> = LazyLock::new(|| {
    let mut words = TABLE.split_whitespace();
    let mut groups = Vec::new();
    while let (Some(name), Some(digits)) = (words.next(), words.next()) {
        let index = name_group(name.as_bytes()).unwrap();
        if groups.len() <= index {
            groups.resize_with(index + 1, Vec::new);
        }
        groups[index].push((name.as_bytes(), u32::from_str_radix(digits, 16).unwrap()));
    }
    groups
});

const TABLE: &str = "
    aliceblue f0f8ff antiquewhite faebd7 aqua 00ffff aquamarine 7fffd4 azure f0ffff beige f5f5dc bisque ffe4c4
    black 000000 blanchedalmond ffebcd blue 0000ff blueviolet 8a2be2 brown a52a2a burlywood deb887 cadetblue 5f9ea0
    chartreuse 7fff00 chocolate d2691e coral ff7f50 cornflowerblue 6495ed cornsilk fff8dc crimson dc143c cyan 00ffff
    darkblue 00008b darkcyan 008b8b darkgoldenrod b8860b darkgray a9a9a9 darkgreen 006400 darkgrey a9a9a9
    darkkhaki bdb76b darkmagenta 8b008b darkolivegreen 556b2f darkorange ff8c00 darkorchid 9932cc darkred 8b0000
    darksalmon e9967a darkseagreen 8fbc8f darkslateblue 483d8b darkslategray 2f4f4f darkslategrey 2f4f4f
    darkturquoise 00ced1 darkviolet 9400d3 deeppink ff1493 deepskyblue 00bfff dimgray 696969 dimgrey 696969
    dodgerblue 1e90ff firebrick b22222 floralwhite fffaf0 forestgreen 228b22 fuchsia ff00ff gainsboro dcdcdc
    ghostwhite f8f8ff gold ffd700 goldenrod daa520 gray 808080 green 008000 greenyellow adff2f grey 808080
    honeydew f0fff0 hotpink ff69b4 indianred cd5c5c indigo 4b0082 ivory fffff0 khaki f0e68c lavender e6e6fa
    lavenderblush fff0f5 lawngreen 7cfc00 lemonchiffon fffacd lightblue add8e6 lightcoral f08080 lightcyan e0ffff
    lightgoldenrodyellow fafad2 lightgray d3d3d3 lightgreen 90ee90 lightgrey d3d3d3 lightpink ffb6c1
    lightsalmon ffa07a lightseagreen 20b2aa lightskyblue 87cefa lightslategray 778899 lightslategrey 778899
    lightsteelblue b0c4de lightyellow ffffe0 lime 00ff00 limegreen 32cd32 linen faf0e6 magenta ff00ff maroon 800000
    mediumaquamarine 66cdaa mediumblue 0000cd mediumorchid ba55d3 mediumpurple 9370db mediumseagreen 3cb371
    mediumslateblue 7b68ee mediumspringgreen 00fa9a mediumturquoise 48d1cc mediumvioletred c71585
    midnightblue 191970 mintcream f5fffa mistyrose ffe4e1 moccasin ffe4b5 navajowhite ffdead navy 000080
    oldlace fdf5e6 olive 808000 olivedrab 6b8e23 orange ffa500 orangered ff4500 orchid da70d6 palegoldenrod eee8aa
    palegreen 98fb98 paleturquoise afeeee palevioletred db7093 papayawhip ffefd5 peachpuff ffdab9 peru cd853f
    pink ffc0cb plum dda0dd powderblue b0e0e6 purple 800080 rebeccapurple 663399 red ff0000 rosybrown bc8f8f
    royalblue 4169e1 saddlebrown 8b4513 salmon fa8072 sandybrown f4a460 seagreen 2e8b57 seashell fff5ee
    sienna a0522d silver c0c0c0 skyblue 87ceeb slateblue 6a5acd slategray 708090 slategrey 708090 snow fffafa
    springgreen 00ff7f steelblue 4682b4 tan d2b48c teal 008080 thistle d8bfd8 tomato ff6347 turquoise 40e0d0
    violet ee82ee wheat f5deb3 white ffffff whitesmoke f5f5f5 yellow ffff00 yellowgreen 9acd32
";

#[test]
fn color_names_match_hex_in_both_cases() {
    let mut words = TABLE.split_whitespace();
    while let Some(name) = words.next() {
        let hex = format!("#{}", words.next().unwrap());
        let expected = parse(hex.as_bytes()).unwrap();
        assert_eq!(parse(name.as_bytes()), Some(expected));
        assert_eq!(parse(name.to_ascii_uppercase().as_bytes()), Some(expected));
    }
    assert_eq!(parse("blacK".as_bytes()), Some(BLACK));
    assert_eq!(parse(b"blac\xff"), None);
}

#[test]
fn hwb_lab_and_lch_colors_match_their_srgb_spelling() {
    let near = |text: &str, hex: &str| {
        let (left, right) = (parse(text.as_bytes()).unwrap(), parse(hex.as_bytes()).unwrap());
        assert!(left.iter().zip(right).all(|(a, b)| (a - b).abs() < 0.01), "{text}: {left:?} vs {right:?}");
    };
    near("hwb(0 0% 0%)", "#ff0000");
    near("hwb(180deg 0% 0%)", "#00ffff");
    near("hwb(0.5turn 20% 30%)", "#33b2b2");
    near("hwb(120 50% 50%)", "#808080");
    near("hwb(120 80% 40% / 50%)", "#aaaaaa80");
    near("lab(100 0 0)", "#ffffff");
    near("lab(0 0 0)", "#000000");
    near("lab(54.29 80.8 69.89)", "#ff0000");
    near("lab(87.82% -79.27 80.99)", "#00ff00");
    near("lch(54.29 106.84 40.85)", "#ff0000");
    near("lch(29.57 131.2 301.36 / 1)", "#0000ff");
    near("lch(54.29 71.2% 0.113turn)", "#ff0000");
    assert_eq!(parse(b"hwb(0 0%)"), None);
    assert_eq!(parse(b"lab(1 2 3 4 5)"), None);
}
