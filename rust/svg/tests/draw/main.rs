mod answer;
mod cases;
mod pictures;
#[path = "../support/random.rs"]
mod random;
#[path = "../support/recorded.rs"]
mod support;

use answer::{answer, image};
use cases::{Case, random, recorded};
use pictures::{ANGLED, PICTURES};
use std::path::PathBuf;
use std::{env, fs};
use support::compare;
use telegram_svg::Error;
use telegram_svg::color::{ColorPicture, Limits};

const ANSWERS: &str = include_str!("answers.txt");
const WORK: [usize; 5] = [8943, 3409, 6046, 2993, 14092];

#[test]
fn a_progress_ring_uses_its_declared_path_length() {
    let svg = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="120" height="120">
      <circle cx="50" cy="50" r="40" fill="none" stroke="#e0e0e0" stroke-width="8" />
      <circle cx="50" cy="50" r="40" fill="none" stroke="#16839b" stroke-width="8" pathLength="100" stroke-dasharray="100" stroke-dashoffset="35" transform="rotate(-90 50 50)" />
    </svg>"##;
    let image = ColorPicture::read(svg.to_vec()).unwrap().image(1.0).unwrap();
    let pixel = |x, y| image.pixels.as_chunks::<4>().0[y * image.width + x];
    let filled = [155, 131, 22, 255];
    let track = [224, 224, 224, 255];
    assert_eq!([pixel(108, 60), pixel(60, 108), pixel(12, 60), pixel(26, 26)], [filled, filled, track, track]);
}

