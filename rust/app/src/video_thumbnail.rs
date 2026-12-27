use loom_bridge::{LoomBridgeAnswer, bytes, find, keep};
use telegram_video_thumbnail::{Color, Format, Frame, Shown, thumbnail};

struct Job {
    format: Format,
    width: usize,
    height: usize,
    color: Color,
    shown: Shown,
    maximum: (f64, f64),
}

loom_bridge::border! {
    answer telegram_video_thumbnail_open = open;
    answer telegram_video_thumbnail_make = make;
}

fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || job(input))
}

fn job(input: &[u8]) -> Option<Job> {
    let (words, []) = input.as_chunks::<8>() else {
        return None;
    };
    let words: [[u8; 8]; 15] = words.try_into().ok()?;
    let v = words.map(i64::from_le_bytes);
    let number = |i: usize| f64::from_bits(v[i] as u64);
    let side = |i: usize| usize::try_from(v[i]).ok();
    let format = match v[0] {
        0x4247_5241 => Format::Bgra,
        0x3432_3076 => Format::VideoRange,
        0x3432_3066 => Format::FullRange,
        0x7630_6138 => Format::VideoRangeAlpha,
        _ => return None,
    };
    let shown = Shown {
        width: side(6)?,
        height: side(7)?,
        sample_aspect_ratio: number(8),
        matrix: Some([number(9), number(10), number(11), number(12)]),
    };
    Some(Job {
        format,
        width: side(1)?,
        height: side(2)?,
        color: Color {
            matrix: v[3],
            primaries: v[4],
            transfer: v[5],
        },
        shown,
        maximum: (number(13), number(14)),
    })
}

fn make(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    bytes(|| {
        let job = find::<Job>(id)?;
        let frame = Frame::new(job.format, job.width, job.height, input, job.color)?;
        let made = thumbnail(&frame, &job.shown, job.maximum.0, job.maximum.1)?;
        let mut out = Vec::with_capacity(32 + made.bgra.len());
        let sides = [
            made.width as u64,
            made.height as u64,
            made.source_width.to_bits(),
            made.source_height.to_bits(),
        ];
        out.extend(sides.map(u64::to_le_bytes).concat());
        out.extend_from_slice(&made.bgra);
        Some(out)
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn words(values: &[i64]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_le_bytes()).collect()
    }

    #[test]
    fn reads_a_request_of_fifteen_words_only() {
        let one = 1f64.to_bits() as i64;
        let request = [
            0x3432_3076,
            2,
            2,
            0,
            0,
            0,
            2,
            2,
            one,
            one,
            0,
            0,
            one,
            one,
            one,
        ];
        assert!(job(&words(&request)).is_some());
        assert!(job(&words(&request[..14])).is_none());
        let mut unknown = request;
        unknown[0] = 7;
        assert!(job(&words(&unknown)).is_none());
    }
}
