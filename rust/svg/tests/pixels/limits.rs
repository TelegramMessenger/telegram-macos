use super::support::{
    Album, BlockFonts, NoFonts, Photo, SMALL_STACK, SRGB, chain, file, file_in, filter, filter_in, nested, render,
};
use std::thread;
use telegram_svg::color::{Limits, Stats};

const LIME: [u8; 4] = [0, 255, 0, 255];
const RED: [u8; 4] = [0, 0, 255, 255];
const BLUE: [u8; 4] = [255, 0, 0, 255];
const EMPTY: [u8; 4] = [0; 4];
const LARGE: &str = r#"viewBox="0 0 100 100""#;

fn pixel(pixels: &[u8], x: usize, y: usize, width: usize) -> [u8; 4] {
    pixels[(y * width + x) * 4..][..4].try_into().unwrap()
}

fn drawn(body: &str, frame: &str, limits: Limits, album: Option<&Album>) -> (Vec<u8>, Stats) {
    let (image, stats) = render(file_in(body, frame), &NoFonts, album, 1.0, limits).expect("an image");
    (image.pixels, stats)
}

fn with_bytes(body: &str, frame: &str, bytes: usize) -> Vec<u8> {
    drawn(body, frame, Limits { bytes, ..Limits::PICTURE }, None).0
}

