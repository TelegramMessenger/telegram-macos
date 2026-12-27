use std::fmt::Write;
use telegram_video_thumbnail::{Color, Format, Frame, Shown, thumbnail};

const FORMATS: [Format; 4] = [Format::Bgra, Format::VideoRange, Format::FullRange, Format::VideoRangeAlpha];
const SHORT: usize = 64;

fn bytes(fill: u64, mut state: u64, count: usize) -> Vec<u8> {
    (0..count)
        .map(|_| {
            if fill == 1 {
                return state as u8;
            }
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            let byte = (state >> 24) as u8;
            if fill == 2 { if byte < 128 { 0 } else { 255 } } else { byte }
        })
        .collect()
}

pub fn answer(line: &str, short: bool) -> String {
    let words: Vec<i128> = line.split(' ').map(|word| word.parse().expect("a number")).collect();
    let [format, width, height, fill, state, extra, matrix, primaries, transfer, rest @ ..] = &words[..] else {
        panic!("a short case")
    };
    let &[shown_width, shown_height, aspect, has, a, b, c, d, maximum_width, maximum_height] = rest else {
        panic!("a short case")
    };
    let number = |bits: i128| f64::from_bits(bits as u64);
    let (format, width, height) = (FORMATS[*format as usize], *width as usize, *height as usize);
    let count = format.byte_count(width, height).filter(|&count| count <= 1 << 26).unwrap_or(0);
    let bytes = bytes(*fill as u64, *state as u64, (count as i128 + extra).max(0) as usize);
    let color = Color { matrix: *matrix as i64, primaries: *primaries as i64, transfer: *transfer as i64 };
    let shown = Shown {
        width: shown_width as usize,
        height: shown_height as usize,
        sample_aspect_ratio: number(aspect),
        matrix: (has == 1).then(|| [a, b, c, d].map(number)),
    };
    let Some(frame) = Frame::new(format, width, height, &bytes, color) else { return "no frame".into() };
    let Some(picture) = thumbnail(&frame, &shown, number(maximum_width), number(maximum_height)) else {
        return "nil".into();
    };
    let mut text = format!(
        "{} {} {} {} ",
        picture.width,
        picture.height,
        picture.source_width.to_bits(),
        picture.source_height.to_bits()
    );
    if short && picture.bgra.len() > SHORT {
        let hash = picture
            .bgra
            .iter()
            .fold(0xcbf2_9ce4_8422_2325u64, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3));
        write!(text, "{} {hash:016x}", picture.bgra.len()).expect("a hash");
    } else {
        for byte in picture.bgra {
            write!(text, "{byte:02x}").expect("a byte");
        }
    }
    text
}
