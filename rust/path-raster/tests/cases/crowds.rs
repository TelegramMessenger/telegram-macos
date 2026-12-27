use super::{Digest, Random, shapes};
use path_raster::{Contours, Rule};

fn crowd(random: &mut Random, width: f64, height: f64) -> Contours {
    let (kind, most) = (random.below(8), [3, 16, 40, 400][random.below(4)]);
    let count = 1 + random.below(most);
    let mut origin = [0.0; 2];
    if random.below(6) == 0 {
        let far = if random.below(2) == 0 { -2.0 } else { 2.0 };
        origin = if random.below(2) == 0 { [far * width, 0.0] } else { [0.0, far * height] };
    }
    let slant = random.unit();
    let tiny = [1e-310, 1e-15, 1e-6][random.below(3)];
    let base = if random.below(2) == 0 { 0.0 } else { 0.5 * width };
    let at = |x: f64, y: f64| [origin[0] + x, origin[1] + y];
    let anywhere = |random: &mut Random, size: f64| (random.unit() * 1.5 - 0.25) * size;
    let mut contours = Contours::new();
    match kind {
        0 => contours.push((0..count + 2).map(|_| {
            let x = anywhere(random, width);
            at(x, anywhere(random, height))
        })),
        1 => contours.push((0..count + 2).map(|_| {
            let is_apart = slant < 0.5 || random.below(4) == 0;
            let x = if is_apart { anywhere(random, width) } else { base + tiny * random.unit() };
            at(x, 0.4 * height + 3.0 * random.unit())
        })),
        _ => (0..count).for_each(|index| {
            let x = match kind {
                3 => (f64::from(index as u32) / count as f64 * 1.5 - 0.25) * width,
                4 => 0.3 * width + 2.0 * random.unit(),
                _ => anywhere(random, width),
            };
            let y = anywhere(random, height);
            if kind == 3 || kind == 4 {
                let slant = if kind == 3 { slant * width } else { random.unit() * 4.0 * slant };
                let (top, bottom) = (if kind == 3 { 0.0 } else { y }, height);
                contours.push([at(x, top), at(x + 1.0, top), at(x + 1.0 + slant, bottom), at(x + slant, bottom)]);
                return;
            }
            contours.push((0..3).map(|_| match kind {
                5 => {
                    let x = x + random.unit();
                    at(x, y + random.unit())
                }
                6 => {
                    let x = (anywhere(random, width) * 2.0).floor() / 2.0;
                    at(x, (anywhere(random, height) * 16.0).floor() / 16.0)
                }
                7 => {
                    let x = base + tiny * random.unit();
                    at(x, anywhere(random, height))
                }
                _ => {
                    let x = anywhere(random, width);
                    at(x, anywhere(random, height))
                }
            }));
        }),
    }
    contours
}

pub fn answer(seed: u64) -> String {
    let mut random = Random(seed);
    let most = [1, 3, 5, 17, 40, 300][random.below(6)];
    let width = 1 + random.below(most);
    let most = [1, 3, 17, 70][random.below(4)];
    let height = 1 + random.below(most);
    let rule = if random.below(3) == 0 { Rule::EvenOdd } else { Rule::NonZero };
    let lines = [1, 2, 4, 8, 16, 16, 32, 64][random.below(8)];
    let contours = crowd(&mut random, width as f64, height as f64);
    let mut digest = Digest::default();
    let cover = match lines {
        1 => shapes::cover::<1>,
        2 => shapes::cover::<2>,
        4 => shapes::cover::<4>,
        8 => shapes::cover::<8>,
        16 => shapes::cover::<16>,
        32 => shapes::cover::<32>,
        _ => shapes::cover::<64>,
    };
    cover(width, height, rule, &contours, &mut digest);
    digest.text()
}
