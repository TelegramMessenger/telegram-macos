use telegram_text_runs::shared_links::{Span, byte_ranges};
use telegram_text_runs::{Face, Mark, Style, runs as make_runs};

fn read_i32(chunk: &[u8]) -> i32 {
    i32::from_ne_bytes([chunk[0], chunk[1], chunk[2], chunk[3]])
}

fn write_i32(dst: &mut [u8], value: i32) {
    dst.copy_from_slice(&value.to_ne_bytes());
}

fn opt_u32(v: i32) -> Option<u32> {
    (v >= 0).then_some(v as u32)
}

fn to_i32(v: Option<u32>) -> i32 {
    v.and_then(|x| i32::try_from(x).ok()).unwrap_or(-1)
}

pub fn runs(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    if !input.len().is_multiple_of(24) || output.len() < 4 {
        return false;
    }
    let count = input.len() / 24;
    let mut marks = Vec::with_capacity(count);
    for chunk in input.chunks_exact(24) {
        let lower = read_i32(&chunk[0..4]);
        let upper = read_i32(&chunk[4..8]);
        let flags = read_i32(&chunk[8..12]);
        let face = match (flags >> 6) & 3 {
            0 => None,
            1 => Some(Face::Bold),
            2 => Some(Face::Italic),
            3 => Some(Face::Mono),
            _ => return false,
        };
        marks.push(Mark {
            lower,
            upper,
            reset: (flags & 32) != 0,
            style: Style {
                bold: (flags & 1) != 0,
                italic: (flags & 2) != 0,
                strike: (flags & 4) != 0,
                underline: (flags & 8) != 0,
                spoiler: (flags & 16) != 0,
                face,
                emoji: opt_u32(read_i32(&chunk[12..16])),
                ink: opt_u32(read_i32(&chunk[16..20])),
                quote: opt_u32(read_i32(&chunk[20..24])),
            },
        });
    }
    let result = make_runs(&marks);
    let Some(needed) = result.len().checked_mul(24).and_then(|n| n.checked_add(4)) else {
        return false;
    };
    if output.len() < needed {
        return false;
    }
    let Ok(run_count) = i32::try_from(result.len()) else {
        return false;
    };
    write_i32(&mut output[0..4], run_count);
    for (i, run) in result.iter().enumerate() {
        let base = 4 + i * 24;
        let flags = i32::from(run.bold)
            | (i32::from(run.italic) << 1)
            | (i32::from(run.mono) << 2)
            | (i32::from(run.strike) << 3)
            | (i32::from(run.underline) << 4)
            | (i32::from(run.spoiler) << 5);
        write_i32(&mut output[base..base + 4], run.location);
        write_i32(&mut output[base + 4..base + 8], run.length);
        write_i32(&mut output[base + 8..base + 12], flags);
        write_i32(&mut output[base + 12..base + 16], to_i32(run.emoji));
        write_i32(&mut output[base + 16..base + 20], to_i32(run.ink));
        write_i32(&mut output[base + 20..base + 24], to_i32(run.quote));
    }
    true
}

pub fn shared_links_ranges(count: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Ok(count) = usize::try_from(count) else {
        return false;
    };
    let Some(range_bytes) = count.checked_mul(8) else {
        return false;
    };
    if input.len() < range_bytes || output.len() < range_bytes {
        return false;
    }
    let Ok(text) = std::str::from_utf8(&input[range_bytes..]) else {
        return false;
    };
    if count == 0 {
        return true;
    }
    let range_in = &input[..range_bytes];
    let write_spans = |dst: &mut [u8], spans: &[Span]| -> bool {
        for (chunk, &span) in dst[..range_bytes].chunks_exact_mut(8).zip(spans) {
            let (a, b) = match span {
                Span::None => (-1i32, 0i32),
                Span::Surrogate => (-2i32, 0i32),
                Span::Bytes(start, end) => {
                    let (Ok(s), Ok(e)) = (i32::try_from(start), i32::try_from(end)) else {
                        return false;
                    };
                    (s, e)
                }
            };
            write_i32(&mut chunk[0..4], a);
            write_i32(&mut chunk[4..8], b);
        }
        true
    };
    if count <= 64 {
        let mut ranges = [(0i64, 0i64); 64];
        for (dst, chunk) in ranges[..count].iter_mut().zip(range_in.chunks_exact(8)) {
            *dst = (
                i64::from(read_i32(&chunk[0..4])),
                i64::from(read_i32(&chunk[4..8])),
            );
        }
        let mut spans = [Span::None; 64];
        if !byte_ranges(text, &ranges[..count], &mut spans[..count]) {
            return false;
        }
        return write_spans(output, &spans[..count]);
    }
    let mut ranges = Vec::with_capacity(count);
    for chunk in range_in.chunks_exact(8) {
        ranges.push((
            i64::from(read_i32(&chunk[0..4])),
            i64::from(read_i32(&chunk[4..8])),
        ));
    }
    let mut spans = vec![Span::None; count];
    if !byte_ranges(text, &ranges, &mut spans) {
        return false;
    }
    write_spans(output, &spans)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn runs_merges_and_refuses_short_buffers() {
        let mut inp = [0u8; 48];
        for (i, &v) in [0i32, 10, 0, -1, 0, -1, 4, 10, 1 | (1 << 6), -1, -1, -1]
            .iter()
            .enumerate()
        {
            write_i32(&mut inp[i * 4..i * 4 + 4], v);
        }
        let mut out = [0u8; 4 + 4 * 24];
        assert!(runs(0, &inp, &mut out));
        assert_eq!(read_i32(&out[0..4]), 2);
        assert_eq!(read_i32(&out[4..8]), 0);
        assert_eq!(read_i32(&out[8..12]), 4);
        assert_eq!(read_i32(&out[28..32]), 4);
        assert_eq!(read_i32(&out[32..36]), 6);
        assert!(!runs(0, &inp[..20], &mut out));
        assert!(!runs(0, &inp, &mut out[..8]));
    }

    #[test]
    fn shared_links_maps_utf16_to_utf8_and_surrogates() {
        let text = "see 😀 x.io";
        let mut inp = vec![0u8; 32];
        for (i, &v) in [7i32, 11, 4, 5, 0, 99, -1, 3].iter().enumerate() {
            write_i32(&mut inp[i * 4..i * 4 + 4], v);
        }
        inp.extend_from_slice(text.as_bytes());
        let mut buf = [0u8; 32];
        assert!(shared_links_ranges(4, &inp, &mut buf));
        assert_eq!((read_i32(&buf[0..4]), read_i32(&buf[4..8])), (9, 13));
        assert_eq!(&text[9..13], "x.io");
        assert_eq!(read_i32(&buf[8..12]), -2);
        assert_eq!(read_i32(&buf[16..20]), -1);
        assert_eq!(read_i32(&buf[24..28]), -1);
        assert!(!shared_links_ranges(
            1,
            &[0, 0, 0, 0, 0, 0, 0, 0, 0xff],
            &mut buf
        ));
        assert!(!shared_links_ranges(4, &inp, &mut buf[..16]));
    }
}