#[test]
fn text_and_effects_keep_their_own_limits() {
    let image = |body: &str, bytes: usize| {
        let body = file(format!(r#"<g font-size="1">{body}</g>"#));
        let (image, stats) = render(body, &BlockFonts, None, 1.0, Limits { work: 1 << 18, bytes }).expect("an image");
        ([0, 1, 2, 3].map(|row| pixel(&image.pixels, 0, row, 6)), stats)
    };
    let room = Limits::PICTURE.bytes;
    let text = r#"<g filter="drop-shadow(0 1px blue)"><text y="1" fill="red">a</text></g>"#;
    let plain = r#"<text y="3" fill="red">a</text>"#;
    let long = format!(r#"<text x="9" y="1">{}</text>"#, "abcdef ".repeat(2000));
    let steps = r#"<feGaussianBlur stdDeviation="2"/>"#.repeat(20);
    let blurs = filter_in(steps, r#"filterUnits="userSpaceOnUse" x="3" y="0" width="3" height="4""#)
        + &r#"<rect x="3" width="3" height="4" filter="url(#f)"/>"#.repeat(400);

    let (rows, both) = image(&format!("{text}{plain}"), room);
    assert_eq!(rows, [RED, BLUE, RED, EMPTY]);
    assert!(both.effects > 0);
    assert_eq!(image(text, room).1.aside, 0);
    assert_eq!(image(plain, room).1.effects, 0);
    let (rows, small) = image(&format!("{text}{plain}"), 0);
    assert_eq!(rows, [RED, EMPTY, RED, EMPTY]);
    assert!(small.aside > both.aside);
    let (rows, after_text) = image(&format!("{long}{long}{text}{plain}"), room);
    assert_eq!(rows, [RED, BLUE, EMPTY, EMPTY]);
    assert!(!after_text.has_room_aside);
    let (rows, after_effects) = image(&format!("{blurs}{text}{plain}"), room);
    assert_eq!(rows, [RED, EMPTY, RED, EMPTY]);
    assert!(!after_effects.has_effects);
}

#[test]
fn shadows_over_the_limit_leave_their_shapes() {
    let shadow = r#" fill="lime" style="filter:drop-shadow(4px 4px red)"/>"#;
    let cards = chain(400, |place| {
        format!(r#"<rect x="{}" y="{}" width="6" height="6"{shadow}"#, place % 20 * 10, place / 20 * 10)
    });
    for (work, last) in [(1 << 24, RED), (1 << 16, EMPTY)] {
        let limits = Limits { work, ..Limits::PICTURE };
        let (pixels, stats) = drawn(&cards, r#"viewBox="0 0 200 200""#, limits, None);
        assert_eq!([2, 7, 192, 197].map(|place| pixel(&pixels, place, place, 200)), [LIME, RED, LIME, last]);
        assert!(stats.effects < 400_000);
    }
    let card = format!(r#"<rect x="20" y="20" width="60" height="60"{shadow}"#);
    for (bytes, below) in [(1 << 28, RED), (120_000, RED), (20_000, EMPTY), (0, EMPTY)] {
        let pixels = with_bytes(&card, LARGE, bytes);
        assert_eq!([50, 81, 90].map(|place| pixel(&pixels, place, place, 100)), [LIME, below, EMPTY], "{bytes}");
    }
}

#[test]
fn effects_without_memory_leave_their_shapes() {
    for body in [
        r#"<pattern id="p" width="9" height="9" patternUnits="userSpaceOnUse"><rect width="9" height="9" fill="red"/></pattern><rect width="100" height="100" fill="url(#p) lime"/>"#,
        r#"<g style="mix-blend-mode:multiply"><rect width="100" height="100" fill="lime"/></g>"#,
        r#"<rect width="100" height="100" fill="lime" style="clip-path:circle(1px)"/>"#,
        r##"<mask id="m" x="0" y="0" width=".95" height="1"><rect width="100" height="100" fill="#fff"/></mask><rect width="100" height="100" fill="lime" mask="url(#m)"/>"##,
    ] {
        assert_eq!(pixel(&with_bytes(body, LARGE, 0), 90, 90, 100), LIME, "{body}");
    }
}

#[test]
fn effects_fit_the_memory_they_need() {
    let step = format!(r#"<filter id="f" {SRGB}><feColorMatrix type="saturate"/></filter>"#);
    let page = format!(r#"{step}<rect x="-30" y="-30" width="200" height="200" fill="red" filter="url(#f)"/>"#);
    let page = with_bytes(&page, r#"viewBox="0 0 101 101""#, 100_000);
    assert_eq!([[50, 50], [100, 50], [50, 100]].map(|[x, y]| pixel(&page, x, y, 101)), [RED; 3]);

    let square = Album::new(vec![Photo::of_any_file([40, 40], vec![255; 6400])], 1600);
    let group = format!(
        r#"{step}<g filter="url(#f)"><rect width="100" height="50" fill="red"/><image y="50" width="100" height="50" preserveAspectRatio="none" href="data:,"/></g>"#
    );
    let (group, _) = drawn(&group, LARGE, Limits { bytes: 50_000, ..Limits::PICTURE }, Some(&square));
    assert_eq!([25, 75].map(|y| pixel(&group, 50, y, 100)), [RED, [255; 4]]);

    let area = r#"width="100" height="100" patternUnits="userSpaceOnUse"><rect width="100" height="100" fill="red"/></pattern>"#;
    let two = format!(
        r#"<pattern id="p" {area}<pattern id="q" {area}<rect width="100" height="50" fill="url(#p)"/><rect y="50" width="100" height="50" fill="url(#q)"/>"#
    );
    assert_eq!([2, 90].map(|y| pixel(&with_bytes(&two, LARGE, 100_000), 2, y, 100)), [RED; 2]);

    let steps = r#"<feMorphology radius=".5"/>"#.repeat(20);
    let narrow =
        format!(r#"<filter id="f">{steps}</filter><rect width="100" height="100" fill="red" filter="url(#f)"/>"#);
    assert_eq!(pixel(&with_bytes(&narrow, LARGE, 450_000), 2, 50, 100), EMPTY);
}

#[test]
fn a_group_is_drawn_as_a_whole_or_left_out() {
    let photo = Album::new(vec![Photo::of_any_file([1, 1], RED.to_vec())], 0);
    let photos = r#"<image width="60" height="40" preserveAspectRatio="none" href="data:,"/>"#.repeat(6);
    let group = format!(r#"<rect width="60" height="40" fill="lime"/><g opacity=".5">{photos}</g>"#);
    let pattern = r#"<pattern id="p" width="2.5" height="2" patternUnits="userSpaceOnUse"><rect width="3" height="2" fill="red"/></pattern><rect width="60" height="40" fill="url(#p)"/>"#;
    for work in (500..=6000).step_by(250) {
        for (body, colors) in [(group.as_str(), [LIME, [0, 128, 128, 255]]), (pattern, [EMPTY, RED])] {
            let limits = Limits { work, ..Limits::PICTURE };
            let (pixels, _) = drawn(body, r#"viewBox="0 0 60 40""#, limits, Some(&photo));
            let (first, last) = (pixel(&pixels, 0, 0, 60), pixel(&pixels, 59, 39, 60));
            assert!(colors.contains(&first) && first == last, "{work} {first:?} {last:?}");
        }
    }
}

#[test]
fn the_deepest_effects_need_little_stack() {
    let shadow = r#"filter="drop-shadow(0 0 red)""#;
    let part = r#"<rect width="6" height="4" fill="red"/>"#;
    let patterns = |count: usize| {
        chain(count + 1, |index| {
            let next = index + 1;
            let paint = if index == count {
                r#"fill="red"/></pattern>"#.to_string()
            } else {
                format!(r#"fill="url(#p{next})" stroke="url(#p{next})" {shadow}/></pattern>"#)
            };
            format!(
                r#"<pattern id="p{index}" width="2" height="2" patternUnits="userSpaceOnUse"><rect width="2" height="2" {paint}"#
            )
        })
    };
    let masks = chain(30, |index| {
        let next = index + 1;
        format!(
            r##"<mask id="a{index}" x="0" width=".9"><rect width="6" height="4" fill="#fff" mask="url(#a{next})" {shadow}/></mask>"##
        )
    });
    let markers = chain(30, |index| {
        let next = index + 1;
        format!(
            r#"<marker id="a{index}"><path d="M0 .5h1" stroke="context-stroke" marker-start="url(#a{next})" {shadow}/></marker>"#
        )
    });
    let pictures =
        format!(r#"<svg width="6" height="4" style="mix-blend-mode:multiply;clip-path:circle(9px)" {shadow}>"#);
    let groups = nested(
        format!(r#"<g style="mix-blend-mode:multiply" {shadow}>"#),
        r#"<path d="M0 0h1" stroke="red" marker-start="url(#m)"/>"#,
        "</g>",
        9,
    );
    let bodies = [
        nested(pictures, part, "</svg>", 60),
        format!(r#"{}<rect width="6" height="4" fill="url(#p0)"/>"#, patterns(30)),
        format!(r#"{masks}<rect width="6" height="4" fill="red" mask="url(#a0)"/>"#),
        format!(r#"{markers}<path d="M0 .5h6" stroke="red" marker-start="url(#a0)"/>"#),
        format!(
            r#"{}<marker id="m" markerWidth="9" markerHeight="9" fill="url(#p0)"><rect width="6" height="4"/><text y="1" font-size="1">a</text></marker>{groups}"#,
            patterns(24)
        ),
    ];
    let draw = move || {
        bodies.map(|body| {
            let image = render(file(body), &BlockFonts, None, 1.0, Limits::PICTURE).expect("an image").0;
            pixel(&image.pixels, 0, 0, 6)
        })
    };
    let thread = thread::Builder::new().stack_size(SMALL_STACK).spawn(draw).expect("a thread");
    assert_eq!(thread.join().expect("a result"), [RED; 5]);
}

#[test]
fn the_deepest_pictures_need_little_stack() {
    let part = r#"<rect width="6" height="4"/>"#;
    let linked = |link: fn(usize, usize, &str) -> String| chain(30, |index| link(index, index + 1, part));
    let layers = nested(
        r#"<g opacity=".9" clip-path="url(#a)" mask="url(#b)">"#,
        format!(r#"<path d="M0 0h6v4H0z" stroke="red"/>{part}"#),
        "</g>",
        60,
    );
    let uses = linked(|index, next, _| format!(r##"<defs><g id="a{index}"><use href="#a{next}"/></g></defs>"##));
    let clips =
        linked(|index, next, part| format!(r#"<clipPath id="a{index}" clip-path="url(#a{next})">{part}</clipPath>"#));
    let masks = linked(|index, next, _| {
        format!(r##"<mask id="a{index}"><rect width="6" height="4" fill="#fff" mask="url(#a{next})"/></mask>"##)
    });
    let markers = linked(|index, next, _| {
        format!(r#"<marker id="a{index}"><path d="M0 0h1" stroke="red" marker-start="url(#a{next})"/></marker>"#)
    });
    let files = [
        file(format!(
            r##"<clipPath id="a"><rect width="6" height="4"/></clipPath><mask id="b"><rect width="6" height="4" fill="#fff"/></mask>{layers}"##
        )),
        file(format!(r#"<text y="3">{}</text>{part}"#, nested("<tspan>", "a", "</tspan>", 60))),
        file(format!(r##"{uses}<g id="a30">{part}</g><use href="#a0"/>"##)),
        file(format!(r#"{clips}<rect width="6" height="4" clip-path="url(#a0)"/>"#)),
        file(format!(r#"{masks}<rect width="6" height="4" mask="url(#a0)"/>"#)),
        file(format!(r#"{markers}<path d="M0 0h6" stroke="red" marker-start="url(#a0)"/>"#)),
        format!(r#"<svg xmlns="http://www.w3.org/2000/svg">{}</svg>"#, nested("<g>", part, "</g>", 60)),
    ];
    let draw = move || files.map(|file| render(file, &NoFonts, None, 1.0, Limits::PICTURE).is_some());
    let thread = thread::Builder::new().stack_size(SMALL_STACK).spawn(draw).expect("a thread");
    assert_eq!(thread.join().expect("a result"), [true; 7]);
}

#[test]
fn markers_stay_within_their_limits() {
    let steps = ["h0".repeat(1 << 8), "h1v-1h-1v1".repeat(1 << 6)];
    for (value, path) in [
        ("1e38", "M0 0h1e38v1e38"),
        ("nan", "M0 0h9"),
        ("-1", "M1 1"),
        ("1e-38", &format!("M0 0{}", steps[0])),
        ("1", &format!("M0 3{}", steps[1])),
    ] {
        for name in ["markerWidth", "refX", "orient", "viewBox"] {
            let value = if name == "viewBox" { format!("0 0 {value} {value}") } else { value.to_string() };
            let file = format!(
                r#"<svg viewBox="0 0 6 4"><marker id="m" {name}="{value}"><path d="M0 0h1v1"/></marker><path fill="none" d="{path}" style="marker:url(#m)"/><path d="M5 0h1v1h-1z"/></svg>"#
            );
            assert!(render(file, &NoFonts, None, 1.0, Limits::PICTURE).is_some(), "{name} {value}");
        }
    }
    let path = "h1v-1h-1v1".repeat(1 << 8);
    let many = format!(
        r#"<svg width="6" height="4"><marker id="m"><path d="M0 0h1v1"/></marker><path fill="none" d="M0 3{path}" style="marker:url(#m)"/><path d="M5 0h1v1h-1z"/></svg>"#
    );
    let limits = Limits { work: 1 << 17, ..Limits::PICTURE };
    let (image, stats) = render(many, &NoFonts, None, 1.0, limits).expect("an image");
    assert_eq!(image.pixels[23], 255);
    assert!(!stats.has_room_aside);
}

#[test]
fn long_effects_leave_the_shapes_around_them() {
    let shape = r#"<rect width="6" height="4" fill="red" filter="url(#f)"/>"#;
    let units = r#"width="2" height="2" patternUnits="userSpaceOnUse""#;
    let merges = r#"<feMergeNode in="SourceGraphic"/>"#.repeat(40_000);
    let table = "0 1 ".repeat(200_000);
    let links = chain(99, |index| format!(r##"<pattern id="p{index}" href="#p{}"/>"##, index + 1));
    for body in [
        filter(r#"<feGaussianBlur stdDeviation="2"/>"#.repeat(9000)) + shape,
        filter(format!("<feMerge>{merges}</feMerge>")) + shape,
        filter(format!(r#"<feComponentTransfer><feFuncR type="table" tableValues="{table}"/></feComponentTransfer>"#))
            + &shape.repeat(20),
        format!(r#"<g filter="{}">{}</g>{shape}"#, "drop-shadow(1px 1px 9px red) ".repeat(64), "<g/>".repeat(9)),
        format!(
            r#"<pattern id="p" {units}>{}</pattern><rect width="6" height="4" fill="url(#p) red"/>"#,
            r#"<path d="M0 0h1v1z"/>"#.repeat(9000)
        ),
        format!("{links}{}{shape}", r#"<path d="M0 0h1v1z" fill="url(#p0) red"/>"#.repeat(900)),
        r#"<g style="isolation:isolate"><path d="M0 0h1v1z"/></g>"#.repeat(1500) + shape,
    ] {
        let limits = Limits { work: 1 << 18, ..Limits::PICTURE };
        let image = render(file(&body), &NoFonts, None, 1.0, limits).expect("an image").0;
        assert_eq!(image.pixels, RED.repeat(24), "{body:.120}");
    }
}
