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
        Some((&LAYERS, facts)) => layers(facts, output),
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
const LAYERS: i64 = 1;

const FILL: f64 = 1.0;
const TRANSPARENT_FILL: f64 = 2.0;
const FALLBACK_FILL: f64 = 3.0;
const BACKDROP: f64 = 4.0;
const THUMBNAIL: f64 = 5.0;
const PICTURE: f64 = 6.0;
const COLOR_FILL: f64 = 7.0;
const COPY: f64 = 0.0;
const OVER: f64 = 1.0;
const AUTOMATIC: f64 = 0.0;
const LOW: f64 = 1.0;
const MEDIUM: f64 = 2.0;

fn layers(v: &[i64], output: &mut [u8]) -> bool {
    let Ok(v) = <[i64; 16]>::try_from(v) else {
        return false;
    };
    if output.len() != 4 * 7 * 8 {
        return false;
    }
    let [under, sharpness, blending] = [v[0], v[1], v[2]];
    let mut facts = [0.0; 13];
    for (fact, &word) in facts.iter_mut().zip(&v[3..]) {
        *fact = f64::from_bits(word as u64);
    }
    let [
        image_width,
        image_height,
        width,
        height,
        drawn_width,
        drawn_height,
        scale,
        resize,
        thumbnail,
        picture,
        covers,
        complete,
        empty_color,
    ] = facts;
    let [thumbnail, picture, covers, complete, empty_color] =
        [thumbnail, picture, covers, complete, empty_color].map(|flag| flag != 0.0);
    let x = (((width - drawn_width) / 2.0) * scale).floor() / scale;
    let y = (((height - drawn_height) / 2.0) * scale).floor() / scale;
    let canvas = |what: f64, blend: f64| Some([what, 0.0, 0.0, width, height, blend, AUTOMATIC]);
    let placed = |what: f64, blend: f64, quality: f64| {
        Some([what, x, y, drawn_width, drawn_height, blend, quality])
    };
    let differs = width != image_width || height != image_height;
    let underfills = image_width < width || image_height < height;
    let fills_backdrop = differs && (1.0..=3.0).contains(&resize);
    let backdrop = |quality: f64| match resize {
        _ if !fills_backdrop => None,
        1.0 => Some([BACKDROP, 0.0, 0.0, 0.0, 0.0, COPY, quality]),
        2.0 => canvas(COLOR_FILL, COPY),
        _ => canvas(TRANSPARENT_FILL, COPY),
    };
    let below = match under {
        0 => [None, None],
        1 => [canvas(FILL, COPY).filter(|_| underfills), None],
        2 => [canvas(FILL, COPY).filter(|_| differs), None],
        3 => [
            canvas(FILL, COPY).filter(|_| differs || !thumbnail && !picture),
            None,
        ],
        4 => [backdrop(MEDIUM), None],
        5 if if differs {
            resize == 0.0
        } else {
            !thumbnail && !picture
        } =>
        {
            [canvas(FALLBACK_FILL, COPY), None]
        }
        5 => [backdrop(LOW), None],
        6 => [
            canvas(TRANSPARENT_FILL, OVER).filter(|_| underfills),
            placed(TRANSPARENT_FILL, OVER, AUTOMATIC).filter(|_| picture && !empty_color),
        ],
        _ => return false,
    };
    let base = match blending {
        0 => COPY,
        1 => OVER,
        2 if fills_backdrop => OVER,
        2 => COPY,
        _ => return false,
    };
    let quality = match sharpness {
        0 => MEDIUM,
        1 if complete => LOW,
        1 => MEDIUM,
        2 if empty_color => AUTOMATIC,
        2 => MEDIUM,
        _ => return false,
    };
    let blurred = placed(THUMBNAIL, base, LOW).filter(|_| thumbnail);
    let sharp = placed(
        PICTURE,
        if thumbnail || covers { OVER } else { base },
        quality,
    )
    .filter(|_| picture);
    output.fill(0);
    let values = below
        .into_iter()
        .chain([blurred, sharp])
        .flatten()
        .flatten();
    for (bytes, value) in output.as_chunks_mut::<8>().0.iter_mut().zip(values) {
        *bytes = value.to_ne_bytes();
    }
    true
}

