mod canvas;

use std::collections::BTreeSet;

use canvas::{LINEAR, PLAIN, bytes, color, image, moved};
use telegram_headless_pictures::{ColorSpace, Effect, Picture, PictureAdjustments, Rect, Renderer, Transform};

type Ink = [f32; 4];
type Step = Box<dyn Fn(&Picture<'static>) -> Picture<'static>>;

fn decode(c: f32) -> f32 {
    if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
}

fn encode(c: f32) -> f32 {
    match c {
        c if c <= 0.0 => 0.0,
        c if c >= 1.0 => 1.0,
        c if c <= 0.003_130_8 => 12.92 * c,
        c => 1.055 * c.powf(1.0 / 2.4) - 0.055,
    }
}

fn decoded([r, g, b, alpha]: Ink) -> Ink {
    [decode(r / alpha) * alpha, decode(g / alpha) * alpha, decode(b / alpha) * alpha, alpha]
}

fn rounded([r, g, b, alpha]: Ink) -> [u8; 4] {
    [encode(r / alpha), encode(g / alpha), encode(b / alpha), 1.0].map(|part| (part * (alpha * 255.0)).round() as u8)
}

fn all(renderer: Renderer, picture: &Picture<'_>) -> Vec<u8> {
    bytes(renderer, picture, picture.extent())
}

fn photo(opaque: bool, space: ColorSpace) -> Picture<'static> {
    let data = (0..41 * 17 * 4_u64)
        .map(|i| if i % 4 == 3 && opaque { 255 } else { i.wrapping_mul(2_654_435_761 >> 13) as u8 })
        .collect();
    image(41, 17, space, data)
}