#[test]
fn a_declared_length_covers_all_subpaths_and_stays_on_its_shape() {
    let draw = |attributes| {
        let svg = format!(
            r#"<svg xmlns="http://www.w3.org/2000/svg" width="70" height="40">
                <g fill="none" stroke="black" stroke-width="4" stroke-dasharray="10 15" stroke-dashoffset="-3">
                    <path d="M5 10H65 M5 22H45" {attributes}/>
                    <path d="M5 34H65"/>
                </g>
            </svg>"#
        );
        ColorPicture::read(svg.into_bytes()).unwrap().image(1.0).unwrap().pixels
    };
    assert_eq!(draw(r#"pathLength="50""#), draw(r#"stroke-dasharray="20 30" stroke-dashoffset="-6""#));
    assert_eq!(draw(r#"pathLength="0""#), draw(r#"stroke-dasharray="none""#));
    assert_eq!(draw(r#"pathLength="-50""#), draw(""));
}

#[test]
fn pictures_are_those_of_the_swift_version() {
    let compared = compare(ANSWERS, recorded(), |_| false, |case| answer(&image(case)));
    assert_eq!(compared, 4644);
}

#[test]
fn a_narrower_row_keeps_the_gradient_aligned_at_a_double_stop() {
    let svg = br#"<svg width="7" height="3" xmlns="http://www.w3.org/2000/svg">
        <defs><linearGradient id="g">
            <stop offset="0" stop-color="red"/><stop offset=".5" stop-color="red"/>
            <stop offset=".5" stop-color="blue"/><stop offset="1" stop-color="blue"/>
        </linearGradient></defs>
        <path d="M0 0H7V1H6V2H7V3H0V2H1V1H0Z" fill="url(#g)"/>
    </svg>"#;
    let image = ColorPicture::read(svg.to_vec()).unwrap().image(1.0).unwrap();
    let rows = image.pixels.as_chunks::<28>().0;
    assert_eq!(rows[0], rows[2]);
    assert_eq!(&rows[1][4..24], &rows[0][4..24]);
    assert_ne!(&rows[0][8..12], &rows[0][12..16]);
    assert_eq!(&rows[0][12..16], &rows[0][16..20]);
}

#[test]
fn pictures_with_angles_are_near_those_of_the_swift_version() {
    let lines = include_str!("angles.txt").lines();
    assert_eq!(lines.clone().count(), ANGLED.len());
    for (picture, line) in ANGLED.iter().zip(lines) {
        let digits: Vec<u32> = line.chars().map(|digit| digit.to_digit(16).expect("a digit")).collect();
        let expected = digits.chunks(2).map(|pair| (pair[0] << 4 | pair[1]) as u8);
        let Some(Ok(image)) = image(&Case::sized(*picture, 16.0)) else {
            panic!("{picture} is not drawn");
        };
        assert_eq!(image.pixels.len(), expected.len());
        let most = image.pixels.iter().zip(expected).map(|(value, expected)| value.abs_diff(expected)).max();
        assert!(most <= Some(2), "{most:?} {picture}");
    }
}

#[test]
fn the_least_work_is_that_of_the_swift_version() {
    for (picture, work) in PICTURES.iter().zip(WORK) {
        let limited =
            |work| image(&Case { limits: Some(Limits { work, bytes: 1 << 28 }), ..Case::sized(*picture, 90.0) });
        assert!(matches!(limited(work), Some(Ok(_))), "{work}");
        assert_eq!(limited(work - 1), Some(Err(Error::Refused)), "{work}");
    }
}

#[test]
fn max_work_keeps_the_same_pixels() {
    for &picture in PICTURES {
        let default = image(&Case::sized(picture, 90.0));
        let limits = Limits { work: usize::MAX, ..Limits::PICTURE };
        let extended = image(&Case { limits: Some(limits), ..Case::sized(picture, 90.0) });
        assert!(matches!(default, Some(Ok(_))));
        assert_eq!(extended, default);
    }
}

#[test]
fn what_cannot_be_drawn_yet_is_told() {
    let pattern = "<pattern id='a' width='9' height='9'><text x='1' y='5'>text</text></pattern>";
    let bodies = [
        "<text x='9' y='30'>text</text>",
        "<mask id='a'><text x='9' y='30'>text</text></mask><g mask='url(#a)'><circle r='50'/></g>",
        "<filter id='a'><feDisplacementMap in='SourceGraphic' in2='SourceGraphic' scale='5'/></filter><circle cx='50' cy='50' r='32' filter='url(#a)'/>",
        &format!("{pattern}<circle r='50' fill='url(#a)'/>"),
        "<marker id='a' markerWidth='9' markerHeight='9'><text x='1' y='6'>Point</text></marker><path d='M9 9h50' marker-end='url(#a)'/>",
    ];
    for body in bodies {
        let shown = Case::sized(format!("<svg viewBox='0 0 100 100'>{body}</svg>"), 100.0);
        assert_eq!(image(&shown), Some(Err(Error::LeftOut)), "{body}");
        let hidden = Case::sized(format!("<svg viewBox='0 0 100 100'><g display='none'>{body}</g></svg>"), 100.0);
        assert!(matches!(image(&hidden), Some(Ok(_))), "{body}");
    }
}

#[test]
fn formerly_unsupported_paint_matches_swift() {
    let pattern = "<pattern id='a' width='9' height='9'><path d='M0 0h5v5z'/></pattern>";
    let bodies: [(&str, &str); 3] = [
        ("mask", "<mask id='a'><circle r='50'/></mask><g mask='url(#a)'><circle r='50'/></g>"),
        ("pattern", &format!("{pattern}<circle r='50' fill='url(#a)'/>")),
        (
            "marker",
            "<marker id='a' markerWidth='9' markerHeight='9'><path d='M0 0h5v5z'/></marker><path d='M9 9h50' marker-end='url(#a)'/>",
        ),
    ];
    let groups = bodies
        .into_iter()
        .map(|(name, body)| {
            let shown = Case::sized(format!("<svg viewBox='0 0 100 100'>{body}</svg>"), 100.0);
            let hidden = Case::sized(format!("<svg viewBox='0 0 100 100'><g display='none'>{body}</g></svg>"), 100.0);
            (name, vec![shown, hidden])
        })
        .collect();
    let answers = include_str!("former-fallbacks.txt");
    let compared = compare(
        answers,
        groups,
        |_| false,
        |case| {
            let result = image(case);
            assert!(matches!(result, Some(Ok(_))));
            answer(&result)
        },
    );
    assert_eq!(compared, 6);
}

#[test]
fn formerly_unsupported_blur_matches_swift() {
    let body = "<filter id='a'><feGaussianBlur stdDeviation='3'/></filter><circle r='50' filter='url(#a)'/>";
    let shown = Case::sized(format!("<svg viewBox='0 0 100 100'>{body}</svg>"), 100.0);
    let hidden = Case::sized(format!("<svg viewBox='0 0 100 100'><g display='none'>{body}</g></svg>"), 100.0);
    let groups = vec![("blur", vec![shown, hidden])];
    let answers = include_str!("former-filter-fallback.txt");
    let compared = compare(
        answers,
        groups,
        |_| false,
        |case| {
            let result = image(case);
            assert!(matches!(result, Some(Ok(_))));
            answer(&result)
        },
    );
    assert_eq!(compared, 2);
}

#[test]
fn unusual_values_of_filters_match_swift() {
    let far = |side: &str| format!("<feOffset dx='{side}' dy='{side}'/>").repeat(22);
    let filters = [
        &format!("<feFlood flood-opacity='0'/>{}<feGaussianBlur stdDeviation='3'/>", far("99999999")),
        &format!("<feFlood flood-opacity='0'/>{}<feMorphology radius='3'/>", far("-99999999")),
        "<feOffset dx='20px' dy='9'/>",
        "<feDropShadow dx='10%' dy='abc' stdDeviation='1'/>",
        "<feOffset dx='4' result='a'/><feComposite in='a' in2='SourceGraphic' operator='arithmetic' k1='0' k2='1em' k3='.5' k4='0'/>",
        "<feFlood flood-color='red' result=''/><feOffset dx='9'/><feOffset in='' dy='9'/>",
        "<feComponentTransfer><feFuncR type='table' tableValues='0 .3px 1'/><feFuncG type='discrete' tableValues='1,.5;0'/></feComponentTransfer>",
        "<feGaussianBlur x='30' y='90' width='40' height='-60' stdDeviation='2'/><feComposite in2='SourceGraphic' y='20' operator='arithmetic' k2='.5' k3='.5' k4='.3'/>",
    ];
    let cases = filters.map(|filter| {
        let body = "<rect x='20' y='20' width='50' height='40' fill='#c84' filter='url(#a)'/>";
        Case::sized(format!("<svg viewBox='0 0 100 100'><filter id='a'>{filter}</filter>{body}</svg>"), 100.0)
    });
    let groups = vec![("values", Vec::from(cases))];
    let compared = compare(include_str!("filter-values.txt"), groups, |_| false, |case| answer(&image(case)));
    assert_eq!(compared, filters.len());
}

#[test]
fn any_document_is_drawn_or_refused() {
    let mut drawn = 0;
    for case in random(5, 400) {
        if let Some(Ok(image)) = image(&case) {
            assert_eq!(image.pixels.len(), image.width * image.height * 4);
            drawn += 1;
        }
    }
    assert!(drawn > 100, "{drawn}");
}

#[test]
#[ignore = "writes the cases for the Swift version into the folder named by SVG_CASES"]
fn write_the_cases() {
    let folder = PathBuf::from(env::var_os("SVG_CASES").expect("SVG_CASES names a folder"));
    let cases: Vec<u8> = recorded().iter().flat_map(|(_, cases)| cases).flat_map(Case::frame).collect();
    let angled: Vec<u8> = ANGLED.iter().flat_map(|picture| Case::sized(*picture, 16.0).frame()).collect();
    fs::write(folder.join("cases.bin"), cases).expect("the cases are written");
    fs::write(folder.join("angles.bin"), angled).expect("the cases are written");
}