pub fn open(exact_odd: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_| 0,
        || {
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
            Some(Job {
                plan: built,
                width,
                height,
                row_bytes,
            })
        },
    )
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
        assert!(!plan(
            0,
            &i64_bytes(&[BOX_SIZE, f64::NAN.to_bits() as i64, 1]),
            &mut out
        ));
        assert!(!plan(0, &i64_bytes(&[BOX_SIZE, 0, -1]), &mut out));
        assert!(!plan(
            0,
            &i64_bytes(&[BOX_SIZE, 15.0f64.to_bits() as i64, 1]),
            &mut [0; 7]
        ));
        assert!(plan(
            0,
            &i64_bytes(&[BOX_SIZE, 7.9f64.to_bits() as i64, 1]),
            &mut out
        ));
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

    fn words(rule: [i64; 3], facts: [f64; 13]) -> Vec<i64> {
        [&[LAYERS][..], &rule, &facts.map(|v| v.to_bits() as i64)].concat()
    }

    fn drawn(rule: [i64; 3], facts: [f64; 13]) -> Vec<[f64; 7]> {
        let mut out = [7u8; 224];
        assert!(plan(0, &i64_bytes(&words(rule, facts)), &mut out));
        let values: Vec<f64> = out
            .as_chunks::<8>()
            .0
            .iter()
            .map(|&c| f64::from_ne_bytes(c))
            .collect();
        values
            .as_chunks::<7>()
            .0
            .iter()
            .copied()
            .filter(|layer| layer[0] != 0.0)
            .collect()
    }

    fn facts(
        image: [f64; 2],
        bound: [f64; 2],
        size: [f64; 2],
        scale: f64,
        resize: f64,
        flags: [f64; 5],
    ) -> [f64; 13] {
        let [iw, ih] = image;
        let [w, h] = bound;
        let [sw, sh] = size;
        let [thumbnail, picture, covers, complete, empty] = flags;
        [
            iw, ih, w, h, sw, sh, scale, resize, thumbnail, picture, covers, complete, empty,
        ]
    }

    const REPLY: [i64; 3] = [1, 0, 0];
    const PHOTO: [i64; 3] = [4, 1, 0];
    const SNIPPET: [i64; 3] = [5, 0, 0];
    const FILE: [i64; 3] = [6, 2, 1];
    const VIDEO: [i64; 3] = [4, 0, 2];

    #[test]
    fn a_thumbnail_is_filled_blurred_and_covered_by_the_picture() {
        let both = facts(
            [30.0, 20.0],
            [35.0, 35.0],
            [30.0, 20.0],
            2.0,
            0.0,
            [1.0, 1.0, 0.0, 1.0, 0.0],
        );
        assert_eq!(
            drawn(REPLY, both),
            [
                [FILL, 0.0, 0.0, 35.0, 35.0, COPY, AUTOMATIC],
                [THUMBNAIL, 2.5, 7.5, 30.0, 20.0, COPY, LOW],
                [PICTURE, 2.5, 7.5, 30.0, 20.0, OVER, MEDIUM],
            ]
        );
    }

    #[test]
    fn a_picture_alone_replaces_the_canvas_unless_it_covers_a_thumbnail() {
        let alone = facts(
            [35.0, 35.0],
            [35.0, 35.0],
            [35.0, 36.5],
            1.5,
            0.0,
            [0.0, 1.0, 0.0, 1.0, 0.0],
        );
        assert_eq!(
            drawn(REPLY, alone),
            [[PICTURE, 0.0, -2.0 / 1.5, 35.0, 36.5, COPY, MEDIUM]]
        );
        let covering = facts(
            [35.0, 35.0],
            [35.0, 35.0],
            [35.0, 35.0],
            1.0,
            0.0,
            [0.0, 1.0, 1.0, 1.0, 0.0],
        );
        assert_eq!(drawn(REPLY, covering)[0][5], OVER);
        assert_eq!(drawn(PHOTO, covering)[0][6], LOW);
        assert_eq!(
            drawn(
                REPLY,
                facts([35.0, 35.0], [35.0, 35.0], [35.0, 35.0], 1.0, 0.0, [0.0; 5])
            ),
            Vec::<[f64; 7]>::new()
        );
    }

    #[test]
    fn the_backdrop_follows_the_resize_mode_and_the_snippet_greys_an_empty_one() {
        let wide = |resize: f64, flags: [f64; 5]| {
            facts([40.0, 20.0], [35.0, 35.0], [40.0, 20.0], 1.0, resize, flags)
        };
        let thumb = [1.0, 0.0, 0.0, 0.0, 0.0];
        assert_eq!(
            drawn(PHOTO, wide(1.0, thumb))[0],
            [BACKDROP, 0.0, 0.0, 0.0, 0.0, COPY, MEDIUM]
        );
        assert_eq!(drawn(PHOTO, wide(2.0, thumb))[0][0], COLOR_FILL);
        assert_eq!(drawn(PHOTO, wide(3.0, thumb))[0][0], TRANSPARENT_FILL);
        assert_eq!(drawn(PHOTO, wide(4.0, thumb)).len(), 1);
        assert_eq!(drawn(VIDEO, wide(1.0, thumb))[1][5], OVER);
        assert_eq!(drawn(VIDEO, wide(0.0, thumb))[0][5], COPY);
        assert_eq!(drawn(SNIPPET, wide(0.0, thumb))[0][0], FALLBACK_FILL);
        assert_eq!(drawn(SNIPPET, wide(1.0, thumb))[0][6], LOW);
        let exact = facts([35.0, 35.0], [35.0, 35.0], [35.0, 35.0], 1.0, 1.0, [0.0; 5]);
        assert_eq!(drawn(SNIPPET, exact)[0][0], FALLBACK_FILL);
        assert_eq!(drawn([3, 0, 0], exact)[0][0], FILL);
        assert_eq!(drawn([2, 0, 0], exact), Vec::<[f64; 7]>::new());
    }

    #[test]
    fn a_file_keeps_a_transparent_ground_under_the_picture_and_under_the_gaps() {
        let file = |empty: f64| {
            facts(
                [30.0, 20.0],
                [35.0, 35.0],
                [30.0, 20.0],
                1.0,
                0.0,
                [0.0, 1.0, 0.0, 1.0, empty],
            )
        };
        assert_eq!(
            drawn(FILE, file(0.0))
                .iter()
                .map(|l| (l[0], l[5], l[6]))
                .collect::<Vec<_>>(),
            [
                (TRANSPARENT_FILL, OVER, AUTOMATIC),
                (TRANSPARENT_FILL, OVER, AUTOMATIC),
                (PICTURE, OVER, MEDIUM),
            ]
        );
        assert_eq!(drawn(FILE, file(1.0)).len(), 2);
        assert_eq!(drawn(FILE, file(1.0))[1][6], AUTOMATIC);
    }

    #[test]
    fn unknown_plans_rules_and_sizes_are_refused() {
        let mut input = [0; 17];
        for operation in [-1, 2, i64::MAX] {
            input[0] = operation;
            assert!(!plan(0, &i64_bytes(&input), &mut [0; 224]));
        }
        input[0] = LAYERS;
        assert!(plan(0, &i64_bytes(&input), &mut [0; 224]));
        assert!(!plan(0, &i64_bytes(&input), &mut [0; 216]));
        assert!(!plan(0, &i64_bytes(&input[..16]), &mut [0; 224]));
        for (word, value) in [(1, 7), (1, -1), (2, 3), (3, 3)] {
            let mut rule = input;
            rule[word] = value;
            assert!(!plan(0, &i64_bytes(&rule), &mut [0; 224]));
        }
        input[0] = BOX_SIZE;
        assert!(!plan(0, &i64_bytes(&input), &mut [0; 8]));
        assert!(!plan(0, &[], &mut [0; 8]));
    }

    #[test]
    fn padding_and_trailing_bytes_stay_intact() {
        let job = id(open(
            0,
            &i64_bytes(&[2, 1, 10, 15.0f64.to_bits() as i64, 1]),
        ))
        .unwrap();
        let src = [0u8, 17, 120, 255, 255, 31, 43, 9, 213, 74];
        let mut out = [0u8; 10];
        assert!(apply(job, &src, &mut out));
        assert_eq!(out, [119, 24, 84, 140, 136, 24, 79, 124, 213, 74]);
    }
}