fn keep(picture: &Picture<'static>) -> Picture<'static> {
    picture.applying(Effect::Dissolve { target: picture.clone(), amount: 0.0 })
}

fn fade(picture: &Picture<'static>) -> Picture<'static> {
    picture
        .applying(Effect::EncodeSrgb)
        .applying(Effect::Polynomial([0.2, 0.3, 0.9, -0.5]))
        .applying(Effect::DecodeSrgb)
}

fn grain(picture: &Picture<'static>) -> Picture<'static> {
    picture
        .applying(Effect::EncodeSrgb)
        .applying(Effect::VignetteAndGrain { vignette: 0.6, grain: 1.0 })
        .applying(Effect::DecodeSrgb)
}

fn controls(brightness: f64, contrast: f64) -> Effect<'static> {
    Effect::ColorControls { brightness, contrast, saturation: 1.0 }
}

fn tone() -> Effect<'static> {
    Effect::ToneCurve(vec![0.06, 0.17, 0.62, 0.92, 1.0])
}

#[test]
fn colors_are_rounded_like_the_formula() {
    let (white, dark) = ([1.0_f32; 3], [0.15, 0.09, 0.04]);
    for (width, color, first, last) in [
        (255, white, 1.0, 1.0),
        (16_384, white, 1.0, 1.0),
        (16_384, dark, 1.0, 1.0),
        (16_384, white, 0.2, 0.9),
        (16_384, dark, 0.9, 0.3),
    ] {
        let end = |[r, g, b]: [f32; 3], alpha: f32| {
            let ink = decoded([r * alpha, g * alpha, b * alpha, alpha]);
            (ink, canvas::color(r.into(), g.into(), b.into(), alpha.into()))
        };
        let (from, to) = (end([0.0; 3], first), end(color, last));
        let gradient = Picture::linear_gradient([from.1, to.1], (0.0, 0.0), (width as f64, 0.0));
        let gradient = gradient.cropped(Rect::new(0.0, 0.0, width as f64, 1.0));
        let inks: Vec<Ink> = (0..width)
            .map(|x| {
                let part = ((x as f64 + 0.5) / width as f64) as f32;
                std::array::from_fn(|i| from.0[i] + (to.0[i] - from.0[i]) * part)
            })
            .collect();
        let light = gradient.applying(Effect::DecodeSrgb);
        let expected: Vec<u8> = inks.iter().flat_map(|&ink| rounded(decoded(ink))).collect();
        let label = format!("{width} {color:?} {first}");
        assert!(all(LINEAR, &gradient) == inks.into_iter().flat_map(rounded).collect::<Vec<_>>(), "{label}");
        assert!(all(LINEAR, &light) == expected, "{label}, decoded");
        assert!(all(LINEAR, &keep(&light)) == expected, "{label}, decoded and kept");
    }
}

fn steps() -> Vec<(&'static str, Step)> {
    let values = PictureAdjustments {
        shadows: 0.4,
        contrast: 0.3,
        saturation: -0.5,
        exposure: 0.2,
        warmth: 0.6,
        vignette: 0.7,
        ..PictureAdjustments::default()
    };
    let colors = [color(0.9, 0.2, 0.1, 1.0), color(0.0, 0.3, 0.8, 0.4)];
    let gradient = Picture::linear_gradient(colors, (0.0, 0.0), (41.0, 17.0));
    let part = Rect::new(5.0, 3.0, 20.0, 9.0);
    vec![
        ("nothing", Box::new(|p| p.clone())),
        ("fade", Box::new(fade)),
        ("tone curve", Box::new(|p| p.applying(tone()))),
        ("tone curve and fade", Box::new(|p| fade(&p.applying(tone())))),
        ("grain", Box::new(grain)),
        ("adjustments", Box::new(move |p| p.applying(Effect::Adjustments(values)))),
        (
            "adjustments of the whole picture",
            Box::new(move |p| p.applying(Effect::Adjustments(values)).cropped(p.extent())),
        ),
        (
            "warmth and shadows",
            Box::new(|p| {
                p.applying(Effect::Temperature { neutral: 6500.0, target: 5200.0 })
                    .applying(Effect::HighlightShadow { highlights: 0.7, shadows: 0.4 })
            }),
        ),
        ("moved", Box::new(|p| fade(&p.transformed(moved(7.0, -4.0))))),
        ("moved between pixels", Box::new(move |p| fade(&p.transformed(moved(0.25, 0.5))).cropped(part))),
        ("turned", Box::new(|p| fade(&p.transformed(QUARTER)))),
        ("cropped", Box::new(move |p| fade(p).cropped(part).composited(&gradient.cropped(p.extent())))),
        ("cropped between pixels", Box::new(|p| fade(p).cropped(Rect::new(4.5, 2.5, 20.0, 9.0)))),
        ("composited", Box::new(|p| p.transformed(moved(9.0, 5.0)).composited(&grain(p)))),
        (
            "cut out over black",
            Box::new(move |p| {
                p.cropped(part).transformed(moved(-5.0, -3.0)).composited(&p.transformed(moved(0.0, 0.0)))
            }),
        ),
        ("enormous contrast", Box::new(|p| p.applying(controls(0.0, 1e6)))),
    ]
}

const QUARTER: Transform = Transform { m11: 0.0, m12: 1.0, m21: -1.0, m22: 0.0, x: 17.0, y: 0.0 };
const BACK: Transform = Transform { m11: 0.0, m12: -1.0, m21: 1.0, m22: 0.0, x: 0.0, y: 17.0 };

#[test]
fn rows_give_the_same_pixels_as_single_pixels() {
    let steps = steps();
    for (opaque, space) in
        [true, false].into_iter().flat_map(|opaque| [(opaque, ColorSpace::Srgb), (opaque, ColorSpace::DisplayP3)])
    {
        let photo = photo(opaque, space);
        for renderer in [LINEAR, PLAIN, Renderer { output: space, linear: true }] {
            for (name, step) in &steps {
                let rows = step(&photo);
                let single = rows.transformed(QUARTER).transformed(BACK);
                let label = format!("{name} {opaque} {space:?} {renderer:?}");
                let Rect { x, y, width, height } = rows.extent();
                let frames = [
                    rows.extent(),
                    Rect::new(x - 3.0, y - 2.0, width + 6.0, height + 4.0),
                    Rect::new(x - 1.0, y - 1.0, width, height),
                    Rect::new(x + 1.0, y + 1.0, width, height),
                    Rect::new(2.0, 1.0, 12.0, 6.0),
                ];
                for frame in frames.into_iter().skip(usize::from(*name == "nothing")) {
                    let result = bytes(renderer, &rows, frame);
                    assert!(result.iter().collect::<BTreeSet<_>>().len() > 1, "{label}");
                    assert_eq!(result, bytes(renderer, &single, frame), "{label}");
                }
                let reduced = [rows, single].map(|picture| all(renderer, &picture.resized(20.0, 9.0)));
                assert_eq!(reduced[0], reduced[1], "{label}, reduced");
            }
        }
    }
}

#[test]
fn leaving_out_the_last_decoding_changes_no_pixel() {
    let colors: [Step; 2] = [Box::new(fade), Box::new(|p| p.applying(controls(0.4, 2.0)).applying(Effect::DecodeSrgb))];
    let (sine, cosine) = 30_f64.to_radians().sin_cos();
    let places = [
        moved(3.0, -2.0),
        moved(0.25, 0.5),
        Transform { m11: 0.4, m12: 0.0, m21: 0.0, m22: 0.4, x: 0.0, y: 0.0 },
        Transform { m11: 1.7, m12: 0.0, m21: 0.0, m22: 1.7, x: 0.0, y: 0.0 },
        Transform { m11: cosine, m12: sine, m21: -sine, m22: cosine, x: 0.0, y: 0.0 },
    ];
    for opaque in [true, false] {
        let source = photo(opaque, ColorSpace::Srgb);
        for (renderer, change) in [LINEAR, PLAIN].into_iter().flat_map(|r| colors.iter().map(move |c| (r, c))) {
            let changed = change(&source);
            let kept = keep(&changed);
            assert_eq!(all(renderer, &changed), all(renderer, &kept));
            let part = Rect::new(5.5, 3.0, 20.0, 9.0);
            assert_eq!(all(renderer, &changed.cropped(part)), all(renderer, &kept.cropped(part)));
            for place in places {
                let put = [&changed, &kept].map(|picture| all(renderer, &picture.transformed(place)));
                assert_eq!(put[0], put[1], "{place:?} {opaque} {renderer:?}");
            }
        }
    }
}

#[test]
fn leaving_out_the_last_decoding_keeps_the_limit_of_steps() {
    let source = photo(true, ColorSpace::Srgb);
    let most = (0..127).fold(source, |picture, _| picture.applying(Effect::EncodeSrgb));
    assert!(LINEAR.image(&most, most.extent()).is_some());
    assert!(LINEAR.image(&most.applying(Effect::DecodeSrgb), most.extent()).is_none());
}

#[test]
fn an_overflowing_color_is_drawn_black() {
    let source = photo(true, ColorSpace::Srgb);
    let bright = |amount| source.applying(controls(amount, 1.0));
    let result = bright(3e38).applying(Effect::Dissolve { target: bright(-3e38), amount: 0.0 });
    assert_eq!(all(LINEAR, &result), [0, 0, 0, 255].repeat(41 * 17));
}

#[test]
fn a_reduction_limits_the_light_of_a_row() {
    let source = photo(true, ColorSpace::Srgb);
    for limit in [-65_504_f32, 65_504.0] {
        let bright = source.applying(controls(f64::from(limit) * 1000.0, 1.0)).resized(20.0, 9.0);
        let level = (limit - 0.5) * 4e-6 + 0.5;
        let expected = rounded([level, level, level, 1.0]).repeat(180);
        assert_eq!(all(LINEAR, &bright.applying(controls(0.0, 4e-6))), expected, "{limit}");
    }
}
