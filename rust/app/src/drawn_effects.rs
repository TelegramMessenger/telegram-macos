use loom_bridge::{LoomBridgeAnswer, find, keep};
use std::sync::Mutex;
use telegram_drawn_effects::{
    Canvas, Caption, Cloud, Picture, Rain, STATES, Track, draw_track_into,
};

type KeptRain = Mutex<Rain>;
type KeptDust = [f32; 6];

const TRACK: usize = (4 + STATES) * 16;

fn words<const N: usize>(input: &[u8]) -> Option<[u32; N]> {
    let (words, []) = input.as_chunks::<4>() else {
        return None;
    };
    let words = <&[[u8; 4]; N]>::try_from(words).ok()?;
    Some(words.map(u32::from_le_bytes))
}

fn vectors(input: &[u8]) -> Option<Vec<[f32; 4]>> {
    let (numbers, []) = input.as_chunks::<4>() else {
        return None;
    };
    let (vectors, []) = numbers.as_chunks::<4>() else {
        return None;
    };
    Some(
        vectors
            .iter()
            .map(|vector| vector.map(f32::from_le_bytes))
            .collect(),
    )
}

fn rain_open(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_: &KeptRain| 0,
        || {
            let (sides, pixels) = input.split_at_checked(16)?;
            let [width, height, noise_width, noise_height] =
                words(sides)?.map(|side| side as usize);
            let (symbols, noise) =
                pixels.split_at_checked(width.checked_mul(height)?.checked_mul(4)?)?;
            let symbols = Picture::new(width, height, symbols)?;
            Rain::new(symbols, Picture::new(noise_width, noise_height, noise)?).map(Mutex::new)
        },
    )
}

fn rain_draw(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let (Some([width, height, time]), Some(rain)) = (words(input), find::<KeptRain>(id)) else {
        return false;
    };
    let (width, height, time) = (width as usize, height as usize, f32::from_bits(time));
    rain.lock()
        .is_ok_and(|mut rain| rain.draw_into(width, height, time, output))
}

fn track(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((numbers, letters)) = input.split_at_checked(TRACK) else {
        return false;
    };
    let Some(numbers) = vectors(numbers) else {
        return false;
    };
    let [color, view, place, sides] = [numbers[0], numbers[1], numbers[2], numbers[3]];
    let picture = Picture::new(sides[0] as usize, sides[1] as usize, letters);
    if picture.is_none() && !letters.is_empty() {
        return false;
    }
    let [left, bottom, width, height] = place;
    let track = Track {
        states: &numbers[4..],
        color: [color[0], color[1], color[2]],
        canvas: Canvas {
            width: view[0],
            height: view[1],
            scale: view[2],
        },
        time: view[3],
        caption: picture.map(|picture| Caption {
            picture,
            left,
            bottom,
            width,
            height,
        }),
    };
    draw_track_into(&track, output)
}

fn dust(_: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_: &KeptDust| 0,
        || words(input).map(|numbers| numbers.map(f32::from_bits)),
    )
}

fn grains(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    keep(
        |_: &Cloud| 0,
        || {
            let [background, width, height, scale, left, bottom] = *find::<KeptDust>(id)?;
            let canvas = Canvas {
                width,
                height,
                scale,
            };
            let (grains, []) = input.as_chunks::<32>() else {
                return None;
            };
            let grains = grains.iter().map(|grain| {
                let numbers = grain.as_chunks::<4>().0;
                std::array::from_fn(|index| f32::from_le_bytes(numbers[index]))
            });
            Cloud::new(background, canvas, [left, bottom], grains)
        },
    )
}

fn grains_place(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    let (Some(cloud), (places, [])) = (find::<Cloud>(id), output.as_chunks_mut::<4>()) else {
        return false;
    };
    let ([left, top], [width, height]) = (cloud.corner(), cloud.size());
    let known = [left, top, width, height];
    if places.len() != known.len() {
        return false;
    }
    for (place, side) in places.iter_mut().zip(known) {
        *place = (side as u32).to_le_bytes();
    }
    true
}

fn grains_draw(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    find::<Cloud>(id).is_some_and(|cloud| cloud.draw_into(output))
}

loom_bridge::border! {
    answer telegram_rain_open = rain_open;
    answer telegram_lockdown_dust = dust;
    answer telegram_lockdown_grains = grains;
}

loom_bridge::border! {
    fill telegram_rain_draw = rain_draw;
    fill telegram_lockdown_track = track;
    fill telegram_lockdown_grains_place = grains_place;
    fill telegram_lockdown_grains_draw = grains_draw;
}

#[cfg(test)]
mod tests {
    use super::*;
    use telegram_drawn_effects::{Dust, draw_grains};

