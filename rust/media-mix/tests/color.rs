#![forbid(unsafe_code)]

use telegram_media_mix::{Color, Matrix, Order, Size};

const SIZES: [(usize, usize); 7] = [(1, 1), (1, 7), (6, 1), (2, 2), (5, 4), (33, 35), (64, 48)];

struct RandomBytes(u64);

impl RandomBytes {
    fn new() -> Self {
        Self(0x9E37_79B9_7F4A_7C15)
    }

    fn next(&mut self) -> u8 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 >> 32) as u8
    }
}

fn looks() -> [Color; 4] {
    [
        Color { matrix: Matrix::Bt601, full_range: false },
        Color { matrix: Matrix::Bt601, full_range: true },
        Color { matrix: Matrix::Bt709, full_range: false },
        Color { matrix: Matrix::Bt709, full_range: true },
    ]
}

fn weights(color: Color) -> (f64, f64, f64, f64, f64, i32) {
    let (red, blue) = match color.matrix {
        Matrix::Bt709 => (0.2126, 0.0722),
        Matrix::Bt601 => (0.299, 0.114),
    };
    if color.full_range {
        (red, 1.0 - red - blue, blue, 1.0, 1.0, 0)
    } else {
        (red, 1.0 - red - blue, blue, 219.0 / 255.0, 224.0 / 255.0, 16)
    }
}

fn fixed(value: f64) -> i32 {
    (value * 65536.0).round() as i32
}

fn check_pixels(color: Color, size: Size, planes: &[u8]) {
    let (red_w, green_w, blue_w, luma_w, chroma_w, base) = weights(color);
    let row = size.width.div_ceil(2);
    let u = size.width * size.height;
    let v = u + row * size.height.div_ceil(2);
    let gain = fixed(1.0 / luma_w);
    let red = fixed(2.0 * (1.0 - red_w) / chroma_w);
    let blue = fixed(2.0 * (1.0 - blue_w) / chroma_w);
    let green_red = fixed(2.0 * (1.0 - red_w) * red_w / green_w / chroma_w);
    let green_blue = fixed(2.0 * (1.0 - blue_w) * blue_w / green_w / chroma_w);
    let mut expected = Vec::with_capacity(u * 4);
    for y in 0..size.height {
        for x in 0..size.width {
            let place = (y / 2) * row + x / 2;
            let luma = (i32::from(planes[y * size.width + x]) - base) * gain;
            let cb = i32::from(planes[u + place]) - 128;
            let cr = i32::from(planes[v + place]) - 128;
            for value in [luma + cr * red, luma - cr * green_red - cb * green_blue, luma + cb * blue] {
                expected.push(((value + 32768) >> 16).clamp(0, 255) as u8);
            }
            expected.push(255);
        }
    }
    let mut actual = vec![0; u * 4];
    color.pixels(planes, size, Order::Rgba, 1, &mut actual).unwrap();
    assert_eq!(actual, expected, "{} x {} {}", size.width, size.height, color.full_range);
}

fn expected_planes(bytes: &[u8], width: usize, height: usize, color: Color) -> Vec<u8> {
    let (red_w, green_w, blue_w, luma_w, chroma_w, base) = weights(color);
    let scales = [red_w, green_w, blue_w];
    let mut result = Vec::with_capacity(Size { width, height }.bytes().unwrap());
    for chunk in bytes.chunks_exact(4) {
        let sum: i32 = (0..3).map(|index| i32::from(chunk[index]) * fixed(scales[index] * luma_w)).sum();
        result.push((base + ((sum + 32768) >> 16)).min(255) as u8);
    }
    for channel in [2usize, 0] {
        let scale = fixed(chroma_w / 2.0 / (1.0 - scales[channel]));
        for y in (0..height).step_by(2) {
            for x in (0..width).step_by(2) {
                let mut sums = [0i32; 3];
                for place in [
                    y * width + x,
                    y * width + (x + 1).min(width - 1),
                    (y + 1).min(height - 1) * width + x,
                    (y + 1).min(height - 1) * width + (x + 1).min(width - 1),
                ] {
                    for index in 0..3 {
                        sums[index] += i32::from(bytes[place * 4 + index]);
                    }
                }
                let gray: i32 = (0..3).map(|index| sums[index] * fixed(scales[index])).sum();
                let difference = f64::from((sums[channel] << 16) - gray) * f64::from(scale) / 17_179_869_184.0;
                result.push((128 + difference.round() as i32).clamp(0, 255) as u8);
            }
        }
    }
    result
}

#[test]
fn pictures_of_frames_follow_the_formula() {
    let mut random = RandomBytes::new();
    for color in looks() {
        for (width, height) in SIZES {
            let size = Size { width, height };
            let planes: Vec<u8> = (0..size.bytes().unwrap()).map(|_| random.next()).collect();
            check_pixels(color, size, &planes);
        }
        let lights = [0u8, 16, 235, 255];
        let side = 512usize;
        let mut planes = Vec::with_capacity(side * side * 3 / 2);
        for place in 0..side * side {
            let column = place % 2;
            let row = (place / side) % 2;
            planes.push(lights[column + row * 2]);
        }
        for pair in 0..65_536u32 {
            planes.push((pair & 255) as u8);
        }
        for pair in 0..65_536u32 {
            planes.push((pair >> 8) as u8);
        }
        check_pixels(color, Size { width: side, height: side }, &planes);
    }
}

#[test]
fn frames_of_pictures_follow_the_formula() {
    let mut random = RandomBytes::new();
    for color in looks() {
        for (width, height) in SIZES.into_iter().chain([(256, 256)]) {
            let size = Size { width, height };
            let bytes: Vec<u8> = (0..width * height * 4).map(|_| random.next()).collect();
            let mut actual = vec![0; size.bytes().unwrap()];
            color.planes(&bytes, size, Order::Rgba, 1, &mut actual).unwrap();
            assert_eq!(actual, expected_planes(&bytes, width, height, color), "{width} x {height}");
        }
    }
}
