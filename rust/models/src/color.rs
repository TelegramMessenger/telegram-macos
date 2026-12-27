pub fn clamped(value: f32) -> f32 {
    if value.is_finite() { value.clamp(0.0, 1.0) } else { 1.0 }
}

fn encoded(linear: f32) -> f32 {
    let value = clamped(linear);
    if value <= 0.003_130_8 { 12.92 * value } else { (1.055 * value.powf(1.0 / 2.4) - 0.055).min(1.0) }
}

pub fn from_gamma24(color: [f32; 3]) -> [f32; 3] {
    color.map(|value| encoded(value.max(0.0).powf(2.4)))
}

pub fn from_linear_display_p3(color: [f32; 3]) -> [f32; 3] {
    let red = 1.224_940_2 * color[0] - 0.224_940_2 * color[1];
    let green = -0.042_057 * color[0] + 1.042_057 * color[1];
    let blue = -0.019_637_6 * color[0] - 0.078_636_1 * color[1] + 1.098_273_5 * color[2];
    [encoded(red), encoded(green), encoded(blue)]
}
