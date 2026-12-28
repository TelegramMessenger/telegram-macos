use std::borrow::Cow;

use loom_bridge::{LoomBridgeAnswer, find, keep};
use telegram_headless_pictures::{
    Color, ColorSpace, Effect, Enhancer, Image, Picture, PictureAdjustments, Rect, Renderer,
    Transform,
};

type Drawn = Picture<'static>;

fn numbers<const N: usize>(input: &[u8]) -> Option<[f64; N]> {
    let (values, []) = input.as_chunks::<8>() else {
        return None;
    };
    let values: &[[u8; 8]; N] = values.try_into().ok()?;
    Some(values.map(f64::from_ne_bytes))
}

fn write(values: impl IntoIterator<Item = f64>, output: &mut [u8]) {
    for (bytes, value) in output.as_chunks_mut::<8>().0.iter_mut().zip(values) {
        *bytes = value.to_ne_bytes();
    }
}

fn space(code: u32) -> ColorSpace {
    match code {
        0 => ColorSpace::Srgb,
        1 => ColorSpace::DisplayP3,
        other => ColorSpace::Other(other),
    }
}

fn color([code, r, g, b, alpha]: [f64; 5]) -> Color {
    Color {
        space: space(code as u32),
        components: [r, g, b, alpha],
    }
}

fn other(id: f64) -> Option<Drawn> {
    Some(find::<Drawn>(id.to_bits())?.as_ref().clone())
}

fn kept(work: impl FnOnce() -> Option<Drawn>) -> LoomBridgeAnswer {
    keep(|_| 0, work)
}

pub fn image(key: u64, input: &[u8]) -> LoomBridgeAnswer {
    kept(|| {
        let width = usize::try_from(key & 0xFFFF_FFFF).ok()?;
        let height = input.len().checked_div(width.checked_mul(4)?)?;
        Some(Picture::image(Image {
            width,
            height,
            space: space((key >> 32) as u32),
            pixels: Cow::Owned(input.to_vec()),
        }))
    })
}

pub fn frame(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    kept(|| find::<Drawn>(id)?.with_frame(input))
}

pub fn cube(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    kept(|| {
        let dimension = (input.len() as f64 / 16.0).cbrt().round() as usize;
        Some(find::<Drawn>(id)?.applying(Effect::ColorCube {
            data: Cow::Owned(input.to_vec()),
            dimension,
        }))
    })
}

fn effect(kind: u32, values: &[u8]) -> Option<Effect<'static>> {
    Some(match kind {
        4 => {
            let [brightness, contrast, saturation] = numbers(values)?;
            Effect::ColorControls {
                brightness,
                contrast,
                saturation,
            }
        }
        5 => {
            let [neutral, target] = numbers(values)?;
            Effect::Temperature { neutral, target }
        }
        6 => {
            let [highlights, shadows] = numbers(values)?;
            Effect::HighlightShadow {
                highlights,
                shadows,
            }
        }
        7 => Effect::Polynomial(numbers(values)?),
        8 => Effect::EncodeSrgb,
        9 => Effect::DecodeSrgb,
        10 => Effect::ToneCurve(
            values
                .as_chunks::<8>()
                .0
                .iter()
                .map(|&value| f64::from_ne_bytes(value))
                .collect(),
        ),
        11 => {
            let [vignette, grain] = numbers(values)?;
            Effect::VignetteAndGrain { vignette, grain }
        }
        12 => {
            let [
                shadows,
                highlights,
                contrast,
                fade,
                saturation,
                exposure,
                warmth,
                vignette,
                st,
                ht,
                a,
                b,
                c,
                d,
                e,
                f,
            ] = numbers(values)?;
            Effect::Adjustments(PictureAdjustments {
                shadows,
                highlights,
                contrast,
                fade,
                saturation,
                exposure,
                warmth,
                vignette,
                shadows_tint: st,
                highlights_tint: ht,
                shadows_color: [a, b, c],
                highlights_color: [d, e, f],
            })
        }
        13 => {
            let [sigma] = numbers(values)?;
            Effect::Blur { sigma }
        }
        14 => {
            let [target, amount] = numbers(values)?;
            Effect::Dissolve {
                target: other(target)?,
                amount,
            }
        }
        15 => {
            let [picture] = numbers(values)?;
            Effect::Maximum(other(picture)?)
        }
        16 => {
            let [mask, background, by_alpha] = numbers(values)?;
            Effect::Masked {
                mask: other(mask)?,
                background: other(background)?,
                by_alpha: by_alpha != 0.0,
            }
        }
        _ => return None,
    })
}

