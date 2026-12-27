use loom_bridge::{LoomBridgeAnswer, find, keep};
use telegram_frame_pixels::{Color, Format, Frame, Turn};

struct Job {
    format: Format,
    width: usize,
    height: usize,
    color: Color,
    premultiplied: bool,
    processors: usize,
    turn: Turn,
}

fn i64s(input: &[u8]) -> Option<Vec<i64>> {
    let (chunks, []) = input.as_chunks::<8>() else {
        return None;
    };
    Some(chunks.iter().map(|&c| i64::from_ne_bytes(c)).collect())
}

pub(crate) fn open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |job: &Job| job.width * job.height * 4,
        || {
            let v = i64s(input)?;
            if v.len() != 9 {
                return None;
            }
            let format = Format::from_code(u32::try_from(v[0]).ok()?)?;
            let width = usize::try_from(v[1]).ok()?;
            let height = usize::try_from(v[2]).ok()?;
            Frame::byte_count(format, width, height)?;
            let color = Color {
                matrix: v[3],
                primaries: v[4],
                transfer: v[5],
            };
            let premultiplied = match v[6] {
                0 => false,
                1 => true,
                _ => return None,
            };
            let processors = usize::try_from(v[7]).ok()?.max(1);
            let turn = Turn::from_quarters(v[8]);
            Some(Job {
                format,
                width,
                height,
                color,
                premultiplied,
                processors,
                turn,
            })
        },
    )
}

pub(crate) fn bgra(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(job) = find::<Job>(id) else {
        return false;
    };
    let Some(frame) = Frame::new(job.format, job.width, job.height, input, job.color) else {
        return false;
    };
    frame.turned_bgra_into(job.turn, job.premultiplied, job.processors, output)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    fn words(values: &[i64]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_ne_bytes()).collect()
    }

    #[test]
    fn converts_sdr_hdr_and_alpha_through_border() {
        let sdr = id(open(0, &words(&[0x34323076, 1, 1, 3, 3, 1, 1, 1, 0]))).unwrap();
        let mut out = [0u8; 4];
        assert!(bgra(sdr, &[235, 128, 128], &mut out));
        assert_eq!(out, [255, 255, 255, 255]);

        let alpha = id(open(0, &words(&[0x76306138, 1, 1, 1, 1, 1, 1, 1, 0]))).unwrap();
        assert!(bgra(alpha, &[235, 128, 128, 0], &mut out));
        assert_eq!(out, [0, 0, 0, 0]);
    }

    #[test]
    fn turns_a_frame_by_any_number_of_quarters() {
        for (turns, expected) in [
            (0, [1, 2]),
            (1, [1, 2]),
            (2, [2, 1]),
            (3, [2, 1]),
            (-1, [2, 1]),
            (4, [1, 2]),
        ] {
            let job = id(open(0, &words(&[0x42475241, 2, 1, 0, 0, 0, 1, 1, turns]))).unwrap();
            let mut out = [0u8; 8];
            assert!(bgra(job, &[1, 1, 1, 1, 2, 2, 2, 2], &mut out));
            assert_eq!([out[0], out[4]], expected);
        }
    }

    #[test]
    fn accepts_every_frame_that_the_player_lets_through() {
        for format in [0x42475241, 0x34323076, 0x34323066, 0x76306138] {
            for (width, height) in [
                (1, 1),
                (8192, 1),
                (1, 8192),
                (8192, 2048),
                (2048, 8192),
                (4096, 4096),
            ] {
                for turns in [i64::MIN, -1, 0, 1, 2, 3, i64::MAX] {
                    assert!(
                        id(open(
                            0,
                            &words(&[format, width, height, 9, 9, 16, 1, 64, turns])
                        ))
                        .is_some()
                    );
                }
            }
        }
    }

    #[test]
    fn rejects_invalid_configs_and_lengths() {
        assert!(id(open(0, &[0; 16])).is_none());
        assert!(id(open(0, &words(&[0x34323076, 1, 1, 0, 0, 0, 1, 1]))).is_none());
        assert!(id(open(0, &words(&[0, 1, 1, 0, 0, 0, 1, 1, 0]))).is_none());
        assert!(id(open(0, &words(&[0x34323076, 0, 1, 0, 0, 0, 1, 1, 0]))).is_none());
        assert!(id(open(0, &words(&[0x34323076, 1, 1, 0, 0, 0, 2, 1, 0]))).is_none());
        let job = id(open(0, &words(&[0x34323076, 1, 1, 0, 0, 0, 1, 1, 0]))).unwrap();
        let mut out = [7; 4];
        assert!(!bgra(job, &[235, 128], &mut out));
        assert!(!bgra(job, &[235, 128, 128], &mut out[..3]));
        assert_eq!(out, [7; 4]);
    }
}
