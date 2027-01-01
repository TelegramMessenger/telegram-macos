use loom_bridge::{LoomBridgeAnswer, find, keep};
use telegram_image_blur::Plan;

struct Job {
    plan: Plan,
    width: usize,
    height: usize,
    row_bytes: usize,
}

fn i64s(input: &[u8]) -> Option<Vec<i64>> {
    let (chunks, []) = input.as_chunks::<8>() else {
        return None;
    };
    Some(chunks.iter().map(|&c| i64::from_ne_bytes(c)).collect())
}

pub fn plan(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(v) = i64s(input) else {
        return false;
    };
    match v.split_first() {
        Some((&BOX_SIZE, facts)) => box_size(facts, output),
        Some((&THUMBNAIL_LAYERS, facts)) => thumbnail_layers(facts, output),
        _ => false,
    }
}

fn box_size(v: &[i64], output: &mut [u8]) -> bool {
    if v.len() != 2 || output.len() != 8 {
        return false;
    }
    let radius = f64::from_bits(v[0] as u64);
    let Some(built) = Plan::new(radius, v[1]) else {
        return false;
    };
    output.copy_from_slice(&(built.box_size() as u64).to_ne_bytes());
    true
}

const BOX_SIZE: i64 = 0;
const THUMBNAIL_LAYERS: i64 = 1;

const FILL: f64 = 1.0;
const THUMBNAIL: f64 = 2.0;
const PICTURE: f64 = 3.0;
const COPY: f64 = 0.0;
const OVER: f64 = 1.0;

fn thumbnail_layers(v: &[i64], output: &mut [u8]) -> bool {
    let Ok(v) = <[i64; 8]>::try_from(v) else {
        return false;
    };
    if output.len() != 3 * 6 * 8 {
        return false;
    }
    let [image_width, image_height, width, height, scale, thumbnail, picture, covers] = v.map(|v| f64::from_bits(v as u64));
    let snapped = |side: f64, bound: f64| if (side - bound).abs() <= 1.0 { bound } else { side };
    let size = [snapped(image_width, width), snapped(image_height, height)];
    let x = (((width - size[0]) / 2.0) * scale).floor() / scale;
    let y = (((height - size[1]) / 2.0) * scale).floor() / scale;
    let fill = (image_width < width || image_height < height).then_some([FILL, 0.0, 0.0, width, height, COPY]);
    let blurred = (thumbnail != 0.0).then_some([THUMBNAIL, x, y, size[0], size[1], COPY]);
    let blend = if thumbnail != 0.0 || covers != 0.0 { OVER } else { COPY };
    let sharp = (picture != 0.0).then_some([PICTURE, x, y, size[0], size[1], blend]);
    output.fill(0);
    let values = [fill, blurred, sharp].into_iter().flatten().flatten();
    for (bytes, value) in output.as_chunks_mut::<8>().0.iter_mut().zip(values) {
        *bytes = value.to_ne_bytes();
    }
    true
}

pub fn open(exact_odd: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || {
        if exact_odd > 1 {
            return None;
        }
        let v = i64s(input)?;
        if v.len() != 5 {
            return None;
        }
        let width = usize::try_from(v[0]).ok()?;
        let height = usize::try_from(v[1]).ok()?;
        let row_bytes = usize::try_from(v[2]).ok()?;
        let built = if exact_odd != 0 {
            let box_size = u32::try_from(v[3]).ok()?;
            if box_size == 0 || box_size % 2 == 0 {
                return None;
            }
            Plan::new(f64::from(box_size), v[4])?
        } else {
            Plan::new(f64::from_bits(v[3] as u64), v[4])?
        };
        Some(Job { plan: built, width, height, row_bytes })
    })
}