fn made(kind: u32, values: &[u8]) -> Option<Drawn> {
    Some(match kind {
        17 => {
            let [width, height] = numbers(values)?.map(|side| side as usize);
            Picture::image(Image {
                width,
                height,
                space: ColorSpace::Srgb,
                pixels: Cow::Borrowed(&[]),
            })
        }
        18 => Picture::color(color(numbers(values)?)),
        19 | 20 => {
            let [s, r, g, b, a, t, k, l, m, n, x, y, z, w] = numbers(values)?;
            let colors = [color([s, r, g, b, a]), color([t, k, l, m, n])];
            match kind {
                19 => Picture::linear_gradient(colors, (x, y), (z, w)),
                _ => Picture::radial_gradient(colors, (x, y), (z, w)),
            }
        }
        21 => {
            let [x, y, width, height, radius, s, r, g, b, a] = numbers(values)?;
            Picture::rounded_rect(
                Rect::new(x, y, width, height),
                radius,
                color([s, r, g, b, a]),
            )
        }
        _ => return None,
    })
}

pub fn step(id: u64, input: &[u8]) -> LoomBridgeAnswer {
    kept(|| {
        let (kind, values) = input.split_first_chunk::<8>()?;
        let kind = f64::from_ne_bytes(*kind) as u32;
        let picture = match kind {
            0..17 | 22 => find::<Drawn>(id)?,
            _ => return made(kind, values),
        };
        Some(match kind {
            0 => {
                let [m11, m12, m21, m22, x, y] = numbers(values)?;
                picture.transformed(Transform {
                    m11,
                    m12,
                    m21,
                    m22,
                    x,
                    y,
                })
            }
            1 => {
                let [width, height] = numbers(values)?;
                picture.resized(width, height)
            }
            2 => {
                let [x, y, width, height] = numbers(values)?;
                picture.cropped(Rect::new(x, y, width, height))
            }
            3 => {
                let [base] = numbers(values)?;
                picture.composited(&other(base)?)
            }
            22 => {
                let [enhancer] = numbers::<1>(values)?;
                find::<Enhancer>(enhancer.to_bits())?.enhance(&picture)
            }
            _ => picture.applying(effect(kind, values)?),
        })
    })
}

pub fn enhancer(id: u64, _: &[u8]) -> LoomBridgeAnswer {
    keep(|_| 0, || find::<Drawn>(id)?.enhancer())
}

pub fn extent(id: u64, _: &[u8], output: &mut [u8]) -> bool {
    let Some(picture) = find::<Drawn>(id) else {
        return false;
    };
    let Rect {
        x,
        y,
        width,
        height,
    } = picture.extent();
    write([x, y, width, height], output);
    output.len() == 32
}

fn target(input: &[u8]) -> Option<(Renderer, Rect)> {
    let [x, y, width, height, output, linear] = numbers(input)?;
    Some((
        Renderer {
            output: space(output as u32),
            linear: linear != 0.0,
        },
        Rect::new(x, y, width, height),
    ))
}

pub fn size(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((picture, (renderer, area))) = find::<Drawn>(id).zip(target(input)) else {
        return false;
    };
    let Some((width, height)) = renderer.size(&picture, area) else {
        return false;
    };
    let row = renderer
        .opaque_frame_row(&picture, area)
        .map_or(-1.0, |row| row as f64);
    write([width as f64, height as f64, row], output);
    matches!(output.len(), 16 | 24)
}

pub fn draw(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    find::<Drawn>(id)
        .zip(target(input))
        .is_some_and(|(picture, (renderer, area))| renderer.draw(&picture, area, output))
}

pub fn standard_color(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some(color) = numbers(input).and_then(|values| color(values).converted_to_srgb()) else {
        return false;
    };
    write(color.components, output);
    output.len() == 32
}

#[cfg(test)]
mod tests {
    use super::*;

    fn id(answer: LoomBridgeAnswer) -> Option<u64> {
        let text = format!("{answer:?}");
        let id = text.split(['{', ':', ',']).nth(2)?.trim().parse().ok();
        id.filter(|_| text.ends_with("state: 0 }"))
    }

    fn input(values: &[f64]) -> Vec<u8> {
        values
            .iter()
            .flat_map(|value| value.to_ne_bytes())
            .collect()
    }