    fn opened(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    fn picture(side: usize, step: usize) -> Vec<u8> {
        (0..side * side * 4)
            .map(|place| (place * step % 251) as u8)
            .collect()
    }

    fn little<const N: usize>(numbers: [u32; N]) -> Vec<u8> {
        numbers
            .iter()
            .flat_map(|number| number.to_le_bytes())
            .collect()
    }

    fn numbers(vectors: &[f32]) -> Vec<u8> {
        vectors
            .iter()
            .flat_map(|number| number.to_le_bytes())
            .collect()
    }

    #[test]
    fn the_rain_is_drawn_into_the_buffer_of_the_caller() {
        let (symbols, noise) = (picture(64, 37), picture(32, 91));
        let input = [little([64, 64, 32, 32]), symbols.clone(), noise.clone()].concat();
        let id = opened(rain_open(0, &input)).unwrap();
        let pictures = Picture::new(64, 64, &symbols).zip(Picture::new(32, 32, &noise));
        let mut known = pictures
            .and_then(|(symbols, noise)| Rain::new(symbols, noise))
            .unwrap();
        for time in [0.0f32, 3.75] {
            let mut drawn = vec![0; 24 * 16 * 4];
            assert!(rain_draw(id, &little([24, 16, time.to_bits()]), &mut drawn));
            assert_eq!(drawn, known.draw(24, 16, time).unwrap().pixels);
        }
        let mut drawn = vec![0; 24 * 16 * 4];
        assert!(!rain_draw(id, &little([24, 17, 0]), &mut drawn));
        assert!(!rain_draw(id, &little([24, 16]), &mut drawn));
        assert!(!rain_draw(u64::MAX, &little([24, 16, 0]), &mut drawn));
        for refused in [&input[..15], &input[..input.len() - 4], &[u8::MAX; 16]] {
            assert!(opened(rain_open(0, refused)).is_none());
        }
    }

    #[test]
    fn the_button_gets_its_colour_place_and_caption() {
        let mut values = vec![0.0; TRACK / 4];
        values[..14].copy_from_slice(&[
            0.2, 0.4, 0.6, 1.0, 200.0, 88.0, 1.0, 0.4, 50.0, 14.0, 100.0, 20.0, 10.0, 5.0,
        ]);
        let letters = [255; 10 * 5 * 4];
        let states = vec![[0.0; 4]; STATES];
        let known = |caption| {
            let canvas = Canvas {
                width: 200.0,
                height: 88.0,
                scale: 1.0,
            };
            let color = [0.2, 0.4, 0.6];
            telegram_drawn_effects::draw_track(&Track {
                states: &states,
                color,
                canvas,
                time: 0.4,
                caption,
            })
            .unwrap()
            .pixels
        };
        let mut drawn = vec![0; 200 * 88 * 4];
        assert!(track(0, &numbers(&values), &mut drawn));
        assert_eq!(drawn, known(None));
        let caption = Picture::new(10, 5, &letters).map(|picture| Caption {
            picture,
            left: 50.0,
            bottom: 14.0,
            width: 100.0,
            height: 20.0,
        });
        let written = [numbers(&values), letters.to_vec()].concat();
        assert!(track(0, &written, &mut drawn));
        assert_eq!(drawn, known(caption));
        assert_ne!(drawn, known(None));
        assert!(!track(0, &written[..written.len() - 4], &mut drawn));
        assert!(!track(0, &written[..TRACK - 16], &mut drawn));
        assert!(!track(0, &written, &mut drawn[4..]));
    }

    #[test]
    fn grains_come_with_their_place() {
        let grain = [40.0, 20.0, 3.0, 0.8, 0.5, 0.0, 0.0, 0.0];
        let settings = opened(dust(0, &numbers(&[0.9, 100.0, 80.0, 1.0, 10.0, 20.0]))).unwrap();
        let input = numbers(&grain);
        let cloud = opened(grains(settings, &input)).unwrap();
        let canvas = Canvas {
            width: 100.0,
            height: 80.0,
            scale: 1.0,
        };
        let known = draw_grains(&Dust {
            grains: &[grain],
            background: 0.9,
            canvas,
            origin: [10.0, 20.0],
        });
        let known = known.unwrap();
        let place = [known.left, known.top, known.image.width, known.image.height];
        let mut found = [0; 16];
        assert!(grains_place(cloud, &[], &mut found));
        assert_eq!(words(&found), Some(place.map(|side| side as u32)));
        let mut drawn = vec![0; known.image.pixels.len()];
        assert!(grains_draw(cloud, &[], &mut drawn));
        assert_eq!(drawn, known.image.pixels);
        assert!(!grains_draw(cloud, &[], &mut drawn[4..]));
        assert!(!grains_place(cloud, &[], &mut found[4..]));
        assert!(!grains_draw(settings, &[], &mut drawn));
        for refused in [&input[..28], &[]] {
            assert!(opened(grains(settings, refused)).is_none());
        }
        assert!(opened(grains(u64::MAX, &input)).is_none());
        assert!(opened(dust(0, &input)).is_none());
    }
}