pub fn apply(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(job) = find::<Job>(id) else {
        return false;
    };
    if input.len() != output.len() {
        return false;
    }
    output.copy_from_slice(input);
    job.plan.apply(output, job.width, job.height, job.row_bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| answer.state == 0)
    }

    fn i64_bytes(values: &[i64]) -> Vec<u8> {
        values.iter().flat_map(|v| v.to_ne_bytes()).collect()
    }

    #[test]
    fn invalid_plans_and_buffers_are_refused() {
        let mut out = [0u8; 8];
        assert!(!plan(0, &i64_bytes(&[BOX_SIZE, f64::NAN.to_bits() as i64, 1]), &mut out));
        assert!(!plan(0, &i64_bytes(&[BOX_SIZE, 0, -1]), &mut out));
        assert!(!plan(0, &i64_bytes(&[BOX_SIZE, 15.0f64.to_bits() as i64, 1]), &mut [0; 7]));
        assert!(plan(0, &i64_bytes(&[BOX_SIZE, 7.9f64.to_bits() as i64, 1]), &mut out));
        assert_eq!(u64::from_ne_bytes(out), 7);
        assert!(id(open(2, &i64_bytes(&[1, 1, 4, 3, 1]))).is_none());
        for size in [-1, 0, 2, i64::MAX] {
            assert!(id(open(1, &i64_bytes(&[1, 1, 4, size, 1]))).is_none());
        }
        assert!(id(open(1, &i64_bytes(&[-1, 1, 4, 3, 1]))).is_none());
        let job = id(open(1, &i64_bytes(&[2, 1, 8, 3, 1]))).unwrap();
        assert!(!apply(job, &[0; 8], &mut [0; 7]));
        assert!(!apply(job, &[0; 4], &mut [0; 4]));
        assert!(!apply(u64::MAX, &[0; 8], &mut [0; 8]));
    }

    fn layers(facts: [f64; 8]) -> Vec<[f64; 6]> {
        let mut out = [7u8; 144];
        let words = facts.map(|v| v.to_bits() as i64);
        assert!(plan(0, &i64_bytes(&[&[THUMBNAIL_LAYERS][..], &words].concat()), &mut out));
        let values: Vec<f64> = out.as_chunks::<8>().0.iter().map(|&c| f64::from_ne_bytes(c)).collect();
        values.as_chunks::<6>().0.iter().copied().filter(|layer| layer[0] != 0.0).collect()
    }

    #[test]
    fn a_thumbnail_is_filled_blurred_and_covered_by_the_picture() {
        assert_eq!(layers([30.0, 20.0, 35.0, 35.0, 2.0, 1.0, 1.0, 0.0]), [
            [FILL, 0.0, 0.0, 35.0, 35.0, COPY],
            [THUMBNAIL, 2.5, 7.5, 30.0, 20.0, COPY],
            [PICTURE, 2.5, 7.5, 30.0, 20.0, OVER],
        ]);
    }

    #[test]
    fn sides_within_a_point_snap_and_a_lone_picture_replaces_the_canvas() {
        assert_eq!(layers([34.0, 36.0, 35.0, 35.0, 1.5, 0.0, 1.0, 0.0])[1..], [[PICTURE, 0.0, 0.0, 35.0, 35.0, COPY]]);
        assert_eq!(layers([36.0, 36.5, 35.0, 35.0, 1.5, 0.0, 1.0, 1.0]), [[PICTURE, 0.0, -2.0 / 1.5, 35.0, 36.5, OVER]]);
        assert_eq!(layers([35.0, 35.0, 35.0, 35.0, 1.0, 0.0, 0.0, 0.0]), Vec::<[f64; 6]>::new());
    }

    #[test]
    fn unknown_plans_and_wrong_sizes_are_refused() {
        let mut words = [0; 9];
        for operation in [-1, 2, i64::MAX] {
            words[0] = operation;
            assert!(!plan(0, &i64_bytes(&words), &mut [0; 144]));
        }
        words[0] = THUMBNAIL_LAYERS;
        assert!(plan(0, &i64_bytes(&words), &mut [0; 144]));
        assert!(!plan(0, &i64_bytes(&words), &mut [0; 136]));
        assert!(!plan(0, &i64_bytes(&words[..8]), &mut [0; 144]));
        words[0] = BOX_SIZE;
        assert!(!plan(0, &i64_bytes(&words), &mut [0; 8]));
        assert!(!plan(0, &[], &mut [0; 8]));
    }

    #[test]
    fn padding_and_trailing_bytes_stay_intact() {
        let job = id(open(0, &i64_bytes(&[2, 1, 10, 15.0f64.to_bits() as i64, 1]))).unwrap();
        let src = [0u8, 17, 120, 255, 255, 31, 43, 9, 213, 74];
        let mut out = [0u8; 10];
        assert!(apply(job, &src, &mut out));
        assert_eq!(out, [119, 24, 84, 140, 136, 24, 79, 124, 213, 74]);
    }
}