    fn sides<const N: usize>(work: impl FnOnce(&mut [u8]) -> bool) -> Option<[f64; N]> {
        let mut output = vec![0; N * 8];
        work(&mut output).then(|| numbers(&output)).flatten()
    }

    #[test]
    fn a_picture_is_built_step_by_step_and_drawn() {
        let photo = id(image(2, &[200, 0, 0, 255, 0, 200, 0, 255])).unwrap();
        let wide = id(step(photo, &input(&[0.0, 2.0, 0.0, 0.0, 1.0, 1.0, 0.0]))).unwrap();
        assert_eq!(
            sides(|output| extent(wide, &[], output)),
            Some([1.0, 0.0, 4.0, 1.0])
        );
        let part = id(step(photo, &input(&[2.0, 1.0, 0.0, 1.0, 1.0]))).unwrap();
        let white = id(step(0, &input(&[18.0, 0.0, 1.0, 1.0, 1.0, 1.0]))).unwrap();
        let both = id(step(part, &input(&[3.0, f64::from_bits(white)]))).unwrap();
        let area = input(&[0.0, 0.0, 2.0, 1.0, 0.0, 1.0]);
        assert_eq!(sides(|output| size(both, &area, output)), Some([2.0, 1.0]));
        assert_eq!(
            sides(|output| size(photo, &area, output)),
            Some([2.0, 1.0, -1.0])
        );
        assert_eq!(
            sides(|output| size(both, &area, output)),
            Some([2.0, 1.0, -1.0])
        );
        let mut pixels = [0; 8];
        assert!(draw(both, &area, &mut pixels));
        assert_eq!(pixels, [255, 255, 255, 255, 0, 200, 0, 255]);
        assert!(!draw(both, &area, &mut [0; 4]));
    }

    #[test]
    fn a_frame_can_be_read_by_rows_or_filled_for_drawing() {
        let plan = id(step(0, &input(&[17.0, 1.0, 2.0]))).unwrap();
        let area = input(&[0.0, 0.0, 1.0, 1.0, 0.0, 1.0]);
        assert_eq!(
            sides(|output| size(plan, &area, output)),
            Some([1.0, 1.0, 1.0])
        );
        assert!(id(frame(plan, &[0; 4])).is_none());
        let filled = id(frame(plan, &[1, 2, 3, 255, 4, 5, 6, 255])).unwrap();
        let mut pixels = [0; 4];
        assert!(draw(filled, &area, &mut pixels));
        assert_eq!(pixels, [4, 5, 6, 255]);
    }

    #[test]
    fn damaged_input_is_refused() {
        let photo = id(image(1, &[1, 2, 3, 255])).unwrap();
        for values in [
            &[][..],
            &[0.0, 1.0],
            &[4.0],
            &[14.0, 0.0, 1.0],
            &[23.0],
            &[f64::NAN],
            &[-1.0, 5.0],
        ] {
            assert_eq!(id(step(photo, &input(values))), None, "{values:?}");
        }
        assert_eq!(id(step(photo, &[0; 7])), None);
        assert_eq!(id(step(u64::MAX, &input(&[1.0, 2.0, 2.0]))), None);
        assert_eq!(id(image(0, &[0; 4])), None);
        assert_eq!(id(step(0, &input(&[19.0, 0.0]))), None);
        assert_eq!(
            id(step(photo, &input(&[22.0, f64::from_bits(photo)]))),
            None
        );
        let empty = id(step(0, &input(&[17.0, 3.0, 2.0]))).unwrap();
        assert_eq!(
            sides(|output| extent(empty, &[], output)),
            Some([0.0, 0.0, 3.0, 2.0])
        );
        assert!(!draw(
            empty,
            &input(&[0.0, 0.0, 3.0, 2.0, 0.0, 0.0]),
            &mut [0; 24]
        ));
    }

    #[test]
    fn a_cube_of_another_size_draws_nothing() {
        let photo = id(image(1, &[1, 2, 3, 255])).unwrap();
        let area = input(&[0.0, 0.0, 1.0, 1.0, 0.0, 0.0]);
        for (bytes, is_drawn) in [(128, true), (112, false), (0, false)] {
            let changed = id(cube(photo, &vec![0; bytes])).unwrap();
            assert_eq!(draw(changed, &area, &mut [0; 4]), is_drawn, "{bytes}");
        }
    }
}
